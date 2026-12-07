-- Switch progress and the switching decision (spec rules 4, 5, 6, 14). Both run only on a tick with a valid
-- eSIM reading (ctx.card set) and change only the tick context (see tick.lua).

local policy = require("esim_autoswitch.policy")
local usage = require("esim_autoswitch.usage")
local util = require("esim_autoswitch.util")
local tick = require("esim_autoswitch.tick")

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
    s.outage_since = nil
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
    finish(ctx, sw.from)
  end
end

-- reason "outage" also logs the outage's cause (policy.service): no_registration | no_address | no_data.
local function start(ctx, from, to, reason)
  local s, now = ctx.s, ctx.obs.now
  s.switch = { from = from, to = to, started_at = now, bytes = 0, roaming_bytes = 0,
    unsampled = ctx.obs.bytes == nil or nil }
  s.switch_times[#s.switch_times + 1] = now
  s.outage_since = nil
  tick.log(ctx, "switch_start", { from = from, to = to, reason = reason,
    cause = reason == "outage" and ctx.outage_cause or nil })
  tick.save(ctx)
  tick.emit(ctx, { type = "enable", iccid = to })
end

-- No switch in progress: raise unmanaged, fail over a fired outage (the engine runs its timer), and switch away
-- from an active profile that may not stay (policy.usable). A cooldown never moves the daemon off the active
-- profile: it only bars targets. An outage that fails over logs `outage` and puts the profile it leaves in
-- cooldown, so it is not picked again soon. With switching disabled or an unmanaged active profile no selection decision
-- applies, so exhausted and fuse clear.
function M.decide(ctx)
  local s, cfg, obs = ctx.s, ctx.cfg, ctx.obs
  local active = ctx.card
  local pcfg = util.find_profile(cfg, active)
  local row = util.find_row(obs.esim, active)
  local managed = pcfg ~= nil and row ~= nil and tonumber(row.class) == 2
  tick.alert(ctx, "unmanaged", not managed)
  if not cfg.enabled or not managed then
    tick.alert(ctx, "exhausted", false)
    tick.alert(ctx, "fuse", false)
    return
  end

  -- The stock cap cuts every profile alike, and with no interface nothing can be judged: no failover then.
  -- A fired outage with no target (or the fuse blown) keeps its timer, so it fails over as soon as one is free.
  local outage = ctx.outage_fired and not (s.alerts.stock_cap or s.alerts.no_interface)

  local ok, reason = policy.usable(cfg, pcfg, s.profiles[active], row, s.roaming)
  reason = reason or "outage"
  if ok and not outage then
    tick.alert(ctx, "exhausted", false)
    tick.alert(ctx, "fuse", false)
    return
  end
  local target = policy.pick_target(cfg, s, obs, s.roaming, active)
  if not target then
    tick.alert(ctx, "exhausted", true)
    tick.alert(ctx, "fuse", false)
    return
  end
  tick.alert(ctx, "exhausted", false)
  if #s.switch_times >= (cfg.max_switches_per_hour or 6) then
    tick.alert(ctx, "fuse", true)
    return
  end
  tick.alert(ctx, "fuse", false)
  if outage then
    tick.cooldown(ctx, active)
    tick.log(ctx, "outage", { iccid = active, since = s.outage_since, cause = ctx.outage_cause })
  end
  start(ctx, active, target, reason)
end

return M
