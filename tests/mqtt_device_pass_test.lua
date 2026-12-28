-- The device sensors through the real loop: what is counted, saved and sent, and what a failure leaves as it was.
local device_pass = require("esim_autoswitch.mqtt_device_pass")
local discovery = require("esim_autoswitch.mqtt_discovery")
local mqtt_devices = require("esim_autoswitch.mqtt_devices")
local Q = require("mqtt_fixtures")
local F, C = Q.F, Q.C

local A, B = "02:00:00:00:00:0A", "02:00:00:00:00:0B"
local ON = { device_usage = "1" }

local function client(total, name)
  return { name = name or "Phone", total_rx = total, total_tx = "0" }
end

local function on(o)
  o = o or {}
  o.mqtt, o.clients = ON, o.clients or { [A] = client(5e9) }
  return Q.harness(o)
end

local function last(h, topic)
  local list = Q.to(h, topic)
  return list[#list] and F.json.decode(list[#list].payload)
end

local function saved(h)
  return h.fs.files[Q.DEVICES] and F.json.decode(h.fs.files[Q.DEVICES])
end

-- The state's value for the first device after n passes.
local function value(h, n)
  h.passes(n)
  return last(h, Q.STATE_TOPIC).d_00000001_data
end

local function device_ids(message)
  local out = {}
  for id in pairs(message.cmps) do
    out[#out + 1] = id:match("^d_.*")
  end
  table.sort(out)
  return out
end

-- Runs fn while module[name] raises a text that holds a MAC.
local function while_broken(module, name, fn)
  local real = module[name]
  module[name] = function() error("s3cret " .. A) end
  local ok, err = pcall(fn)
  module[name] = real
  assert(ok, err)
end

return {
  ["off: the router is not asked, there is no file and no device in any message"] = function(t)
    local h = Q.harness({ clients = { [A] = client(1) } })
    h.passes(15)
    t.eq({ h.asked, h.fs.files[Q.DEVICES] }, { 0, nil })
    for _, m in ipairs(h.sent) do
      t.ok(not m.payload:find('"d_', 1, true), m.payload)
    end
  end,

  ["on: one sensor per device, at 0, with its plain name as an attribute"] = function(t)
    local h = on({ aliases = { [A] = "Kitchen TV" } })
    h.passes(1)
    t.eq(last(h, Q.CONFIG_TOPIC).cmps.d_00000001_data, { p = "sensor", name = "Kitchen TV data",
      unique_id = "esim_autoswitch_d_00000001_data", default_entity_id = "sensor.esim_autoswitch_d_00000001_data",
      device_class = "data_size", unit_of_measurement = "GB", state_class = "total_increasing", expire_after = 180,
      value_template = "{{ value_json.d_00000001_data | default(none) }}", json_attributes_topic = Q.STATE_TOPIC,
      json_attributes_template = "{{ {'device': value_json.d_00000001_device | default(none)} | tojson }}" })
    local s = last(h, Q.STATE_TOPIC)
    t.eq({ s.d_00000001_data, s.d_00000001_device }, { 0, "Kitchen TV" })
    t.eq(h.fs.private[Q.DEVICES], true, "closed to others")
    t.ok(not h.fs.files[Q.MEMORY]:find(A, 1, true), "the MAC is not in mqtt.json")
  end,

  ["turned off after use: the sensors go once, and the file stays"] = function(t)
    local h = on()
    h.passes(1)
    local file = h.fs.files[Q.DEVICES]
    h.o.mqtt = nil
    t.eq({ h.passes(2) }, { 1, 2 })
    t.eq(last(h, Q.CONFIG_TOPIC).cmps.d_00000001_data, { p = "sensor" })
    t.eq(last(h, Q.STATE_TOPIC).d_00000001_data, nil)
    h.restart()
    h.passes(1)
    t.eq(device_ids(last(h, Q.CONFIG_TOPIC)), {})
    t.eq(h.fs.files[Q.DEVICES], file)
  end,

  ["the value is what is saved: every 10 minutes, and it never goes back after a power cut"] = function(t)
    local h = on()
    h.passes(1)
    h.o.clients[A] = client(6e9)
    t.eq(value(h, 9), 0, "counted, not saved yet")
    t.eq(value(h, 1), 1, "10 minutes")
    h.o.clients[A] = client("6500000000")
    t.eq(value(h, 5), 1)
    h.restart()
    h.o.clients[A] = client(5.5e9) -- the router's own total from its last hourly save
    t.eq(value(h, 12), 1)
    h.o.clients[A] = client(5.7e9)
    t.eq(value(h, 11), 1.2)
    t.eq(saved(h)[A].last, 5.7e9)
  end,

  ["WiFi to mobile data and back: only an interval that starts and ends on mobile data counts"] = function(t)
    local h = on({ dev = "wlan1" })
    h.passes(1)
    local total = 5e9
    local function use(gb, dev)
      total = total + gb * 1e9
      h.o.clients[A], h.o.dev = client(total), dev
      h.passes(1)
    end
    use(1, "wlan1")
    use(2, "rmnet_mhi0") -- the change itself: nobody knows which link it used
    use(4, "rmnet_mhi0")
    use(8, "wlan1")
    use(16, "wlan1")
    t.eq(value(h, 11), 4)
  end,

  ["a failed read keeps the sensors and the values, is logged once, and the eSIM values still go"] = function(t)
    local good = { [A] = client(5e9) }
    for name, broken in pairs({ failed = function() return { rc = 1, out = "" } end,
      slow = function() return { rc = 137, out = "" } end, throwing = function() error("s3cret " .. A) end,
      malformed = function() return { rc = 0, out = '{"clients":{"' .. A .. '":{"name":"s3cret"' } end }) do
      local h = on({ clients = good })
      h.passes(1)
      h.o.clients = { [A] = client(6e9) }
      t.eq(value(h, 10), 1, name)
      h.o.clients = broken
      t.eq({ h.passes(12) }, { 0, 12 }, name)
      t.eq({ last(h, Q.STATE_TOPIC).d_00000001_data, last(h, Q.STATE_TOPIC).p_0011_used }, { 1, 1.235 }, name)
      t.eq(#h.err, 1, name .. ": " .. table.concat(h.err, "\n"))
      t.ok(not h.err[1]:find("s3cret", 1, true) and not h.err[1]:find("02:00", 1, true), h.err[1])
      h.restart()
      h.passes(1)
      t.eq(device_ids(last(h, Q.CONFIG_TOPIC)), { "d_00000001_data" }, name .. ", right after a restart")
      h.o.clients = { [A] = client(6e9) }
      h.passes(1)
      t.ok(h.err[#h.err]:find("devices", 1, true), "its end is logged")
    end
  end,

  ["one failed read between two good ones loses nothing"] = function(t)
    local h = on()
    h.passes(1)
    h.o.clients = function() return { rc = 1, out = "" } end
    h.passes(1)
    h.o.clients = { [A] = client(6e9) }
    t.eq(value(h, 10), 1)
  end,

  ["WiFi use during a failed read is not counted as mobile data"] = function(t)
    local h = on()
    h.passes(1)
    h.o.clients, h.o.dev = function() return { rc = 1, out = "" } end, "wlan1"
    h.passes(1)
    h.o.clients, h.o.dev = { [A] = client(9e9) }, nil
    t.eq(value(h, 10), 0)
  end,

  ["a device absent from a reading was not measured there: WiFi use before its return is not mobile data"] = function(t)
    local h = on({ dev = "wlan1", clients = { [A] = client(6e9), [B] = client(1) } })
    h.passes(1)
    h.o.dev, h.o.clients = nil, { [B] = client(1) }
    h.passes(1)
    h.o.clients = { [A] = client(8e9), [B] = client(1) }
    h.passes(1)
    h.o.clients[A] = client(9e9)
    t.eq(value(h, 9), 1, "only what came after its return")
  end,

  ["absent while every reading was on mobile data: its growth counts; with WiFi in between it does not"] = function(t)
    for dev, want in pairs({ rmnet_mhi0 = 2, wlan1 = 0 }) do
      local h = on({ clients = { [A] = client(6e9), [B] = client(1) } })
      h.passes(1)
      h.o.dev, h.o.clients = dev, { [B] = client(1) }
      h.passes(1)
      h.o.dev, h.o.clients = nil, { [B] = client(1) }
      h.passes(1)
      h.o.clients = { [A] = client(8e9), [B] = client(1) }
      t.eq(value(h, 9), want, dev)
    end
  end,

  ["a file that is there but cannot be read: nothing is touched, and the next pass tries again"] = function(t)
    for _, how in ipairs({ true, "throws" }) do
      local h = on()
      h.passes(1)
      h.o.clients[A] = client(9e9)
      h.passes(10)
      local file, asked = h.fs.files[Q.DEVICES], h.asked
      h.restart()
      h.o.unreadable = { [Q.DEVICES] = how }
      t.eq({ h.passes(3) }, { 0, 3 }, "the last discovery stays, the eSIM values go")
      local s = last(h, Q.STATE_TOPIC)
      t.eq({ s.p_0011_used, s.d_00000001_data }, { 1.235 })
      t.eq({ h.asked, h.fs.files[Q.DEVICES] }, { asked, file })
      t.eq(#h.err, 1, table.concat(h.err, "\n"))
      t.ok(not h.err[1]:find("s3cret", 1, true), h.err[1])
      h.o.unreadable = nil
      t.eq(value(h, 1), 4)
      t.eq(last(h, Q.CONFIG_TOPIC).cmps.d_00000001_data.name, "Phone data")
    end
  end,

  ["no device was ever announced: a file that cannot be read does not hold back the eSIM sensors"] = function(t)
    local h = on({ unreadable = { [Q.DEVICES] = true } })
    h.fs.files[Q.DEVICES] = "{}"
    t.eq({ h.passes(2) }, { 1, 2 })
  end,

  ["a device part that throws anywhere: the eSIM values go, the sensors stay, no text of it is logged"] = function(t)
    local secret = "s3cret " .. A
    local real = discovery.devices
    for name, broken in pairs({
      step = { step = function() error(secret) end },
      published = { step = function() return { saved = { [A] = {} } } end },
      discovery = { discovery = function() error(secret) end },
    }) do
      local h = on()
      h.passes(1)
      h.o.step, discovery.devices = broken.step, broken.discovery or real
      local ok, sent = pcall(function() return { h.passes(3) } end)
      discovery.devices = real
      t.eq({ ok, sent }, { true, { 0, 3 } }, name)
      t.eq(last(h, Q.STATE_TOPIC).p_0011_used, 1.235, name)
      t.eq(#h.err, 1, name .. ": " .. table.concat(h.err, "\n"))
      t.ok(not h.err[1]:find("s3cret", 1, true) and not h.err[1]:find(A, 1, true), h.err[1])
      h.o.step = nil
      h.restart()
      h.passes(1)
      t.eq(device_ids(last(h, Q.CONFIG_TOPIC)), { "d_00000001_data" }, name)
    end
  end,

  ["looking for remembered sensors throws: no discovery on that pass, the eSIM values go, a fixed text is logged"] = function(t)
    local h = on()
    h.passes(1)
    h.restart()
    h.o.unreadable = { [Q.DEVICES] = true }
    while_broken(discovery, "without_devices", function() t.eq({ h.passes(3) }, { 0, 3 }) end)
    t.eq(last(h, Q.STATE_TOPIC).p_0011_used, 1.235)
    t.eq(#h.err, 1, table.concat(h.err, "\n"))
    t.ok(not h.err[1]:find("s3cret", 1, true) and not h.err[1]:find(A, 1, true), h.err[1])
  end,

  ["names that cannot be made do not lose the count: it goes on and is saved in time"] = function(t)
    local h = on()
    h.passes(1)
    h.o.clients[A] = client(7e9)
    h.passes(8)
    while_broken(mqtt_devices, "published", function() t.eq({ h.passes(11) }, { 0, 11 }) end)
    t.eq(saved(h)[A].bytes, 2e9)
    t.eq(value(h, 1), 2)
  end,

  ["devices that did not fit leave nothing behind"] = function(t)
    local o = { mqtt = ON }
    local pass, d = device_pass.new((Q.router(nil, o))), nil
    for i = 1, 201 do
      o.clients = { [string.format("02:00:00:00:01:%02X", i)] = client(1) }
      d = pass.step(d, i * 60)
    end
    local kept = 0
    for _ in pairs(d.mobile) do
      kept = kept + 1
    end
    t.eq(kept, 24)
  end,

  ["a save that throws is logged without the error's text"] = function(t)
    local h = on()
    h.passes(1)
    h.o.sync_error = "s3cret " .. A
    h.passes(11)
    t.eq(h.err, { "esim-autoswitchd: mqtt: devices: cannot save " .. Q.DEVICES })
  end,

  ["a device that is only absent keeps its sensor"] = function(t)
    local h = on({ clients = { [A] = client(1), [B] = client(1, "Tablet") } })
    h.passes(1)
    h.o.clients = { [B] = client(1, "Tablet") }
    t.eq({ h.passes(12) }, { 0, 12 })
    h.restart()
    h.passes(1)
    t.eq(device_ids(last(h, Q.CONFIG_TOPIC)), { "d_00000001_data", "d_00000002_data" })
  end,

  ["a save that fails: a new device is not sent, an old one keeps its value, one log line"] = function(t)
    local h = on({ fail = {} })
    h.passes(1)
    h.o.fail.rename = true
    h.o.clients = { [A] = client(7e9), [B] = client(1, "Tablet") }
    t.eq({ h.passes(12) }, { 0, 12 })
    t.eq(last(h, Q.STATE_TOPIC).d_00000001_data, 0)
    t.eq(#h.err, 1, table.concat(h.err, "\n"))
    t.ok(h.err[1]:find(Q.DEVICES, 1, true), h.err[1])
    h.o.fail.rename = nil
    t.eq({ h.passes(1) }, { 1, 1 })
    t.eq(last(h, Q.STATE_TOPIC).d_00000001_data, 2, "what was used meanwhile is not lost")
    t.eq(#device_ids(last(h, Q.CONFIG_TOPIC)), 2)
  end,

  ["a lost or damaged file: new keys, the old sensors go"] = function(t)
    for _, text in ipairs({ "", "{", '{"x":1}', false }) do
      local h = on()
      h.passes(1)
      h.fs.files[Q.DEVICES] = text or nil
      h.restart()
      h.passes(1)
      local cmps = last(h, Q.CONFIG_TOPIC).cmps
      t.eq(cmps.d_00000001_data, { p = "sensor" })
      t.eq(cmps.d_00000002_data.name, "Phone data")
      t.eq(last(h, Q.STATE_TOPIC).d_00000002_data, 0)
    end
  end,

  ["the 25th device is left out, logged once and without its name"] = function(t)
    local list = {}
    for i = 1, 24 do
      list[string.format("02:00:00:00:01:%02X", i)] = client(1, "Phone " .. i)
    end
    local h = on({ clients = list })
    h.passes(1)
    t.eq(#h.err, 0)
    list[A], list[B] = client(1, "Late one"), client(1, "Late two")
    h.passes(5)
    t.eq(#h.err, 1, table.concat(h.err, "\n"))
    t.ok(h.err[1]:find("24", 1, true) and not h.err[1]:find("Late", 1, true), h.err[1])
    t.eq({ #device_ids(last(h, Q.CONFIG_TOPIC) or { cmps = {} }), h.passes(1) }, { 0, 0, 1 })
    h.restart()
    h.passes(1)
    t.eq(#device_ids(last(h, Q.CONFIG_TOPIC)), 24)
  end,

  ["24 devices with hostile names: both whole messages parse and hold no MAC, no IP and no 12 digits in a row"] = function(t)
    local names = { "192.0.2.77", "02:00:00:00:01:03", "020000000104", "890000000000000001", 'q"\\\n', "\255\254",
      ("x"):rep(400) }
    local list = {}
    for i = 1, 24 do
      list[string.format("02:00:00:00:01:%02X", i)] = client(123456789012345, names[i] or ("Phone " .. i))
    end
    local h = on({ clients = list, first_id = 0x12345678 })
    h.passes(1)
    for _, c in pairs(list) do
      c.total_rx = 723456789012345
    end
    h.passes(60)
    local texts = {}
    for _, topic in ipairs({ Q.CONFIG_TOPIC, Q.STATE_TOPIC }) do
      local messages = Q.to(h, topic)
      local text = messages[#messages].payload
      t.ok(F.json.decode(text), "parses")
      t.ok(not text:find("02:00:00", 1, true) and not text:find("192.0.2.", 1, true), text)
      texts[#texts + 1] = text
    end
    C.no_long_digits(t, texts)
    t.eq(#device_ids(last(h, Q.CONFIG_TOPIC)), 24)
    t.eq(last(h, Q.STATE_TOPIC).d_12345679_data, 600000)
  end,
}
