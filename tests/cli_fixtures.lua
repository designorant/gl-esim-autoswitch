-- A fixture router for the CLI tests: fake shell, files, UCI cursor and instance lock.
local F = require("io_fixtures")

local C = {}

C.T0 = 1800000000 -- 2027-01-15 08:00:00 UTC
C.FLASH, C.LIVE = "/etc/esim_autoswitch/state.json", "/tmp/esim_autoswitch/state.json"
C.EVENTS, C.STOP = "/etc/esim_autoswitch/events.log", "/tmp/esim_autoswitch/stop"
C.ADJUST, C.REARM = "/etc/esim_autoswitch/adjust.json", "/etc/esim_autoswitch/rearm.json"

C.CARD = '{"code":200,"data":{"profile_list":['
  .. '{"iccid":"' .. F.SEED .. '","class":1,"state":0,"sp_name":"Seed"},'
  .. '{"iccid":"' .. F.A .. '","class":2,"state":1,"nk_name":"Alpha"},'
  .. '{"iccid":"' .. F.B .. '","class":2,"state":0,"sp_name":"Beta\'s; x"}]}}'

C.UCI = {
  main = { [".type"] = "main", [".index"] = 0 },
  a = { [".type"] = "profile", [".index"] = 1, iccid = F.A, name = "Alpha", total_gb = "10", roaming_gb = "4",
    next_reset = "2027-02-01", ["repeat"] = "monthly" },
  b = { [".type"] = "profile", [".index"] = 2, iccid = F.B }, -- unnamed: config uses the ICCID as its name
}

-- A state file's text: A active, some usage, two alerts. over replaces top-level keys.
function C.state(over)
  local s = {
    version = 1, saved_at = C.T0 - 60, active_iccid = F.A, switch_times = {},
    profiles = { [F.A] = { total = 1234567890, roaming = 500000000 }, [F.B] = { total = 0, roaming = 0,
      cooldown_until = C.T0 + 600 } },
    alerts = { exhausted = false, fuse = true, stock_cap = true, unmanaged = false },
  }
  for k, v in pairs(over or {}) do
    s[k] = v
  end
  return F.json.encode(s)
end

-- A fixture router. files: path -> content. o: {uci (get_all's result; false: no package), lock (false: held
-- elsewhere), fail (F.fs failures)}.
-- Returns the prims, the printed lines, the run calls, the fs and the stderr lines.
function C.router(files, replies, o)
  o = o or {}
  local fs = F.fs(files or {}, o.fail)
  local run, calls = F.runner(replies or { { '"status"', { rc = 0, out = C.CARD } } })
  local out, err = {}, {}
  local uci = o.uci == nil and C.UCI or o.uci
  local p = {
    run = run, read_file = fs.read_file, write_file = fs.write_file, rename = fs.rename, remove = fs.remove,
    sync_dir = fs.sync_dir, link = fs.link, mtime = fs.mtime, list = fs.list, json = F.json, now = function() return C.T0 end,
    random_id = function() return "00ff00ff00ff00ff00ff00ff" end,
    date = function(fmt, t) return os.date("!" .. fmt, t) end,
    new_cursor = function()
      return { get_all = function() return uci or nil end, get = function() return nil end }
    end,
    sleep = function() end,
    warn = function(line) err[#err + 1] = line end,
    print = function(line) out[#out + 1] = line end,
    locks = 0,
  }
  function p.acquire_lock()
    p.locks = p.locks + 1
    if o.lock == false then
      return false
    end
    return true
  end
  return p, out, calls, fs, err
end

-- Fails the test when any line holds a run of 12 or more digits.
function C.no_long_digits(t, lines)
  for _, line in ipairs(lines) do
    for d in line:gmatch("%d+") do
      t.ok(#d < 12, "long digit run printed: " .. line)
    end
  end
end

function C.find(lines, pattern)
  for i, line in ipairs(lines) do
    if line:find(pattern) then
      return line, i
    end
  end
  return nil
end

return C
