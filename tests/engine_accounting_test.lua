-- Engine: byte booking, resets, adjustments, invalid eSIM readings, signal and flushing.
local engine = require("esim_autoswitch.engine")
local F = require("engine_fixtures")
local A, B, C, GB, MB, T0 = F.A, F.B, F.C, F.GB, F.MB, F.T0

local FULL = { total = 10 * GB, roaming = 0 }

-- A config whose profile A resets on next_reset with the given repeat rule.
local function resetting(next_reset, rule)
  return F.cfg({ profiles = { F.prof(A, { next_reset = next_reset, repeat_rule = rule }), F.prof(B), F.prof(C) } })
end

-- One tick on today's date; returns the sim and the tick's actions.
local function on_day(cfg, state, today, obs)
  local sim = F.sim(cfg, state)
  local actions = F.step(sim, { obs = F.merge({ today = today }, obs) })
  return sim, actions
end

-- A at its limit; an invalid reading must book bytes to A and emit no enable.
local function invalid_esim(t, esim)
  local sim = F.sim(nil, F.state({ profiles = { [A] = FULL } }))
  local actions = F.steps(sim, 3, { add = 100, obs = { esim = esim } })
  t.eq(F.enables(actions), {})
  t.eq(F.total(sim, A), 10 * GB + 300)
  t.eq(sim.state.active_iccid, A)
end

local ADJ = { id = "j1", iccid = A, total_bytes = 1 * GB, roaming_bytes = 2 * GB }

