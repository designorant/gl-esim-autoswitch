-- io/nixfile: the instance lock and the synced write, on a fake nixio.
local nixfile = require("esim_autoswitch.io.nixfile")
local unpack = unpack or table.unpack

-- A fake nixio on real files, for the modes: open and open_flags as luci-lib-nixio's file.c, here through sh, where
-- `set -C` is O_EXCL and the umask gives the mode.
local function on_disk()
  local function quiet(cmd)
    local rc = os.execute(cmd .. " 2>/dev/null")
    return rc == 0 or rc == true
  end
  return {
    fs = { unlink = os.remove },
    open_flags = function(...) return table.concat({ ... }, " ") end,
    open = function(path, flags, mode)
      if flags ~= "w" and (flags ~= "wronly creat excl" or mode ~= "rw-------") then
        error("unexpected open: " .. tostring(flags) .. " " .. tostring(mode))
      end
      if not quiet(flags == "w" and "umask 022; : >'" .. path .. "'" or "umask 077; set -C; : >'" .. path .. "'") then
        return nil, 17, "File exists"
      end
      local f = io.open(path, "wb")
      return { write = function(_, s) f:write(s) return #s end, sync = function() return true end,
        close = function() return f:close() end }
    end,
  }
end

-- A fake nixio. o: {open_fail, lock (results of f:lock), writes (byte counts returned per write; default all),
-- no_sync, sync_fail}. n.log lists the calls; n.files[path] holds what was written.
local function fake(o)
  o = o or {}
  local n = { log = {}, files = {} }
  local writes = o.writes and { unpack(o.writes) } or nil
  function n.open(path, flags)
    n.log[#n.log + 1] = "open:" .. path .. ":" .. flags
    if o.open_fail then
      return nil, 2, "No such file or directory"
    end
    n.files[path] = ""
    local f = {}
    function f:lock(cmd)
      n.log[#n.log + 1] = "lock:" .. cmd
      return unpack(o.lock or { true })
    end
    function f:write(data)
      local count = #data
      if writes then
        count = table.remove(writes, 1)
      end
      if type(count) == "number" and count > 0 then
        n.files[path] = n.files[path] .. data:sub(1, count)
      end
      n.log[#n.log + 1] = "write:" .. tostring(count)
      if count == nil then
        return nil, 28, "No space left on device"
      end
      return count
    end
    if not o.no_sync then
      function f:sync()
        n.log[#n.log + 1] = "sync"
        if o.sync_fail then
          return nil, 5, "I/O error"
        end
        return true
      end
    end
    function f:close()
      n.log[#n.log + 1] = "close"
      return true
    end
    return f
  end
  return n
end

local LOCK = "/var/lock/esim_autoswitch.lock"

return {
  ["lock: true while this process holds it; the file stays open"] = function(t)
    local n = fake()
    t.eq(nixfile.new({ nixio = n }).lock(LOCK), true)
    t.eq(n.log, { "open:" .. LOCK .. ":w", "lock:tlock" })
  end,

  ["lock: false without an error when another process holds it, and the file is closed"] = function(t)
    for _, code in ipairs({ 11, 13 }) do
      local n = fake({ lock = { false, code, "Resource temporarily unavailable" } })
      local ok, err = nixfile.new({ nixio = n }).lock(LOCK)
      t.eq({ ok, err }, { false, nil })
      t.eq(n.log[#n.log], "close")
    end
  end,

  ["lock: false with the reason when the file will not open or lock"] = function(t)
    local ok, err = nixfile.new({ nixio = fake({ open_fail = true }) }).lock(LOCK)
    t.eq({ ok, err }, { false, "cannot open " .. LOCK .. ": No such file or directory" })
    ok, err = nixfile.new({ nixio = fake({ lock = { false, 37, "No locks available" } }) }).lock(LOCK)
    t.eq({ ok, err }, { false, "cannot lock " .. LOCK .. ": No locks available" })
  end,

  ["write_file: writes every byte across short writes, syncs, then closes"] = function(t)
    local n = fake({ writes = { 3, 2, 5 } })
    local ok, err = nixfile.new({ nixio = n }).write_file("/etc/x.tmp", "0123456789")
    t.eq({ ok, err }, { true, nil })
    t.eq(n.files["/etc/x.tmp"], "0123456789")
    t.eq(n.log, { "open:/etc/x.tmp:w", "write:3", "write:2", "write:5", "sync", "close" })
  end,

  ["write_private: the file is 0600 in an open directory, also over an old open file and a symlink"] = function(t)
    local shell = require("shell_fixtures")
    local dir = shell.sh("mktemp -d"):match("%S+")
    shell.sh("chmod 755 " .. dir .. "; echo old >" .. dir .. "/a; chmod 644 " .. dir .. "/a; echo other >" .. dir
      .. "/target; chmod 644 " .. dir .. "/target; ln -s " .. dir .. "/target " .. dir .. "/b")
    local x = nixfile.new({ nixio = on_disk() })
    for _, name in ipairs({ "a", "b", "c" }) do
      t.eq({ x.write_private(dir .. "/" .. name, "secret") }, { true }, name)
    end
    local out = shell.sh("cd " .. dir .. "; ls -l a b c target | cut -c1-10; cat a b c target; rm -rf " .. dir)
    t.eq(out, ("-rw-------\n"):rep(3) .. "-rw-r--r--\nsecretsecretsecretother\n")
  end,

  ["write_private: created exclusively as 0600 from the open on; what is in the way is an error"] = function(t)
    local log = {}
    local n = { fs = { unlink = function(path) log[#log + 1] = "unlink:" .. path end },
      open_flags = function(...) return table.concat({ ... }, "|") end,
      open = function(...)
        log[#log + 1] = "open:" .. table.concat({ ... }, ":")
        return nil, 17, "File exists"
      end }
    t.eq({ nixfile.new({ nixio = n }).write_private("/x/a", "s") }, { false, "File exists" })
    t.eq(log, { "unlink:/x/a", "open:/x/a:wronly|creat|excl:rw-------" })
  end,

  ["read_strict: the whole file, an empty one as \"\", and a failed open or read as an error"] = function(t)
    local function read(parts, code)
      local closed = 0
      local f = { read = function() return table.remove(parts, 1) or nil, code, "No such process" end,
        close = function() closed = closed + 1 end }
      local text, err = nixfile.new({ nixio = { open = function() return f end } }).read_strict("/proc/7/cmdline")
      return { text, err, closed = closed }
    end
    t.eq(read({ "ab", "c", "" }), { "abc", nil, closed = 1 })
    t.eq(read({ "" }), { "", nil, closed = 1 })
    t.eq(read({}, 3), { nil, "No such process", closed = 1 })
    t.eq(read({ "ab" }, 3), { nil, "No such process", closed = 1 }, "part of it is not enough")
    t.eq({ nixfile.new({ nixio = fake({ open_fail = true }) }).read_strict("/x") }, { nil, "No such file or directory" })
  end,

  ["lstat: the path's own type, owner and mode; nil and the errno on an error"] = function(t)
    t.eq({ nixfile.new({ nixio = { fs = { lstat = function() return nil, 2, "x" end } } }).lstat("/s/a") }, { nil, 2 })
    local st = { type = "lnk", uid = 0, modestr = "rwxrwxrwx" }
    t.eq(nixfile.new({ nixio = { fs = { lstat = function(path) return path == "/s/a" and st or nil end } } })
      .lstat("/s/a"), st)
    for _, f in ipairs({ function() return nil, 2, "No such file or directory" end, function() error("boom") end }) do
      t.eq(nixfile.new({ nixio = { fs = { lstat = f } } }).lstat("/s/a"), nil)
    end
  end,

  ["write_file: empty data makes an empty file"] = function(t)
    local n = fake()
    t.eq(nixfile.new({ nixio = n }).write_file("/etc/x.tmp", ""), true)
    t.eq(n.files["/etc/x.tmp"], "")
    t.eq(n.log, { "open:/etc/x.tmp:w", "sync", "close" })
  end,

  ["write_file: a failed or empty write, or a failed sync, is an error and the file is closed"] = function(t)
    for _, o in ipairs({ { writes = { 4, nil } }, { writes = { 0 } }, { sync_fail = true } }) do
      local n = fake(o)
      local ok, err = nixfile.new({ nixio = n }).write_file("/etc/x.tmp", "0123456789")
      t.eq(ok, false)
      t.ok(type(err) == "string" and err ~= "", tostring(err))
      t.eq(n.log[#n.log], "close")
    end
    local ok, err = nixfile.new({ nixio = fake({ open_fail = true }) }).write_file("/etc/x.tmp", "x")
    t.eq({ ok, err }, { false, "No such file or directory" })
  end,

  -- Ruling F2 flips the earlier "a nixio file without sync still writes": an unsynced write is not durable.
  ["write_file: a nixio file without sync is an error"] = function(t)
    local n = fake({ no_sync = true })
    local ok, err = nixfile.new({ nixio = n }).write_file("/etc/x.tmp", "abc")
    t.eq(ok, false)
    t.ok(err:find("sync failed"), err)
    t.eq(n.log, { "open:/etc/x.tmp:w", "write:3", "close" })
  end,

  ["sync_dir: opens the directory read-only, syncs it and closes it"] = function(t)
    local n = fake()
    t.eq(nixfile.new({ nixio = n }).sync_dir("/etc/esim_autoswitch"), true)
    t.eq(n.log, { "open:/etc/esim_autoswitch:r", "sync", "close" })
  end,

  ["sync_dir: a failed open or sync, or no sync, is an error"] = function(t)
    for _, o in ipairs({ { open_fail = true }, { sync_fail = true }, { no_sync = true } }) do
      local ok, err = nixfile.new({ nixio = fake(o) }).sync_dir("/etc/esim_autoswitch")
      t.eq(ok, false)
      t.ok(type(err) == "string" and err ~= "", tostring(err))
    end
  end,

  ["link: true on success; EEXIST says exists; another error does not"] = function(t)
    local seen = {}
    local function fs(result)
      return { fs = { link = function(a, b)
        seen[#seen + 1] = { a, b }
        return result[1], result[2], result[3]
      end } }
    end
    t.eq(nixfile.new({ nixio = fs({ true }) }).link("/s/a.tmp", "/s/a"), true)
    t.eq(seen[1], { "/s/a.tmp", "/s/a" })
    local ok, err, exists = nixfile.new({ nixio = fs({ nil, 17, "File exists" }) }).link("/s/a.tmp", "/s/a")
    t.eq({ ok, exists }, { false, true })
    t.ok(err:find("File exists"), err)
    ok, err, exists = nixfile.new({ nixio = fs({ nil, 28, "No space left on device" }) }).link("/s/a.tmp", "/s/a")
    t.eq({ ok, exists }, { false, false })
  end,

  ["mtime: the stat field, or nil when stat fails or raises"] = function(t)
    local function stat(fn) return { fs = { stat = fn } } end
    t.eq(nixfile.new({ nixio = stat(function(path, field)
      return (path == "/s/a" and field == "mtime") and 1800000000 or nil
    end) }).mtime("/s/a"), 1800000000)
    t.eq(nixfile.new({ nixio = stat(function() return nil, 2, "No such file or directory" end) }).mtime("/s/a"), nil)
    t.eq(nixfile.new({ nixio = stat(function() error("boom") end) }).mtime("/s/a"), nil)
  end,
}
