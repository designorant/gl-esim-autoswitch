-- cli: `mqtt`, `mqtt --print` and `mqtt --remove`, from the real status to the bytes mosquitto_pub is given.
local cli = require("esim_autoswitch.cli")
local discovery = require("esim_autoswitch.mqtt_discovery")
local mqtt = require("esim_autoswitch.io.mqtt")
local Q = require("mqtt_fixtures")
local F, C = Q.F, Q.C

local LOGIN = { username = "ha", password = " s3cret '#$" }

local function copy(files)
  local out = {}
  for k, v in pairs(files) do
    out[k] = v
  end
  return out
end

-- Runs `mqtt` for n passes: the fake sleep ends the process.
local function publish(p, n)
  p.sleep = function()
    n = n - 1
    if n == 0 then
      error("stopped", 0)
    end
  end
  local ok, err = pcall(cli.main, { "mqtt" }, p)
  assert(not ok and err == "stopped", tostring(err))
end

return {
  ["end to end: no identifier and no password leaves, whatever the names and events hold"] = function(t)
    local list = { { iccid = F.A, class = 2, name = F.A, active = true },
      { iccid = F.B, class = 2, name = "Travel " .. F.B, active = false } }
    local events = F.json.encode({ at = C.T0 - 60, kind = "switch_done", from = F.B, to = F.A, seconds = 4 }) .. "\n"
      .. F.json.encode({ at = C.T0 - 30, kind = "error", what = "action", message = "no profile " .. F.D }) .. "\n"
    local p, h = Q.router({ [C.LIVE] = Q.live({ card = list, alerts = { unmanaged = true },
      switch = { from = F.A, to = F.B, started_at = C.T0 - 5 } }), [C.EVENTS] = events }, { mqtt = LOGIN })
    h.cursor.work.a.name, h.cursor.work.a.home_mcc = F.A, F.C -- the second is a settings error that quotes its value
    publish(p, 2)
    t.eq(#h.sent, 3, "discovery, state, state")
    local texts = { table.concat(h.err, "\n") }
    for _, m in ipairs(h.sent) do
      texts[#texts + 1], texts[#texts + 2] = m.payload, m.cmd
      t.eq(Q.parse_login(m.login), { ["-u"] = "ha", ["-P"] = LOGIN.password })
    end
    t.eq(cli.main({ "mqtt", "--print" }, p), 0)
    for _, line in ipairs(h.out) do
      texts[#texts + 1] = line
    end
    C.no_long_digits(t, texts)
    t.ok(not table.concat(texts):find("s3cret", 1, true), "the password")
    local state = F.json.decode(h.sent[2].payload)
    t.eq({ state.p_0011_used, state.active_esim, state.switching }, { 1.235, "\226\128\1660011", "ON" })
    t.ok(state.last_event:find("...0044", 1, true), state.last_event)
    t.ok(state.last_switch:find("^Switched from"), state.last_switch)
  end,

  ["mqtt takes its own lock, never the daemon's; held elsewhere it exits 3 and says what to do"] = function(t)
    local p, h = Q.router(nil, { busy = true })
    for _, argv in ipairs({ { "mqtt" }, { "mqtt", "--remove" } }) do
      h.err = {}
      t.eq(cli.main(argv, p), 3)
      t.ok(h.err[1]:find("/etc/init.d/esim_autoswitch_mqtt stop", 1, true), h.err[1])
    end
    t.eq({ #h.sent, p.locks }, { 0, 0 })
    p.acquire_mqtt_lock = function() return false, "nixio is required" end
    t.eq(cli.main({ "mqtt" }, p), 1)
  end,

  ["--print: both messages, nothing sent, nothing written, no lock, also while it is off"] = function(t)
    local p, h = Q.router(nil, { busy = true, no_dir = true, mqtt = { enabled = "0" } })
    local before = copy(h.fs.files)
    t.eq(cli.main({ "mqtt", "--print" }, p), 0)
    t.eq({ #h.out, #h.sent, h.fs.files }, { 2, 0, before })
    t.eq(F.json.decode(h.out[1]:match("^" .. Q.CONFIG_TOPIC .. " (.*)$")).cmps.p_0011_used.p, "sensor")
    t.eq(F.json.decode(h.out[2]:match("^" .. Q.STATE_TOPIC .. " (.*)$")).p_0011_used, 1.235)
  end,

  ["--print and --remove with settings that are not valid exit 1 and send nothing"] = function(t)
    for _, bad in ipairs({ { host = "" }, { password = "s3cret" } }) do
      local p, h = Q.router(nil, { mqtt = bad })
      t.eq({ cli.main({ "mqtt", "--print" }, p), cli.main({ "mqtt", "--remove" }, p) }, { 1, 1 })
      t.eq({ #h.sent, #h.out, #h.err }, { 0, 0, 2 })
      t.ok(not table.concat(h.err):find("s3cret", 1, true))
    end
  end,

  ["--remove clears the retained message and the components, and keeps the keys"] = function(t)
    local p, h = Q.router(nil, { mqtt = LOGIN })
    publish(p, 1)
    h.sent = {}
    t.eq(cli.main({ "mqtt", "--remove" }, p), 0)
    t.eq({ #h.sent, h.sent[1].topic, h.sent[1].payload, h.sent[1].retain }, { 1, Q.CONFIG_TOPIC, "", true })
    local saved = F.json.decode(h.fs.files[Q.MEMORY])
    t.eq({ saved.keys[F.A], next(saved.components) }, { "p_0011" })
  end,

  ["--remove that fails keeps what it remembers and exits 1; so does a missing directory"] = function(t)
    local p, h = Q.router()
    publish(p, 1)
    local before = h.fs.files[Q.MEMORY]
    h.o.rc = 5
    t.eq(cli.main({ "mqtt", "--remove" }, p), 1)
    h.o.rc, h.o.no_dir, h.sent = 0, true, {}
    t.eq(cli.main({ "mqtt", "--remove" }, p), 1)
    t.eq({ #h.sent, h.fs.files[Q.MEMORY] }, { 0, before })
  end,

  ["--remove waits until an earlier message is sent, then removes the device"] = function(t)
    local p, h = Q.router(nil, { procs = { ["77"] = "mosquitto_pub\0-f\0" .. mqtt.PAYLOAD .. "\0" } })
    local waited = 0
    p.sleep = function(s)
      t.eq(#h.sent, 0, "nothing is sent while it waits")
      waited = waited + s
      if waited == 3 then
        h.fs.files["/proc/77/cmdline"], h.o.procs = nil, nil
      end
    end
    t.eq(cli.main({ "mqtt", "--remove" }, p), 0)
    t.eq({ waited, #h.sent }, { 3, 1 })
  end,

  ["--remove gives up after 12 s, exits 1, sends nothing and says to try again"] = function(t)
    local p, h = Q.router(nil, { procs = { ["77"] = "mosquitto_pub\0-f\0" .. mqtt.PAYLOAD .. "\0" } })
    local waited = 0
    p.sleep = function(s) waited = waited + s end
    t.eq(cli.main({ "mqtt", "--remove" }, p), 1)
    t.eq({ waited, #h.sent }, { 12, 0 })
    t.ok(h.err[1]:find("try again", 1, true), h.err[1])
    p.list = function() return nil, "cannot list /proc" end
    t.eq({ cli.main({ "mqtt", "--remove" }, p), #h.sent }, { 1, 0 })
  end,

  ["--remove refuses while a running process's command line cannot be read"] = function(t)
    local p, h = Q.router(nil, { procs = { ["1"] = "/sbin/procd\0", ["77"] = false } })
    local waited = 0
    p.sleep = function(s) waited = waited + s end
    t.eq(cli.main({ "mqtt", "--remove" }, p), 1)
    t.eq({ waited, #h.sent }, { 12, 0 })
    t.ok(h.err[1]:find("/proc/77/cmdline", 1, true) and h.err[1]:find("try again", 1, true), h.err[1])
    p.lstat = (function(lstat)
      return function(path)
        if path == "/proc/77" then
          return nil, 12 -- ENOMEM: it says nothing about the process
        end
        return lstat(path)
      end
    end)(p.lstat)
    t.eq({ cli.main({ "mqtt", "--remove" }, p), #h.sent }, { 1, 0 })
  end,

  ["--remove is not held up by a process that exits during the scan"] = function(t)
    local p, h = Q.router(nil, { procs = { ["1"] = "/sbin/procd\0" }, gone = { "77" } })
    p.sleep = function() error("it waited") end
    t.eq({ cli.main({ "mqtt", "--remove" }, p), #h.sent }, { 0, 1 })
  end,

  ["--remove is not held up by an empty command line: a kernel thread or a zombie"] = function(t)
    local p, h = Q.router(nil, { procs = { ["2"] = "", ["9"] = "" } })
    p.sleep = function() error("it waited") end
    t.eq({ cli.main({ "mqtt", "--remove" }, p), #h.sent }, { 0, 1 })
  end,

  ["--print prints valid JSON whatever number a damaged state file holds"] = function(t)
    for _, rsrp in ipairs({ -123456789012, -0.12345678901234, 1e300 }) do
      local p, h = Q.router({ [C.LIVE] = Q.live({ profiles = { [F.A] = { total = 123456789012345678, roaming = 1e300,
        signal = { rat = "LTE", rsrp = rsrp, at = C.T0 } } } }) })
      t.eq(cli.main({ "mqtt", "--print" }, p), 0)
      for _, line in ipairs(h.out) do
        t.ok(F.json.decode(line:match("^%S+ (.*)$")), line)
      end
      C.no_long_digits(t, h.out)
    end
  end,

  ["the publisher writes its own files only, each unreadable to others"] = function(t)
    local p, h = Q.router(nil, { mqtt = LOGIN })
    publish(p, 2)
    for _, line in ipairs(h.fs.log) do
      local path = line:match("^write:(.*)$")
      t.ok(not path or path == Q.MEMORY .. ".tmp" or path == mqtt.LOGIN or path == mqtt.PAYLOAD, line)
    end
    t.eq({ h.fs.private[Q.MEMORY], h.fs.private[mqtt.LOGIN], h.fs.private[mqtt.PAYLOAD] }, { true, true, true })
    t.eq(F.json.decode(h.fs.files[C.LIVE]).active_iccid, F.A)
  end,

  ["--print shows the saved devices, asks the router for none and writes nothing"] = function(t)
    local file = F.json.encode({ ["02:00:00:00:00:0A"] = { key = "d_0a1b2c3d", name = "Phone", last = 9, bytes = 2e9 } })
    local p, h = Q.router({ [C.LIVE] = Q.live(), [Q.DEVICES] = file }, { mqtt = { device_usage = "1" }, no_dir = true })
    local before = copy(h.fs.files)
    t.eq(cli.main({ "mqtt", "--print" }, p), 0)
    t.eq({ h.asked, h.fs.files }, { 0, before })
    t.eq(F.json.decode(h.out[1]:match("^%S+ (.*)$")).cmps.d_0a1b2c3d_data.name, "Phone data")
    t.eq(F.json.decode(h.out[2]:match("^%S+ (.*)$")).d_0a1b2c3d_data, 2)
    t.ok(not table.concat(h.out):find("02:00:00", 1, true), "the MAC")
  end,

  ["--print with a device file that cannot be read says so and still prints both messages"] = function(t)
    for _, how in ipairs({ true, "throws" }) do
      local p, h = Q.router({ [C.LIVE] = Q.live(), [Q.DEVICES] = "{}",
        [Q.MEMORY] = '{"keys":{},"components":{"d_0a1b2c3d_data":"sensor"}}' },
        { mqtt = { device_usage = "1" }, unreadable = { [Q.DEVICES] = how } })
      t.eq(cli.main({ "mqtt", "--print" }, p), 0)
      t.eq({ #h.out, #h.err }, { 2, 1 })
      t.ok(h.err[1]:find(Q.DEVICES, 1, true) and not h.err[1]:find("s3cret", 1, true), h.err[1])
      local cmps = F.json.decode(h.out[1]:match("^%S+ (.*)$")).cmps
      t.eq({ cmps.p_0011_used.p, cmps.d_0a1b2c3d_data }, { "sensor" }, "no removal is shown")
      t.eq(F.json.decode(h.out[2]:match("^%S+ (.*)$")).p_0011_used, 1.235)
    end
  end,

  ["--print: when the device sensors cannot be told apart either, one line says so and the state still prints"] = function(t)
    local p, h = Q.router({ [C.LIVE] = Q.live(), [Q.DEVICES] = "{}" },
      { mqtt = { device_usage = "1" }, unreadable = { [Q.DEVICES] = true } })
    local real = discovery.without_devices
    discovery.without_devices = function() error("s3cret") end
    local ok, rc = pcall(cli.main, { "mqtt", "--print" }, p)
    discovery.without_devices = real
    t.eq({ ok, rc, #h.out, #h.err }, { true, 0, 1, 1 })
    t.ok(h.out[1]:find("^" .. Q.STATE_TOPIC .. " ") and not h.err[1]:find("s3cret", 1, true), h.err[1])
  end,

  ["--remove takes the device sensors along and keeps their file"] = function(t)
    local p, h = Q.router(nil, { mqtt = { device_usage = "1" },
      clients = { ["02:00:00:00:00:0A"] = { name = "Phone", total_rx = 1, total_tx = 1 } } })
    publish(p, 1)
    local file = h.fs.files[Q.DEVICES]
    t.eq(F.json.decode(h.fs.files[Q.MEMORY]).components.d_00000001_data, "sensor")
    h.sent = {}
    t.eq(cli.main({ "mqtt", "--remove" }, p), 0)
    t.eq({ #h.sent, h.sent[1].payload }, { 1, "" })
    t.eq({ next(F.json.decode(h.fs.files[Q.MEMORY]).components), h.fs.files[Q.DEVICES] }, { nil, file })
  end,

  ["unknown arguments print the usage and exit 2"] = function(t)
    local p, h = Q.router()
    for _, argv in ipairs({ { "mqtt", "--now" }, { "mqtt", "--print", "x" }, { "mqtt", "" } }) do
      t.eq(cli.main(argv, p), 2)
    end
    t.ok(h.out[1]:find("^Usage"))
    t.eq(#h.sent, 0)
  end,
}
