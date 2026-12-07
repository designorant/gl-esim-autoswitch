-- The daemon's side effects (daemon.lua): the event log, error reports, state saves and the actions the engine emits.
-- M.new(deps, paths) -> {now, emit, report, save, persist, act}
--   deps: as daemon.new's. paths(cfg) -> daemon.paths(cfg).
--   now() -> epoch | nil (nil when deps.now raises).
--   emit(c, event)          appends to the event log; in a dry run collects it in c.dry_events instead.
--   report(c, what, msg)    logs an error event, at most once per ERROR_EVERY seconds for each `what`, and warns.
--   save(c, where) -> ok    saves c.state to "flash" or "live" (the live copy carries the card list).
--   persist(c) -> ok        flash, then the live copy (kept at least as new as flash while a long enable blocks).
--   act(c, a, persisted) -> persisted'   runs one action; persisted: a flash save succeeded earlier in this tick.

local card = require("esim_autoswitch.card")
local seed = require("esim_autoswitch.seed")

local M = {}

M.ERROR_EVERY = 600

-- The request files an action deletes once the tick's state is on flash.
local DONE = { adjust_done = "adjust", rearm_done = "rearm" }

function M.new(deps, paths)
  local dry = deps.dry_run == true
  local logs = {}
  local obj = {}

  function obj.now()
    local ok, t = pcall(deps.now)
    return ok and t or nil
  end

  local function eventlog(cfg)
    local path = paths(cfg).events
    logs[path] = logs[path] or deps.new_eventlog(path)
    return logs[path]
  end

  function obj.emit(c, event)
    if dry then
      c.dry_events[#c.dry_events + 1] = event
      return
    end
    pcall(function()
      eventlog(c.cfg).append(event)
    end)
  end

  function obj.report(c, what, message)
    local t, last = obj.now(), c.errors_at[what]
    if t and last and t - last < M.ERROR_EVERY then
      return
    end
    c.errors_at[what] = t
    obj.emit(c, { at = t, kind = "error", what = what, message = tostring(message) })
    if deps.warn then
      pcall(deps.warn, "esim-autoswitchd: " .. what .. ": " .. tostring(message))
    end
  end

  function obj.save(c, where)
    local state = where == "live" and card.attach(c.state, c.card, c.card_at) or c.state
    local ok, err = deps.store.save(paths(c.cfg)[where], state)
    if not ok then
      obj.report(c, where == "flash" and "save" or "live", err)
    end
    return ok
  end

  function obj.persist(c)
    local ok = obj.save(c, "flash")
    if ok then
      obj.save(c, "live")
    end
    return ok
  end

  function obj.act(c, a, persisted)
    if a.type == "save" then
      return not dry and obj.persist(c)
    elseif a.type == "log" then
      if not dry then
        obj.emit(c, a.event)
      end
    elseif a.type == "enable" then
      if persisted and not dry then
        c.enable_result = deps.esim.enable(a.iccid)
      else
        if dry then
          obj.emit(c, { at = obj.now(), kind = "dry_run", iccid = a.iccid })
        end
        c.state = seed.unsent(c.state, a.seed_attempt)
      end
    elseif DONE[a.type] and not dry then
      persisted = persisted or obj.persist(c)
      if persisted then
        deps.remove(paths(c.cfg)[DONE[a.type]])
      end
    end
    return persisted
  end

  return obj
end

return M
