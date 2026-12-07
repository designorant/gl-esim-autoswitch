-- The admin page's rearm_seed (F4): a strict attempt_id, one fixed CLI command, its answer mapped to {ok, errors}.
local cli = require("esim_autoswitch.cli")
local panel = require("esim_autoswitch.panel")
local rearm = require("esim_autoswitch.rearm")
local plainfile = require("esim_autoswitch.io.plainfile")
local F = require("io_fixtures")
local C = require("cli_fixtures")
local P = require("panel_fixtures")

local T0, LIVE, REARM = C.T0, C.LIVE, C.REARM
local USED = { seed = F.SEED, target = F.A, at = T0 - 600, attempt_id = "1800000000.1" }

-- The page's primitives with a fake run_cli answering rc and out; runs lists the command lines.
local function page(rc, out)
  local p = P.router({})
  local runs = {}
  p.run_cli = function(cmd, timeout)
    runs[#runs + 1] = { cmd, timeout }
    return { rc = rc, out = out }
  end
  return p, runs
end

return {
  ["a missing or invalid attempt_id is refused and runs nothing"] = function(t)
    for _, params in ipairs({ {}, { attempt_id = 7 }, { attempt_id = "a'b" }, { attempt_id = "a b" },
      { attempt_id = "-x" }, { attempt_id = "a;reboot" }, { attempt_id = ("1"):rep(41) }, { attempt_id = "" } }) do
      local p, runs = page(0, '{"ok":true}')
      local res = panel.rearm_seed(p, params)
      t.eq(res.ok, false)
      t.ok(res.errors[1]:find("attempt_id"), res.errors[1])
      t.eq(#runs, 0)
    end
    local p, runs = page(0, '{"ok":true}')
    t.eq(panel.rearm_seed(p, nil).ok, false)
    t.eq(#runs, 0)
  end,

  ["a valid id runs exactly the CLI with --attempt and that id, with a timeout"] = function(t)
    local p, runs = page(0, '{"ok":true}\n')
    t.eq(panel.rearm_seed(p, { attempt_id = "1800000000.1" }), { ok = true })
    t.eq(runs, { { "/usr/sbin/esim-autoswitchd rearm --attempt '1800000000.1'", rearm.TIMEOUT_S } })
    p, runs = page(0, '{"ok":true}')
    panel.rearm_seed(p, { attempt_id = "legacy" })
    t.eq(runs[1][1], "/usr/sbin/esim-autoswitchd rearm --attempt 'legacy'")
  end,

  ["the CLI's answer maps to {ok, errors}; anything else is an error"] = function(t)
    local p = page(1, '{"ok":false,"errors":["a switch is in progress; ' .. F.A .. '"]}')
    local res = panel.rearm_seed(p, { attempt_id = "a1" })
    t.eq(res.ok, false)
    t.eq(res.errors[1], "a switch is in progress; ..." .. F.A:sub(-4), "masked")
    for _, r in ipairs({ { nil, "" }, { 0, "garbage" }, { 1, '{"ok":true}' }, { 0, '{"ok":false,"errors":["x"]}' },
      { 1, '{"ok":false}' }, { 137, "" } }) do
      res = panel.rearm_seed(page(r[1], r[2]), { attempt_id = "a1" })
      t.eq(res.ok, false)
      t.ok(res.errors[1]:find("did not answer"), tostring(r[1]) .. " " .. r[2])
    end
    local boom = P.router({})
    boom.run_cli = function() error("popen failed") end
    t.ok(panel.rearm_seed(boom, { attempt_id = "a1" }).errors[1]:find("did not answer"))
  end,

  ["one path: the page's command, run by the CLI, writes the request for the attempt it named"] = function(t)
    local cp, out, _, fs = C.router({ [LIVE] = C.state({ saved_at = T0 - 10, seed = { recovery_used = USED } }) })
    local p = P.router({})
    p.run_cli = function(cmd)
      local id = cmd:match("^/usr/sbin/esim%-autoswitchd rearm %-%-attempt '([^']*)'$")
      local code = cli.main({ "rearm", "--attempt", id }, cp)
      return { rc = code, out = table.concat(out, "\n") .. "\n" }
    end
    t.eq(panel.rearm_seed(p, { attempt_id = USED.attempt_id }), { ok = true })
    t.eq(F.json.decode(fs.files[REARM]).attempt_id, USED.attempt_id)
    local res = panel.rearm_seed(p, { attempt_id = USED.attempt_id })
    t.ok(res.errors[1]:find("already waiting"), res.errors[1])
  end,

  ["plainfile.random_id reads an exact byte count from /dev/urandom and hex-encodes it"] = function(t)
    local asked = {}
    local function open(bytes)
      return function(path, mode)
        asked[#asked + 1] = { path, mode }
        return { read = function(_, n) asked[#asked + 1] = n return bytes end, close = function() end }
      end
    end
    t.eq(plainfile.random_id(open(("\0\255"):rep(6))), ("00ff"):rep(6))
    t.eq(asked, { { "/dev/urandom", "rb" }, 12 })
    t.eq(plainfile.random_id(open("short")), nil)
    t.eq(plainfile.random_id(function() return nil end), nil)
    t.eq(plainfile.random_id(function() error("no device") end), nil)
  end,
}
