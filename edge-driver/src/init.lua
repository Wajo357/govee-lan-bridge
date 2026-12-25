local capabilities = require "st.capabilities"
local Driver = require "st.driver"
local cosock = require "cosock"
local socket = cosock.socket
local json = require "st.json"

local discovered_ips = {}

local function clamp(value, minimum, maximum)
  return math.max(minimum, math.min(maximum, value))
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

local function encode_message(command, data)
  return json.encode({ msg = { cmd = command, data = data } })
end

local function exchange(ip, command, data, expect_response)
  if not ip or ip == "" then
    return nil
  end
  local client = socket.udp()
  if not client then
    return nil
  end
  client:settimeout(1)
  local sent = client:sendto(encode_message(command, data), ip, 4003)
  if not sent then
    client:close()
    return nil
  end
  local response = nil
  if expect_response then
    response = client:receive()
  end
  client:close()
  if expect_response then
    return response
  end
  return sent
end

local function is_on(value)
  return value == true or value == 1 or value == "1" or value == "on" or value == "ON"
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
  local value = 1
  local chroma = value * s
  local x = chroma * (1 - math.abs((h / 60) % 2 - 1))
  local offset = value - chroma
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
  local response = exchange(device:get_field("ip"), "devStatus", {}, true)
  local status = decode_message(response)
  if not status then
    return
  end
  if status.onOff ~= nil then
    device:emit_event(is_on(status.onOff) and capabilities.switch.switch.on() or capabilities.switch.switch.off())
  end
  local brightness = tonumber(status.brightness)
  if brightness then
    device:emit_event(capabilities.switchLevel.level({ value = clamp(brightness, 0, 100), unit = "%" }))
  end
  if type(status.color) == "table" then
    local hue, saturation = rgb_to_hsv_percent(status.color.r, status.color.g, status.color.b)
    device:emit_event(capabilities.colorControl.color({ hue = hue, saturation = saturation }))
  end
  local kelvin = tonumber(status.colorTemInKelvin)
  if kelvin and kelvin > 0 then
    device:emit_event(capabilities.colorTemperature.colorTemperature({ value = kelvin, unit = "K" }))
  end
end

local function send_command(device, command, data)
  local sent = exchange(device:get_field("ip"), command, data, false)
  if sent then
    poll_status(device)
  end
end

local function command_switch(_, device, command)
  local value = command.command == "on" and 1 or 0
  send_command(device, "turn", { value = value })
end

local function command_level(_, device, command)
  local args = command.args or {}
  local level = clamp(tonumber(args.level or args[1]) or 1, 1, 100)
  send_command(device, "brightness", { value = level })
end

local function command_color(_, device, command)
  local args = command.args or {}
  local hue = clamp(tonumber(args.hue) or 0, 0, 100)
  local saturation = clamp(tonumber(args.saturation) or 0, 0, 100)
  local red, green, blue = hsv_to_rgb(hue, saturation)
  send_command(device, "colorwc", {
    color = { r = red, g = green, b = blue },
    colorTemInKelvin = 0
  })
end

local function command_color_temperature(_, device, command)
  local args = command.args or {}
  local temperature = tonumber(args.temperature or args[1]) or 0
  send_command(device, "colorwc", {
    color = { r = 0, g = 0, b = 0 },
    colorTemInKelvin = math.floor(temperature + 0.5)
  })
end

local function command_refresh(_, device)
  poll_status(device)
end

local function discovery_handler(driver)
  local listener = socket.udp()
  if not listener then
    return
  end
  listener:setoption("reuseaddr", true)
  local bound = listener:setsockname("*", 4002)
  if not bound then
    listener:close()
    return
  end
  listener:settimeout(0.25)
  local scan = encode_message("scan", { account_topic = "reserve" })
  listener:sendto(scan, "239.255.255.250", 4001)
  for _ = 1, 20 do
    local payload = listener:receive()
    local data = decode_message(payload)
    if data and data.ip and data.device then
      local device_id = tostring(data.device)
      local ip = tostring(data.ip)
      local sku = data.sku and tostring(data.sku) or "Light"
      discovered_ips[device_id] = ip
      driver:try_create_device({
        type = "LAN",
        device_network_id = device_id,
        label = "Govee " .. sku,
        profile = "govee-rgbic-light",
        manufacturer = "Govee",
        model = sku,
        vendor_provided_label = "Govee " .. sku
      })
      if type(driver.get_device_by_id) == "function" then
        local device = driver:get_device_by_id(device_id)
        if device then
          device:set_field("ip", ip, { persist = true })
          discovered_ips[device_id] = nil
        end
      end
    end
  end
  listener:close()
end

local function device_init(_, device)
  local ip = discovered_ips[device.device_network_id]
  if ip then
    device:set_field("ip", ip, { persist = true })
    discovered_ips[device.device_network_id] = nil
  end
  poll_status(device)
  device.thread:call_on_schedule(30, function()
    poll_status(device)
  end, "status_poll")
end

local govee_driver = Driver("govee-lan-lights", {
  discovery = discovery_handler,
  lifecycle_handlers = { init = device_init },
  capability_handlers = {
    [capabilities.switch.ID] = {
      [capabilities.switch.commands.on.NAME] = command_switch,
      [capabilities.switch.commands.off.NAME] = command_switch
    },
    [capabilities.switchLevel.ID] = {
      [capabilities.switchLevel.commands.setLevel.NAME] = command_level
    },
    [capabilities.colorControl.ID] = {
      [capabilities.colorControl.commands.setColor.NAME] = command_color
    },
    [capabilities.colorTemperature.ID] = {
      [capabilities.colorTemperature.commands.setColorTemperature.NAME] = command_color_temperature
    },
    [capabilities.refresh.ID] = {
      [capabilities.refresh.commands.refresh.NAME] = command_refresh
    }
  }
})

govee_driver:run()
