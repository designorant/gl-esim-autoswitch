-- When the modem signal is read (the daemon asks, io/observe reads) and which reading the engine stores.
-- M.want(profiles, active, prev_active) -> bool
--   profiles: state.profiles; active: this tick's active ICCID | nil; prev_active: the previous tick's | nil.
--   True when the active profile has no stored signal, its stored signal has no rsrp (NOSERVICE, or a RAT that
--   reports none), or it is the first tick on that profile. These reads come on top of the every-10th-tick one,
--   and at most one signal read happens per tick.
-- M.keep(stored, new) -> bool: true when the engine stores `new` over `stored` (the profile's stored signal | nil).
--   A reading with an rsrp always replaces. One without (NOSERVICE right after a switch) never replaces a stored
--   reading that has one; it is stored when there is no reading, or the stored one has no rsrp either.

local M = {}

local function has_rsrp(sig)
  return type(sig) == "table" and type(sig.rsrp) == "number"
end

function M.want(profiles, active, prev_active)
  if active == nil then
    return false
  end
  if active ~= prev_active then
    return true
  end
  local row = type(profiles) == "table" and profiles[active] or nil
  return not has_rsrp(type(row) == "table" and row.signal or nil)
end

function M.keep(stored, new)
  return has_rsrp(new) or not has_rsrp(stored)
end

return M
