-- cli: each subcommand on a fixture router (fake shell, files and UCI cursor), ICCID masking and exit codes.
local cli = require("esim_autoswitch.cli")
local F = require("io_fixtures")

local C = require("cli_fixtures")

local T0, FLASH, LIVE, EVENTS, CARD = C.T0, C.FLASH, C.LIVE, C.EVENTS, C.CARD
local state, router, find, no_full_iccid = C.state, C.router, C.find, C.no_long_digits

return {
  ["status: one row per profile in config order, GB with 2 decimals, flags, alerts"] = function(t)
    local p, out = router({ [LIVE] = state({ switch = { from = F.A, to = F.B, started_at = T0 - 30 } }) })
    t.eq(cli.main({ "status" }, p), 0)
    t.eq(out[1], "Switching: on")
    t.eq(out[2], "State saved: 2027-01-15 07:59:00")
    local a, b = find(out, "^Alpha"), find(out, "%.%.%.0022")
    t.ok(a and b, table.concat(out, "\n"))
    t.ok(a:find("%.%.%.0011") and a:find("1%.23 / 10%.00") and a:find("0%.50 / 4%.00"), a)
    t.ok(a:find("2027%-02%-01") and a:find("active$"), a)
    t.ok(b:find("0%.00 / none") and b:find("cooldown$"), b)
    t.ok(select(2, find(out, "^Alpha")) < select(2, find(out, "%.%.%.0022")), "config order")
    t.eq(find(out, "^Alerts"), "Alerts: fuse, stock_cap")
    t.eq(find(out, "^Pending"), "Pending switch: ...0011 -> ...0022, started 2027-01-15 07:59:30")
    no_full_iccid(t, out)
  end,

  ["status: the saving line under Switching, only while save_roaming is on"] = function(t)
    local p, out = router({ [LIVE] = state() })
    t.eq(cli.main({ "status" }, p), 0)
    t.eq(find(out, "^Saving"), nil)
    p, out = router({ [LIVE] = state() }, nil, { uci = { main = { [".type"] = "main", [".index"] = 0,
      save_roaming = "1" }, a = C.UCI.a } })
    t.eq(cli.main({ "status" }, p), 0)
    t.eq({ out[1], out[2] }, { "Switching: on", "Saving roaming data: on" })
  end,

  ["status and log show the card's current name; the config name only without a fresh card list"] = function(t)
    local list = { { iccid = F.A, class = 2, name = "Renamed", active = true } }
    local ev = '{"at":' .. T0 .. ',"kind":"switch_done","from":"' .. F.B .. '","to":"' .. F.A .. '","seconds":3}\n'
    local p, out = router({ [LIVE] = state({ card = list, card_at = T0 - 30 }), [EVENTS] = ev })
    t.eq(cli.main({ "status" }, p), 0)
    t.ok(find(out, "^Renamed") and not find(out, "^Alpha"), table.concat(out, "\n"))
    t.eq(cli.main({ "log" }, p), 0)
    t.eq(out[#out], "2027-01-15 08:00:00  Switched from ...0022 to Renamed in 3 s.")
    p, out = router({ [LIVE] = state({ card = list, card_at = T0 - 600 }) })
    t.eq(cli.main({ "status" }, p), 0)
    t.ok(find(out, "^Alpha"), table.concat(out, "\n"))
    no_full_iccid(t, out)
  end,

  ["status falls back to the flash copy and never prints a full ICCID"] = function(t)
    local p, out = router({ [FLASH] = state({ active_iccid = F.D }) })
    t.eq(cli.main({ "status" }, p), 0)
    t.ok(find(out, "^Active profile %.%.%.0044 is not in the config"), table.concat(out, "\n"))
    no_full_iccid(t, out)
  end,

  ["status with an unreadable config: no on/off line, the keeps-last-config note and the reason"] = function(t)
    local p, out = router(nil, nil, { uci = false })
    t.eq(cli.main({ "status" }, p), 0)
    t.eq(out[1], "config: unreadable (the running service keeps its last good config)")
    t.eq(find(out, "^Switching"), nil, table.concat(out, "\n"))
    t.eq(find(out, "switching off"), nil, table.concat(out, "\n"))
    t.eq(out[#out], "Config error: cannot read /etc/config/esim_autoswitch: no such package")
  end,

  ["status with no saved state"] = function(t)
    local p, out = router()
    t.eq(cli.main({ "status" }, p), 0)
    t.eq(out[2], "No state yet: the daemon has not saved one.")
    t.eq(find(out, "^Alerts"), "Alerts: none")
    no_full_iccid(t, out)
  end,

  ["discover lists class-2 profiles in card order with full ICCIDs"] = function(t)
    local p, out = router()
    t.eq(cli.main({ "discover" }, p), 0)
    t.ok(out[1]:find("^# Full ICCIDs"), out[1])
    local text = table.concat(out, "\n")
    t.ok(text:find("#\toption iccid '" .. F.SEED .. "'", 1, true), "the setup profile is listed commented out")
    t.ok(text:find("# The card's Seed Profile (Seed): not managed unless you add it.", 1, true), text)
    t.ok(not text:find("\n\toption iccid '" .. F.SEED, 1, true), "and never added as a live stanza")
    t.eq(select(2, ("\n" .. text):gsub("\nconfig profile", "")), 2)
    local ia, ib = text:find("option iccid '" .. F.A .. "'"), text:find("option iccid '" .. F.B .. "'")
    t.ok(ia and ib and ia < ib, text)
    t.ok(text:find("option name 'Alpha'") and text:find("option name 'Betas x'"), text)
    t.ok(text:find("\toption enabled '1'") and text:find("\t# option total_gb ''"), text)
  end,

  ["discover without an answer from the eSIM service exits 1"] = function(t)
    local p, out = router(nil, {})
    t.eq(cli.main({ "discover" }, p), 1)
    t.ok(out[1]:find("did not answer"), out[1])
  end,

  ["log prints the last n events, one line each, masked"] = function(t)
    local lines = {}
    for i = 1, 25 do
      lines[i] = F.json.encode({ at = T0 + i, kind = "switch_start", from = F.A, to = F.B, reason = "total" })
    end
    local p, out = router({ [EVENTS] = table.concat(lines, "\n") .. "\n" })
    t.eq(cli.main({ "log", "2" }, p), 0)
    t.eq(out, {
      "2027-01-15 08:00:24  Switching from Alpha to ...0022: its data limit is reached.",
      "2027-01-15 08:00:25  Switching from Alpha to ...0022: its data limit is reached.",
    })
    local p2, out2 = router({ [EVENTS] = table.concat(lines, "\n") .. "\n" })
    cli.main({ "log" }, p2)
    t.eq(#out2, 20, "default 20")
  end,

  ["log with a bad count or no events"] = function(t)
    local p, out = router()
    t.eq(cli.main({ "log", "x" }, p), 2)
    t.eq(cli.main({ "log", "0" }, p), 2)
    out[#out + 1] = "--"
    t.eq(cli.main({ "log" }, p), 0)
    t.eq(out[#out], "No events yet.")
  end,

  ["unknown subcommand prints usage and exits 2; help exits 0"] = function(t)
    local p, out = router()
    t.eq(cli.main({ "frobnicate" }, p), 2)
    t.ok(out[1]:find("^Usage"), out[1])
    t.eq(cli.main({ "status", "extra" }, p), 2)
    t.eq(cli.main({ "once", "--now" }, p), 2)
    t.eq(cli.main({ "--help" }, p), 0)
  end,

  ["once --dry-run prints the actions and events, sends no switch and writes nothing"] = function(t)
    local over = state({ profiles = { [F.A] = { total = 10e9, roaming = 0 } }, alerts = {} })
    local p, out, calls, fs = router({ [FLASH] = over, [C.ADJUST] = '{"id":"z","iccid":"bad"}' })
    local before = {}
    for k, v in pairs(fs.files) do
      before[k] = v
    end
    t.eq(cli.main({ "once", "--dry-run" }, p), 0)
    t.eq(fs.files, before, "no file written or removed")
    t.eq(out[#out], '{"iccid":"...' .. F.B:sub(-4) .. '","reason":"total","type":"enable"}', "ICCIDs masked")
    t.ok(find(out, '"switch_start"'), table.concat(out, "\n"))
    for _, c in ipairs(calls) do
      t.ok(not c.cmd:find('"enable"'), "no enable request")
    end
    t.ok(find(out, '^{"event":{.*"kind":"dry_run"'), table.concat(out, "\n"))
  end,

  ["once without --dry-run saves and sends the enable"] = function(t)
    local over = state({ profiles = { [F.A] = { total = 10e9, roaming = 0 } }, alerts = {} })
    local p, _, calls, fs = router({ [FLASH] = over }, {
      { '"status"', { rc = 0, out = CARD } }, { '"enable"', { rc = 0, out = '{"code":200}' } } })
    t.eq(cli.main({ "once" }, p), 0)
    local sent = false
    for _, c in ipairs(calls) do
      sent = sent or c.cmd:find('"enable","iccid":"' .. F.B) ~= nil
    end
    t.ok(sent, "enable sent for B")
    t.eq(F.json.decode(fs.files[FLASH]).switch.to, F.B)
    t.eq(F.json.decode(fs.files[LIVE]).switch.to, F.B)
  end,
}
