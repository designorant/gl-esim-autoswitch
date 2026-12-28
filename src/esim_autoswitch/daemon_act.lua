-- The daemon's side effects (daemon.lua): the event log, error reports, state saves and the actions the engine emits.
-- M.new(deps, paths) -> {now, emit, report, save, persist, act, veto}
--   deps: as daemon.new's. paths(cfg) -> daemon.paths(cfg).
--   now() -> epoch | nil (nil when deps.now raises).
--   emit(c, event)          appends to the event log; in a dry run collects it in c.dry_events instead.
--   report(c, what, msg)    logs an error event, at most once per ERROR_EVERY seconds for each `what`, and warns.
--   save(c, where) -> ok    saves c.state to "flash" or "live" (the live copy carries the card list). A flash save
--                           that succeeds clears c.undo: the undone switch is on flash.
--   persist(c) -> ok        flash, then the live copy (kept at least as new as flash while a long enable blocks).
--   veto(a, state, obs) -> reason | nil   dispatch.check of enable a under the settings as they are now (uciconf.load,
--                           not the tick's copy) and the tick's reading. nil: send it.
--   act(c, a, persisted, obs) -> persisted'   runs one action; persisted: a flash save succeeded earlier in this
--     tick; obs: the tick's reading. The dispatch protocol for an enable (dispatch.lua): the tick's save already put
--     the prepared switch, with its undo, on flash. Then the final check (veto), with no other I/O before the modem
--     call. A Seed Profile recovery first checks, saves its latch dispatching to flash (a failed save vetoes:
--     "save") and then runs the final check again: an edit that lands during that save still vetoes. A power cut
--     between the dispatching save and the undo save of such a veto spends the attempt (Rearm gives it back).
--     Then the enable, and only then the logs held for it (with_enable: outage, switch_start). On a veto the
--     switch is undone (dispatch.restore: no pending switch, fuse slot, outage timer, cooldown, save hold and way
--     back as before, the latch it set cleared), seed_cancel (a recovery) or switch_cancel is logged with the reason
--     after the undo, and c.undo is set until a flash save succeeds (daemon.step retries it every tick). No enable is sent
--     while c.undo is set. An enable whose prepared save failed is undone the same way (dispatch.restore, its held logs
--     dropped) and logged as a cancel with reason "save"; flash never held it, so no undo save is owed. A dry run
--     writes dry_run instead of the held logs and clears the switch (seed.unsent).

local card = require("esim_autoswitch.card")
local seed = require("esim_autoswitch.seed")
local dispatch = require("esim_autoswitch.dispatch")

local M = {}

M.ERROR_EVERY = 600

-- The request files an action deletes once the tick's state is on flash.
local DONE = { adjust_done = "adjust", rearm_done = "rearm" }

local function veto(uciconf, a, state, obs)
  local ok, raw, err = pcall(uciconf.load)
  if not ok then
    return "unreadable"
  end
  return dispatch.check(raw, err, a, state, obs)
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
      c.undo = nil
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

  function obj.veto(a, state, obs)
    return veto(deps.uciconf, a, state, obs)
  end

  local function emit_all(c, events)
    for _, e in ipairs(events or {}) do
      obj.emit(c, e)
    end
  end

  -- An enable not sent: undo first, then log.
  local function undo(c, a, why)
    c.state = dispatch.restore(c.state)
    obj.emit(c, { at = obj.now(), kind = a.seed_attempt ~= nil and "seed_cancel" or "switch_cancel",
      iccid = a.iccid, reason = why })
  end

  -- The final veto: undo, log, then try to put the undo on flash (the prepared switch is there).
  local function cancel(c, a, why)
    undo(c, a, why)
    c.undo = true
    obj.persist(c)
  end

  -- Final check (recovery: then the dispatching save and the final check again), enable, then the held logs.
  -- A veto undoes the prepared state: the dispatching copy no longer holds the undo.
  local function send(c, a, obs)
    local prepared = c.state
    local why = obj.veto(a, prepared, obs)
    if why == nil and a.seed_attempt ~= nil then
      c.state = dispatch.dispatching(prepared)
      why = not obj.save(c, "flash") and "save" or obj.veto(a, prepared, obs)
    end
    if why then
      c.state = prepared
      return cancel(c, a, why)
    end
    c.state = dispatch.sent(c.state, a.seed_attempt) -- in memory only: no I/O before the modem call
    c.enable_result = deps.esim.enable(a.iccid)
    emit_all(c, c.held)
  end

  function obj.act(c, a, persisted, obs)
    if a.type == "save" then
      return not dry and obj.persist(c)
    elseif a.type == "log" and a.with_enable then
      c.held = c.held or {}
      c.held[#c.held + 1] = a.event -- outage, switch_start: logged with their enable
    elseif a.type == "log" then
      if not dry then
        obj.emit(c, a.event)
      end
    elseif a.type == "enable" then
      if dry then
        obj.emit(c, { at = obj.now(), kind = "dry_run", iccid = a.iccid })
        c.state = seed.unsent(c.state, a.seed_attempt)
      elseif persisted and c.undo == nil then
        send(c, a, obs)
      else
        undo(c, a, "save") -- the prepared save failed: nothing was sent
      end
      c.held = nil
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
