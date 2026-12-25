-- mqtt_memory: a profile keeps its entity key for good, and a damaged file is harmless.
local memory = require("esim_autoswitch.mqtt_memory")
local F = require("io_fixtures")

-- Three ICCIDs with the same last 4 digits.
local X, Y, Z = "89000000000000010011", "89000000000000020011", "89000000000000030011"

local function rows(...)
  local out = {}
  for i, iccid in ipairs({ ... }) do
    out[i] = { iccid = iccid }
  end
  return out
end

local function file(files, fail)
  local fs = F.fs(files, fail)
  return memory.new({ read_file = fs.read_file, write_file = fs.write_file, rename = fs.rename, remove = fs.remove,
    sync_dir = fs.sync_dir, json = F.json, path = memory.PATH }), fs
end

return {
  ["colliding last-4 keys stay with their ICCID: reorder, removal, restart, return"] = function(t)
    local keys = memory.assign({}, rows(X, Y))
    t.eq(keys, { [X] = "p_0011", [Y] = "p_0011_2" })
    t.eq(memory.assign(keys, rows(Y, X)), keys, "reordered")
    t.eq(memory.assign(keys, rows(Y)), keys, "X removed: its key stays taken")
    local m, fs = file({})
    t.eq(m.save({ keys = keys, components = { p_0011_used = "sensor" } }), true)
    local again = file(fs.files).load()
    t.eq(again, { keys = keys, components = { p_0011_used = "sensor" } }, "a restart")
    local later = memory.assign(again.keys, rows(Z, Y, X))
    t.eq(later, { [X] = "p_0011", [Y] = "p_0011_2", [Z] = "p_0011_3" })
    t.eq(keys[Z], nil, "the argument is not changed")
  end,

  ["a missing or damaged file loads as empty; odd entries are dropped"] = function(t)
    local empty = { keys = {}, components = {} }
    for _, text in ipairs({ "", "{", "[]", "null", '{"keys":3,"components":[]}' }) do
      t.eq(file({ [memory.PATH] = text }).load(), empty, text)
    end
    t.eq(file({}).load(), empty)
    t.eq(memory.clean({ keys = { [X] = "p_0011", [Y] = "p_0011", [Z] = "p_9999", x = "p_1", [F.B] = 7 },
      components = { a = "sensor", b = "climate", [X] = "sensor", ["A b"] = "sensor", c = "binary_sensor" } }),
      { keys = { [X] = "p_0011" }, components = { a = "sensor", c = "binary_sensor" } })
  end,

  ["a failed save reports it and leaves the old file"] = function(t)
    local m, fs = file({ [memory.PATH] = "old" }, { rename = true })
    t.eq(m.save({ keys = {}, components = {} }), false)
    t.eq(fs.files, { [memory.PATH] = "old" })
  end,
}
