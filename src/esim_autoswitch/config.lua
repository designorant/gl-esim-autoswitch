-- Validates the UCI config (spec "Config (UCI)" and rule 15). Pure: reads only its argument.
-- validate(raw) -> cfg, errors. raw = {main = {...}, profiles = {{...}, ...}}, every value a string or missing.
-- An empty string counts as missing. A bad value falls back as documented below and adds an error naming the option.

local dates = require("esim_autoswitch.dates")
local util = require("esim_autoswitch.util")

local M = {}

local GB = 1e9
local MAX_GB = 1e6 -- a larger limit is a typo, not a plan

-- {option, default, min, max, clamp}. Every number must be finite and >= 0. Out of range: clamp set, the nearest
-- bound; otherwise the default. Garbage always gets the default.
local MAIN_NUMBERS = {
  { "tick_s", 30, 10, 300 },
  { "margin_pct", 5, 0, 50 },
  { "outage_minutes", 10, 0 }, -- 0 turns outage failover off
  { "cooldown_minutes", 60, 1, 1440, true }, -- 0 would end a cooldown in the tick that sets it
  { "switch_timeout_s", 180, 30, 900, true }, -- 0 would fail every switch at once
  { "max_switches_per_hour", 6, 1, 60, true }, -- 0 would block all switching
  { "flush_minutes", 10, 1, 1440, true }, -- 0 would turn periodic saves off
  { "flush_mb", 50, 0 }, -- 0 turns the byte trigger off
}

local function matcher(pattern)
  return function(s)
    return type(s) == "string" and s:match(pattern) ~= nil
  end
end
local abs_path = matcher("^/[%w%._/%-]+$")
local LOCATIONS = { auto = true, home = true, roaming = true }

-- {option, default, check, error text, empty string allowed}. These values reach paths and command lines.
local MAIN_STRINGS = {
  { "ifname", "rmnet_mhi0", util.valid_ifname, "is not an interface name" },
  { "bus", "0001:01:00.0", matcher("^[%x:%.]+$"), "is not a modem bus such as 0001:01:00.0" },
  { "stock_section", "modem_0001_traffic_limit", matcher("^[%w_]+$"), "is not a UCI section name" },
  { "clock_flag", "/tmp/modem-ntp-valid", abs_path, "is not an absolute path", true }, -- '' turns the check off
  { "state_dir", "/etc/esim_autoswitch", abs_path, "is not an absolute path" },
  { "run_dir", "/tmp/esim_autoswitch", abs_path, "is not an absolute path" },
  { "location", "auto", function(s) return LOCATIONS[s] == true end, "is not auto, home or roaming" },
}

local REPEATS = { ["30d"] = true, monthly = true, none = true }

local function show(v)
  if type(v) == "string" then
    return "'" .. v .. "'"
  end
  return type(v)
end

-- The option's value, or nil when missing or empty.
local function get(section, key)
  local v = section[key]
  if v == "" then
    return nil
  end
  return v
end

-- A plain non-negative decimal ("5", "0.5", ".5"). tonumber alone would also take "0x10", "1e3", " 5", "inf".
local function parse_number(s)
  if type(s) ~= "string" then
    return nil
  end
  if not (s:match("^%d+$") or s:match("^%d*%.%d+$")) then
    return nil
  end
  if s:sub(1, 1) == "." then
    s = "0" .. s -- the router's Lua 5.1 (double int32 build) gives tonumber(".25") = nil
  end
  local n = tonumber(s)
  if not n or n ~= n or n == math.huge then
    return nil
  end
  return n
end

-- "1" or "0". Anything else is nil.
local function parse_bool(s)
  if s == "1" then
    return true
  end
  if s == "0" then
    return false
  end
  return nil
end

