local capabilities = require "st.capabilities"
local Driver = require "st.driver"
local cosock = require "cosock"
local socket = cosock.socket
local json = require "st.json"

local govee_scene_cap = capabilities["yellowdrum27443.goveeScene"]
local connection_status_cap = capabilities["yellowdrum27443.goveeConnectionStatus"]
local pending_device_info = {}
local status_poll_busy = false

local function clamp(value, minimum, maximum)
  return math.max(minimum, math.min(maximum, value))
end

local function valid_ipv4(address)
  if type(address) ~= "string" then
    return false
  end
  local first, second, third, fourth = address:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not first or #first > 3 or #second > 3 or #third > 3 or #fourth > 3 then
    return false
  end
  return tonumber(first) <= 255 and tonumber(second) <= 255 and tonumber(third) <= 255 and tonumber(fourth) <= 255
end

local function device_ip(device)
  local override = device.preferences and device.preferences.staticIpOverride
  if override and override ~= "" then
    return override
  end
  return device:get_field("ip")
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
  client:settimeout(1.0)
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
      hue = 60 * (((green - blue) / delta) % 6)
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

local function poll_status(device)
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
  set_connection_status(device, sent and "Online (UDP Ready)" or "Offline (Set IP in Settings)")
  local status = decode_message(response)
  if not status then
    set_scene_state(device, device:get_field("last_scene") or "None")
    return
  end
  if status.onOff ~= nil then
    local on = status.onOff == true or status.onOff == 1 or status.onOff == "1" or status.onOff == "on" or status.onOff == "ON"
    device:emit_event(on and capabilities.switch.switch.on() or capabilities.switch.switch.off())
  end
  local brightness = tonumber(status.brightness)
  if brightness then
    device:emit_event(capabilities.switchLevel.level({ value = clamp(brightness, 1, 100), unit = "%" }))
  end
  if type(status.color) == "table" then
    local hue, saturation = rgb_to_hsv_percent(status.color.r, status.color.g, status.color.b)
    device:emit_event(capabilities.colorControl.hue({ value = hue }))
    device:emit_event(capabilities.colorControl.saturation({ value = saturation }))
  end
  local kelvin = tonumber(status.colorTemInKelvin)
  if kelvin and kelvin > 0 then
    device:emit_event(capabilities.colorTemperature.colorTemperature({ value = clamp(kelvin, 2000, 9000), unit = "K" }))
  end
  local scene = status.scene or status.mode
  set_scene_state(device, scene or device:get_field("last_scene") or "None")
end

local function send_command(device, command, data)
  local _, sent = exchange(device_ip(device), command, data, false)
  set_connection_status(device, sent and "Online (UDP Ready)" or "Offline (Set IP in Settings)")
  return sent == true
end

local function command_switch(_, device, command)
  local value = command.command == "on" and 1 or 0
  if send_command(device, "turn", { value = value }) then
    device:emit_event(value == 1 and capabilities.switch.switch.on() or capabilities.switch.switch.off())
  end
end

local function command_level(_, device, command)
  local args = command.args or {}
  local level = clamp(tonumber(args.level or args[1]) or 1, 1, 100)
  if send_command(device, "brightness", { value = level }) then
    device:emit_event(capabilities.switchLevel.level({ value = level, unit = "%" }))
  end
end

local function send_color(device, hue, saturation)
  hue = clamp(tonumber(hue) or 0, 0, 100)
  saturation = clamp(tonumber(saturation) or 100, 0, 100)
  local red, green, blue = hsv_to_rgb(hue, saturation)
  if send_command(device, "colorwc", {
    color = { r = red, g = green, b = blue },
    colorTemInKelvin = 0
  }) then
    device:set_field("last_color_hue", hue)
    device:set_field("last_color_saturation", saturation)
    device:emit_event(capabilities.colorControl.hue({ value = hue }))
    device:emit_event(capabilities.colorControl.saturation({ value = saturation }))
  end
end

local function command_color(_, device, command)
  local args = command.args or {}
  local color = args.color or args[1] or args
  local hue = color.hue
  local saturation = color.saturation
  if hue == nil then
    hue = device:get_field("last_color_hue") or 0
  end
  if saturation == nil then
    saturation = device:get_field("last_color_saturation") or 100
  end
  send_color(device, hue, saturation)
end

local function command_hue(_, device, command)
  local args = command.args or {}
  local hue = args.hue or args[1]
  local saturation = device:get_field("last_color_saturation") or 100
  send_color(device, hue, saturation)
end

local function command_saturation(_, device, command)
  local args = command.args or {}
  local saturation = args.saturation or args[1]
  local hue = device:get_field("last_color_hue") or 0
  send_color(device, hue, saturation)
end

