-- The engine's state: a fresh one, and a loaded one made safe to tick. Pure.
-- new() -> state. normalize(state) -> a deep copy with missing or odd fields replaced by their defaults.

local util = require("esim_autoswitch.util")

local M = {}

M.ALERTS = { "exhausted", "fuse", "stock_cap", "unmanaged", "no_interface" }
local ALERTS = M.ALERTS

function M.new()
  return {
    version = 1, switch_times = {}, profiles = {}, unsaved_bytes = 0,
    alerts = { exhausted = false, fuse = false, stock_cap = false, unmanaged = false, no_interface = false },
  }
end

-- A finite byte count >= 0.
function M.is_bytes(n)
  return type(n) == "number" and n == n and n >= 0 and n < math.huge
end
local is_bytes = M.is_bytes

-- A deep copy of a state as loaded from JSON, with missing or odd fields replaced by their defaults and profile
-- entries that are not tables dropped. A learned_mcc (the home MCC learned while the profile was active) that is
-- not 3 digits is dropped.
function M.normalize(state)
  local s = util.deep_copy(type(state) == "table" and state or {})
  s.version = s.version or 1
  if type(s.switch_times) ~= "table" then
    s.switch_times = {}
  end
  local profiles = {}
  for iccid, e in pairs(type(s.profiles) == "table" and s.profiles or {}) do
    profiles[iccid] = type(e) == "table" and e or nil
    if type(e) == "table" and not util.valid_mcc(e.learned_mcc) then
      e.learned_mcc = nil
    end
  end
  s.profiles = profiles
  local alerts = type(s.alerts) == "table" and s.alerts or {}
  s.alerts = {}
  for _, name in ipairs(ALERTS) do
    s.alerts[name] = alerts[name] == true
  end
  if type(s.unsaved_bytes) ~= "number" then
    s.unsaved_bytes = 0
  end
  if not util.valid_mcc(s.network_mcc) then
    s.network_mcc = nil
  end
  if type(s.last_tick_at) ~= "number" then
    s.last_tick_at = nil
  end
  local sw = s.switch
  if type(sw) ~= "table" or type(sw.from) ~= "string" or type(sw.to) ~= "string"
    or type(sw.started_at) ~= "number" then
    s.switch = nil
  else
    sw.bytes = is_bytes(sw.bytes) and sw.bytes or 0
    sw.roaming_bytes = is_bytes(sw.roaming_bytes) and sw.roaming_bytes or 0
    sw.unsampled = sw.unsampled == true or nil
    sw.resumed = sw.resumed == true or nil
  end
  return s
end

return M
