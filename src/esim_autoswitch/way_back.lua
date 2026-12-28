-- The way back from a save_roaming switch: state.save_switch = {from, to, settled}. The profile it left still worked, so
-- when the target turns out to have no service or to roam over its cap, the daemon returns to it instead of trying
-- the next in the list, and a chain of dead or roaming profiles is never entered. Pure; nothing changes its arguments.
-- The record counts only while the profile `to` is active: every other switch start and the owner's own switch
-- (engine.lua, "adopted") drop it. It does not look at save_roaming: turned off meanwhile, the way back still works for
-- that one switch, as it is only a safer target. An unsent switch puts the previous record back (dispatch.lua's undo).

local util = require("esim_autoswitch.util")

local M = {}

-- normalize(v) -> record | nil: v as loaded from a state file; nil when anything in it is odd.
function M.normalize(v)
  if type(v) ~= "table" or not util.valid_iccid(v.from) or not util.valid_iccid(v.to) or v.from == v.to
    or (v.settled ~= nil and type(v.settled) ~= "boolean") then
    return nil
  end
  return { from = v.from, to = v.to, settled = v.settled or nil }
end

-- started(from, to, reason) -> record | nil: what a switch that starts now leaves behind.
function M.started(from, to, reason)
  return reason == "save_roaming" and { from = from, to = to } or nil
end

-- track(record, active, status, roaming) -> record | nil, on each reading, after the switching decision. status:
-- policy.service; roaming: the active profile's flag. Service at home settles the target. A settled one that roams and
-- was not left for it has travelled: the record goes, and list order rules abroad. One that roams before it settled
-- was a wrong prediction: the way back stays.
function M.track(record, active, status, roaming)
  if not record or record.to ~= active then
    return record
  end
  if record.settled and roaming == true then
    return nil
  end
  return { from = record.from, to = record.to, settled = record.settled or (status == "ok" and roaming == false) or nil }
end

-- source(record, active) -> iccid | nil: the profile to go back to from active.
function M.source(record, active)
  return record and record.to == active and record.from or nil
end

return M
