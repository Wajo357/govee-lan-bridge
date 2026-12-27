local capabilities = require "st.capabilities"
local Driver = require "st.driver"
local cosock = require "cosock"
local socket = cosock.socket
local json = require "st.json"
local http = cosock.asyncify("socket.http")
http.TIMEOUT = 3
local ltn12 = require "ltn12"

local govee_scene_cap = capabilities["yellowdrum27443.goveeScene"]
local connection_status_cap = capabilities["yellowdrum27443.goveeConnectionStatus"]
local pending_device_info = {}
local status_poll_busy = false
local active_effects = {}

local function clamp(value, minimum, maximum)
  return math.max(minimum, math.min(maximum, value))
end

local function trim(s)
  return tostring(s or ""):match("^%s*(.-)%s*$")
end

local function safe_number(value)
  if type(value) == "number" then return value end
  if type(value) == "string" then return tonumber(value) end
  return nil
end

local function valid_ipv4(address)
  if type(address) ~= "string" then
    return false
  end
  address = trim(address)
  local first, second, third, fourth = address:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not first or #first > 3 or #second > 3 or #third > 3 or #fourth > 3 then
    return false
  end
  return tonumber(first) <= 255 and tonumber(second) <= 255 and tonumber(third) <= 255 and tonumber(fourth) <= 255
end

local function device_ip(device)
  local override = trim(device.preferences and device.preferences.staticIpOverride)
  if override and override ~= "" then
    return override
  end
  local stored = device:get_field("ip")
  if valid_ipv4(stored) then
    return stored
  end
  local dni = tostring(device.device_network_id or "")
  local a, b, c, d = dni:match("^govee%-ip%-(%d+)%-(%d+)%-(%d+)%-(%d+)$")
  if a and b and c and d then
    local extracted = a .. "." .. b .. "." .. c .. "." .. d
    if valid_ipv4(extracted) then
      device:set_field("ip", extracted, { persist = true })
      return extracted
    end
  end
  return nil
end

local function decode_message(payload)
  if not payload then
    return nil
  end
  local ok, decoded = pcall(json.decode, payload)
  if not ok or type(decoded) ~= "table" or type(decoded.msg) ~= "table" then
    return nil
  end
  if type(decoded.msg.data) ~= "table" then
    return nil
  end
  return decoded.msg.data
end

local function message_json(command, data)
  return json.encode({ msg = { cmd = command, data = data } })
end

local function exchange(ip, command, data, expect_response)
  if not valid_ipv4(ip) then
    return nil, false
  end
  local client = socket.udp()
  if not client then
    return nil, false
  end
  client:settimeout(0.5)
  local bound = client:setsockname("0.0.0.0", 0)
  if not bound then
    client:close()
    return nil, false
  end
  local sent = client:sendto(message_json(command, data), ip, 4003)
  if not sent then
    client:close()
    return nil, false
  end
  if expect_response then
    local response = client:receivefrom()
    client:close()
    return response, true
  end
  client:close()
  return sent, true
end

local function set_connection_status(device, status)
  device:emit_event(connection_status_cap.connectionStatus(status))
end

local function set_scene_state(device, scene)
  local value = scene
  if type(value) == "table" then
    value = json.encode(value)
  end
  if value == nil or tostring(value) == "" then
    value = "None"
  end
  value = tostring(value)
  device:set_field("last_scene", value, { persist = true })
  device:emit_event(govee_scene_cap.scene(value))
end

local function rgb_to_hsv_percent(red, green, blue)
  red = clamp(tonumber(red) or 0, 0, 255) / 255
  green = clamp(tonumber(green) or 0, 0, 255) / 255
  blue = clamp(tonumber(blue) or 0, 0, 255) / 255
  local maximum = math.max(red, green, blue)
  local minimum = math.min(red, green, blue)
  local delta = maximum - minimum
  local hue = 0
  if delta > 0 then
    if maximum == red then
      hue = 60 * ((green - blue) / delta)
      if hue < 0 then hue = hue + 360 end
    elseif maximum == green then
      hue = 60 * (((blue - red) / delta) + 2)
    else
      hue = 60 * (((red - green) / delta) + 4)
    end
  end
  local saturation = maximum == 0 and 0 or delta / maximum
  return (hue / 360) * 100, saturation * 100
