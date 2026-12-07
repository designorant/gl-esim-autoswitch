-- Abandoned rearm temp files (rearm.json.<id>.tmp, left by a CLI killed before it removed its own): removed at
-- daemon start and on every rearm once older than 60 s; a younger one may still be written, so it stays.
local scavenge = require("esim_autoswitch.scavenge")
local rearm = require("esim_autoswitch.rearm")
local app = require("esim_autoswitch.app")
local nixfile = require("esim_autoswitch.io.nixfile")
local F = require("io_fixtures")
local C = require("cli_fixtures")
local D = require("daemon_fixtures")

local DIR = "/etc/esim_autoswitch"
local T0 = C.T0
local OLD, YOUNG = DIR .. "/rearm.json.aaaa1111.tmp", DIR .. "/rearm.json.bbbb2222.tmp"

-- A fake fs holding the two temps (OLD 61 s old, YOUNG 59 s) and files the scavenger must never touch.
local function fs_with(over)
  local fs = F.fs({ [OLD] = "{", [YOUNG] = "{", [DIR .. "/rearm.json"] = "{}", [DIR .. "/state.json"] = "{}",
    [DIR .. "/adjust.json.x.tmp"] = "{}", [DIR .. "/rearm.json.no mtime.tmp"] = "{}",
    [DIR .. "/rearm.json.cccc3333.tmp"] = "{", [DIR .. "/rearm.json.dddd4444.tmp"] = "{" })
  fs.mtimes[OLD], fs.mtimes[YOUNG] = T0 - 61, T0 - 59
  fs.mtimes[DIR .. "/rearm.json"], fs.mtimes[DIR .. "/state.json"] = T0 - 9999, T0 - 9999
  fs.mtimes[DIR .. "/adjust.json.x.tmp"], fs.mtimes[DIR .. "/rearm.json.no mtime.tmp"] = T0 - 9999, T0 - 9999
  fs.mtimes[DIR .. "/rearm.json.dddd4444.tmp"] = T0 + 600 -- in the future: left alone
  for k, v in pairs(over or {}) do
    fs.mtimes[k] = v
  end
  return fs
end

return {
  ["scavenge: removes only rearm temps older than 60 s; young, unknown-age and other files stay"] = function(t)
    local fs = fs_with()
    t.eq(scavenge.rearm_temps(fs, DIR, T0), 1)
    t.eq(fs.log, { "remove:" .. OLD })
    t.ok(fs.files[YOUNG] ~= nil and fs.files[DIR .. "/rearm.json.cccc3333.tmp"] ~= nil, "young and no mtime stay")
    t.ok(fs.files[DIR .. "/rearm.json"] ~= nil and fs.files[DIR .. "/adjust.json.x.tmp"] ~= nil)
    t.ok(fs.files[DIR .. "/rearm.json.no mtime.tmp"] ~= nil, "a name that is not a request id stays")
  end,

  ["scavenge: a directory that cannot be listed, or no clock, removes nothing and raises nothing"] = function(t)
    local fs = F.fs({ [OLD] = "{" }, { list = true })
    fs.mtimes[OLD] = T0 - 999
    t.eq(scavenge.rearm_temps(fs, DIR, T0), 0)
    fs = fs_with()
    t.eq(scavenge.rearm_temps(fs, DIR, nil), 0)
    t.eq(scavenge.rearm_temps({ remove = fs.remove }, DIR, T0), 0, "no list or mtime primitive")
    t.eq(fs.log, {})
  end,

  ["rearm: the CLI request scavenges abandoned temps first"] = function(t)
    local fs = fs_with()
    local p = C.router({})
    p.list, p.mtime, p.remove = fs.list, fs.mtime, fs.remove
    rearm.request(p, app.adapters(p), nil)
    t.eq(fs.files[OLD], nil)
    t.ok(fs.files[YOUNG] ~= nil)
  end,

  ["daemon start scavenges abandoned temps; a dry run does not"] = function(t)
    for _, dry in ipairs({ false, true }) do
      local fs = fs_with()
      local h = D.harness({ dry_run = dry, list_dir = fs.list, file_mtime = fs.mtime, remove = fs.remove,
        start_at = T0 })
      h.clock = T0
      h.d.start()
      t.eq(fs.files[OLD] == nil, not dry, dry and "dry run" or "start")
      t.ok(fs.files[YOUNG] ~= nil)
    end
  end,

  ["nixfile.list returns the names in a directory, nil and the error when it cannot be opened"] = function(t)
    local n = { fs = { dir = function(path)
      if path ~= DIR then
        return nil, 2, "No such file or directory"
      end
      local names, i = { "rearm.json", "state.json" }, 0
      return function()
        i = i + 1
        return names[i]
      end
    end } }
    local x = nixfile.new({ nixio = n })
    t.eq(x.list(DIR), { "rearm.json", "state.json" })
    local names, err = x.list("/nope")
    t.eq(names, nil)
    t.ok(tostring(err):find("No such file"), err)
  end,

  ["the admin page's rearm command waits at most 5 s"] = function(t)
    t.eq(rearm.TIMEOUT_S, 5)
  end,
}
