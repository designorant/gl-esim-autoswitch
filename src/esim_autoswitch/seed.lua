-- The setup-profile (seed) recovery rule. Pure: reads its arguments, changes only the tick context.
-- dead(obs) -> true | false | nil: whether the active profile has no bearer at all. true: registration is a known
--   "not registered" value (modem.parse_reg "none"), or it is registered and the interface has neither an IPv4 nor
--   a global IPv6 address. false: registered with an address. nil: unknown. A failed data probe (data_ok) never
--   counts: a provisioning APN may drop pings while a download runs.
-- track(ctx): the rule's own timer, state.seed.dead_since, bound to the seed's ICCID (state.seed.iccid). It runs
--   only across consecutive ticks whose reading is dead, on an unconfigured setup profile (card.kind "seed"), with
--   switching enabled, leave_seed on and the latch (recovery_used) clear. Any other tick drops it: an unknown or
--   live reading, another kind or ICCID, a pending or interrupted switch (any tick that began mid-switch), the
--   stock_cap or no_interface alert, a blown hourly fuse, the first tick ever, a gap since the previous tick of more
--   than 3 ticks, or time going backwards. daemon.restarted drops it too. While it runs, state.seed.target names the
--   first eligible profile (policy.pick_target), for the admin page. Sets ctx.seed_due when it has run for
--   outage_minutes (10 when that is 0: never at once).

local policy = require("esim_autoswitch.policy")

local M = {}

-- The minutes the rule waits: outage_minutes, or 10 when that is 0 (it turns only outage failover off).
function M.minutes(cfg)
  local m = cfg.outage_minutes
  return (type(m) == "number" and m > 0) and m or 10
end

function M.dead(obs)
  if type(obs) ~= "table" then
    return nil
  end
  if obs.reg == "none" then
    return true
  end
  if obs.reg ~= "home" and obs.reg ~= "roaming" then
    return nil
  end
  if obs.has_ip4 == true or obs.has_ip6 == true then
    return false
  end
  if obs.has_ip4 == false and obs.has_ip6 == false then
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
end

return M
