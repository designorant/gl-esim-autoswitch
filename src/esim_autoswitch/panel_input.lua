-- Checks the admin page's input before anything is written. Pure: reads only its arguments.
-- config(params) -> {enabled, profiles = {raw UCI option tables}} | nil, errors
--   params: {enabled = bool, profiles = {{iccid, name, enabled, total_gb, roaming_gb, next_reset, repeat,
--   home_mcc}...}} in priority order. Every option comes back as the string UCI stores; an absent option is left
--   out (UCI does not store ''). The result still goes through config.validate before a write.
-- usage(params) -> {iccid, total_bytes, roaming_bytes} | nil, errors
-- Error texts never hold a run of 12 or more digits (util.mask): profiles are named by position.

local util = require("esim_autoswitch.util")
local dates = require("esim_autoswitch.dates")
local parse = require("esim_autoswitch.config_parse")

local M = {}

M.MAX_PROFILES = 32
M.MAX_NAME = 32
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
  if type(name) ~= "string" or #name > M.MAX_NAME or not name:match(M.NAME_PATTERN) or not name:match("%S") then
    err("the name must be 1-" .. M.MAX_NAME .. " letters, digits, spaces, dots, dashes or underscores")
  else
    out.name = name
  end
  if type(rp.enabled) ~= "boolean" then
    err("enabled must be true or false")
  else
    out.enabled = rp.enabled and "1" or "0"
  end
  for _, key in ipairs({ "total_gb", "roaming_gb" }) do
    local v = rp[key]
    if v ~= nil then
      if gb_ok(v) then
        out[key] = M.gb_text(v)
      else
        err(key .. " must be a number from 0 to " .. string.format("%.0f", parse.MAX_GB))
      end
    end
  end
  if rp.next_reset ~= nil then
    if type(rp.next_reset) == "string" and dates.parse(rp.next_reset) then
      out.next_reset = rp.next_reset
    else
      err("the reset date is not a valid YYYY-MM-DD date")
    end
  end
  if rp["repeat"] ~= nil then
    if REPEATS[rp["repeat"]] then
      out["repeat"] = rp["repeat"]
    else
      err("repeat must be monthly, 30d or none")
    end
  end
  if rp.home_mcc ~= nil then
    if type(rp.home_mcc) == "string" and rp.home_mcc:match("^%d%d%d$") then
      out.home_mcc = rp.home_mcc
    else
      err("the home country code must be 3 digits")
    end
  end
  return out
end

function M.config(params)
  local errors = {}
  if type(params) ~= "table" then
    return nil, { "the request is not an object" }
  end
  if type(params.enabled) ~= "boolean" then
    errors[#errors + 1] = "enabled must be true or false"
  end
  local list = params.profiles
  if not M.is_list(list) then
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
  if #errors > 0 then
    return nil, errors
  end
  return { enabled = params.enabled, profiles = profiles }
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
  if not gb_ok(total) then
    errors[#errors + 1] = "used total must be a number from 0 to " .. string.format("%.0f", parse.MAX_GB)
  end
  if roaming ~= nil and not gb_ok(roaming) then
    errors[#errors + 1] = "used while roaming must be a number from 0 to " .. string.format("%.0f", parse.MAX_GB)
  elseif roaming ~= nil and gb_ok(total) and roaming > total then
    errors[#errors + 1] = "used while roaming cannot be more than used total"
  end
  if #errors > 0 then
    return nil, errors
  end
  local function bytes(gb)
    return math.floor(gb * parse.GB + 0.5)
  end
  return { iccid = params.iccid, total_bytes = bytes(total), roaming_bytes = roaming ~= nil and bytes(roaming) or nil }
end

return M