return {
  ["new_state has the spec's shape"] = function(t)
    t.eq(engine.new_state(), { version = 1, switch_times = {}, profiles = {}, unsaved_bytes = 0,
      alerts = { exhausted = false, fuse = false, stock_cap = false, unmanaged = false } })
  end,

  ["the first sample only sets the baseline"] = function(t)
    local s, actions = engine.tick(F.cfg(), engine.new_state(), F.obs({ bytes = { rx = 5000, tx = 10 } }))
    t.eq(s.last, { rx = 5000, tx = 10 })
    t.eq(s.active_iccid, A)
    t.eq(s.roaming, false)
    t.eq(F.types(actions), {}, "no adoption logged on the first reading")
  end,

  ["a state loaded with missing fields is tolerated"] = function(t)
    local s = engine.tick(F.cfg(), { active_iccid = A, last = { rx = 0, tx = 0 } }, F.obs({ bytes = { rx = 9, tx = 1 } }))
    t.eq(s.profiles[A].total, 10)
    t.eq(s.alerts, { exhausted = false, fuse = false, stock_cap = false, unmanaged = false })
    t.eq(s.switch_times, {})
  end,

  ["bytes count as roaming by the value at the start of the tick"] = function(t)
    local sim = F.sim()
    F.step(sim, { add = 100, obs = { reg = "roaming" } })
    t.eq(sim.state.profiles[A].roaming, 0, "tick that discovers roaming")
    t.eq(sim.state.roaming, true)
    F.step(sim, { add = 50, obs = { reg = F.NONE } })
    t.eq(sim.state.profiles[A], { total = 150, roaming = 50 }, "unknown reading keeps roaming")
  end,

  ["location home forces home accounting"] = function(t)
    local sim = F.sim(F.cfg({ location = "home" }), F.state({ roaming = true }))
    F.steps(sim, 2, { add = 100, obs = { reg = "roaming" } })
    t.eq(sim.state.profiles[A], { total = 200, roaming = 100 }, "only the first tick, started roaming")
    t.eq(sim.state.roaming, false)
  end,

  ["reset 30d zeroes usage and advances"] = function(t)
    local sim, actions = on_day(resetting("2027-01-15", "30d"), F.state({ profiles = { [A] = FULL } }), "2027-01-15")
    t.eq(F.types(actions), { "log:reset", "save" })
    t.eq(F.events(actions, "reset")[1], { at = T0 + 30, kind = "reset", iccid = A, periods = 1, next_reset = "2027-02-14" })
    t.eq(sim.state.profiles[A].total, 0)
    t.eq(sim.state.profiles[A].next_reset, "2027-02-14")
    t.eq(sim.state.profiles[A].cfg_next_reset, "2027-01-15")
  end,

  ["reset monthly keeps the day of month through a short month"] = function(t)
    local sim = on_day(resetting("2027-01-31", "monthly"), F.state({ profiles = { [A] = FULL } }), "2027-01-31")
    t.eq(sim.state.profiles[A].next_reset, "2027-02-28")
    t.eq(sim.state.profiles[A].reset_day, 31)
    sim = on_day(sim.cfg, sim.state, "2027-02-28")
    t.eq(sim.state.profiles[A].next_reset, "2027-03-31")
  end,

  ["several missed periods reset once and advance past today"] = function(t)
    local sim, actions = on_day(resetting("2027-01-01", "30d"), F.state({ profiles = { [A] = FULL } }), "2027-03-20")
    t.eq(#F.events(actions, "reset"), 1)
    t.eq(F.events(actions, "reset")[1].periods, 3)
    t.eq(sim.state.profiles[A].next_reset, "2027-04-01")
  end,

  ["a date before next_reset does not reset"] = function(t)
    local sim, actions = on_day(resetting("2027-01-16", "30d"), F.state({ profiles = { [A] = { total = 5, roaming = 0 } } }), "2027-01-15")
    t.eq(F.types(actions), {})
    t.eq(sim.state.profiles[A].total, 5)
  end,

  ["clock_ok false blocks resets"] = function(t)
    local sim, actions = on_day(resetting("2027-01-15", "30d"), F.state({ profiles = { [A] = FULL } }), "2027-01-15",
      { clock_ok = false })
    t.eq(#F.events(actions, "reset"), 0)
    t.eq(sim.state.profiles[A].total, 10 * GB)
  end,

  ["repeat none resets once"] = function(t)
    local sim = on_day(resetting("2027-01-15", "none"), F.state({ profiles = { [A] = FULL } }), "2027-01-15")
    t.eq(sim.state.profiles[A].next_reset, nil)
    local actions = F.steps(sim, 3, { add = 10 })
    t.eq(#F.events(actions, "reset"), 0)
    t.eq(F.total(sim, A), 30)
  end,

  ["an edited config next_reset replaces the stored one and its day"] = function(t)
    local stored = { total = 5, roaming = 0, next_reset = "2027-02-28", reset_day = 31, cfg_next_reset = "2027-01-31" }
    local sim, actions = on_day(resetting("2027-03-05", "monthly"), F.state({ profiles = { [A] = stored } }), "2027-02-28")
    t.eq(#F.events(actions, "reset"), 0, "the old date no longer applies")
    t.eq(sim.state.profiles[A], { total = 5, roaming = 0, next_reset = "2027-03-05", cfg_next_reset = "2027-03-05" })
    sim = on_day(sim.cfg, sim.state, "2027-03-05")
    t.eq(sim.state.profiles[A].next_reset, "2027-04-05")
    t.eq(sim.state.profiles[A].reset_day, 5)
  end,

  ["a reset of profile 1 makes it the next target but does not switch by itself"] = function(t)
    local state = F.state({ active_iccid = B, profiles = { [A] = FULL, [B] = { total = 9.5 * GB - 100, roaming = 0 } } })
    local sim, actions = on_day(resetting("2027-01-15", "30d"), state, "2027-01-15", { esim = F.esim(B) })
    t.eq(#F.events(actions, "reset"), 1)
    t.eq(F.enables(actions), {})
    t.eq(F.enables(F.step(sim, { add = 200, card = B })), { A }, "A beats C on priority")
  end,

  ["adjust is applied once: log, save, adjust_done"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = FULL } }))
    local actions = F.step(sim, { obs = { adjust = ADJ } })
    t.eq(F.types(actions), { "log:adjust", "save", "adjust_done" })
    t.eq(sim.state.profiles[A], { total = GB, roaming = GB }, "roaming clamped to total")
    t.eq(sim.state.last_adjust_id, "j1")
    actions = F.step(sim, { add = 7, obs = { adjust = ADJ } })
    t.eq(F.types(actions), { "adjust_done" }, "a repeated id")
    t.eq(sim.state.profiles[A].total, GB + 7)
  end,

  ["adjust without roaming_bytes keeps the old roaming value"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = { total = 9, roaming = 3 } } }))
    F.step(sim, { obs = { adjust = { id = "j2", iccid = A, total_bytes = 5 } } })
    t.eq(sim.state.profiles[A], { total = 5, roaming = 3 })
  end,

  ["a malformed adjust is logged, dropped and not applied"] = function(t)
    local bad = { { id = "j3", iccid = A, total_bytes = "1" }, { id = "j4", total_bytes = 1 }, { iccid = A, total_bytes = 1 },
      { id = "j5", iccid = A, total_bytes = 1, roaming_bytes = -1 }, "x" }
    for i, adj in ipairs(bad) do
      local sim = F.sim(nil, F.state({ profiles = { [A] = { total = 5, roaming = 2 } } }))
      local actions = F.step(sim, { obs = { adjust = adj } })
      t.eq(F.types(actions), { "log:adjust", "adjust_done" }, "case " .. i)
      t.eq(F.events(actions, "adjust")[1].error, "invalid", "case " .. i)
      t.eq(sim.state.profiles[A], { total = 5, roaming = 2 }, "case " .. i)
    end
  end,

  ["invalid eSIM: no reading"] = function(t)
    invalid_esim(t, F.NONE)
  end,

  ["invalid eSIM: no active profile"] = function(t)
    invalid_esim(t, F.esim(nil))
  end,

  ["invalid eSIM: two active profiles"] = function(t)
    local rows = { F.row(A), F.merge(F.row(B), { active = true }) }
    invalid_esim(t, F.esim(A, rows))
  end,

  ["invalid eSIM: malformed ICCID"] = function(t)
    invalid_esim(t, F.esim(A, { F.row(A), F.row("8900000000000000002X") }))
  end,

  ["an invalid eSIM reading neither completes nor times out a switch"] = function(t)
    local sim = F.sim(nil, F.state({ switch = { from = A, to = B, started_at = T0 }, switch_times = { T0 } }))
    local actions = F.steps(sim, 20, { add = 10, obs = { esim = F.NONE, enable_result = "fail" } })
    t.eq(F.types(actions), { "save" }, "only the 10-minute flush")
    t.eq(sim.state.switch, { from = A, to = B, started_at = T0, bytes = 200, roaming_bytes = 0 })
    t.eq(F.total(sim, A), nil, "held in the switch")
  end,

  ["signal is stored on the active profile with its time"] = function(t)
    local sig = { rsrp = -95, sinr = 8, rat = "LTE" }
    local sim = F.sim()
    F.step(sim, { obs = { signal = sig } })
    t.eq(sim.state.profiles[A].signal, { rsrp = -95, sinr = 8, rat = "LTE", at = T0 + 30 })
    t.eq(sig.at, nil)
  end,

  ["flush by bytes"] = function(t)
    local sim = F.sim()
    t.eq(F.count(F.step(sim, { add = 49 * MB }), "save"), 0)
    t.eq(F.count(F.step(sim, { add = 1 * MB }), "save"), 1, "50 MB since the last save")
    t.eq(sim.state.unsaved_bytes, 0)
    t.eq(F.count(F.step(sim, { add = 49 * MB }), "save"), 0, "tracker reset")
  end,

  ["flush by minutes"] = function(t)
    local sim = F.sim()
    t.eq(F.count(F.steps(sim, 19, { add = 1 }), "save"), 0, "9.5 minutes")
    t.eq(F.count(F.step(sim, { add = 1 }), "save"), 1, "10 minutes")
    t.eq(sim.state.last_save_at, T0 + 600)
    t.eq(F.count(F.steps(sim, 19), "save"), 0, "timer restarted")
  end,

  ["an event save restarts both flush trackers"] = function(t)
    local sim = F.sim()
    F.step(sim, { add = 40 * MB, dt = 500, obs = { adjust = { id = "k", iccid = B, total_bytes = 0 } } })
    t.eq(sim.state.unsaved_bytes, 0)
    t.eq(sim.state.last_save_at, T0 + 500)
    t.eq(F.count(F.step(sim, { add = 40 * MB }), "save"), 0)
  end,

  ["at most one save per tick, before enable"] = function(t)
    local state = F.state({ profiles = { [A] = { total = 9.5 * GB - 1, roaming = 0 }, [B] = FULL } })
    local sim = F.sim(F.cfg({ profiles = { F.prof(A), F.prof(B, { next_reset = "2027-01-15", repeat_rule = "30d" }) } }), state)
    local actions = F.step(sim, { add = 60 * MB, dt = 900, obs = { adjust = { id = "m", iccid = C, total_bytes = 1 } } })
    t.eq(F.types(actions), { "log:adjust", "save", "adjust_done", "log:reset", "log:switch_start", "enable" })
    t.eq(F.enables(actions), { B }, "B was just reset")
  end,
}
