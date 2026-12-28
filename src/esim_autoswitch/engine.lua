-- The tick engine (spec rules 1, 3-9, 11, 12, 14). Pure: engine.tick(cfg, state, obs) -> state', actions.
-- Never mutates its inputs and does no I/O; time comes in obs.now (epoch seconds) and obs.today ("YYYY-MM-DD").
-- A tick whose obs.now is not a finite number returns the state it was given, not even normalized, and no actions.
-- Actions run in list order: {type="log", event}, {type="save"} (persist the returned state'),
-- {type="adjust_done"} (delete adjust.json), {type="rearm_done"} (delete rearm.json), {type="enable", iccid,
-- reason, seed_attempt}. At most one save per tick, always before enable. A log action with
-- with_enable (outage, switch_start) belongs to the enable: the daemon logs it after it sends that enable.

local dates = require("esim_autoswitch.dates")
local usage = require("esim_autoswitch.usage")
local policy = require("esim_autoswitch.policy")
local util = require("esim_autoswitch.util")
local tick = require("esim_autoswitch.tick")
local switching = require("esim_autoswitch.switching")
local state = require("esim_autoswitch.state")
local adjust = require("esim_autoswitch.adjust").apply
local card = require("esim_autoswitch.card")
local seed = require("esim_autoswitch.seed")
local latch = require("esim_autoswitch.latch")
local signal_rule = require("esim_autoswitch.signal_rule")
local dispatch = require("esim_autoswitch.dispatch")
local way_back = require("esim_autoswitch.way_back")

local M = {}

local MB = 1e6
local HOUR = 3600

M.new_state = state.new

local function clear_cooldown(s, iccid)
  local e = s.profiles[iccid]
  if e then
    e.cooldown_until = nil
  end
end

local function clear_hold(s, iccid)
  local e = s.profiles[iccid]
  if e then
    e.save_hold_until = nil
  end
end

-- Records the active profile's home MCC from the card reading (io/esim home_mcc) as its learned_mcc. No save of
-- its own: it goes to flash with the next one.
local function learn_home(ctx)
  local mcc = ctx.obs.esim.home_mcc
  if util.valid_mcc(mcc) then
    tick.profile(ctx, ctx.card).learned_mcc = mcc
  end
end

-- Books the tick's bytes, with the roaming flag from the start of the tick, to the profile active at the previous
-- tick; during a switch they wait in switch.bytes until it ends (switching.progress books them, before resets and
-- corrections, so both apply to the settled totals). A baseline taken
-- on another interface (state.last.ifname differs from cfg.ifname) is dropped: the sample only sets a new one.
-- Then adopts the card's active profile and re-reads roaming. On a profile change (adopted or a switch done) the old
-- flag is dropped: until the new profile has a reading its bytes book as not roaming and no roaming cap applies.
local function book(ctx)
  local s, obs = ctx.s, ctx.obs
  local base = s.last
  if type(base) == "table" and base.ifname ~= ctx.cfg.ifname then
    base = nil
  end
  local delta, last = usage.delta(base, obs.bytes)
  if last then
    last.ifname = ctx.cfg.ifname
  end
  local n, roaming = delta.rx + delta.tx, s.roaming == true
  if s.switch then
    s.switch.bytes = s.switch.bytes + n
    s.switch.roaming_bytes = s.switch.roaming_bytes + (roaming and n or 0)
  else
    s.profiles = usage.book(s.profiles, s.active_iccid, delta, roaming)
  end
  s.last = last
  s.unsaved_bytes = s.unsaved_bytes + n
  if ctx.card then
    if ctx.card ~= s.active_iccid then
      s.roaming = nil -- a new profile: no roaming reading of its own yet
    end
    if s.active_iccid and ctx.card ~= s.active_iccid and not s.switch then
      tick.log(ctx, "adopted", { from = s.active_iccid, to = ctx.card })
      s.outage_since, s.save_switch = nil, nil
      clear_cooldown(s, ctx.card) -- the owner chose it
      clear_hold(s, ctx.card)
    end
    s.active_iccid = ctx.card
    learn_home(ctx)
  end
  s.roaming = policy.is_roaming(ctx.cfg, util.find_profile(ctx.cfg, s.active_iccid), obs, s.roaming,
    s.active_iccid and s.profiles[s.active_iccid])
end

-- Rule 7. A config next_reset that differs from the one last seen (cfg_next_reset) replaces the stored date and its
-- reset_day. With no config date the profile gets no reset and its schedule in state stays as it is, so restoring
-- the same date neither replays an advanced recurring reset nor re-arms a spent one-time ("none") reset, whose
-- next_reset stays nil. Resets fire only with a sane clock.
local function resets(ctx)
  for _, p in ipairs(ctx.cfg.profiles or {}) do
    if p.next_reset then
      local e = tick.profile(ctx, p.iccid)
      if e.cfg_next_reset ~= p.next_reset then
        e.next_reset, e.reset_day, e.cfg_next_reset = p.next_reset, nil, p.next_reset
      end
      if e.next_reset and ctx.obs.clock_ok then
        local next, day, periods = dates.roll(e.next_reset, p.repeat_rule, e.reset_day, ctx.obs.today)
        if periods > 0 then
          ctx.s.profiles = usage.reset(ctx.s.profiles, p.iccid)
          local r = ctx.s.profiles[p.iccid]
          r.next_reset, r.reset_day = next, day
          tick.log(ctx, "reset", { iccid = p.iccid, periods = periods, next_reset = next })
          tick.save(ctx)
        end
      end
    end
  end
end

local function signal(ctx)
  local sig = ctx.obs.signal
  if ctx.card and type(sig) == "table" then
    local row = tick.profile(ctx, ctx.card)
    if signal_rule.keep(row.signal, sig) then
      row.signal = util.deep_copy(sig)
      row.signal.at = ctx.obs.now
    end
  end
end

local function prune_switch_times(s, now)
  local kept = {}
  for _, at in ipairs(s.switch_times) do
    if type(at) == "number" and now - at < HOUR then
      kept[#kept + 1] = at
    end
  end
  s.switch_times = kept
end

-- Rule 9: save after flush_mb of new traffic (0 turns that trigger off) or flush_minutes since the last save.
local function flush(ctx)
  local s, cfg, now = ctx.s, ctx.cfg, ctx.obs.now
  if type(s.last_save_at) ~= "number" then
    s.last_save_at = now
  end
  local mb, minutes = cfg.flush_mb or 50, cfg.flush_minutes or 10
  if (mb > 0 and s.unsaved_bytes >= mb * MB) or now - s.last_save_at >= minutes * 60 then
    tick.save(ctx)
  end
  if ctx.saved then
    s.unsaved_bytes, s.last_save_at = 0, now
  end
end

local function finite(n)
  return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

-- A jump in obs.now since the last tick beyond max(300 s, 10 ticks), either way (a clock step or a long pause),
-- restarts a running outage timer and a pending switch's timer, so neither fires on that tick. The first tick ever
-- (no last_tick_at) is not a step.
local function clock_step(ctx)
  local s, now = ctx.s, ctx.obs.now
  if s.last_tick_at == nil or math.abs(now - s.last_tick_at) <= math.max(300, 10 * (ctx.cfg.tick_s or 30)) then
    return
  end
  if s.outage_since then
    s.outage_since = now
  end
  if s.switch then
    s.switch.started_at = now
  end
end

-- Rule 5's timer runs on every tick, whatever cfg.enabled or the eSIM reading: no service starts it, service clears
-- it. Failing over (switching.decide) needs a decision tick. Service on a valid card reading with no switch pending
-- also ends the active profile's cooldown: it works.
local function track_outage(ctx)
  local s = ctx.s
  s.outage_since, ctx.outage_fired = policy.outage(s, ctx.cfg, ctx.obs)
  local status, cause = policy.service(ctx.cfg, ctx.obs)
  ctx.outage_cause = cause
  if status == "ok" and ctx.card and not s.switch then
    clear_cooldown(s, ctx.card)
  end
end

-- A profile not in the config (never added, or removed by set_config) keeps its usage in state, so adding it again
-- shows that usage; what is tied to its config goes: its cooldown, and the outage timer while it is active. No save
-- of its own. Skipped while the config is unreadable (config.unreadable: its empty profile list says nothing).
local function forget(ctx)
  if ctx.cfg.unreadable then
    return
  end
  local s = ctx.s
  for iccid, e in pairs(s.profiles) do
    if e.cooldown_until ~= nil and not util.find_profile(ctx.cfg, iccid) then
      e.cooldown_until = nil
    end
  end
  if s.active_iccid ~= nil and not util.find_profile(ctx.cfg, s.active_iccid) then
    s.outage_since, ctx.outage_fired = nil, false
  end
end

-- Alert roaming_spent, set here alone, once per tick and whatever decide did: the active profile's home data is used
-- (policy.home_spent), no switch is pending and save_target finds no other. A tick without a card reading or byte
-- counters cannot tell whether another could take over, so it only clears the alert, never raises it.
local function roaming_spent(ctx)
  local s, cfg, active = ctx.s, ctx.cfg, ctx.s.active_iccid
  local spent = s.switch == nil and active ~= nil
    and policy.home_spent(cfg, util.find_profile(cfg, active), s.profiles[active], s.roaming)
  if not spent then
    tick.alert(ctx, "roaming_spent", false)
  elseif ctx.card and ctx.obs.bytes ~= nil then
    tick.alert(ctx, "roaming_spent", policy.save_target(cfg, s, ctx.obs, active) == nil)
  end
end

function M.tick(cfg, prev, obs)
  if type(obs) ~= "table" or not finite(obs.now) then
    return prev, {}
  end
  local active = util.esim_active(obs.esim)
  local s, unsent = dispatch.resolve(state.normalize(prev), active) -- a prepared switch: the card decides
  local ctx = tick.new(cfg, s, obs, active)
  if unsent then
    tick.log(ctx, unsent.kind, unsent)
    tick.save(ctx)
  end
  local switching_at_start = s.switch ~= nil
  ctx.switching_at_start, ctx.kind, ctx.kind_row = switching_at_start, card.kind(cfg, obs.esim)

  -- Order: resolve a prepared switch (before anything reads it), clock step, book bytes, outage timer, switch progress (settles pending bytes), forget (profiles not in the
  -- config), latch.settle, resets, adjust (so a correction is final), signal, alerts, decide (never in a tick that
  -- began mid-switch, unless progress abandoned a resumed switch), the roaming_spent alert, flush. The stock_cap and
  -- no_interface alerts (no byte counters: the configured interface does not exist) are set before decide, which
  -- pauses outage failover while either is on. The setup-profile timer (seed.track) runs on every tick, after those
  -- alerts, and reads ctx.kind (card.kind of this tick's reading). The way back (way_back.track) follows only on a
  -- tick that decides: one that began mid-switch may still read the network of the profile left. And only after the
  -- decision: a target whose first roaming reading is also the reason to leave it still goes back.
  clock_step(ctx)
  book(ctx)
  track_outage(ctx)
  if ctx.card and switching_at_start then
    switching.progress(ctx)
  end
  forget(ctx) -- after progress: a failed switch to a removed target leaves no cooldown behind
  latch.settle(ctx) -- a prepared latch with no switch pending: its enable was never sent
  resets(ctx)
  adjust(ctx)
  signal(ctx)
  prune_switch_times(s, obs.now)
  if obs.stock_cap ~= nil then
    tick.alert(ctx, "stock_cap", obs.stock_cap == true)
  end
  tick.alert(ctx, "no_interface", obs.bytes == nil)
  seed.rearm(ctx)
  seed.track(ctx)
  if ctx.card and (not switching_at_start or ctx.abandoned) then
    switching.decide(ctx)
    s.save_switch = way_back.track(s.save_switch, ctx.card, policy.service(cfg, obs), s.roaming)
  end
  roaming_spent(ctx)
  flush(ctx)
  s.network_mcc = util.valid_mcc(obs.mcc) and obs.mcc or nil -- the serving network, for status; no save of its own
  s.network_reg = state.REGS[obs.reg] and obs.reg or nil -- its registration, for the countdown (countdown.lua)
  s.last_tick_at = obs.now
  return s, ctx.actions
end

return M
