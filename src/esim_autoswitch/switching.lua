-- Switch progress and the switching decision (spec rules 4, 5, 6, 14). Both run only on a tick with a valid
-- eSIM reading (ctx.card set) and change only the tick context (see tick.lua).

local policy = require("esim_autoswitch.policy")
local usage = require("esim_autoswitch.usage")
local util = require("esim_autoswitch.util")
local tick = require("esim_autoswitch.tick")
local seed = require("esim_autoswitch.seed")
local dispatch = require("esim_autoswitch.dispatch")
local state_mod = require("esim_autoswitch.state")

local M = {}

-- Books the bytes counted during the switch to iccid and ends the switch. The counter baseline is kept.
local function finish(ctx, iccid)
  local s = ctx.s
  s.profiles = usage.add(s.profiles, iccid, s.switch.bytes, s.switch.roaming_bytes)
  s.switch = nil
  tick.save(ctx)
end

-- A switch in progress: done when the target is active (checked first, so a long restart still completes), and
-- the switch's bytes go to the target; failed on enable_result "fail" or after switch_timeout_s, and they go to
-- from; otherwise wait. A switch dispatched without a byte sample (unsampled) books them to from on done too: the
-- interval cannot be split, and most of it predates the switch.
-- A switch resumed after a restart is settled on its first valid eSIM reading: the target active -> done; any
-- other profile -> abandoned (the enable may never have been sent): its bytes go to from, no cooldown, and
-- ctx.abandoned lets the same tick decide again.
function M.progress(ctx)
  local s, obs = ctx.s, ctx.obs
  local sw = s.switch
  local seconds = obs.now - sw.started_at
  if ctx.card == sw.to then
    tick.log(ctx, "switch_done", { from = sw.from, to = sw.to, seconds = seconds })
    state_mod.copy_timers(s, nil)
    finish(ctx, sw.unsampled and sw.from or sw.to)
    return
  end
  if sw.resumed then
    tick.log(ctx, "switch_abandoned", { from = sw.from, to = sw.to })
    finish(ctx, sw.from)
    ctx.abandoned = true
    return
  end
  local why = nil
  if obs.enable_result == "fail" then
    why = "fail"
  elseif seconds >= (ctx.cfg.switch_timeout_s or 180) then
    why = "timeout"
  end
  if why then
    tick.log(ctx, "switch_failed", { from = sw.from, to = sw.to, reason = why, seconds = seconds })
    tick.cooldown(ctx, sw.to)
    tick.hold(ctx, sw.to)
    finish(ctx, sw.from)
  end
end