end

local function hsv_to_rgb(hue, saturation)
  local h = (clamp(hue, 0, 100) / 100) * 360
  local s = clamp(saturation, 0, 100) / 100
  local chroma = s
  local x = chroma * (1 - math.abs((h / 60) % 2 - 1))
  local offset = 1 - chroma
  local red, green, blue
  if h < 60 then
    red, green, blue = chroma, x, 0
  elseif h < 120 then
    red, green, blue = x, chroma, 0
  elseif h < 180 then
    red, green, blue = 0, chroma, x
  elseif h < 240 then
    red, green, blue = 0, x, chroma
  elseif h < 300 then
    red, green, blue = x, 0, chroma
  else
    red, green, blue = chroma, 0, x
  end
  return math.floor((red + offset) * 255 + 0.5),
    math.floor((green + offset) * 255 + 0.5),
    math.floor((blue + offset) * 255 + 0.5)
end

local function emit_persisted_state(device)
  local is_on = device:get_field("last_switch")
  device:emit_event(is_on and capabilities.switch.switch.on() or capabilities.switch.switch.off())
  local level = safe_number(device:get_field("last_level")) or 100
  device:emit_event(capabilities.switchLevel.level({ value = clamp(level, 1, 100), unit = "%" }))
  local hue = safe_number(device:get_field("last_color_hue")) or 0
  local sat = safe_number(device:get_field("last_color_saturation")) or 0
  device:emit_event(capabilities.colorControl.hue({ value = clamp(hue, 0, 100) }))
  device:emit_event(capabilities.colorControl.saturation({ value = clamp(sat, 0, 100) }))
  local kelvin = safe_number(device:get_field("last_kelvin")) or 2700
  device:emit_event(capabilities.colorTemperature.colorTemperature({ value = clamp(kelvin, 2000, 9000), unit = "K" }))
  set_scene_state(device, device:get_field("last_scene") or "None")
end

local function discover_relay_ip(hint_ip)
  local udp = socket.udp()
  if not udp then return nil end
  udp:settimeout(1.0)
  if not udp:setsockname("0.0.0.0", 0) then
    udp:close()
    return nil
  end
  pcall(function() udp:setoption("broadcast", 1) end)
  pcall(function() udp:setoption("broadcast", true) end)
  udp:sendto("GOVEE_RELAY_DISCOVER", "255.255.255.255", 5057)
  if valid_ipv4(hint_ip) then
    local prefix = hint_ip:match("^(%d+%.%d+%.%d+)%.%d+$")
    if prefix then
      udp:sendto("GOVEE_RELAY_DISCOVER", prefix .. ".255", 5057)
    end
  end
  local found_ip = nil
  local reply, src_ip = udp:receivefrom()
  if reply and tostring(reply):find("GOVEE_RELAY_HERE", 1, true) and valid_ipv4(src_ip) then
    found_ip = src_ip
  end
  udp:close()
  return found_ip
end

local function find_relay_ip(driver, device)
  local override = trim(device and device.preferences and device.preferences.piRelayIp)
  if valid_ipv4(override) then
    if device then device:set_field("relay_ip", override, { persist = true }) end
    return override
  end
  local saved = device and device:get_field("relay_ip")
  if valid_ipv4(saved) then return saved end
  if driver then
    local ok, devs = pcall(function() return driver:get_devices() end)
    if ok and type(devs) == "table" then
      for _, d in ipairs(devs) do
        local rip = trim(d.preferences and d.preferences.piRelayIp)
        if valid_ipv4(rip) then return rip end
      end
    end
  end
  return nil
end

local function fetch_relay_devices(relay_ip, do_scan)
  if not valid_ipv4(relay_ip) then return nil end
  local path = do_scan and "/api/scan" or "/api/devices"
  local chunks = {}
  local _, code = http.request({
    url = "http://" .. relay_ip .. ":5056" .. path,
    sink = ltn12.sink.table(chunks)
  })
  if tonumber(code) ~= 200 then return nil end
  local ok, decoded = pcall(json.decode, table.concat(chunks))
  if ok and type(decoded) == "table" and type(decoded.devices) == "table" then
    return decoded.devices, decoded.api_configured == true
  end
  return nil
end

