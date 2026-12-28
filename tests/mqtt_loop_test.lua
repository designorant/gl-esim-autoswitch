-- mqtt_loop: when the discovery message goes out, what a failure does, and what is written.
local loop = require("esim_autoswitch.mqtt_loop")
local mqtt = require("esim_autoswitch.io.mqtt")
local mqtt_config = require("esim_autoswitch.mqtt_config")
local mqtt_memory = require("esim_autoswitch.mqtt_memory")
local Q = require("mqtt_fixtures")
local F, C = Q.F, Q.C

-- The real loop over the fixture router. h.passes(n) runs n passes, 60 s apart. h.up: seconds since boot.
local function harness(o, files)
  local p, h = Q.router(files, o)
  h.up, h.saves, h.sleeps = 1000, 0, {}
  local file = mqtt_memory.new({ read_file = p.read_file, write_file = p.write_private, rename = p.rename,
    remove = p.remove, sync_dir = p.sync_dir, json = p.json, path = mqtt_memory.PATH })
  local deps = {
    load_config = function() return mqtt_config.load(p.new_cursor) end,
    snapshot = function()
      if h.o.boom then
        error("boom")
      end
      return loop.snapshot(p)
    end,
    send = mqtt.new(p).send, json = p.json, version = "1.2.3", uptime = function() return h.up end, warn = p.warn,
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

local function cmps(m)
  return F.json.decode(m.payload).cmps
end

local function memory_of(h)
  return F.json.decode(h.fs.files[Q.MEMORY])
end

return {
  ["discovery at start, retained at QoS 1; then only the state, not retained, until an hour has passed"] = function(t)
    local h = harness()
    t.eq({ h.passes(1) }, { 1, 1 })
    t.eq({ h.sent[1].topic, h.sent[1].retain, h.sent[1].qos }, { Q.CONFIG_TOPIC, true, "1" })
    t.eq({ h.sent[2].topic, h.sent[2].retain, h.sent[2].qos }, { Q.STATE_TOPIC, false, "0" })
    t.eq({ h.passes(59) }, { 0, 59 })
    t.eq({ h.passes(2) }, { 1, 2 }, "hourly")
    h.restart()
    t.eq({ h.passes(1) }, { 1, 1 }, "a restart announces again")
  end,

  ["discovery when a profile changed, and when the broker did"] = function(t)
    local h = harness()
    h.passes(1)
    h.cursor.work.b.total_gb = "5"
    t.eq({ h.passes(2) }, { 1, 2 })
    h.o.mqtt = { host = "other.lan" }
    t.eq({ h.passes(2) }, { 1, 2 })
  end,

  ["a removed profile's components go out once as stubs, then not at all"] = function(t)
    local h = harness()
    h.passes(1)
    h.cursor.work.b = nil
    t.eq({ h.passes(2) }, { 1, 2 })
    t.eq(cmps(h.sent[1]).p_0022_used, { p = "sensor" })
    t.eq(memory_of(h).components.p_0022_used, nil)
    t.eq(memory_of(h).keys[F.B], "p_0022", "its key stays taken")
    h.passes(60)
    t.eq(cmps(Q.to(h, Q.CONFIG_TOPIC)[1]).p_0022_used, nil)
  end,

  ["a failed discovery is retried, stub and all, while the state still goes"] = function(t)
    local h = harness()
    h.passes(1)
    h.cursor.work.b = nil
    h.o.rc = function(m) return m.topic == Q.CONFIG_TOPIC and 5 or 0 end
    t.eq({ h.passes(2) }, { 2, 2 })
    t.eq(memory_of(h).components.p_0022_used, "sensor", "not forgotten before Home Assistant heard of it")
    h.o.rc = 0
    t.eq({ h.passes(2) }, { 1, 2 })
    t.eq(cmps(h.sent[1]).p_0022_used, { p = "sensor" })
  end,

  ["trouble is logged when it starts, when it changes and when it ends"] = function(t)
    local h = harness({ rc = 5 })
    h.passes(5)
    t.eq(#h.err, 1, table.concat(h.err, "\n"))
    h.o.rc = 127
    h.passes(3)
    t.eq(#h.err, 2)
    h.o.rc = 0
    h.passes(3)
    t.eq({ #h.err, h.err[3] }, { 3, "esim-autoswitchd: mqtt: publishing again" })
  end,

  ["an error inside a pass does not end the loop"] = function(t)
    local h = harness({ boom = true })
    t.eq({ h.passes(2) }, { 0, 0 })
    t.eq(#h.err, 1)
    h.o.boom = nil
    t.eq({ h.passes(1) }, { 1, 1 })
  end,

  ["the switcher's settings unreadable: the last discovery stays, nothing is written, the state goes"] = function(t)
    local h = harness()
    h.passes(1)
    local before, saves = h.fs.files[Q.MEMORY], h.saves
    h.o.uci_missing = true
    t.eq({ h.passes(70) }, { 0, 70 })
    t.eq(F.json.decode(h.sent[1].payload).problem, "ON")
    t.eq({ h.fs.files[Q.MEMORY], h.saves }, { before, saves })
    h.restart()
    t.eq({ h.passes(1) }, { 0, 1 }, "also right after a restart")
    h.o.uci_missing = nil
    h.passes(1)
    t.eq(cmps(h.sent[1]).p_0022_used.p, "sensor", "no stub")
  end,

  ["the memory file is written only when it changes, the keys before the first message"] = function(t)
    local h = harness({ rc = 5 })
    h.passes(3)
    t.eq({ h.saves, memory_of(h).keys[F.A] }, { 1, "p_0011" })
    h.o.rc = 0
    h.passes(130)
    t.eq(h.saves, 2, "the components, once")
    h.restart()
    h.passes(3)
    t.eq(h.saves, 2)
  end,

  ["a new key that cannot be saved holds the pass back, is logged once and is tried again"] = function(t)
    local h = harness({ fail = { rename = true } })
    t.eq({ h.passes(3) }, { 0, 0 })
    t.eq({ #h.err, h.saves }, { 1, 3 }, table.concat(h.err, "\n"))
    t.ok(h.err[1]:find("cannot save " .. Q.MEMORY, 1, true), h.err[1])
    h.o.fail.rename = nil
    t.eq({ h.passes(1) }, { 1, 1 })
    t.eq(memory_of(h).keys[F.A], "p_0011")
  end,

  ["an unsaved key never passes to another profile with its history"] = function(t)
    local x, y = "89000000000000010011", "89000000000000020011"
    local h = harness({ fail = { rename = true }, sections = { main = { [".type"] = "main", [".index"] = 0 },
      x = { [".type"] = "profile", [".index"] = 1, iccid = x },
      y = { [".type"] = "profile", [".index"] = 2, iccid = y } } })
    h.passes(2)
    for _, m in ipairs(h.sent) do
      t.ok(not m.payload:find("p_0011", 1, true), "sent: " .. m.payload)
    end
  end,

  ["saved keys work on with a file that cannot be written; only a new profile holds the messages back"] = function(t)
    local h = harness({ fail = {} })
    h.passes(1)
    h.o.fail.rename = true
    h.cursor.work.b.total_gb = "5" -- a new component, no new key
    t.eq({ h.passes(3) }, { 1, 3 })
    t.eq(#h.err, 1, table.concat(h.err, "\n"))
    h.cursor.work.c = { [".type"] = "profile", [".index"] = 3, iccid = F.C }
    t.eq({ h.passes(2) }, { 0, 0 })
    h.cursor.work.c, h.cursor.work.b = nil, nil
    t.eq({ h.passes(1) }, { 1, 1 })
    t.eq(cmps(h.sent[1]).p_0022_limit, { p = "sensor" }, "the unsaved component is still known")
  end,

  ["profiles whose last 4 digits collide keep their entities: reorder, removal, restart"] = function(t)
    local x, y = "89000000000000010011", "89000000000000020011"
    local function section(index, iccid, gb)
      return { [".type"] = "profile", [".index"] = index, iccid = iccid, total_gb = gb }
    end
    local h = harness({ sections = { main = { [".type"] = "main", [".index"] = 0 }, x = section(1, x, "1"),
      y = section(2, y, "2") } })
    local function limits()
      h.passes(1)
      local s = F.json.decode(Q.to(h, Q.STATE_TOPIC)[1].payload)
      return { s.p_0011_limit, s.p_0011_2_limit }
    end
    t.eq(limits(), { 1, 2 })
    h.cursor.work.x[".index"] = 3
    t.eq(limits(), { 1, 2 }, "reordered")
    h.restart()
    t.eq(limits(), { 1, 2 }, "restarted")
    h.cursor.work.x = nil
    h.restart()
    local after = limits()
    t.eq({ after[1], after[2] }, { nil, 2 }, "the first one removed")
  end,

  ["off or not valid while running: nothing is sent, and the loop goes on"] = function(t)
    local h = harness()
    h.passes(1)
    for _, over in ipairs({ { enabled = "0" }, { host = "" }, { host = "-x" } }) do
      h.o.mqtt = over
      t.eq({ h.passes(2) }, { 0, 0 })
    end
    h.o.mqtt = nil
    t.eq({ h.passes(1) }, { 0, 1 })
  end,

  ["run sleeps the rest of the interval, at least 1 s"] = function(t)
    local h = harness()
    h.stop_after = 3
    local cost = { 0, 20, 90 }
    h.o.rc = function(m)
      if m.topic == Q.STATE_TOPIC then
        h.up = h.up + table.remove(cost, 1)
      end
      return 0
    end
    t.raises(h.loop.run)
    t.eq(h.sleeps, { 60, 40, 1 })
  end,

  ["the last switch is found in the whole event log"] = function(t)
    local lines = { F.json.encode({ at = 1, kind = "switch_done", from = F.B, to = F.A, seconds = 41 }) }
    for i = 2, 60 do
      lines[i] = F.json.encode({ at = i, kind = "outage", iccid = F.A, cause = "no_data" })
    end
    local p = Q.router({ [C.LIVE] = Q.live(), [C.EVENTS] = table.concat(lines, "\n") .. "\n" })
    t.eq(select(2, loop.snapshot(p)), "Switched from Beta's; x to Alpha in 41 s.")
  end,
}
