-- The daemon's side effects (daemon.lua): the event log, error reports, state saves and the actions the engine emits.
-- M.new(deps, paths) -> {now, emit, report, save, persist, act, veto}
--   deps: as daemon.new's. paths(cfg) -> daemon.paths(cfg).
--   now() -> epoch | nil (nil when deps.now raises).
--   emit(c, event)          appends to the event log; in a dry run collects it in c.dry_events instead.
--   report(c, what, msg)    logs an error event, at most once per ERROR_EVERY seconds for each `what`, and warns.
--   save(c, where) -> ok    saves c.state to "flash" or "live" (the live copy carries the card list). A flash save
--                           that succeeds clears c.undo: the undone switch is on flash.
--   persist(c) -> ok        flash, then the live copy (kept at least as new as flash while a long enable blocks).
--   veto(a, state, obs) -> reason | nil   why the enable a may not be sent under the settings as they are now
--                           (uciconf.load, not the tick's copy): "unreadable" (they do not read: fails closed),
--                           "off" (a setup-profile attempt while switching or leave_seed is off) or "target" (a.iccid
--                           is not a profile policy.target_ok accepts for this state and reading). nil: send it.
--   act(c, a, persisted, obs) -> persisted'   runs one action; persisted: a flash save succeeded earlier in this
--     tick; obs: the tick's reading. An enable first asks veto: when it vetoes, the enable is not sent, the switch
--     is cancelled (seed.cancel: no pending switch, a setup-profile latch it set is not used up, the fuse slot is
--     given back), seed_cancel (a setup-profile attempt) or switch_cancel is logged with the reason and c.undo is
--     set until a flash save succeeds (daemon.step retries it every tick). No enable is sent while c.undo is set.
--     A log action with with_enable (switch_start) is held in c.held and logged just before its enable is sent
--     (or, as before, when a failed save leaves it unsent); a vetoed enable drops it. Sending marks a prepared
--     setup-profile latch used (latch.dispatched) first.

local card = require("esim_autoswitch.card")
local seed = require("esim_autoswitch.seed")
local latch = require("esim_autoswitch.latch")
local config = require("esim_autoswitch.config")
local policy = require("esim_autoswitch.policy")

local M = {}

M.ERROR_EVERY = 600

-- The request files an action deletes once the tick's state is on flash.
local DONE = { adjust_done = "adjust", rearm_done = "rearm" }

local function veto(uciconf, a, state, obs)
  local ok, raw, err = pcall(uciconf.load)
  if not ok or err ~= nil or type(raw) ~= "table" then
    return "unreadable"
  end
  local cfg = config.validate(raw)
  if a.seed_attempt ~= nil and not seed.on(cfg) then
    return "off"
  end
  if not policy.target_ok(cfg, state, obs, state.roaming, a.iccid) then
    return "target"
  end
  return nil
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

  function obj.act(c, a, persisted, obs)
    if a.type == "save" then
      return not dry and obj.persist(c)
    elseif a.type == "log" and a.with_enable then
      c.held = a.event -- switch_start: logged with its enable
    elseif a.type == "log" then
      if not dry then
        obj.emit(c, a.event)
      end
    elseif a.type == "enable" then
      local why = persisted and not dry and obj.veto(a, c.state, obs)
      if why then
        c.state = seed.cancel(c.state, a.seed_attempt)
        obj.emit(c, { at = obj.now(), kind = a.seed_attempt ~= nil and "seed_cancel" or "switch_cancel",
          iccid = a.iccid, reason = why })
        c.undo = true
        obj.persist(c)
      elseif persisted and not dry and c.undo == nil then
        c.state = latch.dispatched(c.state, a.seed_attempt) -- used from here: the enable is being sent
        if c.held then
          obj.emit(c, c.held)
        end
        c.enable_result = deps.esim.enable(a.iccid)
      else
        if dry or c.held then
          obj.emit(c, dry and { at = obj.now(), kind = "dry_run", iccid = a.iccid } or c.held)
        end
        c.state = seed.unsent(c.state, a.seed_attempt)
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