local function apply_status_table(device, status)
  if type(status) ~= "table" then return end
  if status.onOff ~= nil then
    local on = status.onOff == true or status.onOff == 1 or status.onOff == "1" or status.onOff == "on" or status.onOff == "ON"
    device:set_field("last_switch", on, { persist = true })
    device:emit_event(on and capabilities.switch.switch.on() or capabilities.switch.switch.off())
  end
  local brightness = tonumber(status.brightness)
  if brightness then
    local clamped = clamp(brightness, 1, 100)
    device:set_field("last_level", clamped, { persist = true })
    device:emit_event(capabilities.switchLevel.level({ value = clamped, unit = "%" }))
  end
  if type(status.color) == "table" then
    local r = tonumber(status.color.r) or 0
    local g = tonumber(status.color.g) or 0
    local b = tonumber(status.color.b) or 0
    if (r + g + b) > 0 then
      local hue, saturation = rgb_to_hsv_percent(r, g, b)
      local h_val = math.floor(hue + 0.5)
      local s_val = math.floor(saturation + 0.5)
      device:set_field("last_color_hue", h_val, { persist = true })
      device:set_field("last_color_saturation", s_val, { persist = true })
      device:emit_event(capabilities.colorControl.hue({ value = h_val }))
      device:emit_event(capabilities.colorControl.saturation({ value = s_val }))
    end
  end
  local kelvin = tonumber(status.colorTemInKelvin)
  if kelvin and kelvin > 0 then
    local clamped_k = clamp(kelvin, 2000, 9000)
    device:set_field("last_kelvin", clamped_k, { persist = true })
    device:emit_event(capabilities.colorTemperature.colorTemperature({ value = clamped_k, unit = "K" }))
  end
end

local function stop_effect(device)
  local token = (active_effects[device.id] or 0) + 1
  active_effects[device.id] = token
  return token
end

local function record_health(device, is_alive)
  if is_alive then
    device:set_field("missed_polls", 0)
    device:online()
  else
    local misses = (safe_number(device:get_field("missed_polls")) or 0) + 1
    device:set_field("missed_polls", misses)
    if misses >= 3 then
      device:offline()
    end
  end
end

local function poll_status(device)
  local relay_ip = find_relay_ip(nil, device)
  if not relay_ip then
    relay_ip = discover_relay_ip(device_ip(device))
    if relay_ip then device:set_field("relay_ip", relay_ip, { persist = true }) end
  end
  local target_ip = device_ip(device)
  if relay_ip and valid_ipv4(target_ip) then
    local rdevs, api_ok = fetch_relay_devices(relay_ip, false)
    if rdevs then
      device:set_field("api_ok", api_ok, { persist = true })
      for _, entry in ipairs(rdevs) do
        if entry.ip == target_ip and type(entry.state) == "table" then
          local mode_lbl = api_ok and ("Full API + Scenes (" .. relay_ip .. ":5056)") or ("2-Way Pi Sync (" .. relay_ip .. ":5056)")
          if entry.online == false then
            set_connection_status(device, "Offline (Light Not Responding)")
            record_health(device, false)
            return
          end
          set_connection_status(device, mode_lbl)
          record_health(device, true)
          local last_cmd = safe_number(device:get_field("last_command_at")) or 0
          if (os.time() - last_cmd) >= 6 then
            apply_status_table(device, entry.state)
            local st = entry.state
            local is_on = st.onOff == true or st.onOff == 1 or st.onOff == "1"
            local c = type(st.color) == "table" and st.color or {}
            local rgb_sum = (tonumber(c.r) or 0) + (tonumber(c.g) or 0) + (tonumber(c.b) or 0)
            local kelv = tonumber(st.colorTemInKelvin) or 0
            local cur_scene = device:get_field("last_scene") or "none"
            if is_on and rgb_sum == 0 and kelv == 0 then
              set_scene_state(device, "govee_app_scene")
            elseif cur_scene == "govee_app_scene" then
              set_scene_state(device, "none")
            else
              set_scene_state(device, cur_scene)
            end
          end
          return
        end
      end
    end
  end
  if status_poll_busy then
    device.thread:call_with_delay(1, function()
      poll_status(device)
    end, "govee_status_retry")
    return
  end
  status_poll_busy = true
  local ok, response, sent = pcall(exchange, device_ip(device), "devStatus", {}, true)
  status_poll_busy = false
  if not ok then
    response = nil
    sent = false
  end
  local status = decode_message(response)
  local alive = sent and status ~= nil
  set_connection_status(device, alive and "Basic LAN (1-Way)" or "Offline (Set IP in Settings)")
  record_health(device, alive)
  if not status then
    set_scene_state(device, device:get_field("last_scene") or "None")
    return
  end
  if status.onOff ~= nil then
    local on = status.onOff == true or status.onOff == 1 or status.onOff == "1" or status.onOff == "on" or status.onOff == "ON"
    device:set_field("last_switch", on, { persist = true })
    device:emit_event(on and capabilities.switch.switch.on() or capabilities.switch.switch.off())
  end
  local brightness = tonumber(status.brightness)
  if brightness then
    local clamped = clamp(brightness, 1, 100)
    device:set_field("last_level", clamped, { persist = true })
    device:emit_event(capabilities.switchLevel.level({ value = clamped, unit = "%" }))
  end
  if type(status.color) == "table" then
    local hue, saturation = rgb_to_hsv_percent(status.color.r, status.color.g, status.color.b)
    device:set_field("last_color_hue", hue, { persist = true })
    device:set_field("last_color_saturation", saturation, { persist = true })
    device:emit_event(capabilities.colorControl.hue({ value = hue }))
    device:emit_event(capabilities.colorControl.saturation({ value = saturation }))
  end
  local kelvin = tonumber(status.colorTemInKelvin)
  if kelvin and kelvin > 0 then
    local clamped_k = clamp(kelvin, 2000, 9000)
    device:set_field("last_kelvin", clamped_k, { persist = true })
    device:emit_event(capabilities.colorTemperature.colorTemperature({ value = clamped_k, unit = "K" }))
  end
  local scene = status.scene or status.mode
  set_scene_state(device, scene or device:get_field("last_scene") or "None")
