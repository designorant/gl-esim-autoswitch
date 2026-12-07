-- Engine: usage resets and their schedule in state.
local F = require("engine_fixtures")
local A, B, C, GB, T0 = F.A, F.B, F.C, F.GB, F.T0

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

return {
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

  ["F5 a correction on a reset day survives the reset"] = function(t)
    local adj = { id = "r1", iccid = A, total_bytes = 123 }
    local sim, actions = on_day(resetting("2027-01-15", "30d"), F.state({ profiles = { [A] = FULL } }), "2027-01-15",
      { adjust = adj })
    t.eq(F.types(actions), { "log:reset", "save", "log:adjust", "adjust_done" })
    t.eq(sim.state.profiles[A].total, 123)
    t.eq(sim.state.last_adjust_id, "r1")
  end,

  ["G3 removing and restoring a recurring date keeps the advanced date and the usage"] = function(t)
    for _, rule in ipairs({ "monthly", "30d" }) do
      local sim = on_day(resetting("2027-01-15", rule), F.state({ profiles = { [A] = FULL } }), "2027-01-15")
      local advanced = sim.state.profiles[A].next_reset
      local schedule = { next_reset = advanced, reset_day = sim.state.profiles[A].reset_day, cfg_next_reset = "2027-01-15" }
      sim = on_day(F.cfg(), F.merge(sim.state, { profiles = { [A] = F.merge(schedule, { total = 800, roaming = 0 }) } }),
        "2027-01-20")
      t.eq(sim.state.profiles[A], F.merge(schedule, { total = 800, roaming = 0 }), rule .. ": removal changes nothing")
      t.eq(sim.state.profiles[B], nil, rule .. ": no entry created for a profile without a schedule")
      local actions
      sim, actions = on_day(resetting("2027-01-15", rule), sim.state, "2027-01-20")
      t.eq(#F.events(actions, "reset"), 0, rule .. ": the restored date does not replay")
      t.eq(sim.state.profiles[A], F.merge(schedule, { total = 800, roaming = 0 }), rule .. ": usage and date kept")
    end
  end,

  ["G3 a fired one-time date does not re-arm when restored; a different date re-arms it"] = function(t)
    local sim = on_day(resetting("2027-01-15", "none"), F.state({ profiles = { [A] = FULL } }), "2027-01-15")
    local fired = { total = 7, roaming = 0, cfg_next_reset = "2027-01-15" }
    sim = on_day(F.cfg(), F.merge(sim.state, { profiles = { [A] = fired } }), "2027-01-20")
    t.eq(sim.state.profiles[A], fired, "removal changes nothing")
    local actions
    sim, actions = on_day(resetting("2027-01-15", "none"), sim.state, "2027-01-20")
    t.eq(#F.events(actions, "reset"), 0, "the same date stays spent")
    t.eq(sim.state.profiles[A], fired)
    sim, actions = on_day(resetting("2027-01-18", "none"), sim.state, "2027-01-20")
    t.eq(#F.events(actions, "reset"), 1, "a new date fires")
    t.eq(sim.state.profiles[A], { total = 0, roaming = 0, cfg_next_reset = "2027-01-18" })
  end,
}
