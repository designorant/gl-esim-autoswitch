-- The daemon loop: config reload, observation, engine tick and the actions it emits.
-- M.new(deps) -> {start, step, run}
--   deps: uciconf, observe, store, esim (adapters from io/*.lua); new_eventlog(path) -> eventlog; remove(path);
--   now() -> epoch; sleep(seconds); should_stop(cfg) -> bool; warn(line) (optional, stderr); dry_run (bool).
--   start() -> ctx           loads the config and the newest state ({flash, live}); none: a fresh state, logged.
--   step(ctx) -> ctx'        one tick. ctx is plain data: {cfg, mtime, state, tick_no, enable_result, actions,
--                            errors_at, config_errors}. step never changes the ctx it is given.
--   run() -> ctx             start, then step and sleep until should_stop(cfg). An error in a step is logged
--                            (at most once per 10 minutes) and the loop goes on.
-- An enable is sent only when the state that records the switch was saved to flash in the same tick. When it is
-- not sent (failed save, dry run) state.switch is cleared, so the engine decides again on the next tick; the
-- switch time the engine recorded stays, so the hourly fuse also bounds these retries.
-- Dry run: no enable, no state file written (flash or live), adjust.json left in place; events are still logged.

local engine = require("esim_autoswitch.engine")
local config = require("esim_autoswitch.config")

local M = {}

M.ERROR_EVERY = 600

function M.paths(cfg)
  return {
    flash = cfg.state_dir .. "/state.json",
    live = cfg.run_dir .. "/state.json",
    events = cfg.state_dir .. "/events.log",
    adjust = cfg.state_dir .. "/adjust.json",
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

  -- Reloads the config on the first tick and when its mtime changes. An unknown mtime reloads every tick; then
  -- errors are logged only when they differ from the last ones logged.
  local function reload(c)
    local m = deps.uciconf.mtime()
    if c.cfg and m ~= nil and m == c.mtime then
      return
    end
    local cfg, errors = config.validate(deps.uciconf.load())
    c.cfg, c.mtime = cfg, m
    local text = table.concat(errors, "\n")
    if m ~= nil or text ~= c.config_errors then
      for _, e in ipairs(errors) do
        emit(c, { at = now(), kind = "config", error = e })
      end
    end
    c.config_errors = text
  end

  local function save(c, where)
    local ok, err = deps.store.save(M.paths(c.cfg)[where], c.state)
    if not ok then
      report(c, where == "flash" and "save" or "live", err)
    end
    return ok
  end

  -- Runs one action. persisted: a flash save succeeded earlier in this tick. Returns the new persisted flag.
  local function act(c, a, persisted)
    if a.type == "save" then
      if dry then
        return false
      end
      local ok = save(c, "flash")
      if ok then
        save(c, "live") -- keeps the live copy at least as new as flash while a long enable blocks
      end
      return ok
    elseif a.type == "log" then
      emit(c, a.event)
    elseif a.type == "enable" then
      if persisted and not dry then
        c.enable_result = deps.esim.enable(a.iccid)
      else
        if dry then
          emit(c, { at = now(), kind = "dry_run", iccid = a.iccid })
        end
        c.state = shallow(c.state)
        c.state.switch = nil
      end
    elseif a.type == "adjust_done" and not dry then
      deps.remove(M.paths(c.cfg).adjust)
    end
    return persisted
  end

  function obj.start()
    local c = { tick_no = 0, errors_at = {}, actions = {} }
    reload(c)
    local p = M.paths(c.cfg)
    local state = deps.store.load({ p.flash, p.live })
    if state == nil then
      state = engine.new_state()
      emit(c, { at = now(), kind = "state", what = "fresh" })
    end
    c.state = state
    return c
  end

  function obj.step(ctx)
    local c = shallow(ctx)
    c.errors_at = shallow(ctx.errors_at)
    reload(c)
    local obs = deps.observe.build(c.cfg, c.tick_no, c.enable_result)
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
      local t1 = now()
      local took = (t0 and t1) and (t1 - t0) or 0
      pause(c, math.max(1, (c.cfg.tick_s or 30) - took))
    end
    return c
  end

  return obj
end

return M
