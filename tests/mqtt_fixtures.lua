-- Fixtures for the MQTT publisher: the panel's router plus the publisher's UCI package, its /tmp directory, its lock
-- and a mosquitto_pub that records what it was given.
local P = require("panel_fixtures")
local device_pass = require("esim_autoswitch.mqtt_device_pass")
local loop = require("esim_autoswitch.mqtt_loop")
local mqtt = require("esim_autoswitch.io.mqtt")
local mqtt_config = require("esim_autoswitch.mqtt_config")
local mqtt_memory = require("esim_autoswitch.mqtt_memory")
local F, C = P.F, P.C

local Q = { P = P, F = F, C = C }

Q.MEMORY = "/etc/esim_autoswitch/mqtt.json"
Q.DEVICES = "/etc/esim_autoswitch/devices.json"
Q.CONFIG_TOPIC = "homeassistant/device/esim_autoswitch/config"
Q.STATE_TOPIC = "esim_autoswitch/esim_autoswitch/state"

-- The publisher's directory as the init script leaves it.
Q.DIR = { type = "dir", uid = 0, modestr = "rwx------" }

-- The section's options, with over's on top ("" clears one).
function Q.options(over)
  local o = { enabled = "1", host = "broker.lan" }
  for k, v in pairs(over or {}) do
    o[k] = v
  end
  return o
end

-- What mosquitto_pub 2.0.15 reads from its options file (client_shared.c): fgets, '#' lines skipped, the option up
-- to the first space, the value being the rest of the line.
function Q.parse_login(text)
  local out = {}
  for line in text:gmatch("[^\n]+") do
    if line:sub(1, 1) ~= "#" then
      local option, value = line:match("^ *([^ ]+) (.*)$")
      out[option] = value
    end
  end
  return out
end