-- reason "outage" also logs the outage's cause (policy.service): no_registration | no_address | no_data; reason
-- "seed" the minutes the setup profile had no connection (seed.minutes).
-- undo: dispatch.undo_of, taken before anything of the switch was recorded; attempt: the setup-profile latch's
-- attempt_id when this switch set it (seed.latch). The record is prepared (dispatch.lua) until the daemon sends the
-- enable; the enable carries the attempt and the reason (dispatch.check judges a save_roaming switch by its own rule).
local function start(ctx, from, to, reason, undo, attempt)
  local s, now = ctx.s, ctx.obs.now
  undo.attempt, undo.slot = attempt, now
  s.switch = { from = from, to = to, started_at = now, bytes = 0, roaming_bytes = 0,
    unsampled = ctx.obs.bytes == nil or nil, state = dispatch.PREPARED, undo = undo }
  s.switch_times[#s.switch_times + 1] = now
  state_mod.copy_timers(s, nil)
  tick.log(ctx, "switch_start", { from = from, to = to, reason = reason,
    cause = reason == "outage" and ctx.outage_cause or nil,
    minutes = reason == "seed" and seed.minutes(ctx.cfg) or nil }).with_enable = true -- logged with the enable
  tick.save(ctx)
  tick.emit(ctx, { type = "enable", iccid = to, seed_attempt = attempt, reason = reason })
end

-- With no other reason to leave and no outage timer running: the save_roaming switch (policy.save_target), which puts
-- no cooldown on the profile it leaves. It needs two free fuse slots, so one always stays for a failover; without them it
-- waits, with no alert. No target: stay, not `exhausted` (the profile still works; engine.lua raises roaming_spent).
local function save_roaming(ctx, active)
  local s = ctx.s
  local target = s.outage_since == nil and policy.save_target(ctx.cfg, s, ctx.obs, active) or nil
  if target and policy.fuse_allows(ctx.cfg, s, 2) and not ctx.obs.switch_veto then
    start(ctx, active, target, "save_roaming", dispatch.undo_of(s, active))
  end
end

-- Where to go from active: the first eligible profile in the list; with save_roaming on, a recently rejected one last.
-- A Seed Profile recovery always takes the first: it has one attempt, and its countdown names that one (seed.track).
local function target_for(ctx, active, reason)
  local pick = ctx.cfg.save_roaming and reason ~= "seed" and policy.pick_fresh or policy.pick_target
  return pick(ctx.cfg, ctx.s, ctx.obs, ctx.s.roaming, active)
end

local function basis(ctx)
  return policy.blocked_basis(ctx.cfg, ctx.s, ctx.obs, ctx.s.roaming, ctx.s.active_iccid)
end

-- The exhausted alert with its present cause (policy.blocked; nil: the alert is off). The cause may change while the
-- alert is on, with no new event.
local function exhausted(ctx, by)
  ctx.s.exhausted_by, ctx.s.exhausted_basis = by, by and basis(ctx) or nil
  tick.alert(ctx, "exhausted", by ~= nil, by)
end

-- For a tick that cannot decide (no card reading): the alert stays, but a cause that a reset, a correction, changed
-- settings or time may have made untrue goes.
function M.keep_cause(ctx)
  local s = ctx.s
  if s.exhausted_by and s.exhausted_basis ~= basis(ctx) then
    s.exhausted_by, s.exhausted_basis = nil, nil
  end
end

-- No switch in progress: raise unmanaged, fail over a fired outage (the engine runs its timer), and switch away
-- from an active profile that may not stay (policy.usable). A cooldown never moves the daemon off the active
-- profile: it only bars targets. An outage that fails over logs `outage` and puts the profile it leaves in
-- cooldown, so it is not picked again soon. A profile left after an outage or over its roaming cap also gets a save
-- hold (tick.hold), and target_for picks where to go. An unconfigured setup profile (card.kind "seed") is left only by
-- the setup-profile rule (seed.wants: reason "seed", latched before the switch starts, no cooldown); no other rule
-- applies to it. With switching disabled, an unmanaged active profile or no reason to leave, no selection decision
-- applies, so exhausted and fuse clear; the last thing tried then is save_roaming. obs.switch_veto (set by the
-- daemon) stops a switch before anything of it is recorded: no outage cooldown or log, no latch, no switch. The
-- outage and switch_start logs belong to the enable (with_enable): the daemon logs them after the modem call, never
-- for an enable it did not send.
function M.decide(ctx)
  local s, cfg, obs = ctx.s, ctx.cfg, ctx.obs
  local active = ctx.card
  local pcfg = util.find_profile(cfg, active)
  local row = util.find_row(obs.esim, active)
  local managed = pcfg ~= nil and ctx.kind == "managed" -- a configured setup profile (class 1) included
  tick.alert(ctx, "unmanaged", not managed and not (ctx.kind == "seed" and seed.on(cfg)))

  -- No failover while it is paused (policy.failover_paused). A fired outage with no target (or the fuse blown) keeps
  -- its timer, so it fails over as soon as one is free.
  local outage, reason = false, nil
  if ctx.kind == "seed" then
    reason = seed.wants(ctx)
  elseif cfg.enabled and managed then
    outage = ctx.outage_fired and not policy.failover_paused(s)
    local ok, why = policy.usable(cfg, pcfg, s.profiles[active], row, s.roaming)
    if not ok or outage then
      reason = why or "outage"
    end
  end
  if not reason then
    exhausted(ctx, nil)
    tick.alert(ctx, "fuse", false)
    if managed then
      save_roaming(ctx, active)
    end
    return
  end
  local target = target_for(ctx, active, reason)
  if not target then
    exhausted(ctx, policy.blocked(cfg, s, obs, s.roaming, active, reason))
    tick.alert(ctx, "fuse", false)
    return
  end
  exhausted(ctx, nil)
  if not policy.fuse_allows(cfg, s, 1, obs.now) then
    tick.alert(ctx, "fuse", true)
    return
  end
  tick.alert(ctx, "fuse", false)
  if obs.switch_veto then
    return -- the daemon's fresh settings veto this switch (daemon_act veto): nothing is recorded
  end
  local undo = dispatch.undo_of(s, active)
  if outage then
    tick.cooldown(ctx, active)
    tick.log(ctx, "outage", { iccid = active, since = s.outage_since, cause = ctx.outage_cause }).with_enable = true
  end
  if outage or reason == "roaming" then
    tick.hold(ctx, active)
  end
  local attempt = nil
  if reason == "seed" then
    attempt = seed.latch(ctx, active, target)
  end
  start(ctx, active, target, reason, undo, attempt)
end

return M
