-- The setup-profile (seed) recovery rule. Pure: reads its arguments, changes only the tick context.
-- dead(obs) -> true | false | nil: whether the active profile has no bearer at all. false: the interface holds an
--   IPv4 or a global IPv6 address, whatever registration says (an address vetoes). true: both families are known
--   absent and registration is a known value (home, roaming or none). nil: anything else is unknown. A failed data
--   probe (data_ok) never counts: a provisioning APN may drop pings while a download runs.
-- track(ctx): the rule's own timer, bound to the seed's ICCID (state.seed.iccid). It counts consecutive dead
--   readings (seed.readings) and measures their span on the monotonic clock (obs.mono, seconds since boot:
--   seed.since_mono, seed.last_mono), never on wall time; seed.dead_since (wall time) is for display only. A reading
--   continues the timer only when it is the very next tick (obs.tick_no = seed.last_tick + 1: a tick the engine
--   discarded, or one that raised, breaks the run), its monotonic time has not gone backwards (a reboot) and is at
--   most 1.5 ticks (tick_s) after the last one. A larger gap means a scheduled check was missed: the interval
--   restarts at this reading. Any other broken run stops, and the next dead reading starts it again. It runs only
--   on an unconfigured setup profile (card.kind "seed"), with
--   switching enabled, leave_seed on and the latch (recovery_used) clear. Any other tick drops it: an unknown or
--   live reading, a tick without a monotonic time, another kind or ICCID, a pending or interrupted switch (any tick
--   that began mid-switch), the stock_cap or no_interface alert, a blown hourly fuse, the first tick ever or a
--   vetoed tick (obs.switch_veto: turning recovery on again waits a full new interval).
--   daemon.restarted drops it too. While it runs, state.seed.target names the first eligible profile
--   (policy.pick_target), for the admin page. Sets ctx.seed_due when its readings span outage_minutes (10 when that
--   is 0: never at once). Logs seed_active once per episode, whatever the settings. Raises seed_stuck while the card
--   is on a setup profile, no switch is pending and the latch is set.
-- wants(ctx) -> "seed" | nil: whether switching.decide should leave the setup profile now (the rule is on, the
--   timer is due and the latch is clear; switching.decide starts no switch on a tick with obs.switch_veto).
-- latch(ctx, seed, target) -> attempt_id: one attempt per rearm, set before the switch starts, so it goes to flash
--   in the switch's own save, before the enable. attempt_id names this latch alone ("<now>.<n>", n counting attempts in state.seed.attempts); the enable action carries it as seed_attempt.
--   The latch starts prepared; the daemon marks it used when it sends the enable (latch.lua). Only the owner clears
--   a used latch (rearm).
-- rearm(ctx): handles a rearm request (obs.rearm, rearm.json = {id, attempt_id, at}; rearm.lua writes it). A
--   request whose id is the last one handled (state.seed.rearm_id) is only cleaned up again: rearm_done, no log, never
--   applied twice (its unlink failed). Otherwise it clears the latch and the timer, logs `rearm` and saves, only when
--   it is fresh (at most 3 ticks from now either way), no switch is pending, the latch is set and attempt_id names
--   the current latch (the attempt the owner saw); else it is refused (logged with the reason: stale, switch, idle,
--   attempt). Either way its id becomes rearm_id, in the save before the delete, and rearm_done is emitted. A file
--   that did not decode (obs.rearm = {partial = true, mtime}) is left alone while its mtime is under 2 s from now
--   either way (still being written); otherwise, or with no mtime, it is refused as "invalid" and deleted.
-- unsent(state, attempt_id) -> state': the daemon's copy for an enable it did not send (failed save, dry run): no
--   pending switch, and the latch cleared only when this enable created it (its seed_attempt equals the latch's
--   attempt_id), so the attempt is not used up. Any other latch stays: never matched on times or targets. The
--   switch time the engine recorded stays, so the hourly fuse bounds these retries.
-- cancel(state, attempt_id) -> state': unsent, and the switch's fuse slot (its entry in switch_times) is given
--   back: for an enable the owner's settings vetoed at the last moment.

local policy = require("esim_autoswitch.policy")
local latch_mod = require("esim_autoswitch.latch")
local tick = require("esim_autoswitch.tick")
local util = require("esim_autoswitch.util")

