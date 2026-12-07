-- The tick engine (spec rules 1, 3-9, 11, 12, 14). Pure: engine.tick(cfg, state, obs) -> state', actions.
-- Never mutates its inputs and does no I/O; time comes in obs.now (epoch seconds) and obs.today ("YYYY-MM-DD").
-- A tick whose obs.now is not a finite number returns the state it was given, not even normalized, and no actions.
-- Actions run in list order: {type="log", event}, {type="save"} (persist the returned state'),
-- {type="adjust_done"} (delete adjust.json), {type="enable", iccid}. At most one save per tick, always before enable.

local dates = require("esim_autoswitch.dates")
local usage = require("esim_autoswitch.usage")
local policy = require("esim_autoswitch.policy")
local util = require("esim_autoswitch.util")
local tick = require("esim_autoswitch.tick")
local switching = require("esim_autoswitch.switching")

local M = {}

local MB = 1e6
local HOUR = 3600
local ALERTS = { "exhausted", "fuse", "stock_cap", "unmanaged" }

function M.new_state()
  return {
    version = 1, switch_times = {}, profiles = {}, unsaved_bytes = 0,
    alerts = { exhausted = false, fuse = false, stock_cap = false, unmanaged = false },
  }
end

local function is_bytes(n)
  return type(n) == "number" and n == n and n >= 0 and n < math.huge
end

-- A deep copy of a state as loaded from JSON, with missing or odd fields replaced by their defaults and profile
-- entries that are not tables dropped.
local function normalize(state)
  local s = util.deep_copy(type(state) == "table" and state or {})
  s.version = s.version or 1
  if type(s.switch_times) ~= "table" then
    s.switch_times = {}
  end
  local profiles = {}
  for iccid, e in pairs(type(s.profiles) == "table" and s.profiles or {}) do
    profiles[iccid] = type(e) == "table" and e or nil
  end
  s.profiles = profiles
  local alerts = type(s.alerts) == "table" and s.alerts or {}
  s.alerts = {}
  for _, name in ipairs(ALERTS) do
    s.alerts[name] = alerts[name] == true
  end
  if type(s.unsaved_bytes) ~= "number" then
    s.unsaved_bytes = 0
  end
  if type(s.last_tick_at) ~= "number" then
    s.last_tick_at = nil
  end
  local sw = s.switch
  if type(sw) ~= "table" or type(sw.from) ~= "string" or type(sw.to) ~= "string"
    or type(sw.started_at) ~= "number" then
    s.switch = nil
  else
    sw.bytes = is_bytes(sw.bytes) and sw.bytes or 0
    sw.roaming_bytes = is_bytes(sw.roaming_bytes) and sw.roaming_bytes or 0
    sw.unsampled = sw.unsampled == true or nil
  end
  return s
end

-- Books the tick's bytes, with the roaming flag from the start of the tick, to the profile active at the previous
-- tick; during a switch they wait in switch.bytes until it ends (switching.progress books them, before resets and
-- corrections, so both apply to the settled totals). A baseline taken
-- on another interface (state.last.ifname differs from cfg.ifname) is dropped: the sample only sets a new one.
-- Then adopts the card's active profile and re-reads roaming.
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
    if s.active_iccid and ctx.card ~= s.active_iccid and not s.switch then
      tick.log(ctx, "adopted", { from = s.active_iccid, to = ctx.card })
      s.outage_since = nil
    end
    s.active_iccid = ctx.card
  end
  s.roaming = policy.is_roaming(ctx.cfg, util.find_profile(ctx.cfg, s.active_iccid), obs, s.roaming)
end

local function valid_adjust(a)
  return type(a) == "table" and (type(a.id) == "string" or type(a.id) == "number") and util.valid_iccid(a.iccid)
    and is_bytes(a.total_bytes) and (a.roaming_bytes == nil or is_bytes(a.roaming_bytes))
end

-- Rule 11: apply a usage correction once per id. A new one: log, the tick's one save, adjust_done (delete only after
-- the save); a save already emitted this tick (switch end, reset) comes before the log. Seen or invalid: adjust_done.
local function adjust(ctx)
  local a = ctx.obs.adjust
  if a == nil then
    return
  end
  if not valid_adjust(a) then
    tick.log(ctx, "adjust", { error = "invalid" })
  elseif a.id ~= ctx.s.last_adjust_id then
    local e = tick.profile(ctx, a.iccid)
    local total = math.floor(a.total_bytes)
    local roaming = a.roaming_bytes ~= nil and math.floor(a.roaming_bytes) or (e.roaming or 0)
    if roaming > total then
      roaming = total
    end
    e.total, e.roaming = total, roaming
    ctx.s.last_adjust_id = a.id
    tick.log(ctx, "adjust", { id = a.id, iccid = a.iccid, total = total, roaming = roaming })
    tick.save(ctx)
  end
  tick.emit(ctx, { type = "adjust_done" })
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
    local copy = util.deep_copy(sig)
    copy.at = ctx.obs.now
    tick.profile(ctx, ctx.card).signal = copy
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
-- it. Failing over (switching.decide) needs a decision tick.
local function track_outage(ctx)
  ctx.s.outage_since, ctx.outage_fired = policy.outage(ctx.s, ctx.cfg, ctx.obs)
end

function M.tick(cfg, state, obs)
  if type(obs) ~= "table" or not finite(obs.now) then
    return state, {}
  end
  local s = normalize(state)
  local ctx = tick.new(cfg, s, obs, util.esim_active(obs.esim))
  local switching_at_start = s.switch ~= nil

  -- Order: clock step, book bytes, outage timer, switch progress (settles pending bytes), resets, adjust (so a
  -- correction is final), signal, decide (never in a tick that began mid-switch), stock_cap, flush.
  clock_step(ctx)
  book(ctx)
  track_outage(ctx)
  if ctx.card and switching_at_start then
    switching.progress(ctx)
  end
  resets(ctx)
  adjust(ctx)
  signal(ctx)
  prune_switch_times(s, obs.now)
  if ctx.card and not switching_at_start then
    switching.decide(ctx)
  end
  if obs.stock_cap ~= nil then
    tick.alert(ctx, "stock_cap", obs.stock_cap == true)
  end
  flush(ctx)
  s.last_tick_at = obs.now
  return s, ctx.actions
end

return M
