-- cli: each subcommand on a fixture router (fake shell, files and UCI cursor), ICCID masking and exit codes.
local cli = require("esim_autoswitch.cli")
local F = require("io_fixtures")

local T0 = 1800000000 -- 2027-01-15 08:00:00 UTC
local FLASH, LIVE = "/etc/esim_autoswitch/state.json", "/tmp/esim_autoswitch/state.json"
local EVENTS = "/etc/esim_autoswitch/events.log"

local CARD = '{"code":200,"data":{"profile_list":['
  .. '{"iccid":"' .. F.SEED .. '","class":1,"state":0,"sp_name":"Seed"},'
  .. '{"iccid":"' .. F.A .. '","class":2,"state":1,"nk_name":"Alpha"},'
  .. '{"iccid":"' .. F.B .. '","class":2,"state":0,"sp_name":"Beta\'s; x"}]}}'

local UCI = {
  main = { [".type"] = "main", [".index"] = 0 },
  a = { [".type"] = "profile", [".index"] = 1, iccid = F.A, name = "Alpha", total_gb = "10", roaming_gb = "4",
    next_reset = "2027-02-01", ["repeat"] = "monthly" },
  b = { [".type"] = "profile", [".index"] = 2, iccid = F.B }, -- unnamed: config uses the ICCID as its name
}

local function state(over)
  local s = {
    version = 1, saved_at = T0 - 60, active_iccid = F.A, switch_times = {},
    profiles = { [F.A] = { total = 1234567890, roaming = 500000000 }, [F.B] = { total = 0, roaming = 0,
      cooldown_until = T0 + 600 } },
    alerts = { exhausted = false, fuse = true, stock_cap = true, unmanaged = false },
  }
  for k, v in pairs(over or {}) do
    s[k] = v
  end
  return F.json.encode(s)
end

-- A fixture router. files: path -> content. Returns the prims, the printed lines, the run calls and the fs.
local function router(files, replies)
  local fs = F.fs(files or {})
  local run, calls = F.runner(replies or { { '"status"', { rc = 0, out = CARD } } })
  local out = {}
  local p = {
    run = run, read_file = fs.read_file, write_file = fs.write_file, rename = fs.rename, remove = fs.remove,
    json = F.json, now = function() return T0 end,
    date = function(fmt, t) return os.date("!" .. fmt, t) end,
    new_cursor = function()
      return { get_all = function() return UCI end, get = function() return nil end }
    end,
    sleep = function() end, warn = function() end,
    print = function(line) out[#out + 1] = line end,
  }
  return p, out, calls, fs
end

local function no_full_iccid(t, lines)
  for _, line in ipairs(lines) do
    for d in line:gmatch("%d+") do
      t.ok(#d < 12, "ICCID digits printed: " .. line)
    end
  end
end

local function find(lines, pattern)
  for i, line in ipairs(lines) do
    if line:find(pattern) then
      return line, i
    end
  end
  return nil
end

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

  ["status falls back to the flash copy and never prints a full ICCID"] = function(t)
    local p, out = router({ [FLASH] = state({ active_iccid = F.D }) })
    t.eq(cli.main({ "status" }, p), 0)
    t.ok(find(out, "^Active profile %.%.%.0044 is not in the config"), table.concat(out, "\n"))
    no_full_iccid(t, out)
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
    t.ok(not text:find(F.SEED), "the seed profile is left out")
    t.eq(select(2, text:gsub("config profile", "")), 2)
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
      "2027-01-15 08:00:24  switch_start  from=...0011  reason=total  to=...0022",
      "2027-01-15 08:00:25  switch_start  from=...0011  reason=total  to=...0022",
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

  ["once --dry-run prints the actions, sends no switch and writes no state"] = function(t)
    local over = state({ profiles = { [F.A] = { total = 10e9, roaming = 0 } }, alerts = {} })
    local p, out, calls, fs = router({ [FLASH] = over })
    t.eq(cli.main({ "once", "--dry-run" }, p), 0)
    t.eq(out[#out], '{"iccid":"' .. F.B .. '","type":"enable"}')
    t.ok(find(out, '"switch_start"'), table.concat(out, "\n"))
    for _, c in ipairs(calls) do
      t.ok(not c.cmd:find('"enable"'), "no enable request")
    end
    t.eq(fs.files[FLASH], over, "flash copy unchanged")
    t.eq(fs.files[LIVE], nil, "no live copy")
    t.ok(fs.files[EVENTS]:find('"dry_run"'), fs.files[EVENTS])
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