local M = {}

-- The minutes the rule waits: outage_minutes, or 10 when that is 0 (it turns only outage failover off).
function M.minutes(cfg)
  local m = cfg.outage_minutes
  return (type(m) == "number" and m > 0) and m or 10
end

local KNOWN_REG = { home = true, roaming = true, none = true }

function M.dead(obs)
  if type(obs) ~= "table" then
    return nil
  end
  if obs.has_ip4 == true or obs.has_ip6 == true then
    return false -- any address is a bearer, whatever registration says
  end
  if obs.has_ip4 == false and obs.has_ip6 == false and KNOWN_REG[obs.reg] then
    return true
  end
  return nil
end

-- Whether this tick may run the timer at all (dead() aside).
local function eligible(ctx)
  local s, cfg = ctx.s, ctx.cfg
  return ctx.kind == "seed" and cfg.enabled == true and cfg.leave_seed == true and not latch_mod.used(s.seed)
    and not ctx.switching_at_start and s.switch == nil and not s.alerts.stock_cap and not s.alerts.no_interface
    and #s.switch_times < (cfg.max_switches_per_hour or 6)
    and s.last_tick_at ~= nil and type(ctx.obs.mono) == "number" and type(ctx.obs.tick_no) == "number"
end

-- How this dead reading relates to the running timer: "next" continues it (same ICCID, the very next tick,
-- monotonic time not gone backwards and at most 1.5 ticks after the last reading); "gap" is the same run but
-- later than that (a scheduled check was missed); nil: anything else.
local function link(ctx, iccid)
  local sd, mono = ctx.s.seed, ctx.obs.mono
  if not (sd.dead_since ~= nil and sd.iccid == iccid and type(sd.last_mono) == "number"
    and type(sd.since_mono) == "number" and type(sd.readings) == "number" and sd.last_tick == ctx.obs.tick_no - 1
    and mono >= sd.last_mono) then
    return nil
  end
  return mono - sd.last_mono <= 1.5 * (ctx.cfg.tick_s or 30) and "next" or "gap"
end

local function stop_timer(sd)
  sd.iccid, sd.dead_since, sd.target = nil, nil, nil
  sd.since_mono, sd.last_mono, sd.last_tick, sd.readings = nil, nil, nil, nil
end
M.stop_timer = stop_timer

-- Logs seed_active once per episode: the first tick on a setup profile (by ICCID); a known other kind ends it.
local function episode(ctx, iccid)
  local sd = ctx.s.seed
  if ctx.kind == "seed" and sd.episode ~= iccid then
    sd.episode = iccid
    tick.log(ctx, "seed_active", { iccid = iccid, label = util.display_name(ctx.kind_row.name) })
  elseif ctx.kind ~= "seed" and ctx.kind ~= "unknown" then
    sd.episode = nil
  end
end

function M.track(ctx)
  local sd, now, mono = ctx.s.seed, ctx.obs.now, ctx.obs.mono
  local iccid = ctx.kind_row and ctx.kind_row.iccid
  local counts = eligible(ctx) and not ctx.obs.switch_veto and M.dead(ctx.obs) == true
  local how = counts and link(ctx, iccid)
  if not counts then
    stop_timer(sd)
  elseif how == "next" then
    sd.readings, sd.last_mono, sd.last_tick = sd.readings + 1, mono, ctx.obs.tick_no
  elseif how ~= "gap" and sd.dead_since ~= nil and sd.iccid == iccid then
    stop_timer(sd) -- a broken run (a skipped tick, a reboot) starts again on the next dead reading
  else -- a new run, or a missed check: the interval restarts at this reading
    stop_timer(sd)
    sd.iccid, sd.dead_since, sd.since_mono, sd.last_mono, sd.last_tick, sd.readings =
      iccid, now, mono, mono, ctx.obs.tick_no, 1
  end
  if sd.dead_since then
    sd.target = policy.pick_target(ctx.cfg, ctx.s, ctx.obs, ctx.s.roaming, iccid)
  end
  ctx.seed_due = sd.dead_since ~= nil and sd.readings >= 2 and mono - sd.since_mono >= M.minutes(ctx.cfg) * 60
  episode(ctx, iccid)
  if ctx.kind ~= "unknown" then
    tick.alert(ctx, "seed_stuck", ctx.kind == "seed" and latch_mod.used(sd) and ctx.s.switch == nil
      and not ctx.switching_at_start)
  end
