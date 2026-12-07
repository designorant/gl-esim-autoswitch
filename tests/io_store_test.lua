-- io/store: newest valid state wins on load; save is atomic and leaves its input alone.
local store = require("esim_autoswitch.io.store")
local F = require("io_fixtures")

local FLASH, RAM = "/etc/esim_autoswitch/state.json", "/tmp/esim_autoswitch/state.json"

local function with(files, fail, now)
  local fs = F.fs(files, fail)
  local s = store.new({ read_file = fs.read_file, write_file = fs.write_file, rename = fs.rename,
    remove = fs.remove, sync_dir = fs.sync_dir, json = F.json, now = function() return now or 1000 end })
  return s, fs
end

return {
  ["load takes the newer of two valid files"] = function(t)
    local s = with({ [FLASH] = '{"saved_at":100,"v":"flash"}', [RAM] = '{"saved_at":200,"v":"ram"}' })
    local state, source = s.load({ FLASH, RAM })
    t.eq(state, { saved_at = 200, v = "ram" })
    t.eq(source, RAM)
    state, source = with({ [FLASH] = '{"saved_at":300}', [RAM] = '{"saved_at":200}' }).load({ FLASH, RAM })
    t.eq(source, FLASH)
  end,

  ["load keeps the first of two with equal saved_at"] = function(t)
    local _, source = with({ [FLASH] = '{"saved_at":5}', [RAM] = '{"saved_at":5}' }).load({ FLASH, RAM })
    t.eq(source, FLASH)
  end,

  ["load skips corrupt and saved_at-less files"] = function(t)
    local s = with({ [FLASH] = '{"saved_at":100}', [RAM] = '{"saved_at":200' })
    t.eq(select(2, s.load({ FLASH, RAM })), FLASH, "truncated JSON")
    s = with({ [FLASH] = '{"saved_at":100}', [RAM] = '{"saved_at":"999"}' })
    t.eq(select(2, s.load({ FLASH, RAM })), FLASH, "text saved_at")
    s = with({ [FLASH] = '{"saved_at":100}', [RAM] = '[1,2]' })
    t.eq(select(2, s.load({ FLASH, RAM })), FLASH, "not an object")
  end,

  ["load returns nil when none is valid"] = function(t)
    local s = with({ [FLASH] = "", [RAM] = "garbage" })
    local state, source = s.load({ FLASH, RAM, "/missing" })
    t.eq(state, nil)
    t.eq(source, nil)
    t.eq(with({}).load({}), nil)
  end,

  ["load survives a read_file that throws"] = function(t)
    local s = store.new({ read_file = function() error("eio") end, json = F.json })
    t.eq(s.load({ FLASH }), nil)
  end,

  ["save writes saved_at through a tmp file and a rename"] = function(t)
    local s, fs = with({}, nil, 4242)
    t.eq(s.save(FLASH, { version = 1, profiles = {} }), true)
    t.eq(F.json.decode(fs.files[FLASH]), { version = 1, profiles = {}, saved_at = 4242 })
    t.eq(fs.files[FLASH .. ".tmp"], nil, "tmp is gone")
  end,

  ["save does not change its input"] = function(t)
    local s = with({})
    local state = { version = 1, saved_at = 1, profiles = { [F.A] = { total = 5 } } }
    s.save(FLASH, state)
    t.eq(state, { version = 1, saved_at = 1, profiles = { [F.A] = { total = 5 } } })
  end,

  ["a failed write leaves the target untouched"] = function(t)
    local s, fs = with({ [FLASH] = "old" }, { write = true })
    local ok, err = s.save(FLASH, { version = 1 })
    t.eq(ok, false)
    t.ok(err:find("write failed"), err)
    t.eq(fs.files[FLASH], "old")
    t.eq(fs.files[FLASH .. ".tmp"], nil)
  end,

  ["a failed rename leaves the target untouched and removes the tmp"] = function(t)
    local s, fs = with({ [FLASH] = "old" }, { rename = true })
    local ok, err = s.save(FLASH, { version = 1 })
    t.eq(ok, false)
    t.ok(err:find("rename failed"), err)
    t.eq(fs.files[FLASH], "old")
    t.eq(fs.files[FLASH .. ".tmp"], nil)
  end,

  ["an unencodable state fails without writing"] = function(t)
    local s, fs = with({ [FLASH] = "old" })
    local ok, err = s.save(FLASH, { bad = 0 / 0 })
    t.eq(ok, false)
    t.ok(err:find("encode failed"), err)
    t.eq(fs.files, { [FLASH] = "old" })
    local throwing = store.new({ json = { encode = function() error("cjson: NaN") end }, now = os.time })
    t.eq((throwing.save(FLASH, {})), false, "an encoder that throws")
    t.eq((s.save(FLASH, "x")), false, "not a table")
  end,

  ["save syncs the parent directory after the rename"] = function(t)
    local s, fs = with({})
    t.eq(s.save(FLASH, { version = 1 }), true)
    t.eq(fs.log, { "write:" .. FLASH .. ".tmp", "rename:" .. FLASH, "sync_dir:/etc/esim_autoswitch" })
  end,

  ["a failed directory sync fails the save"] = function(t)
    local s = with({ [FLASH] = "old" }, { sync_dir = true })
    local ok, err = s.save(FLASH, { version = 1 })
    t.eq(ok, false)
    t.ok(err:find("directory sync failed"), err)
  end,

  ["a store without a directory sync never reports a save"] = function(t)
    local fs = F.fs({})
    local s = store.new({ read_file = fs.read_file, write_file = fs.write_file, rename = fs.rename,
      remove = fs.remove, json = F.json, now = function() return 1 end })
    local ok, err = s.save(FLASH, { version = 1 })
    t.eq(ok, false)
    t.ok(err:find("not be durable"), err)
    t.eq(fs.files[FLASH], nil, "nothing written")
  end,

  ["dir_of: the parent directory of a path"] = function(t)
    t.eq(store.dir_of("/etc/esim_autoswitch/state.json"), "/etc/esim_autoswitch")
    t.eq(store.dir_of("state.json"), ".")
  end,
}
