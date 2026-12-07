-- The owner's rearm of setup-profile recovery (seed.lua). One code path: the CLI (`esim-autoswitchd rearm`) writes
-- the request, and the admin page (rearm_seed) runs that CLI. Neither writes the daemon's state: the request file,
-- <state_dir>/rearm.json = {"id", "attempt_id", "at"}, is applied by the running daemon on its next tick
-- (seed.rearm) and then deleted.
-- request(p, a, attempt_id) -> {ok = true} | {ok = false, errors}
--   p: app.lua's primitives plus random_id() -> a fresh util.valid_token | nil, and link(src, dst) -> true |
--   false, err, exists (a hard link; exists: dst was there). a: app.adapters(p). attempt_id: the latch the owner saw
--   (get_status.seed.attempt_id, "legacy" for a latch saved before ids existed); nil: the current one (the CLI
--   without --attempt: an owner at a shell has read the status). Refused, in this order: an invalid attempt_id; the
--   stop flag is set (the service is stopping); a switch is pending (an enable blocks the daemon for longer than the
--   live copy stays fresh, so this comes before the next); the service is not running (a request would wait to
--   surprise the owner later); no latch; a latch other than attempt_id; a request already waiting.
--   The request is written whole to a private temp file in state_dir (rearm.json.<id>.tmp), then published by a
--   hard link, which never replaces a waiting request, and the temp file is removed on every path. Temps that a
--   killed CLI left are removed first (scavenge.rearm_temps, with p.list and p.mtime when the CLI has them).
-- COMMAND(id) -> the CLI command line for the admin page (id must pass util.valid_token).
-- ask(p, params) -> {ok = true} | {ok = false, errors}: the admin page's rearm_seed. params.attempt_id must pass
--   util.valid_token; then p.run_cli(COMMAND(id), TIMEOUT_S) -> {rc, out} (5 s: a stalled CLI blocks the nginx
--   worker that waits for it no longer than that) (io/exec.lua's run) and the CLI's one
--   JSON line maps to the answer: rc 0 with ok = true is ok; rc 1 with ok = false carries its errors (masked);
--   anything else is "the rearm command did not answer". Nothing here needs nixio.

local app = require("esim_autoswitch.app")
local daemon = require("esim_autoswitch.daemon")
local card = require("esim_autoswitch.card")
local state_mod = require("esim_autoswitch.state")
local latch = require("esim_autoswitch.latch")
local util = require("esim_autoswitch.util")
local exec = require("esim_autoswitch.io.exec")
local scavenge = require("esim_autoswitch.scavenge")

local M = {}

M.BIN = "/usr/sbin/esim-autoswitchd"
M.TIMEOUT_S = 5

local function fail(text)
  return { ok = false, errors = { text } }
end

-- Why the request cannot be made, or nil and the attempt id it names.
local function check(p, a, attempt_id, paths, cfg, now)
  if attempt_id ~= nil and not util.valid_token(attempt_id) then
    return "attempt_id is missing or not valid"
  end
  if p.read_file(paths.stop) ~= nil then
    return "the service is stopping, so it cannot rearm; start it and try again"
  end
  local s = state_mod.normalize(card.strip(a.store.load({ paths.live, paths.flash })))
  if s.switch ~= nil then
    return "a switch is in progress; try again when it ends"
  end
  if not card.running(a.store.load({ paths.live }), now, cfg.tick_s) then
    return "the service is not running, so it cannot rearm; start it and try again"
  end
  local used = s.seed.recovery_used
  if not latch.used(s.seed) then
    return "Seed Profile recovery is not stopped: there is nothing to rearm"
  end
  if attempt_id ~= nil and attempt_id ~= used.attempt_id then
    return "the recovery attempt has changed since it was shown; check the status and try again"
  end
  return nil, used.attempt_id
end

function M.request(p, a, attempt_id)
  local cfg = app.config(a)
  local paths, now = daemon.paths(cfg), p.now()
  scavenge.rearm_temps({ list = p.list, mtime = p.mtime, remove = p.remove }, cfg.state_dir, now)
  local why, attempt = check(p, a, attempt_id, paths, cfg, now)
  if why then
    return fail(why)
  end
  local okid, id = pcall(p.random_id)
  if not okid or not util.valid_token(id) then
    return fail("no random request id is available")
  end
  local text = p.json.encode({ id = id, attempt_id = attempt, at = now })
  if not text then
    return fail("the request could not be encoded")
  end
  local tmp = paths.rearm .. "." .. id .. ".tmp"
  local wrote, werr = p.write_file(tmp, text)
  local linked, lerr, exists = false, werr, false
  if wrote then
    linked, lerr, exists = p.link(tmp, paths.rearm)
  end
  pcall(p.remove, tmp)
  if exists then
    return fail("a rearm request is already waiting; it is applied within one check")
  end
  if not linked then
    return fail("the request could not be saved: " .. util.mask(tostring(lerr)))
  end
  return { ok = true }
end

function M.COMMAND(id)
  return M.BIN .. " rearm --attempt " .. exec.shquote(id)
end

-- The CLI's answer line: the last line of out that decodes to an object.
local function answer(json, out)
  local v = nil
  for line in tostring(out):gmatch("[^\n]+") do
    local d = json.decode(line)
    v = type(d) == "table" and d or v
  end
  return v
end

function M.ask(p, params)
  local id = type(params) == "table" and params.attempt_id or nil
  if not util.valid_token(id) then
    return fail("attempt_id is missing or not valid")
  end
  local okrun, res = pcall(p.run_cli, M.COMMAND(id), M.TIMEOUT_S)
  local v = okrun and type(res) == "table" and answer(p.json, res.out) or nil
  if v and res.rc == 0 and v.ok == true then
    return { ok = true }
  end
  if v and res.rc == 1 and v.ok == false and type(v.errors) == "table" and #v.errors > 0 then
    local errors = {}
    for i, e in ipairs(v.errors) do
      errors[i] = util.mask(tostring(e))
    end
    return { ok = false, errors = errors }
  end
  return fail("the rearm command did not answer; see `esim-autoswitchd log`")
end

return M