end

-- switch_at(cfg, sd, now, mono_now) -> epoch | nil: when the running timer (state.seed) is due, from its monotonic
-- start (since_mono + the wait) and the monotonic time now (mono_now), translated to wall time now. nil without
-- either, or when mono_now is before the last reading (a reboot). Never from the wall-clock dead_since, which a
-- clock step moves. The admin page and `status` both use it.
function M.switch_at(cfg, sd, now, mono_now)
  if type(sd) ~= "table" or type(sd.since_mono) ~= "number" or type(mono_now) ~= "number" or type(now) ~= "number"
    or mono_now < (type(sd.last_mono) == "number" and sd.last_mono or sd.since_mono) then
    return nil
  end
  return now + math.max(0, sd.since_mono + M.minutes(cfg) * 60 - mono_now)
end

-- Whether the rule is on: switching enabled and leave_seed set.
function M.on(cfg)
  return cfg.enabled == true and cfg.leave_seed == true
end

function M.wants(ctx)
  if M.on(ctx.cfg) and ctx.kind == "seed" and not latch_mod.used(ctx.s.seed)
    and ctx.seed_due then
    return "seed"
  end
  return nil
end

function M.latch(ctx, from, to)
  local sd = ctx.s.seed
  sd.attempts = (sd.attempts or 0) + 1
  local id = string.format("%.0f.%.0f", ctx.obs.now, sd.attempts)
  sd.recovery_used = { seed = from, target = to, at = ctx.obs.now, attempt_id = id, state = latch_mod.PREPARED }
  stop_timer(sd)
  return id
end

-- Why a request is not applied, or nil.
local function refusal(ctx, r)
  local s, now = ctx.s, ctx.obs.now
  local used = s.seed.recovery_used
  if type(r.at) ~= "number" or type(now) ~= "number" or math.abs(now - r.at) > 3 * (ctx.cfg.tick_s or 30) then
    return "stale"
  elseif ctx.switching_at_start or s.switch ~= nil then
    return "switch"
  elseif not latch_mod.used(s.seed) then
    return "idle"
  elseif not util.valid_token(r.id) or type(used) ~= "table" or r.attempt_id ~= used.attempt_id then
    return "attempt"
  end
  return nil
end

function M.rearm(ctx)
  local r = ctx.obs.rearm
  if r == nil then
    return
  end
  local s, now = ctx.s, ctx.obs.now
  r = type(r) == "table" and r or { partial = true }
  if r.partial then
    if type(r.mtime) == "number" and type(now) == "number" and math.abs(now - r.mtime) < 2 then
      return -- still being written: the next tick reads it again
    end
    tick.log(ctx, "rearm", { refused = "invalid" })
  elseif r.id ~= nil and r.id == s.seed.rearm_id then
    -- handled already: only its delete is retried
  else
    local why = refusal(ctx, r)
    s.seed.rearm_id = util.valid_token(r.id) and r.id or s.seed.rearm_id
    if why then
      tick.log(ctx, "rearm", { refused = why })
    else
      s.seed.recovery_used = nil
      stop_timer(s.seed)
      tick.log(ctx, "rearm", {})
      tick.save(ctx)
    end
  end
  tick.emit(ctx, { type = "rearm_done" })
end

function M.unsent(state, attempt_id)
  local s = util.deep_copy(state)
  local used = type(s.seed) == "table" and s.seed.recovery_used or nil
  s.switch = nil
  if attempt_id ~= nil and type(used) == "table" and used.attempt_id == attempt_id then
    s.seed.recovery_used = nil
  end
  return s
end

function M.cancel(state, attempt_id)
  local started = type(state.switch) == "table" and state.switch.started_at or nil
  local s = M.unsent(state, attempt_id)
  local times = type(s.switch_times) == "table" and s.switch_times or {}
  for i = #times, 1, -1 do
    if times[i] == started then
      table.remove(times, i)
      break
    end
  end
  return s
end

return M
