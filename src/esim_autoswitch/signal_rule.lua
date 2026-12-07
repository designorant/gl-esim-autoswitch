-- When the modem signal is read (the daemon asks, io/observe reads) and which reading the engine stores.
-- M.want(profiles, active, prev_active) -> bool
--   profiles: state.profiles; active: this tick's active ICCID | nil; prev_active: the previous tick's | nil.
--   True when the active profile has no stored signal, its stored signal shows no service (NOSERVICE), or it is
--   the first tick on that profile. These reads come on top of the every-10th-tick one, and at most one signal
--   read happens per tick.
-- M.keep(stored, new) -> bool: true when the engine stores `new` over `stored` (the profile's stored signal | nil).
--   A reading that shows service always replaces, whatever its RAT: rsrp is set for LTE only, so NR5G-SA is a real
--   reading with rsrp nil. NOSERVICE (right after a switch) never replaces a stored reading that shows service;
--   it is stored when there is no reading, or the stored one is NOSERVICE too.
-- A reading shows service when it is a table whose `rat` is a non-empty string other than "NOSERVICE".

local M = {}

local function shows_service(sig)
  return type(sig) == "table" and type(sig.rat) == "string" and sig.rat ~= "" and sig.rat ~= "NOSERVICE"
end

function M.want(profiles, active, prev_active)
  if active == nil then
    return false
  end
  if active ~= prev_active then
    return true
  end
  local row = type(profiles) == "table" and profiles[active] or nil
  return not shows_service(type(row) == "table" and row.signal or nil)
end

function M.keep(stored, new)
  return shows_service(new) or not shows_service(stored)
end

return M
