-- The working context of one engine tick: ctx = {cfg, obs, s, actions, saved, card, outage_fired}.
-- ctx.s is the tick's own deep copy of the state; these helpers change ctx only, never the engine's inputs.

local policy = require("esim_autoswitch.policy")
local state = require("esim_autoswitch.state")

local M = {}

function M.new(cfg, s, obs, card)
  return { cfg = cfg, obs = obs, s = s, actions = {}, saved = false, card = card, outage_fired = false }
end

function M.emit(ctx, action)
  ctx.actions[#ctx.actions + 1] = action
end

-- Appends {type="log", event={at=now, kind=kind, ...fields}} and returns that action.
function M.log(ctx, kind, fields)
  local event = { at = ctx.obs.now, kind = kind }
  for k, v in pairs(fields or {}) do
    event[k] = v
  end
  local action = { type = "log", event = event }
  M.emit(ctx, action)
  return action
end

-- At most one save per tick. The daemon saves the state the tick returns, so one save covers every change.
function M.save(ctx)
  if not ctx.saved then
    ctx.saved = true
    M.emit(ctx, { type = "save" })
  end
end

-- Sets an alert; logs only on the transition to true.
-- by (exhausted only): why no profile can be used (policy.blocked), for the event's words.
function M.alert(ctx, name, on, by)
  local was = ctx.s.alerts[name]
  ctx.s.alerts[name] = on and true or false
  if on and not was then
    M.log(ctx, "alert", { alert = name, by = by })
  end
end

-- The state entry for iccid, created with zero usage when missing.
function M.profile(ctx, iccid)
  local e = ctx.s.profiles[iccid]
  if e == nil then
    e = { total = 0, roaming = 0 }
    ctx.s.profiles[iccid] = e
  end
  return e
end

-- Puts a profile in cooldown for cooldown_minutes from now.
function M.cooldown(ctx, iccid)
  local e, now = M.profile(ctx, iccid), ctx.obs.now
  e.cooldown_until = now + (ctx.cfg.cooldown_minutes or 60) * 60
  e.cooldown_from = ctx.cfg.save_roaming and now or nil -- policy.cooldown_end
end

-- Marks a profile as rejected for policy.save_hold_s from now: it had no service, roamed over its cap or could not be
-- enabled. While save_roaming is on, a held profile is no save_roaming target (policy.save_target) and any other switch
-- but a Seed Profile recovery takes it last (policy.pick_fresh). A reset, a removal or a cooldown's end leaves the hold; only the owner making the
-- profile active clears it (engine.lua). Its number, one more than any profile has, is the order of rejection. Nothing
-- is recorded, or read, while save_roaming is off.
function M.hold(ctx, iccid)
  if not ctx.cfg.save_roaming then
    return
  end
  local last = 0
  for _, e in pairs(ctx.s.profiles) do
    last = math.max(last, e.save_hold_seq or 0)
  end
  state.copy_hold(M.profile(ctx, iccid),
    { save_hold_until = ctx.obs.now + policy.save_hold_s(ctx.cfg), save_hold_seq = last + 1 })
end

return M
