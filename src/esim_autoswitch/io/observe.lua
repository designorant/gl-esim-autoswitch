-- Builds the Observation engine.tick reads (plan-v2 "Observation") from the adapters. Never raises: every reading
-- runs under pcall, and a failed or throwing reading is nil, which the engine treats as unknown.
-- M.new({netdev, modem, esim, uciconf, probe, read_file, json, now, date, uptime, mtime}) -> {build}
--   uptime() -> seconds since boot (the monotonic clock: M.parse_uptime of /proc/uptime) | nil.
--   mtime(path) -> the file's modification time (epoch) | nil.
--   netdev, modem, esim, uciconf, probe: adapter objects from io/*.lua. read_file(path) -> content | nil, where an
--   empty existing file reads as "" (the clock flag is 0 bytes). now() -> epoch. date(format, epoch) -> string (os.date).
--   build(cfg, tick_no, enable_result, want_signal) -> obs
--     tick_no counts ticks from 0; ticks 0, 10, 20, ... also read signal and stock_cap (to limit AT and UCI traffic),
--     other ticks leave them nil. want_signal(active_iccid) -> bool is the caller's question (signal_rule.want): on
--     any other tick, a true answer also reads signal (never stock_cap), so one signal read per tick at most. A
--     missing, false, non-boolean or throwing answer adds no read. enable_result is the last enable's "ok" | "fail" | nil, passed through.
--     has_ip4 and has_ip6: the cellular interface holds an IPv4 / a global IPv6 address (true | false | nil);
--     has_ip is has_ip4, kept for the outage rule.
--     adjust, rearm: <state_dir>/adjust.json and rearm.json decoded (the owner's requests), when they exist. A
--     rearm.json that does not decode to an object reads as {partial = true, mtime = mtime(path)} (seed.rearm).
--     mono: uptime(), the monotonic time of the reading (seed.lua's timer); tick_no: the tick_no argument.
--     data_ok: the data probe's answer (true | false | nil) on every tick with cfg.probe on and has_ip true; nil
--     otherwise, and the probe is not run.

local util = require("esim_autoswitch.util")

local M = {}

M.SLOW_EVERY = 10

-- "12345.67 54321.00\n" (/proc/uptime) -> 12345.67; anything else -> nil.
function M.parse_uptime(text)
  local v = type(text) == "string" and tonumber(text:match("^%s*(%d+%.?%d*)%s")) or nil
  return v
end

-- The first result of fn(...), or nil when it raises.
local function try(fn, ...)
  local ok, v = pcall(fn, ...)
  if ok then
    return v
  end
  return nil
end

-- adapter[name](a, b), or nil when the adapter is missing or the call raises.
local function call(adapter, name, a, b)
  return try(function()
    return adapter[name](a, b)
  end)
end

function M.new(deps)
  local netdev, modem, esim, uciconf, probe = deps.netdev, deps.modem, deps.esim, deps.uciconf, deps.probe
  local read_file, json, now, date = deps.read_file, deps.json, deps.now, deps.date
  local obj = {}

  -- True when the flag is "none" (no check) or the flag file exists.
  local function clock_ok(flag)
    if flag == "none" then
      return true
    end
    if type(flag) ~= "string" then
      return nil
    end
    return try(function()
      return read_file(flag) ~= nil
    end)
  end

  -- <state_dir>/<name> decoded, when it exists and holds an object; a request file that exists but does not decode
  -- reads as empty(path) (nil when empty is nil).
  local function request(state_dir, name, empty)
    local path = tostring(state_dir) .. "/" .. name
    return try(function()
      local text = read_file(path)
      if type(text) ~= "string" then
        return nil
      end
      local v = json.decode(text)
      if type(v) == "table" then
        return v
      end
      return empty and empty(path) or nil
    end)
  end

  local function partial(path)
    return { partial = true, mtime = deps.mtime and call(deps, "mtime", path) or nil }
  end

  function obj.build(cfg, tick_no, enable_result, want_signal)
    cfg = type(cfg) == "table" and cfg or {}
    local t = try(now)
    local today = t and try(date, "%Y-%m-%d", t)
    local obs = {
      now = t,
      today = type(today) == "string" and today or nil,
      clock_ok = clock_ok(cfg.clock_flag),
      bytes = call(netdev, "bytes", cfg.ifname),
      esim = call(esim, "status"),
      reg = call(modem, "registration", cfg.bus),
      mcc = call(modem, "mcc", cfg.bus),
      has_ip = call(netdev, "has_ip", cfg.ifname),
      has_ip6 = call(netdev, "has_ip6", cfg.ifname),
      adjust = request(cfg.state_dir, "adjust.json", nil),
      rearm = request(cfg.state_dir, "rearm.json", partial),
      enable_result = enable_result,
      mono = deps.uptime and call(deps, "uptime") or nil,
      tick_no = type(tick_no) == "number" and tick_no or nil,
    }
    obs.has_ip4 = obs.has_ip
    if cfg.probe == true and obs.has_ip == true then
      obs.data_ok = call(probe, "check", cfg.ifname, cfg.probe_hosts)
    end
    local slow = type(tick_no) == "number" and tick_no % M.SLOW_EVERY == 0
    if slow or (type(want_signal) == "function" and try(want_signal, util.esim_active(obs.esim)) == true) then
      obs.signal = call(modem, "signal", cfg.bus)
    end
    if slow then
      obs.stock_cap = call(uciconf, "stock_cap", cfg.slot, cfg.stock_section)
    end
    return obs
  end

  return obj
end

return M
