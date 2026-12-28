-- F12: one version, from src/esim_autoswitch/version.lua, in get_status and `esim-autoswitchd version`.
local cli = require("esim_autoswitch.cli")
local panel = require("esim_autoswitch.panel")
local version = require("esim_autoswitch.version")
local C = require("cli_fixtures")
local P = require("panel_fixtures")

return {
  ["the version is MAJOR.MINOR.PATCH and get_status carries it"] = function(t)
    t.eq(version:match("^%d+%.%d+%.%d+$"), version)
    t.eq(panel.get_status(P.router({})).version, version)
  end,

  ["esim-autoswitchd version prints it; an argument is a usage error"] = function(t)
    local p, out = C.router({})
    t.eq(cli.main({ "version" }, p), 0)
    t.eq(out, { "esim-autoswitchd " .. version })
    t.eq(cli.main({ "version", "x" }, p), 2)
    t.eq(p.locks, 0)
  end,
}
