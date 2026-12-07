-- io/observe: assembling the tick Observation from the adapters, failure isolation and the slow-reading cadence.
local observe = require("esim_autoswitch.io.observe")
local config = require("esim_autoswitch.config")
local engine = require("esim_autoswitch.engine")
local netdev = require("esim_autoswitch.io.netdev")
local modem = require("esim_autoswitch.io.modem")
local esim = require("esim_autoswitch.io.esim")
local F = require("io_fixtures")

local T0 = 1800000000
local CFG = (config.validate({ main = {}, profiles = { { iccid = F.A }, { iccid = F.B } } }))
local CARD = { active = F.A, profiles = { { iccid = F.A, class = 2, name = "a", active = true } } }
local ADJUST = "/etc/esim_autoswitch/adjust.json"

-- Healthy fake adapters. calls counts each adapter call by name; over replaces entries of deps.
local function with(over, files)
  local calls = {}
  local function counted(name, value)
    return function(...)
      calls[name] = (calls[name] or 0) + 1
      calls[name .. "_args"] = { ... }
      return value
    end
  end
  local deps = {
    netdev = { bytes = counted("bytes", { rx = 10, tx = 20 }), has_ip = counted("has_ip", true),
      has_ip6 = counted("has_ip6", false) },
    modem = { registration = counted("registration", "home"), mcc = counted("mcc", "234"),
      signal = counted("signal", { rat = "LTE", rsrp = -109, raw = { -80, -109, 2, -10 } }) },
    esim = { status = counted("status", CARD) },
    uciconf = { stock_cap = counted("stock_cap", false) },
    read_file = F.fs(files or { ["/tmp/modem-ntp-valid"] = "" }).read_file,
    json = F.json,
    now = function() return T0 end,
    date = function(fmt, t) return fmt == "%Y-%m-%d" and t == T0 and "2027-01-15" or "wrong" end,
    uptime = function() return 4321.5 end,
  }
  for k, v in pairs(over or {}) do
    deps[k] = v
  end
  return observe.new(deps), calls
end

local function boom()
  error("adapter failed")
end

