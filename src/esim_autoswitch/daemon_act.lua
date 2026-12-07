-- The daemon's side effects (daemon.lua): the event log, error reports, state saves and the actions the engine emits.
-- M.new(deps, paths) -> {now, emit, report, save, persist, act, seed_on}
--   deps: as daemon.new's. paths(cfg) -> daemon.paths(cfg).
--   now() -> epoch | nil (nil when deps.now raises).
--   emit(c, event)          appends to the event log; in a dry run collects it in c.dry_events instead.
--   report(c, what, msg)    logs an error event, at most once per ERROR_EVERY seconds for each `what`, and warns.
--   save(c, where) -> ok    saves c.state to "flash" or "live" (the live copy carries the card list). A flash save
--                           that succeeds clears c.seed_undo: the undone attempt is on flash.
--   persist(c) -> ok        flash, then the live copy (kept at least as new as flash while a long enable blocks).
--   seed_on() -> bool       whether the setup-profile rule is on in the settings as they are now (uciconf.load,
--                           not the tick's copy); unreadable settings count as off.
--   act(c, a, persisted) -> persisted'   runs one action; persisted: a flash save succeeded earlier in this tick.
--     A setup-profile enable (a.seed_attempt) first reads the settings again (seed_on): when switching or
--     leave_seed is now off, or the settings do not read, the enable is not sent, the attempt is cancelled
--     (seed.cancel: the latch is not used up and the fuse slot is given back), a seed_cancel event is logged and
--     c.seed_undo holds the attempt id until a flash save succeeds (daemon.step retries it every tick). No
--     enable is sent while c.seed_undo is set.

local card = require("esim_autoswitch.card")
local seed = require("esim_autoswitch.seed")
local config = require("esim_autoswitch.config")

local M = {}

M.ERROR_EVERY = 600

-- The request files an action deletes once the tick's state is on flash.
local DONE = { adjust_done = "adjust", rearm_done = "rearm" }

-- Whether the setup-profile rule is on in the settings as they are now. Unreadable settings count as off.
local function seed_still_on(uciconf)
  local ok, raw, err = pcall(uciconf.load)
  if not ok or err ~= nil or type(raw) ~= "table" then
    return false
  end
  return seed.on((config.validate(raw)))
end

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
    elseif where == "flash" then
      c.seed_undo = nil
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

  function obj.seed_on()
    return seed_still_on(deps.uciconf)
  end

  function obj.act(c, a, persisted)
    if a.type == "save" then
      return not dry and obj.persist(c)
    elseif a.type == "log" then
      if not dry then
        obj.emit(c, a.event)
      end
    elseif a.type == "enable" then
      if persisted and not dry and a.seed_attempt ~= nil and not seed_still_on(deps.uciconf) then
        c.state = seed.cancel(c.state, a.seed_attempt)
        obj.emit(c, { at = obj.now(), kind = "seed_cancel", iccid = a.iccid })
        c.seed_undo = a.seed_attempt
        obj.persist(c)
      elseif persisted and not dry and c.seed_undo == nil then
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
