-- The dispatch protocol's pure steps, for every enable (daemon_act.lua runs them; switching.lua takes the snapshot).
-- A switch start records s.switch = {..., state = "prepared", undo = {outage_since, cooldown_until, cooldown_from,
-- save_hold_until, save_hold_seq, attempt, slot}}: undo is what the start changed (the outage timer, the source's cooldown
-- and save hold), the Seed Profile attempt it latched and its fuse slot (the switch_times entry it added; started_at when
-- slot is missing, as in a state saved before it). The prepared record goes to flash in the switch's own save, so a
-- restart can undo it.
-- Nothing here does I/O or changes its arguments.
-- undo_of(s, from) -> undo        the snapshot, taken before the start changes anything.
-- restore(state) -> state'        as before the attempt: no pending switch (bytes pending in it go to from), its
--                                 fuse slot given back, the outage timer and the source's cooldown and save hold
--                                 as in undo, and the latch the attempt set cleared while it is
--                                 still prepared. A record without undo gives back only the slot.
-- dispatching(state) -> state'    what a Seed Profile recovery saves to flash before its enable: the latch
--                                 "dispatching" (intent to send), the switch record sent.
-- sent(state, attempt) -> state'  once the enable goes out: the switch record sent (no state, no undo), the latch for
--                                 attempt (the enable's seed_attempt) used.
-- check(raw, err, a, state, obs) -> reason | nil   the final check of enable a under the settings as read now (raw,
--   err: uciconf.load's results) and the tick's reading: "unreadable" (fails closed), "off" (switching off, or
--   leave_seed off for a recovery), "source" (the active profile is no longer the kind the rule left: managed for an
--   ordinary switch, the unconfigured Seed Profile for a recovery), "saving" (a.reason "save_roaming": policy.save_target
--   under these settings no longer gives a.iccid, or max_switches_per_hour no longer leaves a switch for a failover
--   after this one, which switch_times already holds), "target" (any other reason: policy.target_ok refuses a.iccid).
-- recover(state) -> state', event | nil   the restart rule. A prepared recovery was never sent: restored, with one
--   event (seed_unsent {iccid}). A prepared recovery whose latch is dispatching or used (the other copy was further
--   along) counts as sent. A prepared ordinary switch may have been sent (its only flash save precedes the enable):
--   it stays pending for resolve. A prepared latch with no prepared switch (a state saved before this protocol) is
--   cleared: seed_unsent.
-- resolve(state, active) -> state', event | nil   a prepared switch on a valid card reading (active: the active
--   profile; nil decides nothing). The target active: unchanged (the engine completes it as sent). Any other
--   profile: restored, with one event (switch_unsent {from, to}; seed_unsent {iccid} for a recovery).
-- newer(live, flash) -> bool       whether live should replace flash: no flash, a greater saved_at, or the same and
--   further along (flash's prepared switch sent in live, or live's latch further along: latch.ahead).

local card = require("esim_autoswitch.card")
local config = require("esim_autoswitch.config")
local latch = require("esim_autoswitch.latch")
local policy = require("esim_autoswitch.policy")
local state_mod = require("esim_autoswitch.state")
local util = require("esim_autoswitch.util")
local usage = require("esim_autoswitch.usage")

local M = {}

M.PREPARED = latch.PREPARED

function M.undo_of(s, from)
  local e = s.profiles[from]
  local undo = { outage_since = s.outage_since, cooldown_until = e and e.cooldown_until or nil,
    cooldown_from = e and e.cooldown_from or nil }
  state_mod.copy_hold(undo, e)
  return undo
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
  if type(sw.bytes) == "number" and sw.bytes > 0 then
    s.profiles = usage.add(s.profiles, sw.from, sw.bytes, sw.roaming_bytes)
  end
  local undo = type(sw.undo) == "table" and sw.undo or nil
  local slot = undo and undo.slot or sw.started_at
  local times = type(s.switch_times) == "table" and s.switch_times or {}
  for i = #times, 1, -1 do
    if times[i] == slot then
      table.remove(times, i)
      break
    end
  end
  if undo == nil then
    return s
  end
  s.outage_since = undo.outage_since
  local source = type(s.profiles) == "table" and s.profiles[sw.from] or nil
  if type(source) == "table" then
    source.cooldown_until, source.cooldown_from = undo.cooldown_until, undo.cooldown_from
    state_mod.copy_hold(source, undo)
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
  if a.reason == "save_roaming" then
    local wanted = policy.save_target(cfg, state, obs, util.esim_active(obs.esim)) == a.iccid
    return not (wanted and policy.fuse_allows(cfg, state, 1)) and "saving" or nil
  end
  if not policy.target_ok(cfg, state, obs, state.roaming, a.iccid) then
    return "target"
  end
  return nil
end

local function attempt_of(sw)
  return type(sw.undo) == "table" and sw.undo.attempt or nil
end

local function unsent(state, sw)
  local event = attempt_of(sw) and { kind = "seed_unsent", iccid = sw.to } or { kind = "switch_unsent",
    from = sw.from, to = sw.to }
  return M.restore(state), event
end

function M.recover(state)
  local sw = prepared_switch(state)
  local attempt = sw and attempt_of(sw)
  local stage = attempt and latch.stage(state.seed, attempt)
  if sw and (stage == latch.DISPATCHING or stage == latch.USED) then
    return sent_switch(util.deep_copy(state)), nil -- the other copy was further along: it may have been sent
  elseif sw and attempt then
    return unsent(state, sw)
  elseif sw then
    return util.deep_copy(state), nil -- an ordinary switch: the first valid card reading decides (resolve)
  end
  local s, dropped = latch.drop(state)
  return s, dropped and { kind = "seed_unsent", iccid = dropped.target } or nil
end

function M.resolve(state, active)
  local sw = prepared_switch(state)
  if sw == nil or active == nil or active == sw.to then
    return state, nil
  end
  return unsent(state, sw)
end

-- Whether a holds b's prepared switch as sent: the same from, to and started_at.
local function sent_in(a, b)
  local pb, sa = prepared_switch(b), type(a.switch) == "table" and a.switch or nil
  return pb ~= nil and sa ~= nil and sa.state ~= M.PREPARED and sa.from == pb.from and sa.to == pb.to
    and sa.started_at == pb.started_at
end

function M.newer(live, flash)
  local function at(st)
    return type(st) == "table" and type(st.saved_at) == "number" and st.saved_at or -math.huge
  end
  if type(live) ~= "table" then
    return false
  elseif type(flash) ~= "table" or at(live) ~= at(flash) then
    return at(live) > at(flash)
  end
  return sent_in(live, flash) or latch.ahead(live, flash)
end

return M
