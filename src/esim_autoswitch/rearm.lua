-- The owner's rearm of setup-profile recovery (seed.lua), for the CLI (`rearm`) and the admin page (rearm_seed).
-- Neither writes the daemon's state: both leave a request file, <state_dir>/rearm.json = {"at": <epoch>}, that the
-- running daemon applies on its next tick (seed.rearm) and then deletes. The file is created exclusively
-- (p.create_file: fails when it exists), so a second request never overwrites a waiting one.
-- request(p, a) -> {ok = true} | {ok = false, errors}. p: app.lua's primitives plus create_file(path, data) -> true |
--   false, err, exists. a: app.adapters(p). Refused while the service is stopped (a request would wait to surprise
--   the owner later), while a switch is pending, when recovery is not stopped, or while a request waits.

local app = require("esim_autoswitch.app")
local daemon = require("esim_autoswitch.daemon")
local card = require("esim_autoswitch.card")
local state_mod = require("esim_autoswitch.state")
local util = require("esim_autoswitch.util")

local M = {}

local function fail(text)
  return { ok = false, errors = { text } }
end

function M.request(p, a)
  local cfg = app.config(a)
  local paths, now = daemon.paths(cfg), p.now()
  local live = a.store.load({ paths.live })
  if not card.running(live, now, cfg.tick_s) then
    return fail("the service is not running, so it cannot rearm; start it and try again")
  end
  local s = state_mod.normalize(card.strip(a.store.load({ paths.live, paths.flash })))
  if s.switch ~= nil then
    return fail("a switch is in progress; try again when it ends")
  end
  if s.seed.recovery_used == nil then
    return fail("setup-profile recovery is not stopped: there is nothing to rearm")
  end
  local text = p.json.encode({ at = now })
  if not text then
    return fail("the request could not be encoded")
  end
  local ok, err, exists = p.create_file(paths.rearm, text)
  if exists then
    return fail("a rearm request is already waiting; it is applied within one check")
  end
  if not ok then
    return fail("the request could not be saved: " .. util.mask(tostring(err)))
  end
  return { ok = true }
end

return M