return {
  ["all healthy: every field, slow readings on tick 0"] = function(t)
    local o, calls = with()
    t.eq(o.build(CFG, 0, "ok"), {
      now = T0, today = "2027-01-15", clock_ok = true, bytes = { rx = 10, tx = 20 }, esim = CARD, mono = 4321.5, tick_no = 0,
      reg = "home", mcc = "234", has_ip = true, has_ip4 = true, has_ip6 = false, signal = { rat = "LTE", rsrp = -109, raw = { -80, -109, 2, -10 } },
      stock_cap = false, enable_result = "ok",
    })
    t.eq(calls.bytes_args, { "rmnet_mhi0" })
    t.eq(calls.has_ip_args, { "rmnet_mhi0" })
    t.eq(calls.has_ip6_args, { "rmnet_mhi0" })
    t.eq(calls.registration_args, { "0001:01:00.0" })
    t.eq(calls.signal_args, { "0001:01:00.0" })
    t.eq(calls.stock_cap_args, { 1, "modem_0001_traffic_limit" })
  end,

  ["signal and stock_cap only every 10th tick"] = function(t)
    local o, calls = with()
    for tick = 0, 25 do
      local obs = o.build(CFG, tick)
      local slow = tick == 0 or tick == 10 or tick == 20
      t.eq(obs.signal ~= nil, slow, "signal on tick " .. tick)
      t.eq(obs.stock_cap ~= nil, slow, "stock_cap on tick " .. tick)
    end
    t.eq(calls.signal, 3)
    t.eq(calls.stock_cap, 3)
    t.eq(calls.registration, 26, "fast readings every tick")
    t.eq(o.build(CFG, nil).signal, nil, "no tick number: no slow readings")
  end,

  ["a want_signal answer of true reads signal on any tick, once, with the active ICCID; stock_cap stays slow"] = function(t)
    local o, calls = with()
    local seen
    local obs = o.build(CFG, 3, nil, function(active)
      seen = active
      return true
    end)
    t.eq(seen, F.A, "the caller is asked about the active profile")
    t.eq(obs.signal ~= nil, true)
    t.eq(calls.signal, 1, "one signal read")
    t.eq(obs.stock_cap, nil, "stock_cap is still every 10th tick")
    obs = o.build(CFG, 10, nil, function() return true end)
    t.eq(calls.signal, 2, "a slow tick that also wants one still reads once")
    t.eq(obs.stock_cap ~= nil, true)
  end,

  ["want_signal false or missing or throwing adds no read; the 10th tick still reads"] = function(t)
    local o, calls = with()
    o.build(CFG, 3, nil, function() return false end)
    o.build(CFG, 3, nil, nil)
    o.build(CFG, 3, nil, function() error("boom") end)
    o.build(CFG, 3, nil, function() return "yes" end)
    t.eq(calls.signal, nil, "no read")
    o.build(CFG, 10, nil, function() return false end)
    t.eq(calls.signal, 1, "the slow tick reads regardless")
  end,

  ["each adapter failing gives nil for its field only"] = function(t)
    local cases = {
      { "bytes", { netdev = { bytes = boom, has_ip = function() return true end } } },
      { "has_ip", { netdev = { bytes = function() return { rx = 1, tx = 1 } end, has_ip = boom } } },
      { "esim", { esim = { status = boom } } },
      { "reg", { modem = { registration = boom, mcc = function() return "234" end, signal = function() return {} end } } },
      { "mcc", { modem = { registration = function() return "home" end, mcc = boom, signal = function() return {} end } } },
      { "signal", { modem = { registration = function() return "home" end, mcc = function() return "234" end,
        signal = boom } } },
      { "stock_cap", { uciconf = { stock_cap = boom } } },
    }
    for _, c in ipairs(cases) do
      local obs = with(c[2]).build(CFG, 0)
      t.eq(obs[c[1]], nil, c[1] .. " throws")
      t.eq(obs.now, T0, c[1] .. ": the rest still reads")
      t.eq(obs.esim ~= nil or c[1] == "esim", true, c[1] .. ": esim still reads")
    end
  end,

  ["missing adapters and a failing clock never raise"] = function(t)
    local o = observe.new({})
    local obs = o.build(CFG, 0)
    t.eq(obs, { tick_no = 0 }, "nothing known but the tick number")
    o = with({ now = boom })
    obs = o.build(CFG, 0)
    t.eq(obs.now, nil)
    t.eq(obs.today, nil)
    t.eq(with({ date = boom }).build(CFG, 1).today, nil)
    t.eq(with({ date = function() return 5 end }).build(CFG, 1).today, nil, "date not a string")
    obs = with().build(nil, 1)
    t.eq(obs.now, T0, "no cfg: still builds")
    t.eq(obs.clock_ok, nil, "no cfg: no flag setting, clock unknown")
    t.eq(obs.adjust, nil, "no cfg: no state_dir")
  end,

  ["clock_ok follows the flag file"] = function(t)
    t.eq(with(nil, { ["/tmp/modem-ntp-valid"] = "" }).build(CFG, 1).clock_ok, true, "empty file exists")
    t.eq(with(nil, {}).build(CFG, 1).clock_ok, false, "no file")
    local cfg = (config.validate({ main = { clock_flag = "none" } }))
    t.eq(with(nil, {}).build(cfg, 1).clock_ok, true, "clock_flag none: no check")
    local blank = (config.validate({ main = { clock_flag = "" } }))
    t.eq(with(nil, {}).build(blank, 1).clock_ok, false, "empty is the default flag, which is missing")
    t.eq(with({ read_file = boom }).build(CFG, 1).clock_ok, nil, "read_file throws")
  end,

  ["adjust is the decoded file when it holds an object"] = function(t)
    local files = { [ADJUST] = '{"id":"7","iccid":"' .. F.A .. '","total_bytes":5}' }
    t.eq(with(nil, files).build(CFG, 1).adjust, { id = "7", iccid = F.A, total_bytes = 5 })
    t.eq(with(nil, {}).build(CFG, 1).adjust, nil, "no file")
    t.eq(with(nil, { [ADJUST] = "{bad" }).build(CFG, 1).adjust, nil, "not JSON")
    t.eq(with(nil, { [ADJUST] = "[1]" }).build(CFG, 1).adjust, { 1 }, "an array is a table; the engine rejects it")
    t.eq(with(nil, { [ADJUST] = "42" }).build(CFG, 1).adjust, nil, "not a table")
    local cfg = (config.validate({ main = { state_dir = "/overlay/s" } }))
    t.eq(with(nil, { ["/overlay/s/adjust.json"] = '{"id":1}' }).build(cfg, 1).adjust, { id = 1 }, "state_dir")
  end,

  ["data_ok is the probe's answer while has_ip is true and the probe is on"] = function(t)
    local seen = {}
    local function probe(answer)
      return { check = function(ifname, hosts)
        seen[#seen + 1] = { ifname, hosts }
        return answer
      end }
    end
    for _, answer in ipairs({ true, false }) do
      t.eq(with({ probe = probe(answer) }).build(CFG, 1).data_ok, answer)
    end
    t.eq(seen[1], { "rmnet_mhi0", { "8.8.8.8", "9.9.9.9" } })
    t.eq(with({ probe = probe(nil) }).build(CFG, 1).data_ok, nil, "could not run")
    t.eq(with({ probe = { check = boom } }).build(CFG, 1).data_ok, nil, "raised")
    t.eq(with().build(CFG, 1).data_ok, nil, "no probe adapter")
    seen = {}
    local off = (config.validate({ main = { probe = "0" } }))
    t.eq(with({ probe = probe(false) }).build(off, 1).data_ok, nil, "probe off")
    for _, ip in ipairs({ false, "nil" }) do
      local nd = { bytes = function() return { rx = 1, tx = 1 } end, has_ip = function() return ip ~= "nil" and ip or nil end }
      t.eq(with({ netdev = nd, probe = probe(false) }).build(CFG, 1).data_ok, nil, "has_ip " .. tostring(ip))
    end
    t.eq(#seen, 0, "the probe never runs without an address or with the probe off")
  end,

  ["real adapters over fake I/O give an obs the engine accepts"] = function(t)
    local dir = "/sys/class/net/rmnet_mhi0/statistics/"
    local fs = F.fs({ [dir .. "rx_bytes"] = "1000\n", [dir .. "tx_bytes"] = "2000\n", ["/tmp/modem-ntp-valid"] = "" })
    local card = F.json.encode({ code = 200, data = { profile_list = {
      { iccid = F.A, sp_name = "A", nk_name = "", class = 2, state = 1 },
      { iccid = F.B, sp_name = "B", nk_name = "", class = 2, state = 0 } } } })
    local run = F.runner({
      { "^curl ", { rc = 0, out = card } },
      { "^ip ", { rc = 0, out = "5: rmnet_mhi0    inet 10.0.0.2/30 scope global rmnet_mhi0\n" } },
      { "CEREG", { rc = 0, out = "\n+CEREG: 0,1\n\nOK\n" } },
      { "C5GREG", { rc = 0, out = "\n+C5GREG: 0,0\n\nOK\n" } },
      { "QNWINFO", { rc = 0, out = '\n+QNWINFO: "FDD LTE","23415","LTE BAND 1",223\n\nOK\n' } },
      { "QCSQ", { rc = 0, out = '\n+QCSQ: "LTE",-80,-109,2,-10\n\nOK\n' } },
    })
    local o = observe.new({
      netdev = netdev.new({ read_file = fs.read_file, run = run }), modem = modem.new({ run = run }),
      esim = esim.new({ run = run, json = F.json }), uciconf = { stock_cap = function() return true end },
      read_file = fs.read_file, json = F.json, now = function() return T0 end,
      date = function() return "2027-01-15" end,
    })
    local obs = o.build(CFG, 0)
    t.eq(obs.reg, "home")
    t.eq(obs.esim.active, F.A)
    local state, actions = engine.tick(CFG, engine.new_state(), obs)
    t.eq(state.active_iccid, F.A)
    t.eq(state.alerts.stock_cap, true)
    t.eq(state.profiles[F.A].signal, { rat = "LTE", rsrp = -109, raw = { -80, -109, 2, -10 }, at = T0 })
    t.ok(type(actions) == "table")
  end,

  ["parse_uptime: the first field of /proc/uptime, else nil"] = function(t)
    t.eq(observe.parse_uptime("12345.67 54321.00\n"), 12345.67)
    t.eq(observe.parse_uptime("12 34\n"), 12)
    t.eq(observe.parse_uptime(""), nil)
    t.eq(observe.parse_uptime("garbage here"), nil)
    t.eq(observe.parse_uptime(nil), nil)
  end,

  ["an uptime that raises reads as no monotonic time"] = function(t)
    t.eq(with({ uptime = boom }).build(CFG, 3).mono, nil)
  end,

  ["a rearm.json that does not decode reads as partial with its mtime; a decoded one as it is"] = function(t)
    local REARM = "/etc/esim_autoswitch/rearm.json"
    local seen = {}
    local function mtime(path)
      seen[#seen + 1] = path
      return T0 - 1
    end
    t.eq(with({ mtime = mtime }, { [REARM] = "" }).build(CFG, 1).rearm, { partial = true, mtime = T0 - 1 })
    t.eq(seen, { REARM })
    t.eq(with({ mtime = mtime }, { [REARM] = '{"id":' }).build(CFG, 1).rearm.partial, true, "cut short")
    t.eq(with({ mtime = boom }, { [REARM] = "" }).build(CFG, 1).rearm, { partial = true }, "no mtime")
    t.eq(with({ mtime = mtime }, { [REARM] = '{"id":"r1","attempt_id":"a","at":5}' }).build(CFG, 1).rearm,
      { id = "r1", attempt_id = "a", at = 5 })
    t.eq(with({ mtime = mtime }).build(CFG, 1).rearm, nil, "no file")
  end,
}
