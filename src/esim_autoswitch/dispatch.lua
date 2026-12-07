-- The dispatch protocol's pure steps, for every enable (daemon_act.lua runs them; switching.lua takes the snapshot).
-- A switch start records s.switch = {..., state = "prepared", undo = {outage_since, cooldown_until, attempt}}: undo
-- is what the start changed (the outage timer, the source's cooldown) and the Seed Profile attempt it latched; the
-- fuse slot is the switch_times entry at started_at. The prepared record goes to flash in the switch's own save, so
-- a restart can undo it. Nothing here does I/O or changes its arguments.
-- undo_of(s, from) -> undo        the snapshot, taken before the start changes anything.
-- restore(state) -> state'        as before the attempt: no pending switch, its fuse slot given back, the outage
--                                 timer and the source's cooldown as in undo, and the latch the attempt set cleared
--                                 while it is still prepared. A record without undo gives back only the slot.
-- dispatching(state) -> state'    what a Seed Profile recovery saves to flash before its enable: the latch
--                                 "dispatching" (intent to send), the switch record sent.
-- sent(state, attempt) -> state'  once the enable goes out: the switch record sent (no state, no undo), the latch for
--                                 attempt (the enable's seed_attempt) used.
-- check(raw, err, a, state, obs) -> reason | nil   the final check of enable a under the settings as read now (raw,
--   err: uciconf.load's results) and the tick's reading: "unreadable" (fails closed), "off" (switching off, or
--   leave_seed off for a recovery), "source" (the active profile is no longer the kind the rule left: managed for an
--   ordinary switch, the unconfigured Seed Profile for a recovery), "target" (policy.target_ok refuses a.iccid).
-- recover(state) -> state', event | nil   the restart rule. A prepared switch was never sent: restored, with one
--   event (seed_unsent {iccid} for a recovery, switch_unsent {from, to} otherwise). A prepared switch whose latch is
--   dispatching or used (the other copy was further along) counts as sent. A prepared latch with no prepared switch
--   (a state saved before this protocol) is cleared: seed_unsent.

local card = require("esim_autoswitch.card")
local config = require("esim_autoswitch.config")
local latch = require("esim_autoswitch.latch")
local policy = require("esim_autoswitch.policy")
local util = require("esim_autoswitch.util")

local M = {}

M.PREPARED = latch.PREPARED

function M.undo_of(s, from)
  local e = s.profiles[from]
  return { outage_since = s.outage_since, cooldown_until = e and e.cooldown_until or nil }
end

local function prepared_switch(s)
  local sw = s.switch
  return type(sw) == "table" and sw.state == M.PREPARED and sw or nil
end

function M.restore(state)
  local s = util.deep_copy(state)
  local sw = s.switch
  if type(sw) ~= "table" then
    return s
  end
  s.switch = nil
  local times = type(s.switch_times) == "table" and s.switch_times or {}
  for i = #times, 1, -1 do
    if times[i] == sw.started_at then
      table.remove(times, i)
      break
    end
  end
  local undo = sw.undo
  if type(undo) ~= "table" then
    return s
  end
  s.outage_since = undo.outage_since
  if type(s.profiles) == "table" and type(s.profiles[sw.from]) == "table" then
    s.profiles[sw.from].cooldown_until = undo.cooldown_until
  end
  return latch.forget(s, undo.attempt)
end

local function sent_switch(s)
  if type(s.switch) == "table" then
    s.switch.state, s.switch.undo = nil, nil
  end
  return s
end

function M.dispatching(state)
  local s = util.deep_copy(state)
  local attempt = type(s.switch) == "table" and type(s.switch.undo) == "table" and s.switch.undo.attempt or nil
  return latch.mark(sent_switch(s), attempt, latch.DISPATCHING)
end

function M.sent(state, attempt)
  return latch.dispatched(sent_switch(util.deep_copy(state)), attempt)
end

function M.check(raw, err, a, state, obs)
  if type(raw) ~= "table" or err ~= nil then
    return "unreadable"
  end
  local cfg = config.validate(raw)
  if cfg.enabled ~= true or (a.seed_attempt ~= nil and cfg.leave_seed ~= true) then
    return "off"
  end
  if card.kind(cfg, type(obs) == "table" and obs.esim or nil) ~= (a.seed_attempt ~= nil and "seed" or "managed") then
    return "source"
  end
  if not policy.target_ok(cfg, state, obs, state.roaming, a.iccid) then
    return "target"
  end
  return nil
end

function M.recover(state)
  local sw = prepared_switch(state)
  local attempt = sw and type(sw.undo) == "table" and sw.undo.attempt or nil
  local stage = attempt and latch.stage(state.seed, attempt)
  if sw and (stage == latch.DISPATCHING or stage == latch.USED) then
    return sent_switch(util.deep_copy(state)), nil -- the other copy was further along: it may have been sent
  elseif sw then
    local event = attempt and { kind = "seed_unsent", iccid = sw.to } or { kind = "switch_unsent", from = sw.from,
      to = sw.to }
    return M.restore(state), event
  end
  local s, dropped = latch.drop(state)
  return s, dropped and { kind = "seed_unsent", iccid = dropped.target } or nil
end

return M
