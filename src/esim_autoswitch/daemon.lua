-- The daemon loop: config reload, observation, engine tick and the actions it emits.
-- M.new(deps) -> {start, step, run}
--   deps: uciconf, observe, store, esim (adapters from io/*.lua); new_eventlog(path) -> eventlog; remove(path);
--   now() -> epoch; sleep(seconds); should_stop(cfg) -> bool; warn(line) (optional, stderr); dry_run (bool).
--   start() -> ctx           loads the config and the newest state ({flash, live}) as M.restarted gives it; none: a
--                            fresh state, logged.
--   step(ctx) -> ctx'        one tick. ctx is plain data: {cfg, mtime, loaded_tick, load_failed, config_errors,
--                            state, tick_no, enable_result, actions, errors_at, dry_events, card, card_at}.
--                            step never changes the ctx it is given. Config reload: reload.lua.
--   run() -> ctx             start, then step and sleep until should_stop(cfg). An error in a step is logged
--                            (at most once per 10 minutes) and the loop goes on.
-- An enable is sent only when the state that records the switch was saved to flash in the same tick. When it is
-- not sent (failed save, dry run) state.switch is cleared (with a setup-profile latch it set: seed.unsent), so the
-- engine decides again on the next tick; the switch time the engine recorded stays, so the hourly fuse also bounds
-- these retries.
-- adjust_done (rearm_done) removes adjust.json (rearm.json) only after a flash save of this tick's state succeeded; with no save earlier in
-- the tick the daemon saves first. The engine records the correction's id, so a file left by a failed save is not
-- applied twice.
-- The live copy also holds the card's profile list (card.lua): the last good eSIM reading and its time. Flash
-- never does.
-- Dry run writes nothing: no enable, no state file, no event log line, adjust.json kept. The events it would log,
-- other than the engine's log actions (which stay in ctx.actions), collect in ctx.dry_events.

local engine = require("esim_autoswitch.engine")
local reload = require("esim_autoswitch.reload")
local card = require("esim_autoswitch.card")
local seed = require("esim_autoswitch.seed")

local M = {}

local unpack = unpack or table.unpack

M.ERROR_EVERY = 600

-- The request files an action deletes once the tick's state is on flash.
local DONE = { adjust_done = "adjust", rearm_done = "rearm" }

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

-- A loaded state ready for a restart (a copy; the argument is not changed). The counter baseline is dropped, so the
-- first tick only sets a new one: the time the daemon was down is not booked to anyone. A pending switch is marked
-- resumed: the engine resolves it on the first valid eSIM reading. Bytes pending in it are kept. The setup-profile
-- timer starts again from zero (its latch stays).
function M.restarted(state)
  local s = card.strip(state)
  s.last = nil
  if type(s.seed) == "table" then
    s.seed = shallow(s.seed)
    seed.stop_timer(s.seed)
  end
  if type(s.switch) == "table" then
    s.switch = shallow(s.switch)
    s.switch.resumed = true
  end
  return s
end

function M.new(deps)
  local dry = deps.dry_run == true
  local logs = {}
  local obj = {}

  local function now()
    local ok, t = pcall(deps.now)
    return ok and t or nil
  end

  local function eventlog(cfg)
    local path = M.paths(cfg).events
    logs[path] = logs[path] or deps.new_eventlog(path)
    return logs[path]
  end

  local function emit(c, event)
    if dry then
      c.dry_events[#c.dry_events + 1] = event
      return
    end
    pcall(function()
      eventlog(c.cfg).append(event)
    end)
  end

  -- Logs an error event, at most once per ERROR_EVERY seconds for each `what`, and warns on stderr.
  local function report(c, what, message)
    local t, last = now(), c.errors_at[what]
    if t and last and t - last < M.ERROR_EVERY then
      return
    end
    c.errors_at[what] = t
    emit(c, { at = t, kind = "error", what = what, message = tostring(message) })
    if deps.warn then
      pcall(deps.warn, "esim-autoswitchd: " .. what .. ": " .. tostring(message))
    end
  end

  local function load_config(c)
    reload.apply(c, deps.uciconf, function(event)
      emit(c, event)
      if event.kind == "error" and deps.warn then
        pcall(deps.warn, "esim-autoswitchd: config: " .. tostring(event.message))
      end
    end, now)
  end

  local function save(c, where)
    local state = where == "live" and card.attach(c.state, c.card, c.card_at) or c.state
    local ok, err = deps.store.save(M.paths(c.cfg)[where], state)
    if not ok then
      report(c, where == "flash" and "save" or "live", err)
    end
    return ok
  end

  -- Saves to flash, then the live copy (kept at least as new as flash while a long enable blocks). -> flash ok
  local function persist(c)
    local ok = save(c, "flash")
    if ok then
      save(c, "live")
    end
    return ok
  end

  -- Runs one action. persisted: a flash save succeeded earlier in this tick. Returns the new persisted flag.
  local function act(c, a, persisted)
    if a.type == "save" then
      return not dry and persist(c)
    elseif a.type == "log" then
      if not dry then
        emit(c, a.event)
      end
    elseif a.type == "enable" then
      if persisted and not dry then
        c.enable_result = deps.esim.enable(a.iccid)
      else
        if dry then
          emit(c, { at = now(), kind = "dry_run", iccid = a.iccid })
        end
        c.state = seed.unsent(c.state, a.seed_attempt)
      end
    elseif DONE[a.type] and not dry then
      persisted = persisted or persist(c)
      if persisted then
        deps.remove(M.paths(c.cfg)[DONE[a.type]])
      end
    end
    return persisted
  end

  function obj.start()
    local c = { tick_no = 0, errors_at = {}, actions = {}, dry_events = {} }
    load_config(c)
    local p = M.paths(c.cfg)
    local state = deps.store.load({ p.flash, p.live })
    if state == nil then
      state = engine.new_state()
      emit(c, { at = now(), kind = "state", what = "fresh" })
    else
      state = M.restarted(state)
    end
    c.state = state
    return c
  end

  function obj.step(ctx)
    local c = shallow(ctx)
    c.errors_at = shallow(ctx.errors_at)
    c.dry_events = { unpack(ctx.dry_events or {}) }
    load_config(c)
    local obs = deps.observe.build(c.cfg, c.tick_no, c.enable_result)
    local rows = card.rows(type(obs) == "table" and obs.esim or nil)
    if rows then
      c.card, c.card_at = rows, obs.now
    end
    c.enable_result, c.tick_no = nil, c.tick_no + 1
    local state, actions = engine.tick(c.cfg, c.state, obs)
    c.state, c.actions = state, actions
    local persisted = false
    for _, a in ipairs(actions) do
      local ok, res = pcall(act, c, a, persisted)
      if ok then
        persisted = res
      else
        report(c, "action", res)
      end
    end
    if not dry then
      save(c, "live")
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