local function validate_main(main, errors)
  local function err(key, value, what)
    errors[#errors + 1] = "main." .. key .. ": " .. show(value) .. " " .. what
  end
  local cfg = {}

  local enabled = get(main, "enabled")
  cfg.enabled = true
  if enabled ~= nil then
    cfg.enabled = parse_bool(enabled)
    if cfg.enabled == nil then
      cfg.enabled = false
      err("enabled", enabled, "is not 0 or 1; switching disabled")
    end
  end

  for _, spec in ipairs(MAIN_STRINGS) do
    local key, default, valid, what, empty_ok = spec[1], spec[2], spec[3], spec[4], spec[5]
    local raw = get(main, key)
    cfg[key] = default
    if empty_ok and main[key] == "" then
      cfg[key] = ""
    elseif raw ~= nil then
      if valid(raw) then
        cfg[key] = raw
      else
        err(key, raw, what .. "; using " .. default)
      end
    end
  end

  local slot = get(main, "slot")
  cfg.slot = 1
  if slot ~= nil then
    local n = parse_number(slot)
    if n and n >= 1 and n == math.floor(n) then
      cfg.slot = n
    else
      err("slot", slot, "is not a whole number >= 1; using 1")
    end
  end

  for _, spec in ipairs(MAIN_NUMBERS) do
    local key, default, lo, hi, clamp = spec[1], spec[2], spec[3], spec[4], spec[5]
    local raw = get(main, key)
    cfg[key] = default
    if raw ~= nil then
      local n = parse_number(raw)
      if n and n >= lo and (hi == nil or n <= hi) then
        cfg[key] = n
      elseif n and clamp then
        cfg[key] = n < lo and lo or hi
        err(key, raw, "is outside " .. lo .. "-" .. hi .. "; clamped to " .. cfg[key])
      else
        local range = hi and (lo .. "-" .. hi) or (">= " .. lo)
        err(key, raw, "is not a number " .. range .. "; using " .. default)
      end
    end
  end

  return cfg
end

-- A limit in GB (0-MAX_GB) as whole bytes. Missing: nil (no limit). Invalid: nil and false.
local function limit_bytes(value)
  if value == nil then
    return nil, true
  end
  local n = parse_number(value)
  if not n or n > MAX_GB then
    return nil, false
  end
  local bytes = math.floor(n * GB + 0.5)
  if bytes ~= bytes or bytes == math.huge then
    return nil, false
  end
  return bytes, true
end

local function validate_profile(rp, where, errors)
  local function err(key, value, what)
    errors[#errors + 1] = where .. "." .. key .. ": " .. show(value) .. " " .. what
  end
  local iccid = rp.iccid
  local p = { iccid = iccid, name = iccid, enabled = true, repeat_rule = "none" }

  local name = get(rp, "name")
  if type(name) == "string" then
    p.name = name
  elseif name ~= nil then
    err("name", name, "is not a string; using the ICCID")
  end

  local enabled = get(rp, "enabled")
  if enabled ~= nil then
    p.enabled = parse_bool(enabled)
    if p.enabled == nil then
      p.enabled = false
      err("enabled", enabled, "is not 0 or 1; profile disabled")
    end
  end

  -- A garbage limit must not read as "unlimited": the profile is disabled instead (fails closed).
  local total_gb, roaming_gb = get(rp, "total_gb"), get(rp, "roaming_gb")
  local total, total_ok = limit_bytes(total_gb)
  local roaming, roaming_ok = limit_bytes(roaming_gb)
  for _, c in ipairs({ { total_ok, "total_gb", total_gb }, { roaming_ok, "roaming_gb", roaming_gb } }) do
    if not c[1] then
      p.enabled = false
      err(c[2], c[3], "is not a number 0-" .. MAX_GB .. "; profile disabled")
    end
  end
  if total and roaming and roaming > total then
    roaming = total
    err("roaming_gb", roaming_gb, "is above total_gb; clamped to " .. show(total_gb))
  end
  p.total_bytes, p.roaming_bytes = total, roaming

  local mcc = get(rp, "home_mcc")
  if mcc ~= nil then
    if type(mcc) == "string" and mcc:match("^%d%d%d$") then
      p.home_mcc = mcc
    else
      err("home_mcc", mcc, "is not a 3-digit MCC; ignored")
    end
  end

  local next_reset = get(rp, "next_reset")
  if next_reset ~= nil then
    if dates.parse(next_reset) then
      p.next_reset = next_reset
    else
      err("next_reset", next_reset, "is not a valid YYYY-MM-DD date; resets disabled")
    end
  end

  local rule = get(rp, "repeat")
  if rule ~= nil then
    if REPEATS[rule] then
      p.repeat_rule = rule
    else
      err("repeat", rule, "is not 30d, monthly or none; using none")
    end
  end

  return p
end

function M.validate(raw)
  raw = type(raw) == "table" and raw or {}
  local errors = {}
  local cfg = validate_main(type(raw.main) == "table" and raw.main or {}, errors)

  cfg.profiles = {}
  local seen = {}
  local list = type(raw.profiles) == "table" and raw.profiles or {}
  for i = 1, #list do
    local rp = list[i]
    local where = "profile " .. i
    local iccid = type(rp) == "table" and rp.iccid or nil
    if not util.valid_iccid(iccid) then
      errors[#errors + 1] = where .. ".iccid: " .. show(iccid) .. " is not 18-22 digits; profile dropped"
    elseif seen[iccid] then
      errors[#errors + 1] = where .. ".iccid: duplicate of an earlier profile; profile dropped"
    else
      seen[iccid] = true
      cfg.profiles[#cfg.profiles + 1] = validate_profile(rp, where, errors)
    end
  end

  return cfg, errors
end

return M
