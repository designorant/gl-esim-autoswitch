-- files/esim_autoswitch.config: the shipped defaults match config.lua's, and the example profile is valid.
-- files/esim_autoswitch_mqtt.config: the same for mqtt_config.lua.
local config = require("esim_autoswitch.config")
local mqtt_config = require("esim_autoswitch.mqtt_config")

local function read(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end

-- Sections of a simple UCI file: {type, options}. uncomment: also read "#config" / "#\toption" lines.
local function sections(text, uncomment)
  local out, cur = {}, nil
  for raw in text:gmatch("[^\n]+") do
    local line = uncomment and raw:gsub("^#", "") or raw
    local kind = line:match("^config (%w+)")
    if kind then
      cur = { type = kind, options = {} }
      out[#out + 1] = cur
    end
    local k, v = line:match("^%s+option ([%w_]+) '(.*)'$")
    if cur and k then
      cur.options[k] = v
    end
  end
  return out
end

local TEXT = read("files/esim_autoswitch.config")

return {
  ["default config: every main option set, at config.lua's default, enabled 0"] = function(t)
    local s = sections(TEXT)
    t.eq(#s, 1)
    local cfg, errors = config.validate({ main = s[1].options })
    t.eq(errors, {})
    local defaults = config.validate({ main = {} })
    defaults.enabled = false
    t.eq(cfg, defaults)
    local n = 0
    for _ in pairs(s[1].options) do
      n = n + 1
    end
    local want = 0
    for k in pairs(defaults) do
      want = want + (k == "profiles" and 0 or 1)
    end
    t.eq(n, want, "one option per main setting")
  end,

  ["default config: the commented example profile is valid"] = function(t)
    local s = sections(TEXT, true)
    t.eq(#s, 2)
    local cfg, errors = config.validate({ main = s[1].options, profiles = { s[2].options } })
    t.eq(errors, {})
    t.eq(cfg.profiles[1].total_bytes, 50e9)
    t.eq(cfg.profiles[1].repeat_rule, "monthly")
  end,

  ["default publisher config: off, at mqtt_config.lua's defaults, only the host missing"] = function(t)
    local s = sections(read("files/esim_autoswitch_mqtt.config"))
    t.eq(#s, 1)
    t.eq(s[1].type, "mqtt")
    local cfg, errors = mqtt_config.validate(s[1].options)
    t.eq(errors, { "host: is not set" })
    t.eq(cfg.enabled, false)
    t.eq(cfg, (mqtt_config.validate({})))
    for _, key in ipairs({ "enabled", "host", "port", "username", "password", "interval_s", "discovery_prefix",
      "device_id", "device_usage" }) do
      t.ok(s[1].options[key], key)
    end
  end,
}
