-- mqtt_devices: the running count per device, its keys and the name that may be shown.
local devices = require("esim_autoswitch.mqtt_devices")

local A, B = "02:00:00:00:00:0A", "02:00:00:00:00:0B"

local function row(total, name)
  return { name = name or "Phone", total = total }
end

-- One device through a list of readings {total, counts}. Returns its bytes after each.
local function count(readings)
  local state, out = {}, {}
  for i, r in ipairs(readings) do
    state = devices.account(state, { [A] = row(r[1]) }, r[2] and { [A] = true } or {})
    out[i] = state[A].bytes
  end
  return out, state
end

local function ids(...)
  local list = { ... }
  return function() return table.remove(list, 1) end
end

local function label(name)
  return devices.published({ [A] = { key = "d_0a1b2c3d", name = name, last = 0, bytes = 0 } })[1].name
end

return {
  ["a new device starts at 0; only what is used on mobile data adds up"] = function(t)
    t.eq({ (count({ { 5000, true }, { 5100, true }, { 5900, false }, { 6000, true } })) }, { { 0, 100, 100, 200 } })
  end,

  ["a total that goes down adds nothing: a clear, and a power cut that brings an old total back"] = function(t)
    local bytes, state = count({ { 1000, true }, { 1500, true }, { 0, true }, { 70, true }, { 40, true }, { 90, true } })
    t.eq(bytes, { 0, 500, 500, 570, 570, 620 })
    t.eq(state[A].last, 90)
  end,

  ["an absent device stays as it is, a renamed one gets its new name, and the argument is not changed"] = function(t)
    local before = { [A] = { key = "d_00000001", name = "Old", last = 10, bytes = 4 },
      [B] = { key = "d_00000002", name = "Tablet", last = 7, bytes = 7 } }
    t.eq(devices.account(before, { [A] = row(15, "New") }, { [A] = true, [B] = true }), {
      [A] = { key = "d_00000001", name = "New", last = 15, bytes = 9 }, [B] = before[B] })
    t.eq(before[A], { key = "d_00000001", name = "Old", last = 10, bytes = 4 })
  end,

  ["the 25th device is left out and counted; the first 24 stay"] = function(t)
    local rows = {}
    for i = 1, 24 do
      rows[string.format("02:00:00:00:01:%02X", i)] = row(1)
    end
    local state, left = devices.account({}, rows, {})
    t.eq(left, 0)
    rows["02:00:00:00:00:01"] = row(1) -- sorts before the others
    local after, left_now = devices.account(state, rows, {})
    t.eq({ left_now, after }, { 1, state })
  end,

  ["only the devices named as measured on mobile data count"] = function(t)
    local before = { [A] = { key = "d_00000001", name = "a", last = 1, bytes = 0 },
      [B] = { key = "d_00000002", name = "b", last = 1, bytes = 0 } }
    local out = devices.account(before, { [A] = row(5), [B] = row(5) }, { [B] = true })
    t.eq({ out[A].bytes, out[A].last, out[B].bytes }, { 0, 5, 4 })
  end,

  ["a key is random, never in use already, and given once"] = function(t)
    local state = { [A] = { key = "d_00000001", name = "", last = 0, bytes = 0 }, [B] = { name = "", last = 0, bytes = 0 } }
    local out = devices.keyed(state, ids("0000000199", "abcdef0199"))
    t.eq({ out[A].key, out[B].key, state[B].key }, { "d_00000001", "d_abcdef01" })
    local none, ok = devices.keyed(state, function() return nil end)
    t.eq({ none[A], none[B], ok }, { state[A], nil, false }, "no random number, no new device")
  end,

  ["a damaged file: odd entries go, and two devices never share a key"] = function(t)
    local good = { key = "d_0a1b2c3d", name = "Phone", last = 5, bytes = 3 }
    local function with(over)
      local e = { key = "d_00000009", name = "x", last = 1, bytes = 1 }
      for k, v in pairs(over) do
        e[k] = v
      end
      return e
    end
    for _, bad in ipairs({ with({ key = "p_0011" }), with({ key = 7 }), with({ last = "5" }), with({ bytes = -1 }),
      with({ bytes = 0 / 0 }), with({ last = 1e300 }), with({ last = 0.5 }), with({ bytes = math.huge }), with({ name = 3 }), 3 }) do
      t.eq(devices.clean({ [A] = good, [B] = bad }), { [A] = good })
    end
    t.eq(devices.clean({ [A] = good, [B] = good }), {}, "nobody can tell whose history it is")
    t.eq(devices.clean({ x = good }), {})
    for _, v in ipairs({ 3, "x", {} }) do
      t.eq(devices.clean(v), {})
    end
    t.eq(devices.clean(nil), {})
  end,

  ["a name that holds an address, or nothing, is replaced; any other is shown"] = function(t)
    for _, bad in ipairs({ "", "  ", "\1", "192.0.2.7", "tv 192.0.2.7 x", "ip-192-0-2-7", "192\0010\0012\0017",
      "02:00:00:00:00:0a", "TV 02-00-00-00-00-0A", "02_00_00_00_00_0a", "02 00 00 00 00 0a", "0200.0000.000a",
      "ESP_02000000000A", "x02000000000ax", "020000-00000a", "02 - 00 - 00 - 00 - 00 - 0a", "2:0:0:0:0:a",
      "02\194\18300\194\18300\194\18300\194\18300\194\1830a", "fe80::1", "2001:db8:0:1::7", "tv ::1",
      "890000000000000001" }) do
      t.eq(label(bad), "Device 0a1b2c3d", bad)
    end
    for _, good in ipairs({ "Phone", "Anna's iPad (2)", "Galaxy-S24", "ESP_00000A", "Caf\195\169", "TV: 4K 55" }) do
      t.eq(label(good), good)
    end
  end,

  ["published: a plain list in key order, without the MAC and the router's total"] = function(t)
    t.eq(devices.published({ [A] = { key = "d_00000002", name = "b", last = 9, bytes = 2 },
      [B] = { key = "d_00000001", name = "a", last = 9, bytes = 1 } }),
      { { key = "d_00000001", name = "a", bytes = 1 }, { key = "d_00000002", name = "b", bytes = 2 } })
  end,
}