end

local function safe_poll_status(device)
  local ok, err = pcall(poll_status, device)
  if not ok then
    print("Govee poll failed for " .. tostring(device.label) .. ": " .. tostring(err))
    record_health(device, false)
  end
end

local function send_command(device, command, data)
  device:set_field("last_command_at", os.time())
  local _, sent = exchange(device_ip(device), command, data, false)
  local rip = find_relay_ip(nil, device)
  if sent then
    local api_ok = device:get_field("api_ok") == true
    local mode_lbl = rip and ((api_ok and "Full API + Scenes (" or "2-Way Pi Sync (") .. rip .. ":5056)") or "Basic LAN (1-Way)"
    set_connection_status(device, mode_lbl)
  else
    set_connection_status(device, "Offline (Set IP in Settings)")
  end
  return sent == true
end

local function restore_after_effect(device)
  local was_on = device:get_field("last_switch")
  local level = safe_number(device:get_field("last_level")) or 100
  local hue = safe_number(device:get_field("last_color_hue"))
  local sat = safe_number(device:get_field("last_color_saturation"))
  local kelvin = safe_number(device:get_field("last_kelvin"))
  if hue and sat and sat > 0 then
    local r, g, b = hsv_to_rgb(hue, sat)
    send_command(device, "colorwc", { color = { r = r, g = g, b = b }, colorTemInKelvin = 0 })
  elseif kelvin and kelvin > 0 then
    send_command(device, "colorwc", { color = { r = 0, g = 0, b = 0 }, colorTemInKelvin = kelvin })
  end
  send_command(device, "brightness", { value = clamp(level, 1, 100) })
  if was_on == false then
    send_command(device, "turn", { value = 0 })
  end
  set_scene_state(device, "None")
end

