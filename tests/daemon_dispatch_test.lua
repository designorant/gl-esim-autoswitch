-- The dispatch protocol for every enable: snapshot, the prepared save (with its undo), one final check with no other
-- I/O before the modem call (a Seed Profile recovery saves `dispatching` in between), undo on veto, logs after the
-- modem call, and the restart rules (prepared = never sent: undone; dispatching or used = used).
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, B, C, S, T0 = EF.A, EF.B, EF.C, EF.S, EF.T0

local SEED_MAIN = { enabled = "1", leave_seed = "1", outage_minutes = "1" }

local function run(h, n, c)
  c = c or h.d.start()
  for _ = 1, n do
    c = h.d.step(c)
  end
  return c
end

local function count(h, pattern)
  local n = 0
  for _, call in ipairs(h.calls) do
    n = n + (call:find(pattern) and 1 or 0)
  end
  return n
end

local function index_of(list, value)
  for i, v in ipairs(list) do
    if v == value then
      return i
    end
  end
  return nil
end

-- Every tick 30 s later, on the seed with no bearer.
local function seed_harness(o)
  o = o or {}
  return D.harness({ raw = o.raw or D.raw(SEED_MAIN), state = o.state or EF.state({ active_iccid = S }),
    states = o.states, fail = o.fail, on_save = o.on_save, trace_loads = o.trace_loads,
    build = function(h)
      h.clock = h.clock + 30
      return EF.obs({ now = h.clock, mono = h.clock - T0, tick_no = #h.builds, esim = EF.esim(S), reg = "none",
        has_ip = false, has_ip4 = false, has_ip6 = false })
    end })
end

-- A copy of a saved state as a restart loads it.
local function reloaded(st, at)
  return EF.merge(st, { saved_at = at })
end

-- Three profiles; main options as given.
local function raw3(main, b_enabled)
  return { main = main or {}, profiles = { { iccid = A, total_gb = "10" },
    { iccid = B, total_gb = "10", enabled = b_enabled }, { iccid = C, total_gb = "10" } } }
end

