-- When the modem signal is read (the daemon asks, io/observe reads) and which reading the engine keeps.
-- M.want(profiles, active, prev_active) -> bool
--   profiles: state.profiles; active: this tick's active ICCID | nil; prev_active: the previous tick's | nil.
--   True when the active profile has no stored signal, its stored signal has no rsrp (NOSERVICE, or a RAT that
--   reports none), or it is the first tick on that profile. These reads come on top of the every-10th-tick one,
--   and at most one signal read happens per tick.

local M = {}

function M.want(profiles, active, prev_active)
  if active == nil then
    return false
  end
  if active ~= prev_active then
    return true
  end
  local row = type(profiles) == "table" and profiles[active] or nil
  local sig = type(row) == "table" and row.signal or nil
  return type(sig) ~= "table" or type(sig.rsrp) ~= "number"
end

return M