local function run_builtin_effect(device, mode)
  local token = stop_effect(device)
  if mode == "stop" or mode == "none" then
    restore_after_effect(device)
    return
  end
  set_scene_state(device, mode)
  cosock.spawn(function()
    send_command(device, "turn", { value = 1 })
    send_command(device, "brightness", { value = 100 })
    if mode == "flash_green" then
      for _ = 1, 5 do
        if active_effects[device.id] ~= token then return end
        send_command(device, "colorwc", { color = { r = 0, g = 255, b = 0 }, colorTemInKelvin = 0 })
        socket.sleep(0.6)
        if active_effects[device.id] ~= token then return end
        send_command(device, "brightness", { value = 10 })
        socket.sleep(0.5)
        send_command(device, "brightness", { value = 100 })
      end
      if active_effects[device.id] == token then restore_after_effect(device) end
    elseif mode == "flash_red_blue" then
      for _ = 1, 8 do
        if active_effects[device.id] ~= token then return end
        send_command(device, "colorwc", { color = { r = 255, g = 0, b = 0 }, colorTemInKelvin = 0 })
        socket.sleep(0.5)
        if active_effects[device.id] ~= token then return end
        send_command(device, "colorwc", { color = { r = 0, g = 80, b = 255 }, colorTemInKelvin = 0 })
        socket.sleep(0.5)
      end
      if active_effects[device.id] == token then restore_after_effect(device) end
    elseif mode == "color_cycle" then
      local hue = 0
      while active_effects[device.id] == token do
        local r, g, b = hsv_to_rgb(hue, 100)
        send_command(device, "colorwc", { color = { r = r, g = g, b = b }, colorTemInKelvin = 0 })
        hue = (hue + 5) % 100
        socket.sleep(0.8)
      end
    end
  end)
end

local function command_switch(_, device, command)
  stop_effect(device)
  local is_on = command.command == "on"
  local value = is_on and 1 or 0
  if send_command(device, "turn", { value = value }) then
    device:set_field("last_switch", is_on, { persist = true })
    device:emit_event(is_on and capabilities.switch.switch.on() or capabilities.switch.switch.off())
  end
end

local function command_level(_, device, command)
  stop_effect(device)
  local args = command.args or {}
  local target = clamp(tonumber(args.level or args[1]) or 1, 1, 100)
  local fade = clamp(tonumber(device.preferences and device.preferences.transitionSeconds) or 0, 0, 10)
  local current = safe_number(device:get_field("last_level")) or target
  if fade > 0 and current ~= target then
    local steps = math.min(10, fade * 2)
    cosock.spawn(function()
      for i = 1, steps do
        local step_val = math.floor(current + ((target - current) * (i / steps)) + 0.5)
        send_command(device, "brightness", { value = clamp(step_val, 1, 100) })
        socket.sleep(fade / steps)
      end
    end)
    device:set_field("last_level", target, { persist = true })
    device:emit_event(capabilities.switchLevel.level({ value = target, unit = "%" }))
    return
  end
  if send_command(device, "brightness", { value = target }) then
    device:set_field("last_level", target, { persist = true })
    device:emit_event(capabilities.switchLevel.level({ value = target, unit = "%" }))
  end
end

local function send_color(device, hue, saturation)
  stop_effect(device)
  hue = clamp(tonumber(hue) or 0, 0, 100)
  saturation = clamp(tonumber(saturation) or 100, 0, 100)
  local red, green, blue = hsv_to_rgb(hue, saturation)
  if send_command(device, "colorwc", {
    color = { r = red, g = green, b = blue },
    colorTemInKelvin = 0
  }) then
    device:set_field("last_color_hue", hue, { persist = true })
    device:set_field("last_color_saturation", saturation, { persist = true })
    device:set_field("last_kelvin", 0, { persist = true })
    device:emit_event(capabilities.colorControl.hue({ value = hue }))
    device:emit_event(capabilities.colorControl.saturation({ value = saturation }))
  end
end

local function command_color(_, device, command)
  local args = command.args or {}
  local color = args.color or args[1] or args
  local hue = color.hue or device:get_field("last_color_hue") or 0
  local saturation = color.saturation or device:get_field("last_color_saturation") or 100
  send_color(device, hue, saturation)
end

local function command_hue(_, device, command)
  local args = command.args or {}
  send_color(device, args.hue or args[1], device:get_field("last_color_saturation") or 100)
end

local function command_saturation(_, device, command)
  local args = command.args or {}
  send_color(device, device:get_field("last_color_hue") or 0, args.saturation or args[1])
end

local function command_color_temperature(_, device, command)
  stop_effect(device)
  local args = command.args or {}
  local temperature = clamp(math.floor((tonumber(args.temperature or args[1]) or 2000) + 0.5), 2000, 9000)
  if send_command(device, "colorwc", { color = { r = 0, g = 0, b = 0 }, colorTemInKelvin = temperature }) then
    device:set_field("last_kelvin", temperature, { persist = true })
    device:set_field("last_color_saturation", 0, { persist = true })
    device:emit_event(capabilities.colorTemperature.colorTemperature({ value = temperature, unit = "K" }))
  end
