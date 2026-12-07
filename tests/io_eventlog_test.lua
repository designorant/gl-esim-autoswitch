-- io/eventlog: JSON lines with a bounded size.
local eventlog = require("esim_autoswitch.io.eventlog")
local F = require("io_fixtures")

local LOG = "/etc/esim_autoswitch/events.log"

local function with(files, fail)
  local fs = F.fs(files, fail)
  local log = eventlog.new({ read_file = fs.read_file, write_file = fs.write_file, rename = fs.rename,
    remove = fs.remove, json = F.json, path = LOG })
  return log, fs
end

local function count_lines(text)
  local n = 0
  for _ in text:gmatch("[^\n]+") do
    n = n + 1
  end
  return n
end

local function lines(from, to)
  local out = {}
  for i = from, to do
    out[#out + 1] = '{"n":' .. i .. "}"
  end
  return table.concat(out, "\n") .. "\n"
end

return {
  ["append adds one JSON line"] = function(t)
    local log, fs = with({})
    t.eq(log.append({ at = 1, kind = "switch" }), true)
    t.eq(fs.files[LOG], '{"at":1,"kind":"switch"}\n')
    log.append({ at = 2, kind = "reset" })
    t.eq(fs.files[LOG], '{"at":1,"kind":"switch"}\n{"at":2,"kind":"reset"}\n')
    t.eq(fs.files[LOG .. ".tmp"], nil)
  end,

  ["append repairs a file that lost its last newline"] = function(t)
    local log, fs = with({ [LOG] = '{"n":1}' })
    log.append({ n = 2 })
    t.eq(fs.files[LOG], '{"n":1}\n{"n":2}\n')
  end,

  ["no trim up to 250 lines"] = function(t)
    local log, fs = with({ [LOG] = lines(1, 249) })
    log.append({ n = 250 })
    t.eq(count_lines(fs.files[LOG]), 250)
  end,

  ["past 250 lines the file keeps the last 200"] = function(t)
    local log, fs = with({ [LOG] = lines(1, 250) })
    log.append({ n = 251 })
    t.eq(count_lines(fs.files[LOG]), 200)
    local events = log.tail(200)
    t.eq(events[1], { n = 52 })
    t.eq(events[200], { n = 251 })
  end,

  ["tail returns the last n events oldest first"] = function(t)
    local log = with({ [LOG] = lines(1, 5) })
    t.eq(log.tail(2), { { n = 4 }, { n = 5 } })
    t.eq(#log.tail(50), 5)
    t.eq(#log.tail(), 5, "n missing: all")
    t.eq(log.tail(0), {})
    t.eq(with({}).tail(10), {}, "no file")
  end,

  ["tail skips corrupt lines"] = function(t)
    local log = with({ [LOG] = '{"n":1}\n{"n":\ngarbage\n42\n{"n":2}\n' })
    t.eq(log.tail(10), { { n = 1 }, { n = 2 } })
  end,

  ["a failed write leaves the log as it was"] = function(t)
    local log, fs = with({ [LOG] = '{"n":1}\n' }, { rename = true })
    local ok, err = log.append({ n = 2 })
    t.eq(ok, false)
    t.ok(err:find("rename failed"), err)
    t.eq(fs.files, { [LOG] = '{"n":1}\n' })
  end,

  ["an unencodable event is refused"] = function(t)
    local log, fs = with({})
    t.eq((log.append({ x = 0 / 0 })), false)
    t.eq(fs.files, {})
  end,
}
