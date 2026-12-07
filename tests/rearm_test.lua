-- Rearming setup-profile recovery from the CLI and the admin page (S4): a request file, created exclusively.
local cli = require("esim_autoswitch.cli")
local panel = require("esim_autoswitch.panel")
local plainfile = require("esim_autoswitch.io.plainfile")
local F = require("io_fixtures")
local C = require("cli_fixtures")
local P = require("panel_fixtures")

local T0, LIVE, REARM = C.T0, C.LIVE, C.REARM
local USED = { seed = F.SEED, target = F.A, at = T0 - 600 }

-- A running daemon's live copy with the latch set; over replaces top-level keys.
local function live(over)
  local o = { saved_at = T0 - 10, seed = { recovery_used = USED } }
  for k, v in pairs(over or {}) do
    o[k] = v
  end
  return C.state(o)
end

return {
  ["rearm_seed leaves {at} in rearm.json for the daemon and writes no state"] = function(t)
    local p, _, fs = P.router({ [LIVE] = live() })
    local before = fs.files[LIVE]
    t.eq(panel.rearm_seed(p), { ok = true })
    t.eq(F.json.decode(fs.files[REARM]), { at = T0 })
    t.eq(fs.files[LIVE], before)
  end,

  ["a second request never overwrites a waiting one"] = function(t)
    local p, _, fs = P.router({ [LIVE] = live(), [REARM] = '{"at":1}' })
    local res = panel.rearm_seed(p)
    t.eq(res.ok, false)
    t.ok(res.errors[1]:find("already waiting"), res.errors[1])
    t.eq(fs.files[REARM], '{"at":1}')
  end,

  ["rearm is refused while a switch is pending"] = function(t)
    local p, _, fs = P.router({ [LIVE] = live({ switch = { from = F.SEED, to = F.A, started_at = T0 - 5 } }) })
    local res = panel.rearm_seed(p)
    t.eq(res.ok, false)
    t.ok(res.errors[1]:find("switch is in progress"), res.errors[1])
    t.eq(fs.files[REARM], nil)
  end,

  ["rearm is refused with nothing to rearm, or with the service stopped"] = function(t)
    local p, _, fs = P.router({ [LIVE] = live({ seed = {} }) })
    t.ok(panel.rearm_seed(p).errors[1]:find("nothing to rearm"))
    p, _, fs = P.router({ [LIVE] = live({ saved_at = T0 - 91 }) })
    t.ok(panel.rearm_seed(p).errors[1]:find("not running"))
    t.eq(fs.files[REARM], nil)
  end,

  ["the CLI rearm uses the same request; refused exits 1"] = function(t)
    local p, out, _, fs = C.router({ [LIVE] = live() })
    t.eq(cli.main({ "rearm" }, p), 0)
    t.ok(out[1]:find("Rearm requested"), out[1])
    t.eq(F.json.decode(fs.files[REARM]), { at = T0 })
    t.eq(p.locks, 0, "no instance lock: the daemon applies it")
    local p2, _, _, _, err = C.router({ [LIVE] = live({ switch = { from = F.SEED, to = F.A, started_at = T0 } }) })
    t.eq(cli.main({ "rearm" }, p2), 1)
    t.ok(err[1]:find("switch is in progress"), err[1])
    t.eq(cli.main({ "rearm", "x" }, p2), 2)
  end,

  ["plainfile.create_file creates once and reports an existing file"] = function(t)
    local path = os.tmpname()
    os.remove(path)
    t.eq(plainfile.create_file(path, "{}"), true)
    local ok, _, exists = plainfile.create_file(path, "other")
    t.eq({ ok, exists }, { false, true })
    local f = io.open(path, "rb")
    t.eq(f:read("*a"), "{}")
    f:close()
    os.remove(path)
  end,
}
