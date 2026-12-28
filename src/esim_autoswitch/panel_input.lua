-- Checks the admin page's input before anything is written. Pure: reads only its arguments.
-- SWITCHES: the global on/off options sent as a boolean or 1/0 and returned as "1"|"0" (switch); panel_config writes
--   the same list.
-- config(params) -> {enabled = bool|nil, leave_seed, save_roaming = "1"|"0"|nil,
--   profiles = {{iccid, <option> = string}...}, remove = {iccid...} | nil} | nil, errors.
--   params: {enabled = bool, leave_seed, save_roaming = bool or 1/0, profiles = {{iccid, name, enabled, total_gb,
--   roaming_gb, next_reset, repeat, home_mcc}...}, remove = {iccid...}} with profiles in priority order; profiles
--   must be a JSON array. remove (optional, default empty) is a JSON array of ICCIDs to take off the managed list:
--   valid, not repeated and not also in profiles. The globals (enabled and SWITCHES) are optional: an absent one is
--   left out, and the writer keeps its stored value. Only iccid is required in a profile. A sent option comes back as
--   the string UCI stores; "" (for every option but iccid and enabled) means delete the option; an absent one is left
--   out, and the writer keeps its stored value. The result still goes through config.validate.
--   partial (optional boolean): profiles may be left out and lists only the profiles to change or add (the writer
--   leaves the rest and the stored order alone). order (optional): a JSON array of distinct ICCIDs, the complete
--   wanted order (the writer checks it names exactly the stored ICCIDs after the adds and removes). The result
--   adds partial (true, or nil) and order (nil when not sent).
-- usage(params) -> {iccid, total_bytes?, roaming_bytes?} | nil, errors. params: {iccid, total_gb?, roaming_gb?},
--   at least one of the two. A counter left out is not in the result: the daemon keeps it as counted.
-- Error texts never hold a run of 12 or more digits (util.mask): profiles are named by position.

local util = require("esim_autoswitch.util")
local dates = require("esim_autoswitch.dates")
local parse = require("esim_autoswitch.config_parse")

local M = {}

M.MAX_PROFILES = 32
M.MAX_NAME = 32
M.SWITCHES = { "leave_seed", "save_roaming" }
-- The characters view.discover keeps in a name, and a subset of what the router's RPC layer lets through.
M.NAME_PATTERN = "^[%w %._%-]+$"
local REPEATS = { monthly = true, ["30d"] = true, none = true }
local PROFILE_KEYS = { iccid = true, name = true, enabled = true, total_gb = true, roaming_gb = true,
  next_reset = true, ["repeat"] = true, home_mcc = true }

local function finite(n)
  return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- GB as the plain decimal config_parse.number reads: at most 3 decimals, no exponent.
function M.gb_text(n)
  local milli = math.floor(n * 1000 + 0.5)
  if milli % 1000 == 0 then
    return string.format("%.0f", milli / 1000)
  end
  return (string.format("%.3f", milli / 1000):gsub("0+$", ""))
end

-- A JSON array as decoded: keys 1..n and nothing else. {} counts (cjson decodes [] and {} alike).
function M.is_list(t)
  if type(t) ~= "table" then
    return false
  end
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  return n == #t
end

local function gb_ok(v)
  return finite(v) and v >= 0 and v <= parse.MAX_GB
end

