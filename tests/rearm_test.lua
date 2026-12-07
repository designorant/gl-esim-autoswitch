-- Rearming setup-profile recovery (F4): the CLI writes the request {id, attempt_id, at} whole to a temp file and
-- publishes it by a hard link; the admin page runs that CLI with the attempt id it showed.
-- Ruling F4 flips S4's "rearm_seed leaves {at} in rearm.json" (the request is now {id, attempt_id, at}, written by
-- the CLI) and drops plainfile.create_file (publishing is a link); the panel-level refusal tests moved to the
-- request the CLI makes, with their assertions kept.
local cli = require("esim_autoswitch.cli")
local app = require("esim_autoswitch.app")
local rearm = require("esim_autoswitch.rearm")
local F = require("io_fixtures")
local C = require("cli_fixtures")

local T0, LIVE, REARM, STOP = C.T0, C.LIVE, C.REARM, C.STOP
local ID = "00ff00ff00ff00ff00ff00ff"
local TMP = REARM .. "." .. ID .. ".tmp"
local USED = { seed = F.SEED, target = F.A, at = T0 - 600, attempt_id = "1800000000.1" }

-- A running daemon's live copy with the latch set; over replaces top-level keys.
local function live(over)
  local o = { saved_at = T0 - 10, seed = { recovery_used = USED } }
  for k, v in pairs(over or {}) do
    o[k] = v
  end
  return C.state(o)
end

local function request(files, attempt_id, o)
  local p, _, _, fs = C.router(files, nil, o)
  return rearm.request(p, app.adapters(p), attempt_id), fs
end

return {
  ["the CLI leaves {id, attempt_id, at} in rearm.json by a link from a temp file it removes, and writes no state"] =
    function(t)
      local p, out, _, fs = C.router({ [LIVE] = live() })
      local before = fs.files[LIVE]
      t.eq(cli.main({ "rearm" }, p), 0)
      t.ok(out[1]:find("Rearm requested"), out[1])
      t.eq(F.json.decode(fs.files[REARM]), { id = ID, attempt_id = USED.attempt_id, at = T0 })
      t.eq(fs.log, { "write:" .. TMP, "link:" .. REARM, "remove:" .. TMP })
      t.eq(fs.files[TMP], nil)
      t.eq(fs.files[LIVE], before)
      t.eq(p.locks, 0, "no instance lock: the daemon applies it")
    end,

  ["a second request never overwrites a waiting one, and leaves no temp file"] = function(t)
    local res, fs = request({ [LIVE] = live(), [REARM] = '{"at":1}' }, USED.attempt_id)
    t.eq(res.ok, false)
    t.ok(res.errors[1]:find("already waiting"), res.errors[1])
    t.eq(fs.files[REARM], '{"at":1}')
    t.eq(fs.files[TMP], nil)
  end,

  ["a failed temp write or link reports and leaves no temp file"] = function(t)
    for _, op in ipairs({ "write", "link" }) do
      local res, fs = request({ [LIVE] = live() }, nil, { fail = { [op] = true } })
      t.ok(res.errors[1]:find("could not be saved"), op)
      t.eq({ fs.files[TMP], fs.files[REARM] }, { nil, nil }, op)
    end
  end,

  ["rearm is refused while a switch is pending, even when the live copy is no longer fresh"] = function(t)
    local sw = { from = F.SEED, to = F.A, started_at = T0 - 5 }
    local res, fs = request({ [LIVE] = live({ switch = sw }) })
    t.ok(res.errors[1]:find("switch is in progress"), res.errors[1])
    t.eq(fs.files[REARM], nil)
    res = request({ [LIVE] = live({ switch = sw, saved_at = T0 - 100 }) })
    t.ok(res.errors[1]:find("switch is in progress"), "an enable blocks longer than the freshness window")
  end,

  ["rearm is refused with nothing to rearm, or with the service stopped or stopping"] = function(t)
    t.ok(request({ [LIVE] = live({ seed = {} }) }).errors[1]:find("nothing to rearm"))
    local res, fs = request({ [LIVE] = live({ saved_at = T0 - 91 }) })
    t.ok(res.errors[1]:find("not running"))
    t.eq(fs.files[REARM], nil)
    res, fs = request({ [LIVE] = live(), [STOP] = "" })
    t.ok(res.errors[1]:find("stopping"), res.errors[1])
    t.eq(fs.files[REARM], nil)
  end,

  ["a request for another attempt, or an invalid attempt id, is refused"] = function(t)
    local res, fs = request({ [LIVE] = live() }, "1800000000.0")
    t.ok(res.errors[1]:find("attempt has changed"), res.errors[1])
    t.eq(fs.files[REARM], nil)
    t.ok(request({ [LIVE] = live() }, "a b").errors[1]:find("not valid"))
    t.ok(request({ [LIVE] = live() }, USED.attempt_id).ok, "the attempt shown")
  end,

  ["no random id: refused, nothing written"] = function(t)
    local p, _, _, fs = C.router({ [LIVE] = live() })
    p.random_id = function() return "../x" end
    t.ok(rearm.request(p, app.adapters(p)).errors[1]:find("random"))
    t.eq(fs.log, {})
  end,

  ["the CLI: refused exits 1; --attempt prints one JSON line; bad arguments exit 2"] = function(t)
    local p2, _, _, _, err = C.router({ [LIVE] = live({ switch = { from = F.SEED, to = F.A, started_at = T0 } }) })
    t.eq(cli.main({ "rearm" }, p2), 1)
    t.ok(err[1]:find("switch is in progress"), err[1])
    t.eq(cli.main({ "rearm", "x" }, p2), 2)
    t.eq(cli.main({ "rearm", "--attempt" }, p2), 2)
    t.eq(cli.main({ "rearm", "--attempt", "a", "b" }, p2), 2)
    local p, out, _, fs = C.router({ [LIVE] = live() })
    t.eq(cli.main({ "rearm", "--attempt", "1800000000.0" }, p), 1)
    t.eq(F.json.decode(out[1]).ok, false)
    t.ok(F.json.decode(out[1]).errors[1]:find("attempt has changed"))
    t.eq(cli.main({ "rearm", "--attempt", USED.attempt_id }, p), 0)
    t.eq(F.json.decode(out[2]), { ok = true })
    t.eq(F.json.decode(fs.files[REARM]).attempt_id, USED.attempt_id)
  end,
}
