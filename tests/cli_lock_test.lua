-- cli: the single-instance lock (run, once, flush) and the flush command's live-to-flash copy.
local cli = require("esim_autoswitch.cli")
local F = require("io_fixtures")
local C = require("cli_fixtures")

local FLASH, LIVE, STOP = C.FLASH, C.LIVE, C.STOP

local function decoded(fs, path)
  return fs.files[path] and F.json.decode(fs.files[path]) or nil
end

local function copy(files)
  local out = {}
  for k, v in pairs(files) do
    out[k] = v
  end
  return out
end

return {
  ["run, once and the default command exit 3 when another process holds the lock"] = function(t)
    for _, argv in ipairs({ {}, { "run" }, { "once" }, { "flush" } }) do
      local files = { [STOP] = "", [LIVE] = C.state({ saved_at = C.T0 }) }
      local before = copy(files)
      local p, out, calls, fs, err = C.router(files, nil, { lock = false })
      local name = argv[1] or "(none)"
      t.eq(cli.main(argv, p), 3, name)
      t.eq(err, { "esim-autoswitchd: already running" }, name)
      t.eq(out, {}, name)
      t.eq(calls, {}, name .. ": nothing observed")
      t.eq(fs.files, before, name .. ": nothing written")
    end
  end,

  ["run with the lock runs until the stop file; the default command is run"] = function(t)
    for _, argv in ipairs({ {}, { "run" } }) do
      local p = C.router({ [STOP] = "" })
      t.eq(cli.main(argv, p), 0)
      t.eq(p.locks, 1, "lock taken once")
    end
  end,

  ["a lock that cannot be opened exits 1 with the reason"] = function(t)
    local p, _, _, _, err = C.router({ [STOP] = "" })
    p.acquire_lock = function() return false, "cannot open /var/lock/esim_autoswitch.lock: No such file" end
    t.eq(cli.main({ "run" }, p), 1)
    t.eq(err, { "esim-autoswitchd: cannot open /var/lock/esim_autoswitch.lock: No such file" })
  end,

  ["status, log, discover and once --dry-run take no lock"] = function(t)
    for _, argv in ipairs({ { "status" }, { "log" }, { "discover" }, { "once", "--dry-run" } }) do
      local p = C.router(nil, nil, { lock = false })
      t.eq(cli.main(argv, p), 0, argv[1])
      t.eq(p.locks, 0, argv[1])
    end
  end,

  ["bad arguments exit 2 before the lock is tried"] = function(t)
    local p = C.router()
    t.eq(cli.main({ "flush", "now" }, p), 2)
    t.eq(cli.main({ "once", "--now" }, p), 2)
    t.eq(p.locks, 0)
  end,

  ["flush copies a newer live state to flash"] = function(t)
    local live = C.state({ saved_at = C.T0 - 10, switch = { from = "x", to = "y", started_at = 1 } })
    local p, _, _, fs = C.router({ [FLASH] = C.state({ saved_at = C.T0 - 100 }), [LIVE] = live })
    t.eq(cli.main({ "flush" }, p), 0)
    local flash = decoded(fs, FLASH)
    t.eq(flash.switch, { from = "x", to = "y", started_at = 1 })
    t.ok(flash.saved_at >= C.T0 - 10, "saved_at not older than the live copy")
    t.eq(fs.files[FLASH .. ".tmp"], nil, "written through the atomic store")
    t.eq(p.locks, 1)
  end,

  ["flush leaves the card list in the live copy: flash never holds it"] = function(t)
    local live = C.state({ saved_at = C.T0 - 10, card = { { iccid = F.A, class = 2, name = "A", active = true } },
      card_at = C.T0 - 10 })
    local p, _, _, fs = C.router({ [LIVE] = live })
    t.eq(cli.main({ "flush" }, p), 0)
    local flash = decoded(fs, FLASH)
    t.eq({ flash.card, flash.card_at }, { nil, nil })
    t.eq(decoded(fs, LIVE).card[1].name, "A")
  end,

  ["flush leaves flash alone when it is as new as the live copy, or there is no live copy"] = function(t)
    for _, files in ipairs({
      { [FLASH] = C.state({ saved_at = C.T0 }), [LIVE] = C.state({ saved_at = C.T0 - 5, active_iccid = F.B }) },
      { [FLASH] = C.state({ saved_at = C.T0 }), [LIVE] = C.state({ saved_at = C.T0, active_iccid = F.B }) },
      { [FLASH] = C.state({ saved_at = C.T0 }) },
      { [LIVE] = "not json" },
    }) do
      local before = copy(files)
      local p, _, _, fs = C.router(files)
      t.eq(cli.main({ "flush" }, p), 0)
      t.eq(fs.files, before)
    end
  end,

  ["flush on a saved_at tie writes the live copy's sent switch over flash's prepared one"] = function(t)
    local sw = { from = F.A, to = F.B, started_at = C.T0 - 30, bytes = 0, roaming_bytes = 0 }
    local prepared = { state = "prepared", undo = { outage_since = C.T0 - 900 } }
    for k, v in pairs(sw) do
      prepared[k] = v
    end
    local p, _, _, fs = C.router({ [FLASH] = C.state({ saved_at = C.T0 - 30, switch = prepared }),
      [LIVE] = C.state({ saved_at = C.T0 - 30, switch = sw }) })
    t.eq(cli.main({ "flush" }, p), 0)
    t.eq(decoded(fs, FLASH).switch, sw, "flash holds the sent switch")
  end,

  ["flush with no flash copy writes the live one"] = function(t)
    local p, _, _, fs = C.router({ [LIVE] = C.state({ active_iccid = F.B }) })
    t.eq(cli.main({ "flush" }, p), 0)
    t.eq(decoded(fs, FLASH).active_iccid, F.B)
  end,

  ["flush exits 1 when the write fails, and flash is unchanged"] = function(t)
    local flash = C.state({ saved_at = C.T0 - 100 })
    local p, _, _, fs, err = C.router({ [FLASH] = flash, [LIVE] = C.state({ saved_at = C.T0 }) }, nil,
      { fail = { write = true } })
    t.eq(cli.main({ "flush" }, p), 1)
    t.eq(fs.files[FLASH], flash)
    t.ok(err[1] and err[1]:find("^esim%-autoswitchd: flush: write failed"), tostring(err[1]))
  end,

  ["flush exits 1 when the state directory sync fails: the save is not durable"] = function(t)
    local p, _, _, _, err = C.router({ [FLASH] = C.state({ saved_at = C.T0 - 100 }),
      [LIVE] = C.state({ saved_at = C.T0 }) }, nil, { fail = { sync_dir = true } })
    t.eq(cli.main({ "flush" }, p), 1)
    t.ok(err[1] and err[1]:find("directory sync failed"), tostring(err[1]))
  end,
}
