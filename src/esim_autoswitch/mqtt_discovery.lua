-- Home Assistant's MQTT device discovery message (home-assistant.io/integrations/mqtt, "Device discovery payload"):
-- one retained message that describes every entity. Pure: reads only its arguments.
-- topic(cfg), state_topic(cfg) -> the two topics.
-- build(cfg, version, profiles, keys) -> message. cfg: mqtt_config's; profiles: panel.get_status's rows; keys: ICCID
--   -> entity key. Limits, percents and the next reset only for a profile that has them.
-- devices(cfg, list) -> {<component id> = component}   one sensor for each of mqtt_devices.published's list.
-- without_devices(components) -> components   remembered ones without the devices' sensors.
-- platforms(message) -> {<component id> = <platform>}: what mqtt_memory.lua remembers.
-- with_removed(message, remembered) -> message   a copy that also holds {p = <platform>} for each remembered component
--   the message no longer has: Home Assistant then deletes that entity. Send it once, then leave the stub out.
-- same(a, b) -> bool   deep equality.

local text = require("esim_autoswitch.mqtt_payload").text
local util = require("esim_autoswitch.util")

local M = {}

M.URL = "https://github.com/designorant/gl-esim-autoswitch"
M.MIN_EXPIRE_S = 180

-- {id, name, icon, extra options}; platform: sensor, or binary_sensor ("ON" / "OFF") when extra.p says so.
local DEVICE = {
  { "active_esim", "Active eSIM", "mdi:sim" },
  { "network", "Network", "mdi:signal-cellular-outline" },
  { "signal", "Signal", nil,
    { device_class = "signal_strength", unit_of_measurement = "dBm", state_class = "measurement" } },
  { "signal_level", "Signal level", "mdi:signal" },
  { "country", "Country", "mdi:earth" },
  { "roaming", "Roaming", "mdi:airplane", { p = "binary_sensor" } },
  { "running", "Service", nil, { p = "binary_sensor", device_class = "running" } },
  { "problem", "Problem", nil, { p = "binary_sensor", device_class = "problem" } },
  { "problem_text", "Problem details", "mdi:message-alert-outline" },
  { "switching", "Switching", "mdi:swap-horizontal", { p = "binary_sensor" } },
  { "last_event", "Last event", "mdi:history" },
  { "last_event_at", "Last event time", nil, { device_class = "timestamp" } },
  { "last_switch", "Last switch", "mdi:swap-horizontal" },
}

local USED = { device_class = "data_size", unit_of_measurement = "GB", state_class = "measurement" }
local COUNTED = { device_class = "data_size", unit_of_measurement = "GB", state_class = "total_increasing" }
local LIMIT = { device_class = "data_size", unit_of_measurement = "GB" }
local PERCENT = { unit_of_measurement = "%" }

-- {field, name, icon, extra options, the row field the profile must have}.
local PROFILE = {
  { "state", "state", "mdi:sim-outline" },
  { "used", "used", nil, USED },
  { "limit", "limit", nil, LIMIT, "total_limit_bytes" },
  { "roaming_used", "roaming used", nil, USED },
  { "roaming_limit", "roaming limit", nil, LIMIT, "roaming_limit_bytes" },
  { "used_percent", "used percent", "mdi:percent", PERCENT, "used_percent" },
  { "roaming_percent", "roaming percent", "mdi:percent", PERCENT, "roaming_percent" },
  { "next_reset", "next reset", nil, { device_class = "date" }, "next_reset" },
}

function M.topic(cfg)
  return cfg.discovery_prefix .. "/device/" .. cfg.device_id .. "/config"
end

function M.state_topic(cfg)
  return "esim_autoswitch/" .. cfg.device_id .. "/state"
end

local function component(cfg, id, name, icon, extra)
  local c = util.deep_copy(extra or {})
  c.p = c.p or "sensor"
  c.unique_id = cfg.device_id .. "_" .. id
  c.default_entity_id = c.p .. "." .. cfg.device_id .. "_" .. id
  c.name, c.icon = name, icon
  c.value_template = "{{ value_json." .. id .. " | default(none) }}"
  c.expire_after = math.max(M.MIN_EXPIRE_S, 3 * cfg.interval_s)
  return c
end

-- A component's attribute `name`: the state field that holds the plain name of what it belongs to.
local function attribute(cfg, c, name, field)
  c.json_attributes_topic = M.state_topic(cfg)
  c.json_attributes_template = "{{ {'" .. name .. "': value_json." .. field .. " | default(none)} | tojson }}"
end

function M.devices(cfg, list)
  local cmps = {}
  for _, d in ipairs(list) do
    local id = d.key .. "_data"
    cmps[id] = component(cfg, id, text(d.name .. " data"), nil, COUNTED)
    attribute(cfg, cmps[id], "device", d.key .. "_device")
  end
  return cmps
end

function M.without_devices(components)
  local out = {}
  for id, platform in pairs(components) do
    if not id:match("^d_%x+_data$") then
      out[id] = platform
    end
  end
  return out
end

function M.build(cfg, version, profiles, keys)
  local cmps = {}
  for _, d in ipairs(DEVICE) do
    cmps[d[1]] = component(cfg, d[1], d[2], d[3], d[4])
  end
  for _, row in ipairs(profiles) do
    local key = keys[row.iccid]
    for _, f in ipairs(key and PROFILE or {}) do
      if f[5] == nil or row[f[5]] ~= nil then
        local id = key .. "_" .. f[1]
        cmps[id] = component(cfg, id, text(row.name .. " " .. f[2]), f[3], f[4])
      end
    end
    if key then
      attribute(cfg, cmps[key .. "_state"], "profile", key .. "_profile")
    end
  end
  return {
    dev = { identifiers = { cfg.device_id }, name = "eSIM Auto Switch", sw_version = version },
    o = { name = "gl-esim-autoswitch", sw_version = version, support_url = M.URL },
    state_topic = M.state_topic(cfg),
    cmps = cmps,
  }
end

function M.platforms(message)
  local out = {}
  for id, c in pairs(message.cmps) do
    out[id] = c.p
  end
  return out
end

function M.with_removed(message, remembered)
  local out = util.deep_copy(message)
  for id, platform in pairs(remembered) do
    out.cmps[id] = out.cmps[id] or { p = platform }
  end
  return out
end

function M.same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then
    return a == b
  end
  for k, v in pairs(a) do
    if not M.same(v, b[k]) then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

return M
