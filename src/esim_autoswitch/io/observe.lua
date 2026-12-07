-- Builds the Observation engine.tick reads (plan-v2 "Observation") from the adapters. Never raises: every reading
-- runs under pcall, and a failed or throwing reading is nil, which the engine treats as unknown.
-- M.new({netdev, modem, esim, uciconf, probe, read_file, json, now, date}) -> {build}
--   netdev, modem, esim, uciconf, probe: adapter objects from io/*.lua. read_file(path) -> content | nil, where an
--   empty existing file reads as "" (the clock flag is 0 bytes). now() -> epoch. date(format, epoch) -> string (os.date).
--   build(cfg, tick_no, enable_result) -> obs
--     tick_no counts ticks from 0; ticks 0, 10, 20, ... also read signal and stock_cap (to limit AT and UCI traffic),
--     other ticks leave them nil. enable_result is the last enable's "ok" | "fail" | nil, passed through.
--     has_ip4 and has_ip6: the cellular interface holds an IPv4 / a global IPv6 address (true | false | nil);
--     has_ip is has_ip4, kept for the outage rule.
--     data_ok: the data probe's answer (true | false | nil) on every tick with cfg.probe on and has_ip true; nil
--     otherwise, and the probe is not run.

local M = {}

M.SLOW_EVERY = 10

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

  -- <state_dir>/adjust.json decoded, when it exists and holds an object.
  local function adjust(state_dir)
    return try(function()
      local text = read_file(state_dir .. "/adjust.json")
      if type(text) ~= "string" then
        return nil
      end
      local v = json.decode(text)
      if type(v) == "table" then
        return v
      end
      return nil
    end)
  end

  function obj.build(cfg, tick_no, enable_result)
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
      adjust = adjust(cfg.state_dir),
      enable_result = enable_result,
    }
    obs.has_ip4 = obs.has_ip
    if cfg.probe == true and obs.has_ip == true then
      obs.data_ok = call(probe, "check", cfg.ifname, cfg.probe_hosts)
    end
    if type(tick_no) == "number" and tick_no % M.SLOW_EVERY == 0 then
      obs.signal = call(modem, "signal", cfg.bus)
      obs.stock_cap = call(uciconf, "stock_cap", cfg.slot, cfg.stock_section)
    end
    return obs
  end

  return obj
end

return M
