-- io/nixfile: the instance lock and the synced write, on a fake nixio.
local nixfile = require("esim_autoswitch.io.nixfile")
local unpack = unpack or table.unpack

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
}
