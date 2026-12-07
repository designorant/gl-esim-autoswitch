-- The daemon loop: config reload, observation, engine tick and the actions it emits.
-- M.new(deps) -> {start, step, run}
--   deps: uciconf, observe, store, esim (adapters from io/*.lua); new_eventlog(path) -> eventlog; remove(path);
--   now() -> epoch; sleep(seconds); should_stop(cfg) -> bool; warn(line) (optional, stderr); dry_run (bool);
--   list_dir(dir), file_mtime(path) (optional, for scavenge.rearm_temps).
--   start() -> ctx           loads the config and the newest state of flash and the live copy (flash on a tie) as
--                            M.restarted gives it, with the other copy for its latch; none: a fresh state, logged.
--                            Outside a dry run it first removes abandoned rearm temp files.
--   step(ctx) -> ctx'        one tick. ctx is plain data: {cfg, mtime, loaded_tick, load_failed, config_errors,
--                            state, tick_no, enable_result, actions, errors_at, dry_events, card, card_at,
--                            undo, prev_active (the last valid active ICCID), signal_due (the activation has no reading that shows
--                            service yet): both signal_rule.track}. step never changes the ctx it is given. Config reload: reload.lua.
-- A tick whose actions start a switch (an enable) asks daemon_act's veto (the settings read again, the target
-- revalidated) before its result is adopted: when it vetoes, the tick runs again on the same state and reading with
-- obs.switch_veto set, so no switch, setup-profile attempt, fuse slot or switch_start is recorded, and a running
-- setup-profile timer stops (a full new interval once it is on again). The final check just before the enable
-- stays (daemon_act). undo: true while a switch that final check cancelled is not yet undone on flash; step saves
-- to flash on every tick until one succeeds.
--   run() -> ctx             start, then step and sleep until should_stop(cfg). An error in a step is logged
--                            (at most once per 10 minutes) and the loop goes on.
-- An enable is sent only when the state that records the switch was saved to flash in the same tick. When that
-- save fails the switch is undone (daemon_act: fuse slot, outage timer and cooldown as before, a cancel with reason
-- "save"), so the engine decides again on the next tick. A dry run clears state.switch (with a setup-profile latch
-- it set: seed.unsent); the switch time the engine recorded stays, so the hourly fuse bounds its retries.
-- adjust_done (rearm_done) removes adjust.json (rearm.json) only after a flash save of this tick's state succeeded; with no save earlier in
-- the tick the daemon saves first. The engine records the correction's id, so a file left by a failed save is not
-- applied twice.
-- The live copy also holds the card's profile list (card.lua): the last good eSIM reading and its time. Flash
-- never does.
-- The side effects (event log, saves, actions) are in daemon_act.lua.
-- Dry run writes nothing: no enable, no state file, no event log line, adjust.json kept. The events it would log,
-- other than the engine's log actions (which stay in ctx.actions), collect in ctx.dry_events.

local engine = require("esim_autoswitch.engine")
local reload = require("esim_autoswitch.reload")
local card = require("esim_autoswitch.card")
local seed = require("esim_autoswitch.seed")
local latch = require("esim_autoswitch.latch")
local act_mod = require("esim_autoswitch.daemon_act")
local dispatch = require("esim_autoswitch.dispatch")
local scavenge = require("esim_autoswitch.scavenge")
local signal_rule = require("esim_autoswitch.signal_rule")

local M = {}

local unpack = unpack or table.unpack

M.ERROR_EVERY = act_mod.ERROR_EVERY

function M.paths(cfg)
  return {
    flash = cfg.state_dir .. "/state.json",
    live = cfg.run_dir .. "/state.json",
    events = cfg.state_dir .. "/events.log",
    adjust = cfg.state_dir .. "/adjust.json",
    rearm = cfg.state_dir .. "/rearm.json",
    stop = cfg.run_dir .. "/stop",
  }
end

local function shallow(t)
  local out = {}
  for k, v in pairs(t or {}) do
    out[k] = v
  end
  return out
end

-- A loaded state ready for a restart (a copy; the arguments are not changed). other: the other saved copy (flash or
-- live), whose setup-profile latch wins when it is further along for the same attempt (latch.merge). The counter
-- baseline is dropped, so the first tick only sets a new one: the time the daemon was down is not booked to anyone.
-- A prepared recovery (never sent) is undone and a prepared latch cleared (dispatch.recover): the event to log once
-- is the second value. Any other pending switch, a prepared ordinary one included (it may have been sent), is
-- marked resumed: the engine resolves it on the first valid eSIM reading (a prepared one: dispatch.resolve); bytes
-- pending in it are kept. The setup-profile timer starts again from zero; a dispatching or used latch
-- stays.
function M.restarted(state, other)
  local s, event = dispatch.recover(latch.merge(card.strip(state), other and card.strip(other)))
  s = shallow(s)
  s.last = nil
  if type(s.seed) == "table" then
    s.seed = shallow(s.seed)
    seed.stop_timer(s.seed)
  end
  if type(s.switch) == "table" then
    s.switch = shallow(s.switch)
    s.switch.resumed = true
  end
  return s, event
end

-- The newer of two loaded copies by saved_at (a on a tie), and the other one.
local function newest(a, b)
  local function at(st)
    return type(st) == "table" and type(st.saved_at) == "number" and st.saved_at or -math.huge
  end
  if a == nil or (b ~= nil and at(b) > at(a)) then
    return b, a
  end
  return a, b
end

-- The enable action that starts a switch, or nil.
local function enable_of(actions)
  for _, a in ipairs(actions) do
    if a.type == "enable" then
      return a
    end
  end
  return nil
end

function M.new(deps)
  local dry = deps.dry_run == true
  local obj = {}

  local fx = act_mod.new(deps, M.paths)
  local now, emit, report, save, act = fx.now, fx.emit, fx.report, fx.save, fx.act

  local function load_config(c)
    reload.apply(c, deps.uciconf, function(event)
      emit(c, event)
      if event.kind == "error" and deps.warn then
        pcall(deps.warn, "esim-autoswitchd: config: " .. tostring(event.message))
      end
    end, now)
  end

  function obj.start()
    local c = { tick_no = 0, errors_at = {}, actions = {}, dry_events = {}, signal_due = true }
    load_config(c)
    if not dry then
      scavenge.rearm_temps({ list = deps.list_dir, mtime = deps.file_mtime, remove = deps.remove }, c.cfg.state_dir,
        now())
    end
    local p = M.paths(c.cfg)
    local state, other = newest(deps.store.load({ p.flash }), deps.store.load({ p.live }))
    if state == nil then
      state = engine.new_state()
      emit(c, { at = now(), kind = "state", what = "fresh" })
      c.state = state
    else
      local event
      c.state, event = M.restarted(state, other)
      if event then -- logged once: the undo goes to flash at once
        event.at = now()
        emit(c, event)
        if not dry then
          fx.persist(c)
        end
      end
    end
    return c
  end

  function obj.step(ctx)
    local c = shallow(ctx)
    c.errors_at = shallow(ctx.errors_at)
    c.dry_events = { unpack(ctx.dry_events or {}) }
    load_config(c)
    local prev_active, due, profiles = c.prev_active, c.signal_due, c.state.profiles
    local obs = deps.observe.build(c.cfg, c.tick_no, c.enable_result, function(active)
      return signal_rule.want(profiles, active, prev_active, due)
    end)
    if type(obs) == "table" then
      c.prev_active, c.signal_due = signal_rule.track(prev_active, due, obs.esim, obs.signal)
    end
    local rows = card.rows(type(obs) == "table" and obs.esim or nil)
    if rows then
      c.card, c.card_at = rows, obs.now
    end
    c.enable_result, c.tick_no = nil, c.tick_no + 1
    local state, actions = engine.tick(c.cfg, c.state, obs)
    local enable = enable_of(actions)
    if enable and fx.veto(enable, state, obs) then
      local vetoed = shallow(obs)
      vetoed.switch_veto = true
      state, actions = engine.tick(c.cfg, c.state, vetoed)
    end
    c.state, c.actions = state, actions
    local persisted = false
    for _, a in ipairs(actions) do
      local ok, res = pcall(act, c, a, persisted, obs)
      if ok then
        persisted = res
      else
        report(c, "action", res)
      end
    end
    c.held = nil
    if not dry and not (c.undo ~= nil and fx.persist(c)) then
      save(c, "live") -- a persist that succeeded saved the live copy already
    end
    return c
  end

  local function stopping(c)
    local ok, v = pcall(deps.should_stop, c.cfg)
    return ok and v == true
  end

  -- Sleeps `seconds` in slices of at most 1 s, so a stop request is seen within a second.
  local function pause(c, seconds)
    local left = seconds
    while left > 0 and not stopping(c) do
      local d = math.min(1, left)
      deps.sleep(d)
      left = left - d
    end
  end

  function obj.run()
    local c = obj.start()
    while not stopping(c) do
      local t0 = now()
      local ok, res = pcall(obj.step, c)
      if ok then
        c = res
      else
        c = shallow(c)
        c.errors_at = shallow(c.errors_at)
        c.tick_no = c.tick_no + 1
        report(c, "tick", res)
      end
      local t1, tick_s = now(), c.cfg.tick_s or 30
      -- A clock step during the step must not stretch or skip the sleep: elapsed time is clamped to 0..tick_s.
      local took = (t0 and t1) and math.min(math.max(t1 - t0, 0), tick_s) or 0
      pause(c, math.max(1, tick_s - took))
    end
    return c
  end

  return obj
end

return M