end

local function custom_scene_payload(raw_json)
  local ok, decoded = pcall(json.decode, raw_json)
  if not ok or type(decoded) ~= "table" then return nil, nil end
  local message = type(decoded.msg) == "table" and decoded.msg or decoded
  local command, data = message.cmd, message.data
  if not command and decoded.ptReal ~= nil then
    command, data = "ptReal", decoded.ptReal
  elseif not command and decoded.scene ~= nil then
    command, data = "scene", decoded.scene
  end
  if (command ~= "ptReal" and command ~= "scene") or type(data) ~= "table" then return nil, nil end
  return command, data
end

local function trigger_relay_scene(device, scene_name)
  local relay_ip = find_relay_ip(nil, device)
  local target_ip = device_ip(device)
  if not relay_ip or not valid_ipv4(target_ip) then
    return false
  end
  local payload = json.encode({ ip = target_ip, scene = tostring(scene_name) })
  local chunks = {}
  local _, code = http.request({
    url = "http://" .. relay_ip .. ":5056/api/scene",
    method = "POST",
    headers = {
      ["Content-Type"] = "application/json",
      ["Content-Length"] = tostring(#payload)
    },
    source = ltn12.source.string(payload),
    sink = ltn12.sink.table(chunks)
  })
  if tonumber(code) == 200 then
    device:set_field("last_command_at", os.time())
    device:set_field("last_switch", true, { persist = true })
    device:emit_event(capabilities.switch.switch.on())
    return true
  end
  return false
end

local function resolve_custom_slot(device, lower)
  local prefs = device.preferences or {}
  local slot_map = {
    custom = prefs.customScene1 or prefs.customSceneJson,
    custom_1 = prefs.customScene1,
    custom_2 = prefs.customScene2,
    custom_3 = prefs.customScene3,
    custom_4 = prefs.customScene4,
    custom_5 = prefs.customScene5
  }
  return trim(slot_map[lower])
end

local function command_scene(_, device, command)
  local args = command.args or {}
  local scene = args.scene or args[1]
  if scene == nil then return end
  scene = tostring(scene)
  local lower = scene:lower()
  if lower == "flash_green" or lower == "flash_red_blue" or lower == "color_cycle" or lower == "stop" or lower == "none" then
    run_builtin_effect(device, lower)
    return
  end
  stop_effect(device)
  local target_payload = trim(args.rawJson)
  local is_slot = (lower == "custom" or lower:match("^custom_[1-5]$") ~= nil)
  if target_payload == "" and is_slot then
    target_payload = resolve_custom_slot(device, lower)
  end
  local sent = false
  if target_payload ~= "" then
    local raw_command, raw_data = custom_scene_payload(target_payload)
    if raw_command then
      sent = send_command(device, raw_command, raw_data)
    elseif trigger_relay_scene(device, target_payload) then
      sent = true
    end
  elseif not is_slot then
    if trigger_relay_scene(device, scene) then
      sent = true
    else
      sent = send_command(device, "scene", { value = tonumber(scene) or scene })
    end
  end
  if sent then set_scene_state(device, scene) end
end

local function command_refresh(_, device)
  safe_poll_status(device)
end

local function persist_device_info(device, info)
  if info.ip and info.ip ~= "" then device:set_field("ip", info.ip, { persist = true }) end
  if info.relay_ip and info.relay_ip ~= "" then device:set_field("relay_ip", info.relay_ip, { persist = true }) end
  device:set_field("sku", info.sku or "Light", { persist = true })
end

local function create_virtual_device(driver, device_id, label, ip, relay_ip)
  local info = { ip = ip, sku = "Light", relay_ip = relay_ip }
  pending_device_info[device_id] = info
  local ok, result = pcall(function()
    return driver:try_create_device({
      type = "LAN",
      device_network_id = device_id,
      label = label,
      profile = "govee-rgbic-light-v4",
      manufacturer = "Govee",
      model = info.sku,
      vendor_provided_label = label
    })
  end)
  if not ok then
    print("Govee device creation failed", device_id, tostring(result))
    pending_device_info[device_id] = nil
    return nil
  end
  local found, device = pcall(function() return driver:get_device_by_id(device_id) end)
  if found and device then
    persist_device_info(device, info)
    pending_device_info[device_id] = nil
    return device
  end
  return nil
end

local function parse_extra_ips(value)
  local ips = {}
  for entry in tostring(value or ""):gmatch("[^,]+") do
    local ip = entry:match("^%s*(.-)%s*$")
    if valid_ipv4(ip) then ips[#ips + 1] = ip end
  end
  return ips
end

local function create_extra_devices(driver, devices)
  if type(devices) ~= "table" then
    local ok, current_devices = pcall(function() return driver:get_devices() end)
    devices = ok and current_devices or {}
  end
  local seen = {}
  for _, device in ipairs(devices) do
    local ip = device_ip(device)
    if valid_ipv4(ip) then seen[ip] = true end
  end
  for _, device in ipairs(devices) do
    local configured = device.preferences and device.preferences.extraLightIps
    for _, ip in ipairs(parse_extra_ips(configured)) do
      if not seen[ip] then
        seen[ip] = true
        create_virtual_device(driver, "govee-ip-" .. ip:gsub("%.", "-"), "Govee Light (" .. ip .. ")", ip)
      end
    end
  end
end

local function discovery_handler(driver)
  local existing_devices = driver:get_devices()
  local relay_ip = find_relay_ip(driver, nil) or discover_relay_ip()
  local created_any = false
  if relay_ip then
    local rdevs = fetch_relay_devices(relay_ip, true)
    if rdevs then
      for _, entry in ipairs(rdevs) do
        if valid_ipv4(entry.ip) then
          local dni = "govee-ip-" .. entry.ip:gsub("%.", "-")
          local label = "Govee " .. (entry.sku or entry.ip)
          create_virtual_device(driver, dni, label, entry.ip, relay_ip)
          created_any = true
        end
      end
    end
  end
  if not created_any and #existing_devices == 0 then
    create_virtual_device(driver, "govee-light-1", "Govee LAN Light 1", nil)
  end
  create_extra_devices(driver, existing_devices)
end

local function device_init(_driver, device)
  device.thread:call_on_schedule(5, function()
    safe_poll_status(device)
  end, "poll_timer")

  local ok, err = pcall(function()
    device:try_update_metadata({ profile = "govee-rgbic-light-v4" })
    local pending = pending_device_info[device.device_network_id]
    if pending then
      persist_device_info(device, pending)
      pending_device_info[device.device_network_id] = nil
    elseif not device:get_field("sku") then
      device:set_field("sku", "Light", { persist = true })
    end
    emit_persisted_state(device)
    set_connection_status(device, valid_ipv4(device_ip(device)) and "Basic LAN (1-Way)" or "Offline (Set IP in Settings)")
    safe_poll_status(device)
  end)
  if not ok then
    print("Govee init failed for " .. tostring(device.label) .. ": " .. tostring(err))
  end
end

local function device_info_changed(driver, device)
  create_extra_devices(driver)
  safe_poll_status(device)
end

local govee_driver = Driver("govee-lan-lights", {
  discovery = discovery_handler,
  lifecycle_handlers = { init = device_init, infoChanged = device_info_changed },
  capability_handlers = {
    [capabilities.switch.ID] = {
      [capabilities.switch.commands.on.NAME] = command_switch,
      [capabilities.switch.commands.off.NAME] = command_switch
    },
    [capabilities.switchLevel.ID] = {
      [capabilities.switchLevel.commands.setLevel.NAME] = command_level
    },
    [capabilities.colorControl.ID] = {
      [capabilities.colorControl.commands.setColor.NAME] = command_color,
      [capabilities.colorControl.commands.setHue.NAME] = command_hue,
      [capabilities.colorControl.commands.setSaturation.NAME] = command_saturation
    },
    [capabilities.colorTemperature.ID] = {
      [capabilities.colorTemperature.commands.setColorTemperature.NAME] = command_color_temperature
    },
    [govee_scene_cap.ID] = {
      [govee_scene_cap.commands.setScene.NAME] = command_scene
    },
    [capabilities.refresh.ID] = {
      [capabilities.refresh.commands.refresh.NAME] = command_refresh
    }
  }
})

govee_driver:run()