local function command_color_temperature(_, device, command)
  local args = command.args or {}
  local temperature = tonumber(args.temperature or args[1]) or 2000
  temperature = clamp(math.floor(temperature + 0.5), 2000, 9000)
  if send_command(device, "colorwc", {
    color = { r = 0, g = 0, b = 0 },
    colorTemInKelvin = temperature
  }) then
    device:emit_event(capabilities.colorTemperature.colorTemperature({ value = temperature, unit = "K" }))
  end
end

local function custom_scene_payload(raw_json)
  local ok, decoded = pcall(json.decode, raw_json)
  if not ok or type(decoded) ~= "table" then
    return nil, nil
  end
  local message = type(decoded.msg) == "table" and decoded.msg or decoded
  local command = message.cmd
  local data = message.data
  if not command and decoded.ptReal ~= nil then
    command, data = "ptReal", decoded.ptReal
  elseif not command and decoded.scene ~= nil then
    command, data = "scene", decoded.scene
  end
  if (command ~= "ptReal" and command ~= "scene") or type(data) ~= "table" then
    return nil, nil
  end
  return command, data
end

local function command_scene(_, device, command)
  local args = command.args or {}
  local scene = args.scene or args[1]
  if scene == nil then
    return
  end
  scene = tostring(scene)
  local raw_json = args.rawJson
  if (not raw_json or raw_json == "") and scene == "custom" then
    raw_json = device.preferences and device.preferences.customSceneJson
  end
  local sent = false
  local scene_label = scene
  if raw_json and raw_json ~= "" then
    local raw_command, raw_data = custom_scene_payload(raw_json)
    if raw_command then
      sent = send_command(device, raw_command, raw_data)
      scene_label = "Custom " .. raw_command
    end
  elseif scene ~= "custom" then
    local scene_value = tonumber(scene) or scene
    sent = send_command(device, "scene", { value = scene_value })
  end
  if sent then
    set_scene_state(device, scene_label)
  end
end

local function command_refresh(_, device)
  poll_status(device)
end

local function persist_device_info(device, info)
  if info.ip and info.ip ~= "" then
    device:set_field("ip", info.ip, { persist = true })
  end
  device:set_field("sku", info.sku or "Light", { persist = true })
end

local function create_virtual_device(driver, device_id, label, ip)
  local info = { ip = ip, sku = "Light" }
  pending_device_info[device_id] = info
  local ok, result = pcall(function()
    return driver:try_create_device({
      type = "LAN",
      device_network_id = device_id,
      label = label,
      profile = "govee-rgbic-light-v2",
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
  local found, device = pcall(function()
    return driver:get_device_by_id(device_id)
  end)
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
    if ip ~= "" then
      ips[#ips + 1] = ip
    end
  end
  return ips
end

local function create_extra_devices(driver, devices)
  if type(devices) ~= "table" then
    local ok, current_devices = pcall(function()
      return driver:get_devices()
    end)
    devices = ok and current_devices or {}
  end
  local seen = {}
  local ips = {}
  for _, device in ipairs(devices) do
    local override = device.preferences and device.preferences.staticIpOverride
    if override and override ~= "" then
      seen[override] = true
    end
    local configured = device.preferences and device.preferences.extraLightIps
    for _, ip in ipairs(parse_extra_ips(configured)) do
      if not seen[ip] then
        seen[ip] = true
        ips[#ips + 1] = ip
      end
    end
  end
  table.sort(ips)
  for index, ip in ipairs(ips) do
    local device_number = index + 1
    create_virtual_device(
      driver,
      "govee-light-" .. tostring(device_number),
      "Govee LAN Light " .. tostring(device_number),
      ip
    )
  end
end

local function discovery_handler(driver)
  print("Govee scan requested; creating virtual devices")
  local existing_devices = driver:get_devices()
  create_virtual_device(driver, "govee-light-1", "Govee LAN Light 1", nil)
  create_extra_devices(driver, existing_devices)
end

local function device_init(driver, device)
  device:try_update_metadata({ profile = "govee-rgbic-light-v2" })
  local pending = pending_device_info[device.device_network_id]
  if pending then
    persist_device_info(device, pending)
    pending_device_info[device.device_network_id] = nil
  elseif not device:get_field("sku") then
    device:set_field("sku", "Light", { persist = true })
  end
  device:emit_event(capabilities.switch.switch.off())
  device:emit_event(capabilities.switchLevel.level({ value = 1, unit = "%" }))
  device:emit_event(capabilities.colorControl.hue({ value = 0 }))
  device:emit_event(capabilities.colorControl.saturation({ value = 0 }))
  device:emit_event(capabilities.colorTemperature.colorTemperature({ value = 2000, unit = "K" }))
  set_scene_state(device, device:get_field("last_scene") or "None")
  set_connection_status(device, "Offline (Set IP in Settings)")
  poll_status(device)
  create_extra_devices(driver)
  device.thread:call_on_schedule(30, function()
    poll_status(device)
  end, "govee_status_poll")
end

local function device_info_changed(driver, device)
  create_extra_devices(driver)
  poll_status(device)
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