return {
  ["seed: one enable, restart from the flash snapshot while the Seed Profile is still active: no second enable"] =
    function(t)
      local h = seed_harness()
      run(h, 4)
      t.eq(count(h, "^enable:" .. A), 1, "one enable")
      t.eq(h.saved[D.FLASH].seed.recovery_used.state, "dispatching", "flash holds the intent to send")
      local h2 = seed_harness({ state = reloaded(h.saved[D.FLASH], h.clock) })
      local c = run(h2, 40)
      t.eq(count(h2, "^enable"), 0, "never a second automatic enable")
      t.ok(c.state.seed.recovery_used ~= nil, "the attempt counts as used")
    end,

  ["seed: power loss between prepared and dispatching: the attempt is not consumed and the fuse slot is free"] =
    function(t)
      local prepared
      local h = seed_harness({ raw = D.raw({ enabled = "1", leave_seed = "1", outage_minutes = "1",
        max_switches_per_hour = "1" }), on_save = function(hh, path, st)
          if path == D.FLASH and st.switch ~= nil and prepared == nil then
            prepared = reloaded(st, hh.clock) -- the prepared save is the last thing flash holds
          end
        end })
      run(h, 4)
      t.eq(prepared.seed.recovery_used.state, "prepared")
      local h2 = seed_harness({ state = prepared, raw = D.raw({ enabled = "1", leave_seed = "1", outage_minutes = "1",
        max_switches_per_hour = "1" }) })
      local c = h2.d.start()
      t.eq({ c.state.switch, c.state.seed.recovery_used }, {}, "undone: no switch, no latch")
      t.eq(c.state.switch_times, {}, "the fuse slot is free")
      t.eq(#D.kinds(h2, "seed_unsent"), 1, "logged once")
      t.eq(h2.saved[D.FLASH].switch_times, {}, "the undo is on flash")
      run(h2, 8, c)
      t.eq(count(h2, "^enable:" .. A), 1, "recovery is still available with a one-slot fuse")
      t.eq(#D.kinds(h2, "seed_unsent"), 1, "never logged again")
    end,

  ["seed: flash prepared, live copy dispatching for the same attempt: the further-along latch wins"] = function(t)
    local h = seed_harness()
    run(h, 4)
    local dispatched = h.saved[D.FLASH]
    local prepared = EF.merge(dispatched, { switch = EF.merge(dispatched.switch, { state = "prepared" }),
      seed = EF.merge(dispatched.seed, { recovery_used = EF.merge(dispatched.seed.recovery_used,
        { state = "prepared" }) }) })
    local h2 = seed_harness({ states = { [D.FLASH] = reloaded(prepared, h.clock),
      [D.LIVE] = reloaded(dispatched, h.clock - 1) } })
    local c = run(h2, 40)
    t.eq(count(h2, "^enable"), 0, "ambiguous counts as used")
    t.ok(c.state.seed.recovery_used ~= nil)
    t.eq(#D.kinds(h2, "seed_unsent"), 0)
  end,

  ["seed: the dispatching save fails: no enable, the attempt is undone and logged after the undo"] = function(t)
    local fail = {}
    local h = seed_harness({ fail = fail, on_save = function(_, path, st)
      if path == D.FLASH and st.switch ~= nil and st.seed.recovery_used.state == "prepared" then
        fail[D.FLASH] = true -- the prepared save succeeded; the next flash save fails
      end
    end })
    local c = run(h, 4)
    t.eq(count(h, "^enable"), 0)
    t.eq(D.kinds(h, "seed_cancel")[1].reason, "save")
    t.eq({ c.state.switch, c.state.seed.recovery_used, c.state.switch_times }, { nil, nil, {} })
    t.eq(c.undo, true, "the undo save is retried")
    t.eq(#D.kinds(h, "switch_start"), 0)
  end,

  ["seed: I/O order: final settings read, dispatching flash save, enable, then the logs"] = function(t)
    local h = seed_harness({ trace_loads = true })
    run(h, 4)
    local i = index_of(h.calls, "enable:" .. A)
    t.eq({ h.calls[i - 2], h.calls[i - 1], h.calls[i + 1] }, { "load", "save:" .. D.FLASH, "log:switch_start" })
  end,

  ["ordinary: enabled=0 landing during the switch save: no enable, cancelled as off"] = function(t)
    local h = D.harness({ state = D.full_state(), on_save = function(hh, path, st)
      if path == D.FLASH and st.switch ~= nil then
        hh.raw = D.raw({ enabled = "0" })
      end
    end })
    local c = run(h, 1)
    t.eq(count(h, "^enable"), 0)
    t.eq(D.kinds(h, "switch_cancel")[1].reason, "off")
    t.eq({ c.state.switch, c.state.switch_times }, { nil, {} })
  end,

  ["ordinary: managed Seed Profile removed during readings with leave_seed=0: no enable"] = function(t)
    local with_s = { main = { leave_seed = "0" }, profiles = { { iccid = S, total_gb = "10" },
      { iccid = A, total_gb = "10" } } }
    local h = D.harness({ raw = with_s, state = EF.state({ active_iccid = S,
      profiles = { [S] = { total = 10 * EF.GB, roaming = 0 } } }), build = function(hh)
        hh.raw = { main = { leave_seed = "0" }, profiles = { { iccid = A, total_gb = "10" } } }
        return EF.obs({ now = hh.clock, esim = EF.esim(S) })
      end })
    local c = run(h, 1)
    t.eq(count(h, "^enable"), 0, "a Seed Profile is not left by the ordinary rule")
    t.eq({ c.state.switch, c.state.switch_times }, { nil, {} })
  end,

  ["ordinary: managed Seed Profile removed during the switch save: cancelled as source"] = function(t)
    local main = { leave_seed = "1" }
    local h = D.harness({ raw = { main = main, profiles = { { iccid = S, total_gb = "10" },
      { iccid = A, total_gb = "10" } } }, state = EF.state({ active_iccid = S,
      profiles = { [S] = { total = 10 * EF.GB, roaming = 0 } } }), build = function(hh)
        return EF.obs({ now = hh.clock, esim = EF.esim(S) })
      end, on_save = function(hh, path, st)
        if path == D.FLASH and st.switch ~= nil then
          hh.raw = { main = main, profiles = { { iccid = A, total_gb = "10" } } }
        end
      end })
    run(h, 1)
    t.eq(count(h, "^enable"), 0)
    t.eq(D.kinds(h, "switch_cancel")[1].reason, "source")
  end,

  ["ordinary: I/O order: the final settings read is immediately followed by the modem call; logs come after"] =
    function(t)
      local h = D.harness({ state = D.full_state(), trace_loads = true })
      run(h, 1)
      local i = index_of(h.calls, "enable:" .. B)
      t.eq({ h.calls[i - 1], h.calls[i + 1] }, { "load", "log:switch_start" })
      t.eq(index_of(h.calls, "log:switch_start") > i, true, "no event-log write before the enable")
    end,

  ["ordinary: outage target disabled during the save: outage timer and cooldown as before; next target next tick"] =
    function(t)
      local since = T0 - 3600
      local state = EF.state({ outage_since = since, last_tick_at = T0 - 30 })
      local h = D.harness({ raw = raw3({}), state = state, build = function(hh)
        hh.clock = hh.clock + 30
        return EF.obs({ now = hh.clock, reg = "none", has_ip = false, has_ip4 = false })
      end, on_save = function(hh, path, st)
        if path == D.FLASH and st.switch ~= nil and st.switch.to == B then
          hh.raw, hh.mtime = raw3({}, "0"), hh.mtime + 1 -- a config write: the next tick reloads it
        end
      end })
      local c = run(h, 1)
      t.eq(count(h, "^enable"), 0)
      t.eq(c.state.outage_since, since, "the outage timer as before the attempt")
      t.eq(c.state.profiles[A].cooldown_until, nil, "no cooldown on the source")
      t.eq(#D.kinds(h, "outage"), 0, "no outage logged for a switch never sent")
      c = run(h, 1, c)
      t.eq(count(h, "^enable"), 1)
      t.eq(count(h, "^enable:" .. C), 1, "the next eligible target, without a new interval")
      t.eq(#D.kinds(h, "outage"), 1, "logged with the enable")
      t.ok(index_of(h.calls, "log:outage") > index_of(h.calls, "enable:" .. C), "after the modem call")
    end,

  ["ordinary: one-slot fuse, final veto, failed undo saves, power loss: the slot is free after restart"] =
    function(t)
      local fail = {}
      local main = { max_switches_per_hour = "1" }
      local h = D.harness({ raw = raw3(main), state = D.full_state(), fail = fail, on_save = function(hh, path, st)
        if path == D.FLASH and st.switch ~= nil then
          hh.raw = raw3(main, "0") -- B disabled after the attempt reached flash
          fail[D.FLASH] = true -- every undo save fails
        end
      end })
      run(h, 3)
      t.eq(count(h, "^enable"), 0)
      t.eq(h.saved[D.FLASH].switch.state, "prepared", "flash still holds the attempt")
      local h2 = D.harness({ raw = raw3(main), state = reloaded(h.saved[D.FLASH], h.clock) })
      local c = h2.d.start()
      t.eq({ c.state.switch, c.state.switch_times }, { nil, {} }, "undone: the slot is free")
      t.eq(#D.kinds(h2, "switch_unsent"), 1, "logged once")
      run(h2, 1, c)
      t.eq(count(h2, "^enable:" .. B), 1, "the one-slot fuse allows the switch")
    end,
}
