-- The setup-profile (seed) recovery rule. Pure: reads its arguments, changes only the tick context.
-- dead(obs) -> true | false | nil: whether the active profile has no bearer at all. false: the interface holds an
--   IPv4 or a global IPv6 address, whatever registration says (an address vetoes). true: both families are known
--   absent and registration is a known value (home, roaming or none). nil: anything else is unknown. A failed data
--   probe (data_ok) never counts: a provisioning APN may drop pings while a download runs.
-- track(ctx): the rule's own timer, state.seed.dead_since, bound to the seed's ICCID (state.seed.iccid). It runs
--   only across consecutive ticks whose reading is dead, on an unconfigured setup profile (card.kind "seed"), with
--   switching enabled, leave_seed on and the latch (recovery_used) clear. Any other tick drops it: an unknown or
--   live reading, another kind or ICCID, a pending or interrupted switch (any tick that began mid-switch), the
--   stock_cap or no_interface alert, a blown hourly fuse, the first tick ever, a gap since the previous tick of more
--   than 3 ticks, or time going backwards. daemon.restarted drops it too. While it runs, state.seed.target names the
--   first eligible profile (policy.pick_target), for the admin page. Sets ctx.seed_due when it has run for
--   outage_minutes (10 when that is 0: never at once). Logs seed_active once per episode, whatever the settings.
--   Raises seed_stuck while the card is on a setup profile, no
--   switch is pending and the latch is set.
-- wants(ctx) -> "seed" | nil: whether switching.decide should leave the setup profile now (the rule is on, the
--   timer is due, the latch is clear). latch(ctx, seed, target) -> attempt_id: one attempt per rearm, set before
--   the switch starts, so it goes to flash in the switch's own save, before the enable. attempt_id names this latch
--   alone ("<now>.<n>", n counting attempts in state.seed.attempts); the enable action carries it as seed_attempt.
--   Only the owner clears the latch (rearm).
-- rearm(ctx): applies a rearm request (obs.rearm = {at}, rearm.json): clears the latch and the timer, logs `rearm`
--   and saves. Refused (logged with the reason) when the request is stale (more than 3 ticks from now either way),
--   a switch is pending, or the latch is clear. Always emits rearm_done: the daemon deletes the file after a save.
-- unsent(state, attempt_id) -> state': the daemon's copy for an enable it did not send (failed save, dry run): no
--   pending switch, and the latch cleared only when this enable created it (its seed_attempt equals the latch's
--   attempt_id), so the attempt is not used up. Any other latch stays: never matched on times or targets.

local policy = require("esim_autoswitch.policy")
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
  local s, cfg, now = ctx.s, ctx.cfg, ctx.obs.now
  local last = s.last_tick_at
  return ctx.kind == "seed" and cfg.enabled == true and cfg.leave_seed == true and s.seed.recovery_used == nil
    and not ctx.switching_at_start and s.switch == nil and not s.alerts.stock_cap and not s.alerts.no_interface
    and #s.switch_times < (cfg.max_switches_per_hour or 6)
    and type(last) == "number" and now >= last and now - last <= 3 * (cfg.tick_s or 30)
end

-- Logs seed_active once per episode: the first tick on a setup profile (by ICCID); a known other kind ends it.
local function episode(ctx, iccid)
  local sd = ctx.s.seed
  if ctx.kind == "seed" and sd.episode ~= iccid then
    sd.episode = iccid
    tick.log(ctx, "seed_active", { iccid = iccid, label = ctx.kind_row.name })
  elseif ctx.kind ~= "seed" and ctx.kind ~= "unknown" then
    sd.episode = nil
  end
end

function M.track(ctx)
  local sd, now = ctx.s.seed, ctx.obs.now
  local iccid = ctx.kind_row and ctx.kind_row.iccid
  if not eligible(ctx) or M.dead(ctx.obs) ~= true then
    sd.iccid, sd.dead_since, sd.target = nil, nil, nil
  elseif sd.dead_since == nil or sd.iccid ~= iccid then
    sd.iccid, sd.dead_since = iccid, now
  end
  if sd.dead_since then
    sd.target = policy.pick_target(ctx.cfg, ctx.s, ctx.obs, ctx.s.roaming, iccid)
  end
  ctx.seed_due = sd.dead_since ~= nil and now - sd.dead_since >= M.minutes(ctx.cfg) * 60
  episode(ctx, iccid)
  if ctx.kind ~= "unknown" then
    tick.alert(ctx, "seed_stuck", ctx.kind == "seed" and sd.recovery_used ~= nil and ctx.s.switch == nil
      and not ctx.switching_at_start)
  end
end

-- Whether the rule is on: switching enabled and leave_seed set.
function M.on(cfg)
  return cfg.enabled == true and cfg.leave_seed == true
end

function M.wants(ctx)
  if M.on(ctx.cfg) and ctx.kind == "seed" and ctx.s.seed.recovery_used == nil and ctx.seed_due then
    return "seed"
  end
  return nil
end

function M.latch(ctx, from, to)
  local sd = ctx.s.seed
  sd.attempts = (sd.attempts or 0) + 1
  local id = string.format("%.0f.%.0f", ctx.obs.now, sd.attempts)
  sd.recovery_used = { seed = from, target = to, at = ctx.obs.now, attempt_id = id }
  sd.iccid, sd.dead_since, sd.target = nil, nil, nil
  return id
end

function M.rearm(ctx)
  local r = ctx.obs.rearm
  if r == nil then
    return
  end
  local s, now, window = ctx.s, ctx.obs.now, 3 * (ctx.cfg.tick_s or 30)
  local why = nil
  if type(r) ~= "table" or type(r.at) ~= "number" or math.abs(now - r.at) > window then
    why = "stale"
  elseif ctx.switching_at_start or s.switch ~= nil then
    why = "switch"
  elseif s.seed.recovery_used == nil then
    why = "idle"
  end
  if why then
    tick.log(ctx, "rearm", { refused = why })
  else
    s.seed.recovery_used, s.seed.iccid, s.seed.dead_since, s.seed.target = nil, nil, nil, nil
    tick.log(ctx, "rearm", {})
    tick.save(ctx)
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

return M
