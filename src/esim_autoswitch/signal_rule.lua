-- When the modem signal is read (the daemon asks, io/observe reads) and which reading the engine stores.
-- M.want(profiles, active, prev_active, due) -> bool
--   profiles: state.profiles; active: this tick's active ICCID | nil; prev_active: the previous tick's | nil;
--   due: the activation has taken no reading that shows service yet (track).
--   True when the active profile has no stored signal, its stored signal shows no service (NOSERVICE), it is
--   the first tick on that profile, or the activation is due. These reads come on top of the every-10th-tick one,
--   and at most one signal read happens per tick.
-- M.track(prev_active, due, esim, signal) -> prev_active', due'
--   The daemon's per-run memory, after a tick's observation: the last valid active ICCID, and whether the current
--   activation still needs a reading that shows service. A new activation (the active ICCID changed, or the run
--   started) is due; a reading that shows service on the active profile clears it. An unreadable signal (nil), or a
--   NOSERVICE one (the modem has not settled), keeps it due, so a stored old reading cannot hide it. A valid card
--   reading with no active profile clears prev_active (the profile's return is a first tick); an unreadable or
--   ambiguous one (no reading, two active rows) keeps it.
-- M.keep(stored, new) -> bool: true when the engine stores `new` over `stored` (the profile's stored signal | nil).
--   A reading that shows service always replaces, whatever its RAT: rsrp is set for LTE only, so NR5G-SA is a real
--   reading with rsrp nil. NOSERVICE (right after a switch) never replaces a stored reading that shows service;
--   it is stored when there is no reading, or the stored one is NOSERVICE too.
-- A reading shows service when it is a table whose `rat` is a non-empty string other than "NOSERVICE".

local util = require("esim_autoswitch.util")

local M = {}

local function shows_service(sig)
  return type(sig) == "table" and type(sig.rat) == "string" and sig.rat ~= "" and sig.rat ~= "NOSERVICE"
end

function M.want(profiles, active, prev_active, due)
  if active == nil then
    return false
  end
  if active ~= prev_active or due == true then
    return true
  end
  local row = type(profiles) == "table" and profiles[active] or nil
  return not shows_service(type(row) == "table" and row.signal or nil)
end

function M.track(prev_active, due, esim, signal)
  local active = util.esim_active(esim)
  if active == nil then
    local rows = util.active_rows(esim)
    if rows and #rows == 0 then
      return nil, due
    end
    return prev_active, due
  end
  due = due == true or active ~= prev_active
  return active, due and not shows_service(signal)
end

function M.keep(stored, new)
  return shows_service(new) or not shows_service(stored)
end

return M
