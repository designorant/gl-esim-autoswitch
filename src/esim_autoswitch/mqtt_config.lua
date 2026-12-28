-- The MQTT publisher's settings: /etc/config/esim_autoswitch_mqtt, one section `config mqtt 'mqtt'`. A package of its
-- own, so a mistake in it can never make the switcher's settings unreadable.
-- load(new_cursor) -> cfg, errors      reads the package (uciconf.package) and validates it. Any other section, or
--   this one with another name or type, is an error: the init script reads the section by its name, so both always
--   mean the same one.
-- validate(raw) -> cfg, errors         pure. raw: the section's options, strings or missing; "" counts as missing.
--   cfg = {enabled, host, port, username?, password?, interval_s, discovery_prefix, device_id, device_usage}. With any
--   error nothing may be sent; interval_s is always usable, so a running loop knows when to look again.
-- An error names the option and never its value: a password typed into the wrong option stays out of the log too.

local parse = require("esim_autoswitch.config_parse")
local uciconf = require("esim_autoswitch.io.uciconf")
local util = require("esim_autoswitch.util")

local M = {}

M.PACKAGE = "esim_autoswitch_mqtt"
M.PATH = "/etc/config/esim_autoswitch_mqtt"
M.MAX_SECRET = 512 -- bytes: mosquitto_pub reads its options file in lines of at most 1023

-- A string of 1 to max bytes that matches pattern and holds no run of 12 or more digits (it could be an ICCID, and
-- it reaches the command line, the topics and the discovery message).
local function word(pattern, max)
  return function(s)
    return type(s) == "string" and #s <= max and s:match(pattern) ~= nil and util.mask(s) == s
  end
end

local host_ok = word("^[A-Za-z0-9][A-Za-z0-9.:%-]*$", 253)
local prefix_ok = word("^[A-Za-z0-9_/%-]+$", 253)
local device_ok = word("^[A-Za-z0-9_%-]+$", 64)

-- A login value: one line of the options file, so no control character.
local function secret_ok(s)
  return type(s) == "string" and #s <= M.MAX_SECRET and not s:find("[%c]")
end

function M.validate(raw)
  raw = type(raw) == "table" and raw or {}
  local errors = {}
  local function err(key, what)
    errors[#errors + 1] = key .. ": " .. what
  end
  -- The option when it passes ok, default when missing; an error (and nil) otherwise.
  local function read(key, default, ok, what)
    local v = parse.get(raw, key)
    if v == nil then
      return default
    elseif ok(v) then
      return v
    end
    err(key, what)
    return nil
  end

  -- An option that is 0 or 1; missing is 0.
  local function flag(key)
    return parse.bool(read(key, "0", function(v) return parse.bool(v) ~= nil end, "is not 0 or 1")) == true
  end

  local cfg = {}
  cfg.enabled = flag("enabled")
  cfg.device_usage = flag("device_usage")
  cfg.host = read("host", nil, host_ok, "is not a host name or address")
  if parse.get(raw, "host") == nil then
    err("host", "is not set")
  end
  cfg.port = tonumber(read("port", "1883", function(v)
    local n = type(v) == "string" and v:match("^%d+$") and #v <= 5 and tonumber(v)
    return n and n >= 1 and n <= 65535
  end, "is not a port number"))
  local secret = "is not a single line of at most " .. M.MAX_SECRET .. " bytes"
  cfg.username = read("username", nil, secret_ok, secret)
  cfg.password = read("password", nil, secret_ok, secret)
  if parse.get(raw, "password") ~= nil and parse.get(raw, "username") == nil then
    err("password", "is set without a username")
  end
  local interval = parse.number(read("interval_s", "60", parse.number, "is not a number of seconds")) or 60
  cfg.interval_s = math.floor(math.max(10, math.min(3600, interval)))
  cfg.discovery_prefix = read("discovery_prefix", "homeassistant", prefix_ok,
    "may hold only letters, digits, _, - and /, and no run of 12 or more digits")
  cfg.device_id = read("device_id", "esim_autoswitch", device_ok,
    "may hold only letters, digits, _ and -, at most 64, and no run of 12 or more digits")
  return cfg, errors
end

function M.load(new_cursor)
  local all = uciconf.package(new_cursor, M.PACKAGE)
  if all == nil then -- the parser's own words are left out: they could quote the file
    return M.validate(nil), { "cannot read " .. M.PATH }
  end
  if next(all) == nil then
    return M.validate(nil), { M.PATH .. " has no mqtt section" }
  end
  local section = all.mqtt
  if type(section) ~= "table" or section[".type"] ~= "mqtt" or next(all, next(all)) ~= nil then
    return M.validate(nil), { M.PATH .. " may hold only one section: config mqtt 'mqtt'" }
  end
  return M.validate(uciconf.options(section))
end

return M
