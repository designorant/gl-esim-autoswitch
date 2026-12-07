-- Masking of long digit runs (status, log, config errors) and the next-reset column of status.
local cli = require("esim_autoswitch.cli")
local config = require("esim_autoswitch.config")
local view = require("esim_autoswitch.view")
local F = require("io_fixtures")
local C = require("cli_fixtures")

local LONG = "12345678901234567890123456789012" -- 32 digits, e.g. an EID pasted as an ICCID

local function uci(profiles)
  local u = { main = { [".type"] = "main", [".index"] = 0 } }
  for i, p in ipairs(profiles) do
    p[".type"], p[".index"] = "profile", i
    u["p" .. i] = p
  end
  return u
end

-- The status row of the profile named name.
local function row(out, name)
  return C.find(out, "^" .. name)
end

return {
  ["mask: every run of 12 or more digits keeps only its last 4"] = function(t)
    t.eq(view.mask("a " .. LONG .. " b"), "a ...9012 b")
    t.eq(view.mask("123456789012"), "...9012")
    t.eq(view.mask("12345678901 x"), "12345678901 x", "11 digits stay")
    t.eq(view.mask(F.A), "...0011")
  end,

  ["K7 once and once --dry-run print ICCIDs as their last 4 digits"] = function(t)
    for _, argv in ipairs({ { "once", "--dry-run" }, { "once" } }) do
      local over = C.state({ profiles = { [F.A] = { total = 10e9, roaming = 0 } }, alerts = {} })
      local p, out = C.router({ [C.FLASH] = over }, {
        { '"status"', { rc = 0, out = C.CARD } }, { '"enable"', { rc = 0, out = '{"code":200}' } } })
      t.eq(cli.main(argv, p), 0)
      t.ok(C.find(out, '"switch_start"'), table.concat(out, "\n"))
      t.ok(C.find(out, '"%.%.%.0022"'), table.concat(out, "\n"))
      C.no_long_digits(t, out)
    end
  end,

  ["config errors never hold a long digit run"] = function(t)
    local _, errors = config.validate({ main = {}, profiles = { { iccid = LONG }, { iccid = F.A, name = LONG,
      total_gb = LONG } } })
    t.ok(#errors >= 2, table.concat(errors, "\n"))
    C.no_long_digits(t, errors)
    t.ok(errors[1]:find("'...9012'", 1, true), errors[1])
  end,

  ["status masks a 32-digit ICCID in its config error and a 32-digit name"] = function(t)
    local p, out = C.router(nil, nil, { uci = uci({ { iccid = LONG }, { iccid = F.A, name = LONG } }) })
    t.eq(cli.main({ "status" }, p), 0)
    C.no_long_digits(t, out)
    t.ok(C.find(out, "^Config error: profile 1%.iccid: '%.%.%.9012'"), table.concat(out, "\n"))
  end,

  ["log masks a 32-digit run in an event"] = function(t)
    local line = F.json.encode({ at = C.T0, kind = "config", error = "profile 1.iccid: '" .. LONG .. "' bad" })
    local p, out = C.router({ [C.EVENTS] = line .. "\n" })
    t.eq(cli.main({ "log" }, p), 0)
    t.eq(out, { "2027-01-15 08:00:00  config  error=profile 1.iccid: '...9012' bad" })
  end,

  ["log shows byte counts as GB, never masked"] = function(t)
    local line = F.json.encode({ at = C.T0, kind = "adjust", id = "fix1", iccid = F.A, total = 100000000000,
      roaming = 2500000000 })
    local p, out = C.router({ [C.EVENTS] = line .. "\n" })
    t.eq(cli.main({ "log" }, p), 0)
    t.eq(out, { "2027-01-15 08:00:00  adjust  iccid=...0011  id=fix1  roaming=2.50 GB  total=100.00 GB" })
  end,

  ["log masks a 32-digit run in a name or a message, and keeps a long number"] = function(t)
    local line = F.json.encode({ at = C.T0, kind = "error", what = "x", name = "n " .. LONG,
      message = "bad " .. LONG, since = 123456789012345 })
    local p, out = C.router({ [C.EVENTS] = line .. "\n" })
    t.eq(cli.main({ "log" }, p), 0)
    t.eq(out, { "2027-01-15 08:00:00  error  message=bad ...9012  name=n ...9012  since=123456789012345  what=x" })
  end,

  ["status shows - as next reset when none is scheduled"] = function(t)
    local profiles = {
      [F.A] = { total = 0, roaming = 0, cfg_next_reset = "2027-01-01", next_reset = nil }, -- one-time, fired
      [F.B] = { total = 0, roaming = 0, cfg_next_reset = "2027-01-01", next_reset = "2027-01-01" }, -- dropped
      [F.C] = { total = 0, roaming = 0, cfg_next_reset = "2027-01-01", next_reset = "2027-03-01" }, -- moved on
    }
    local p, out = C.router({ [C.LIVE] = C.state({ profiles = profiles }) }, nil, { uci = uci({
      { iccid = F.A, name = "Once", next_reset = "2027-01-01", ["repeat"] = "none" },
      { iccid = F.B, name = "Nodate" },
      { iccid = F.C, name = "Monthly", next_reset = "2027-01-01", ["repeat"] = "monthly" },
      { iccid = F.D, name = "Unseen", next_reset = "2027-05-01" },
    }) })
    t.eq(cli.main({ "status" }, p), 0)
    t.ok(not row(out, "Once"):find("2027"), row(out, "Once"))
    t.ok(not row(out, "Nodate"):find("2027"), row(out, "Nodate"))
    t.ok(row(out, "Monthly"):find("2027%-03%-01"), row(out, "Monthly"))
    t.ok(row(out, "Unseen"):find("2027%-05%-01"), "a new config date not yet taken over: " .. row(out, "Unseen"))
  end,
}