-- A router with the switcher running on A. o: P.router's options, plus mqtt (option overrides; false: no package),
-- rc (mosquitto_pub's exit code, or fn(message) -> code), busy (the publisher's lock is held), no_dir, dir (the lstat
-- of the publisher's directory; default Q.DIR), mqtt_package (its whole UCI package instead of the one section),
-- procs (pid -> its command line; false: it runs, but the command line cannot be read), gone (pids that exit between
-- the listing of /proc and the look at them), clients (gl-clients' answer: MAC -> {name, total_rx, total_tx}, or a
-- function that gives the whole reply of run), dev (the interface of the route to the internet; default the
-- switcher's own), aliases (MAC -> the owner's name for it). h.asked counts the reads of the client list.
-- unreadable (path -> true: the file is there, but reading it fails; "throws": it raises), sync_error (sync_dir raises
-- this text), step (in Q.harness: replaces the device pass's step).
-- Returns prims, {sent (messages: {topic, payload, retain, qos, login, cmd}), out, err, fs, o}. o may be changed
-- between passes; o.uci_missing makes the switcher's own package unreadable.
function Q.router(files, o)
  o = o or {}
  local h = { sent = {}, out = {}, err = {}, asked = 0, o = o }
  local fs
  local function publish(cmd)
    local m = { cmd = cmd, topic = cmd:match(" %-t '([^']*)'"), retain = cmd:find(" -r ", 1, true) ~= nil,
      qos = cmd:match(" %-q (%d)"), login = fs.files[mqtt.LOGIN] }
    m.payload = cmd:find(" %-n$") and "" or fs.files[cmd:match(" %-f '([^']*)'$")]
    m.rc = type(o.rc) == "function" and o.rc(m) or type(o.rc) == "number" and o.rc or 0
    h.sent[#h.sent + 1] = m
    return { rc = m.rc, out = "" }
  end
  local function clients(cmd)
    h.asked, h.ubus = h.asked + 1, cmd
    if type(o.clients) == "function" then
      return o.clients()
    end
    return { rc = 0, out = F.json.encode({ clients = o.clients or {} }) }
  end
  local function route()
    return { rc = 0, out = "8.8.8.8 via 192.0.2.1 dev " .. (o.dev or "rmnet_mhi0") .. " src 192.0.2.2 uid 0\n" }
  end
  local p, cur
  p, cur, fs = P.router(files or { [C.LIVE] = Q.live() }, { { "mosquitto_pub", publish },
    { "gl%-clients", clients }, { "^ip route get ", route } }, o)
  h.fs = fs
  local ids = 0
  p.random_id = function()
    ids = ids + 1
    return string.format("%08x", (o.first_id or 0) + ids) .. ("0"):rep(16)
  end
  p.write_private = fs.write_private
  p.lstat = function(path)
    local pid = path:match("^/proc/(%d+)$")
    if pid and (o.procs or {})[pid] ~= nil then
      return { type = "dir", uid = 0, modestr = "r-xr-xr-x" }
    elseif path == mqtt.DIR and not o.no_dir then
      return o.dir or Q.DIR
    elseif fs.files[path] ~= nil then
      return { type = "reg", uid = 0, modestr = "rw-------" }
    end
    return nil, 2
  end
  local read_file, sync_dir = p.read_file, p.sync_dir
  local function unreadable(path)
    return (o.unreadable or {})[path]
  end
  p.read_file = function(path)
    return not unreadable(path) and read_file(path) or nil
  end
  p.sync_dir = function(dir)
    if o.sync_error then
      error(o.sync_error)
    end
    return sync_dir(dir)
  end
  p.read_strict = function(path)
    if unreadable(path) == "throws" then
      error("s3cret 02:00:00:00:00:0A")
    end
    local text = not unreadable(path) and fs.files[path] or nil
    return text, text == nil and "I/O error" or nil
  end
  p.list = function(dir)
    if dir ~= "/proc" then
      return fs.list(dir)
    end
    local names = { "self", "uptime" }
    for pid, cmdline in pairs(o.procs or {}) do
      names[#names + 1], fs.files["/proc/" .. pid .. "/cmdline"] = pid, cmdline or nil
    end
    for _, pid in ipairs(o.gone or {}) do
      names[#names + 1] = pid
    end
    return names
  end
  p.new_cursor = function()
    return { get = function() end, get_all = function(_, name)
      if name == "gl-client" then
        local all = {}
        for mac, alias in pairs(o.aliases or {}) do
          all["c" .. mac:gsub(":", "")] = { [".type"] = "client", mac = mac, alias = alias }
        end
        return next(all) and all or nil
      elseif name ~= "esim_autoswitch_mqtt" then
        return not o.uci_missing and cur:get_all(name) or nil
      elseif o.mqtt == false then
        return nil
      end
      if o.mqtt_package then
        return o.mqtt_package
      end
      local s = Q.options(o.mqtt)
      s[".type"], s[".index"] = "mqtt", 0
      return { mqtt = s }
    end }
  end
  p.print = function(line) h.out[#h.out + 1] = line end
  p.warn = function(line) h.err[#h.err + 1] = line end
  p.acquire_mqtt_lock = function() return not o.busy end
  h.cursor = cur
  return p, h
end

-- The live state copy: A active with usage and a fresh signal, B unused, the card list known. over as C.state's.
function Q.live(over)
  local s = { profiles = { [F.A] = { total = 1234567890, roaming = 500000000,
    signal = { rat = "LTE", rsrp = -101, at = C.T0 - 30 } }, [F.B] = { total = 0, roaming = 0 } },
    alerts = {}, network_mcc = "234", roaming = false, card = P.CARD, card_at = C.T0 - 30 }
  for k, v in pairs(over or {}) do
    s[k] = v
  end
  return C.state(s)
end

-- The real loop over the fixture router. h.passes(n) runs n passes, 60 s apart. h.up: seconds since boot.
function Q.harness(o, files)
  local p, h = Q.router(files, o)
  h.up, h.saves, h.sleeps = 1000, 0, {}
  local file = mqtt_memory.new({ read_file = p.read_file, write_file = p.write_private, rename = p.rename,
    remove = p.remove, sync_dir = p.sync_dir, json = p.json, path = mqtt_memory.PATH })
  local counter = device_pass.new(p)
  local deps = {
    load_config = function() return mqtt_config.load(p.new_cursor) end,
    snapshot = function()
      if h.o.boom then
        error("boom")
      end
      return loop.snapshot(p)
    end,
    devices = { step = function(...) return (h.o.step or counter.step)(...) end }, send = mqtt.new(p).send, json = p.json, version = "1.2.3", uptime = function() return h.up end, warn = p.warn,
    memory = { load = file.load, save = function(m)
      h.saves = h.saves + 1
      return file.save(m)
    end },
    sleep = function(s)
      h.sleeps[#h.sleeps + 1] = s
      h.up = h.up + s
      if #h.sleeps == h.stop_after then
        error("stop")
      end
    end,
  }
  h.loop = loop.new(deps)
  function h.restart()
    h.ctx = h.loop.start()
  end
  function h.passes(n)
    h.sent = {}
    for _ = 1, n do
      h.ctx = h.loop.step(h.ctx)
      h.up = h.up + 60
    end
    return #Q.to(h, Q.CONFIG_TOPIC), #Q.to(h, Q.STATE_TOPIC)
  end
  h.restart()
  return h
end

-- The messages sent to one topic.
function Q.to(h, topic)
  local out = {}
  for _, m in ipairs(h.sent) do
    if m.topic == topic then
      out[#out + 1] = m
    end
  end
  return out
end

return Q
