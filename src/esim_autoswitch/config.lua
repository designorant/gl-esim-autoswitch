-- Validates the UCI config (spec "Config (UCI)" and rule 15). Pure: reads only its argument.
-- unreadable() -> cfg   the config to run on when none could be read: the defaults, switching off, unreadable =
--                        true (the engine then forgets nothing about profiles missing from it).
-- validate(raw) -> cfg, errors. raw = {main = {...}, profiles = {{...}, ...}}, every value a string or missing.
-- An empty string counts as missing. A bad value falls back as documented below and adds an error naming the option.
-- Error messages never hold a run of 12 or more digits (util.mask): they reach the event log and the CLI.

local dates = require("esim_autoswitch.dates")
local util = require("esim_autoswitch.util")
local parse = require("esim_autoswitch.config_parse")

local M = {}

local show, get, parse_number, parse_bool = parse.show, parse.get, parse.number, parse.bool
local limit_bytes, MAX_GB = parse.limit_bytes, parse.MAX_GB

-- {option, default, min, max, clamp}. Every number must be finite and >= 0. Out of range: clamp set, the nearest
-- bound; otherwise the default. Garbage always gets the default.
local MAIN_NUMBERS = {
  { "tick_s", 30, 10, 300 },
  { "margin_pct", 5, 0, 50 },
  { "outage_minutes", 10, 0 }, -- 0 turns outage failover off
  { "no_data_minutes", 3, 0 }, -- 0 turns this timer off; less than 2 becomes 2 (below)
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

-- {option, default, check, error text}. These values reach paths and command lines.
local MAIN_STRINGS = {
  { "ifname", "rmnet_mhi0", util.valid_ifname, "is not an interface name" },
  { "bus", "0001:01:00.0", matcher("^[%x:%.]+$"), "is not a modem bus such as 0001:01:00.0" },
  { "stock_section", "modem_0001_traffic_limit", matcher("^[%w_]+$"), "is not a UCI section name" },
  { "clock_flag", "/tmp/modem-ntp-valid", function(s) return s == "none" or abs_path(s) end,
    "is not an absolute path or none" }, -- none turns the check off (UCI does not store '')
  { "state_dir", "/etc/esim_autoswitch", abs_path, "is not an absolute path" },
  { "run_dir", "/tmp/esim_autoswitch", abs_path, "is not an absolute path" },
  { "location", "auto", function(s) return LOCATIONS[s] == true end, "is not auto, home or roaming" },
}

local DEFAULT_HOSTS = "8.8.8.8 9.9.9.9" -- probe_hosts: the data probe pings them in turn

local REPEATS ={ ["30d"] = true, monthly = true, none = true }

local function validate_main(main, errors)
  local function err(key, value, what)
    errors[#errors + 1] = "main." .. key .. ": " .. show(value) .. " " .. what
  end
  local cfg = {}

  -- {option, default, value on garbage, error text}.
  for _, spec in ipairs({
    { "enabled", true, false, "is not 0 or 1; switching disabled" },
    { "probe", true, true, "is not 0 or 1; using 1" },
    { "leave_seed", false, false, "is not 0 or 1; using 0" }, -- opt-in: leave an unconfigured setup profile
    { "save_roaming", false, false, "is not 0 or 1; using 0" }, -- opt-in: at home, keep each profile's roaming data
  }) do
    local key, raw = spec[1], get(main, spec[1])
    cfg[key] = spec[2]
    if raw ~= nil then
      cfg[key] = parse_bool(raw)
      if cfg[key] == nil then
        cfg[key] = spec[3]
        err(key, raw, spec[4])
      end
    end
  end

  local hosts = get(main, "probe_hosts")
  cfg.probe_hosts = parse.hosts(hosts or DEFAULT_HOSTS)
  if cfg.probe_hosts == nil then
    cfg.probe_hosts = parse.hosts(DEFAULT_HOSTS)
    err("probe_hosts", hosts, "is not 1 to 3 IPv4 addresses; using " .. DEFAULT_HOSTS)
  end

  for _, spec in ipairs(MAIN_STRINGS) do
    local key, default, valid, what = spec[1], spec[2], spec[3], spec[4]
    local raw = get(main, key)
    cfg[key] = default
    if raw ~= nil then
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

  -- A switch takes the router offline for 30 to 80 s, so a shorter wait costs more than it saves.
  if cfg.no_data_minutes > 0 and cfg.no_data_minutes < 2 then
    err("no_data_minutes", get(main, "no_data_minutes"), "is less than 2 minutes; using 2 (0 turns it off)")
    cfg.no_data_minutes = 2
  end

  -- Without outage failover, or with no fuse slot left for it, a saving switch to a profile without service could not
  -- be undone. Worded for both readers: the event log, and the admin page, which refuses the save.
  if cfg.save_roaming and (cfg.outage_minutes <= 0 or cfg.max_switches_per_hour < 2) then
    cfg.save_roaming = false
    errors[#errors + 1] = "main.save_roaming: needs outage_minutes above 0 and max_switches_per_hour of 2 or more, "
      .. "to get back from a profile without service; saving roaming data stays off"
  end

  return cfg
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
    -- Worded for both readers: the daemon caps roaming at the total; the admin page refuses the save.
    err("roaming_gb", roaming_gb,
      "is above total_gb " .. show(total_gb) .. ": a roaming cap cannot be more than the total")
  end
  p.total_bytes, p.roaming_bytes = total, roaming

  local mcc = get(rp, "home_mcc")
  if mcc ~= nil then
    if util.valid_mcc(mcc) then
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

  for i, e in ipairs(errors) do
    errors[i] = util.mask(e)
  end
  return cfg, errors
end

function M.unreadable()
  local cfg = M.validate({})
  cfg.enabled, cfg.unreadable = false, true
  return cfg
end

return M
