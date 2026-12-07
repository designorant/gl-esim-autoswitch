-- io/uciconf: the UCI config in config.validate's shape, its mtime, and the stock cap flag. Fake uci cursors.
local uciconf = require("esim_autoswitch.io.uciconf")
local config = require("esim_autoswitch.config")
local F = require("io_fixtures")

-- A fake uci cursor over packages = {pkg = {section_name = {...}}}. calls records get/get_all arguments.
local function cursor_over(packages, calls)
  calls = calls or {}
  local c = {}
  function c:get_all(pkg)
    calls[#calls + 1] = { "get_all", pkg }
    return packages[pkg]
  end
  function c:get(pkg, section, option)
    calls[#calls + 1] = { "get", pkg, section, option }
    local s = (packages[pkg] or {})[section]
    return s and s[option] or nil
  end
  return c, calls
end

local function with(packages, run)
  local calls, made = {}, { n = 0 }
  local u = uciconf.new({
    new_cursor = function()
      made.n = made.n + 1
      return (cursor_over(packages, calls))
    end,
    run = run or F.runner({}),
  })
  return u, calls, made
end

local function sec(kind, index, name, opts)
  local s = { [".type"] = kind, [".index"] = index, [".name"] = name, [".anonymous"] = name:sub(1, 3) == "cfg" }
  for k, v in pairs(opts) do
    s[k] = v
  end
  return s
end

local PKG = {
  esim_autoswitch = {
    cfg03aaaa = sec("profile", 2, "cfg03aaaa", { iccid = F.B, total_gb = "20" }),
    main = sec("main", 0, "main", { enabled = "1", tick_s = "30", ifname = "rmnet_mhi0" }),
    cfg02bbbb = sec("profile", 1, "cfg02bbbb", { iccid = F.A, total_gb = "50", roaming_gb = "30" }),
    cfg04cccc = sec("profile", 3, "cfg04cccc", { iccid = F.C, enabled = "0" }),
  },
  glmodem = {
    modem_0001_traffic_limit = { sim1_enable = "1", sim2_enable = "0" },
  },
}

return {
  ["load gives main and the profiles in file order without dot-keys"] = function(t)
    local u, calls = with(PKG)
    local raw = u.load()
    t.eq(raw, {
      main = { enabled = "1", tick_s = "30", ifname = "rmnet_mhi0" },
      profiles = {
        { iccid = F.A, total_gb = "50", roaming_gb = "30" },
        { iccid = F.B, total_gb = "20" },
        { iccid = F.C, enabled = "0" },
      },
    })
    t.eq(calls, { { "get_all", "esim_autoswitch" } })
    local cfg, errors = config.validate(raw)
    t.eq(errors, {})
    t.eq(#cfg.profiles, 3, "config.validate takes it")
  end,

  ["load takes a fresh cursor every time"] = function(t)
    local u, _, made = with(PKG)
    u.load()
    u.load()
    t.eq(made.n, 2)
  end,

  ["load uses the first main section and ignores other types"] = function(t)
    local u = with({ esim_autoswitch = {
      second = sec("main", 5, "second", { tick_s = "60" }),
      first = sec("main", 1, "first", { tick_s = "10" }),
      other = sec("misc", 0, "other", { x = "1" }),
    } })
    t.eq(u.load(), { main = { tick_s = "10" }, profiles = {} })
  end,

  ["load keeps list options as they are for validate to reject"] = function(t)
    local u = with({ esim_autoswitch = { p = sec("profile", 0, "p", { iccid = { F.A, F.B } }) } })
    t.eq(u.load().profiles, { { iccid = { F.A, F.B } } })
  end,

  ["a missing package or a failing cursor gives empty sections and the reason"] = function(t)
    local raw, err = with({}).load()
    t.eq(raw, { main = {}, profiles = {} })
    t.eq(err, "cannot read /etc/config/esim_autoswitch: no such package")
    local u = uciconf.new({ new_cursor = function() error("uci: entry not found") end })
    raw, err = u.load()
    t.eq(raw, { main = {}, profiles = {} })
    t.ok(type(err) == "string" and err:find("uci: entry not found", 1, true), tostring(err))
  end,

  ["a package without a main section is a failed load; one with it is not"] = function(t)
    local raw, err = with({ esim_autoswitch = { p = sec("profile", 0, "p", { iccid = F.A }) } }).load()
    t.eq(raw.profiles, { { iccid = F.A } })
    t.eq(err, "/etc/config/esim_autoswitch has no main section")
    local _, ok_err = with({ esim_autoswitch = { m = sec("main", 0, "m", {}) } }).load()
    t.eq(ok_err, nil)
  end,

  ["mtime reads the file time"] = function(t)
    local run, calls = F.runner({ { "^date ", { rc = 0, out = "1796608597\n" } } })
    t.eq(uciconf.new({ run = run }).mtime(), 1796608597)
    t.eq(calls[1].cmd, "date -r /etc/config/esim_autoswitch +%s")
  end,

  ["mtime is nil on failure"] = function(t)
    for _, r in ipairs({ { rc = 1, out = "" }, { rc = nil, out = "" }, { rc = 0, out = "Mon Dec 7\n" } }) do
      t.eq(uciconf.new({ run = F.runner({ { "^date ", r } }) }).mtime(), nil)
    end
  end,

  ["stock_cap reads glmodem simN_enable"] = function(t)
    local u, calls = with(PKG)
    t.eq(u.stock_cap(1, "modem_0001_traffic_limit"), true)
    t.eq(calls[1], { "get", "glmodem", "modem_0001_traffic_limit", "sim1_enable" })
    t.eq(u.stock_cap(2, "modem_0001_traffic_limit"), false)
    t.eq(u.stock_cap(3, "modem_0001_traffic_limit"), false, "unset option")
    t.eq(u.stock_cap(1, "no_such_section"), false, "unset section")
  end,

  ["stock_cap is nil on a cursor error or a bad argument"] = function(t)
    t.eq(uciconf.new({ new_cursor = function() error("boom") end }).stock_cap(1, "x"), nil)
    local u, calls = with(PKG)
    t.eq(u.stock_cap(0, "modem_0001_traffic_limit"), nil)
    t.eq(u.stock_cap(1.5, "modem_0001_traffic_limit"), nil)
    t.eq(u.stock_cap("1", "modem_0001_traffic_limit"), nil)
    t.eq(u.stock_cap(1, nil), nil)
    t.eq(#calls, 0)
  end,

  ["a hostile section never reaches the cursor"] = function(t)
    local u, calls = with(PKG)
    t.eq(u.stock_cap(1, F.HOSTILE), nil)
    t.eq(u.stock_cap(1, "a.b"), nil)
    t.eq(#calls, 0)
  end,
}
