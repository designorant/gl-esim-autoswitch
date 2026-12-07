-- Switch progress and the switching decision (spec rules 4, 5, 6, 14). Both run only on a tick with a valid
-- eSIM reading (ctx.card set) and change only the tick context (see tick.lua).

local policy = require("esim_autoswitch.policy")
local util = require("esim_autoswitch.util")
local tick = require("esim_autoswitch.tick")

local M = {}

-- The active profile is in cooldown only after an outage (or a failed switch to it); report it as an outage.
local REASON = { cooldown = "outage" }

-- A switch in progress: done when the target is active (checked first, so a long restart still completes);
-- failed on enable_result "fail" or after switch_timeout_s; otherwise wait.
function M.progress(ctx)
  local s, obs = ctx.s, ctx.obs
  local sw = s.switch
  local seconds = obs.now - sw.started_at
  if ctx.card == sw.to then
    tick.log(ctx, "switch_done", { from = sw.from, to = sw.to, seconds = seconds })
    s.switch, s.last, s.outage_since = nil, nil, nil
    tick.save(ctx)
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
    s.switch = nil
    tick.save(ctx)
  end
end

local function start(ctx, from, to, reason)
  local s, now = ctx.s, ctx.obs.now
  s.switch = { from = from, to = to, started_at = now }
  s.switch_times[#s.switch_times + 1] = now
  s.outage_since = nil
  tick.log(ctx, "switch_start", { from = from, to = to, reason = REASON[reason] or reason })
  tick.save(ctx)
  tick.emit(ctx, { type = "enable", iccid = to })
end

-- No switch in progress: raise unmanaged, track the outage, and switch away from an ineligible active profile.
function M.decide(ctx)
  local s, cfg, obs, now = ctx.s, ctx.cfg, ctx.obs, ctx.obs.now
  local active = ctx.card
  local pcfg = util.find_profile(cfg, active)
  local row = util.find_row(obs.esim, active)
  local managed = pcfg ~= nil and row ~= nil and tonumber(row.class) == 2
  tick.alert(ctx, "unmanaged", not managed)
  if not cfg.enabled or not managed then
    return
  end

  local since, fired = policy.outage(s, cfg, obs)
  s.outage_since = since
  if fired then
    tick.cooldown(ctx, active)
    s.outage_since = nil
    tick.log(ctx, "outage", { iccid = active, since = since })
  end

  local ok, reason = policy.eligibility(cfg, pcfg, s.profiles[active], row, s.roaming, now)
  if ok then
    tick.alert(ctx, "exhausted", false)
    tick.alert(ctx, "fuse", false)
    return
  end
  local target = policy.pick_target(cfg, s, obs.esim, s.roaming, now, active)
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
  start(ctx, active, target, reason)
end

return M