local function profile(rp, where, errors)
  local function err(what)
    errors[#errors + 1] = where .. ": " .. what
  end
  if type(rp) ~= "table" then
    err("is not an object")
    return nil
  end
  for k in pairs(rp) do
    if not PROFILE_KEYS[k] then
      err("unknown field " .. util.mask(tostring(k)))
    end
  end
  local out = {}
  if not util.valid_iccid(rp.iccid) then
    err("the ICCID is not 18-22 digits")
  else
    out.iccid = rp.iccid
  end
  local name = rp.name
  if name ~= nil and name ~= "" and (type(name) ~= "string" or #name > M.MAX_NAME
    or not name:match(M.NAME_PATTERN) or not name:match("%S")) then
    err("the name must be 1-" .. M.MAX_NAME .. " letters, digits, spaces, dots, dashes or underscores")
  else
    out.name = name
  end
  if rp.enabled ~= nil then
    if type(rp.enabled) ~= "boolean" then
      err("enabled must be true or false")
    else
      out.enabled = rp.enabled and "1" or "0"
    end
  end
  for _, key in ipairs({ "total_gb", "roaming_gb" }) do
    local v = rp[key]
    if v == "" then
      out[key] = ""
    elseif v ~= nil then
      if gb_ok(v) then
        out[key] = M.gb_text(v)
      else
        err(key .. " must be a number from 0 to " .. string.format("%.0f", parse.MAX_GB) .. ", or \"\" for none")
      end
    end
  end
  local function text(key, ok, what)
    local v = rp[key]
    if v == "" or (v ~= nil and type(v) == "string" and ok(v)) then
      out[key] = v
    elseif v ~= nil then
      err(what)
    end
  end
  text("next_reset", dates.parse, "the reset date is not a valid YYYY-MM-DD date")
  text("repeat", function(v) return REPEATS[v] end, "repeat must be monthly, 30d or none")
  text("home_mcc", util.valid_mcc, "the home country code must be 3 digits")
  return out
end

-- params[key], one of SWITCHES, as the string UCI stores; nil when not sent (or refused, with an error).
local function switch(params, key, errors)
  local v = params[key]
  if v == true or v == 1 then
    return "1"
  elseif v == false or v == 0 then
    return "0"
  elseif v ~= nil then
    errors[#errors + 1] = key .. " must be true or false (or 1 or 0)"
  end
  return nil
end

function M.config(params)
  local errors = {}
  if type(params) ~= "table" then
    return nil, { "the request is not an object" }
  end
  if params.enabled ~= nil and type(params.enabled) ~= "boolean" then
    errors[#errors + 1] = "enabled must be true or false"
  end
  local switches = {}
  for _, key in ipairs(M.SWITCHES) do
    switches[key] = switch(params, key, errors)
  end
  if params.partial ~= nil and type(params.partial) ~= "boolean" then
    errors[#errors + 1] = "partial must be true or false"
  end
  local list = params.profiles
  if list == nil and params.partial == true then
    list = {}
  elseif not M.is_list(list) then
    list = nil
    errors[#errors + 1] = "profiles must be a list"
  elseif #list > M.MAX_PROFILES then
    errors[#errors + 1] = "at most " .. M.MAX_PROFILES .. " profiles"
    list = nil
  end
  local profiles, seen = {}, {}
  for i, rp in ipairs(list or {}) do
    local out = profile(rp, "profile " .. i, errors)
    if out and out.iccid then
      if seen[out.iccid] then
        errors[#errors + 1] = "profile " .. i .. ": the same ICCID as profile " .. seen[out.iccid]
      end
      seen[out.iccid] = i
    end
    profiles[i] = out
  end
  local remove = M.removals(params.remove, seen, errors)
  local order = M.order(params.order, errors)
  if #errors > 0 then
    return nil, errors
  end
  local out = { enabled = params.enabled, profiles = profiles, remove = remove,
    partial = params.partial == true or nil, order = order }
  for key, value in pairs(switches) do
    out[key] = value
  end
  return out
end

-- The checked order list (distinct valid ICCIDs), or nil when none was sent.
function M.order(list, errors)
  if list == nil then
    return nil
  end
  if not M.is_list(list) or #list > M.MAX_PROFILES then
    errors[#errors + 1] = "order must be a list of ICCIDs"
    return nil
  end
  local seen = {}
  for i, iccid in ipairs(list) do
    if not util.valid_iccid(iccid) or seen[iccid] then
      errors[#errors + 1] = "order " .. i .. ": not a valid ICCID, or repeated"
    end
    seen[iccid] = true
  end
  return list
end

-- The checked remove list (an array of ICCIDs), or nil when none was sent. kept: iccid -> position in profiles.
function M.removals(list, kept, errors)
  if list == nil then
    return nil
  end
  if not M.is_list(list) or #list > M.MAX_PROFILES then
    errors[#errors + 1] = "remove must be a list of ICCIDs"
    return {}
  end
  local out, seen = {}, {}
  for i, iccid in ipairs(list) do
    if not util.valid_iccid(iccid) then
      errors[#errors + 1] = "remove " .. i .. ": not a valid ICCID"
    elseif seen[iccid] then
      errors[#errors + 1] = "remove " .. i .. ": the same ICCID as remove " .. seen[iccid]
    elseif kept[iccid] then
      errors[#errors + 1] = "profile ..." .. iccid:sub(-4) .. " is both in profiles and in remove"
    else
      seen[iccid] = i
      out[#out + 1] = iccid
    end
  end
  return out
end

function M.usage(params)
  if type(params) ~= "table" then
    return nil, { "the request is not an object" }
  end
  local errors = {}
  if not util.valid_iccid(params.iccid) then
    errors[#errors + 1] = "the ICCID is not 18-22 digits"
  end
  local total, roaming = params.total_gb, params.roaming_gb
  local range = " must be a number from 0 to " .. string.format("%.0f", parse.MAX_GB)
  if total == nil and roaming == nil then
    errors[#errors + 1] = "send used total, used while roaming or both"
  end
  if total ~= nil and not gb_ok(total) then
    errors[#errors + 1] = "used total" .. range
  end
  if roaming ~= nil and not gb_ok(roaming) then
    errors[#errors + 1] = "used while roaming" .. range
  elseif roaming ~= nil and gb_ok(total) and roaming > total then
    errors[#errors + 1] = "used while roaming cannot be more than used total"
  end
  if #errors > 0 then
    return nil, errors
  end
  local function bytes(gb)
    return gb ~= nil and math.floor(gb * parse.GB + 0.5) or nil
  end
  return { iccid = params.iccid, total_bytes = bytes(total), roaming_bytes = bytes(roaming) }
end

return M
