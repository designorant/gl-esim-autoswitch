-- The daemon test harness: fake adapters around the real engine.
local daemon = require("esim_autoswitch.daemon")
local EF = require("engine_fixtures")
local A, B, GB, T0 = EF.A, EF.B, EF.GB, EF.T0

local D = {}

D.FLASH, D.LIVE = "/etc/esim_autoswitch/state.json", "/tmp/esim_autoswitch/state.json"
D.ADJUST, D.EVENTS = "/etc/esim_autoswitch/adjust.json", "/etc/esim_autoswitch/events.log"

-- A raw config: two profiles of 10 GB, main options as given.
function D.raw(main)
  return { main = main or {}, profiles = { { iccid = A, total_gb = "10" }, { iccid = B, total_gb = "10" } } }
end

-- A running state with A over its limit, so the next tick switches to B.
function D.full_state()
  return EF.state({ profiles = { [A] = { total = 10 * GB, roaming = 0 } } })
end

-- Fake adapters around the real engine. h.calls lists every effect in order as "kind:detail".
-- o: {state, raw, mtime, fail (path -> true; may change between steps), enable_result, dry_run, build (fn),
--     stop_after, tick_cost, on_save (fn(h, path, state), after each save attempt), list_dir, file_mtime, remove
--     (fn(path), called after the harness notes it), states (path -> the state that path loads; default: state for
--     every path), trace_loads (note each uciconf.load as "load" in h.calls)}. h.raw and h.load_err are what
--     uciconf.load returns; h.mtime what mtime returns. h.load_paths lists every state path loaded, in order.
function D.harness(o)
  o = o or {}
  local h = { calls = {}, events = {}, saved = {}, builds = {}, sleeps = {}, clock = T0, loads = 0,
    mtime = o.mtime or 1, raw = o.raw or D.raw(), stop_checks = 0, logs_opened = 0, warnings = {} }
  local function note(s)
    h.calls[#h.calls + 1] = s
  end
  o.fail = o.fail or {}
  h.fail = o.fail
  local deps = {
    uciconf = {
      mtime = function() return h.mtime end,
      load = function()
        h.loads = h.loads + 1
        if o.trace_loads then
          note("load")
        end
        return h.raw, h.load_err
      end,
    },
    observe = { build = function(cfg, tick_no, er, want_signal)
      h.builds[#h.builds + 1] = { tick_no = tick_no, enable_result = er, tick_s = cfg.tick_s, cfg = cfg,
        want_signal = want_signal }
      if o.build then
        return o.build(h, #h.builds)
      end
      h.clock = h.clock + (o.tick_cost or 0)
      return EF.obs({ now = h.clock, enable_result = er })
    end },
    store = {
      load = function(paths)
        h.load_paths = h.load_paths or {}
        for _, p in ipairs(paths) do
          h.load_paths[#h.load_paths + 1] = p
        end
        if o.states then
          return o.states[paths[1]]
        end
        return o.state
      end,
      save = function(path, state)
        note("save:" .. path)
        local failed = o.fail[path]
        if not failed then
          h.saved[path] = state
        end
        if o.on_save then
          o.on_save(h, path, state)
        end
        if failed then
          return false, "disk full"
        end
        return true
      end,
    },
    esim = { enable = function(iccid) note("enable:" .. iccid); return o.enable_result or "ok" end },
    new_eventlog = function(path)
      h.logs_opened = h.logs_opened + 1
      return { append = function(e)
        note("log:" .. e.kind)
        h.events[#h.events + 1] = { path = path, event = e }
      end }
    end,
    remove = function(path)
      note("remove:" .. path)
      if o.remove then
        o.remove(path)
      end
    end,
    list_dir = o.list_dir, file_mtime = o.file_mtime,
    now = function() return h.clock end,
    sleep = function(s) h.sleeps[#h.sleeps + 1] = s; h.clock = h.clock + s end,
    should_stop = function()
      h.stop_checks = h.stop_checks + 1
      return o.stop_after ~= nil and h.stop_checks > o.stop_after
    end,
    warn = function(line) h.warnings[#h.warnings + 1] = line end,
    dry_run = o.dry_run,
  }
  h.d = daemon.new(deps)
  return h
end

-- A harness on the Seed Profile S with no bearer, every tick 30 s later. o: as D.harness's (raw defaults to
-- switching and leave_seed on, outage_minutes 1; state to S active); o.over(h) adds to each reading.
function D.seed_harness(o)
  o = o or {}
  return D.harness({ raw = o.raw or D.raw({ enabled = "1", leave_seed = "1", outage_minutes = "1" }),
    state = o.state or EF.state({ active_iccid = EF.S }), states = o.states, fail = o.fail, on_save = o.on_save,
    trace_loads = o.trace_loads, dry_run = o.dry_run, build = function(h)
      h.clock = h.clock + 30
      return EF.obs(EF.merge({ now = h.clock, mono = h.clock - T0, tick_no = #h.builds, esim = EF.esim(EF.S),
        reg = "none", has_ip = false, has_ip4 = false, has_ip6 = false }, o.over and o.over(h) or nil))
    end })
end

-- The logged events of one kind, in order.
function D.kinds(h, kind)
  local out = {}
  for _, e in ipairs(h.events) do
    if e.event.kind == kind then
      out[#out + 1] = e.event
    end
  end
  return out
end

function D.total(list)
  local n = 0
  for _, v in ipairs(list) do
    n = n + v
  end
  return n
end

return D
