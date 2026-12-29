-- Engine: outage failover, alerts, unmanaged profiles and the no-decision rules.
local engine = require("esim_autoswitch.engine")
local util = require("esim_autoswitch.util")
local F = require("engine_fixtures")
local A, B, C, D, S, GB, T0 = F.A, F.B, F.C, F.D, F.S, F.GB, F.T0

local FULL = { total = 10 * GB, roaming = 0 }

-- A state whose active profile A sits just under its 9.5 GB limit.
local function near_limit()
  return F.state({ profiles = { [A] = { total = 9.5 * GB - 100, roaming = 0 } } })
end

return {
  ["outage fires after outage_minutes and fails over"] = function(t)
    local sim = F.sim()
    local before = F.steps(sim, 20, { obs = { reg = "none", has_ip = false } })
    t.eq(F.enables(before), {}, "first reading at T0+30; 9.5 minutes later")
    local actions = F.step(sim, { obs = { reg = "none", has_ip = false } })
    t.eq(F.events(actions, "outage")[1], { at = T0 + 630, kind = "outage", iccid = A, since = T0 + 30,
      cause = "no_registration" })
    t.eq(sim.state.profiles[A].cooldown_until, T0 + 630 + 3600)
    t.eq(F.enables(actions), { B })
    t.eq(F.events(actions, "switch_start")[1].reason, "outage")
    t.eq(sim.state.outage_since, nil)
  end,

  ["outage does not start on nil readings"] = function(t)
    local sim = F.sim()
    t.eq(F.enables(F.steps(sim, 60, { obs = { reg = F.NONE, has_ip = F.NONE } })), {})
    t.eq(sim.state.outage_since, nil)
  end,

  ["outage timer is cleared by service"] = function(t)
    local sim = F.sim()
    F.steps(sim, 15, { obs = { reg = "none" } })
    F.steps(sim, 4)
    F.steps(sim, 15, { obs = { reg = "none" } })
    t.eq(F.enables(sim.all), {})
  end,

  ["all exhausted alerts once and never enables for 100 ticks"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = FULL, [B] = FULL, [C] = FULL } }))
    local actions = F.steps(sim, 101)
    t.eq(F.enables(actions), {})
    t.eq(#F.events(actions, "alert"), 1)
    t.eq(F.events(actions, "alert")[1].alert, "exhausted")
    t.eq(sim.state.alerts.exhausted, true)
  end,

  ["exhausted clears when a profile becomes eligible"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = FULL, [B] = FULL, [C] = FULL } }))
    F.step(sim)
    sim.state = F.merge(sim.state, { profiles = { [A] = FULL, [B] = FULL } })
    t.eq(F.enables(F.step(sim)), { C })
    t.eq(sim.state.alerts.exhausted, false)
  end,

  ["stock-UI switch is adopted and logged, no switch back"] = function(t)
    local sim = F.sim()
    local actions = F.step(sim, { add = 100, card = B })
    t.eq(F.events(actions, "adopted")[1], { at = T0 + 30, kind = "adopted", from = A, to = B })
    t.eq(F.total(sim, A), 100, "the tick's bytes go to the previous profile")
    t.eq(F.enables(F.steps(sim, 10, { add = 50, card = B })), {}, "A is eligible but B stays")
    t.eq(F.total(sim, B), 500)
  end,

  ["an unmanaged active profile is never switched away from"] = function(t)
    local rows = { F.row(A), F.row(B), F.row(D) }
    local sim = F.sim(nil, F.state({ active_iccid = D, profiles = { [D] = { total = 1e15, roaming = 0 } } }))
    local actions = F.steps(sim, 5, { add = 10, obs = { esim = F.esim(D, rows) } })
    t.eq(F.enables(actions), {})
    t.eq(F.total(sim, D), 1e15 + 50, "counted under its ICCID")
    t.eq(#F.events(actions, "alert"), 1)
    t.eq(sim.state.alerts.unmanaged, true)
  end,

  ["the seed active profile is never switched away from"] = function(t)
    local sim = F.sim(nil, F.state({ active_iccid = S }))
    t.eq(F.enables(F.steps(sim, 5, { card = S })), {})
    t.eq(sim.state.alerts.unmanaged, true)
  end,

  ["a configured setup profile (class 1) is managed: left at its limit like any profile"] = function(t)
    local rows = { F.row(A, 1), F.row(B) }
    local sim = F.sim(nil, F.state({ profiles = { [A] = FULL } }))
    t.eq(F.enables(F.steps(sim, 3, { obs = { esim = F.esim(A, rows) } })), { B })
    t.eq(sim.state.alerts.unmanaged, false)
  end,

  ["a configured setup profile is a switch target; an unconfigured one never is"] = function(t)
    local rows = { F.row(S, 1), F.row(A), F.row(B, 1) }
    local sim = F.sim(F.cfg({ profiles = { F.prof(A), F.prof(B) } }), F.state({ profiles = { [A] = FULL } }))
    t.eq(F.enables(F.step(sim, { obs = { esim = F.esim(A, rows) } })), { B }, "B is a configured setup profile")
    sim = F.sim(F.cfg({ profiles = { F.prof(A) } }), F.state({ profiles = { [A] = FULL } }))
    t.eq(F.enables(F.steps(sim, 3, { obs = { esim = F.esim(A, rows) } })), {}, "S is not in the config")
    t.eq(sim.state.alerts.exhausted, true)
  end,

  ["a profile whose class is unknown is never a target"] = function(t)
    local rows = { F.row(A), { iccid = B, name = "b" }, F.row(C, 3) }
    local sim = F.sim(nil, F.state({ profiles = { [A] = FULL } }))
    t.eq(F.enables(F.steps(sim, 3, { obs = { esim = F.esim(A, rows) } })), {})
    t.eq(sim.state.alerts.exhausted, true)
  end,

  ["an active profile removed from the config is kept and not switched away from"] = function(t)
    local sim = F.sim(F.cfg({ profiles = { F.prof(B), F.prof(C) } }), F.state({ profiles = { [A] = FULL } }))
    t.eq(F.enables(F.steps(sim, 3, { add = 10 })), {})
    t.eq(F.total(sim, A), 10 * GB + 30)
    t.eq(sim.state.alerts.unmanaged, true)
  end,

  ["unmanaged clears when a managed profile is active again"] = function(t)
    local sim = F.sim(nil, F.state({ active_iccid = S }))
    F.step(sim, { card = S })
    F.step(sim, { card = A })
    t.eq(sim.state.alerts.unmanaged, false)
  end,

  ["a disabled active profile is switched away from"] = function(t)
    local sim = F.sim(F.cfg({ profiles = { F.prof(A, { enabled = false }), F.prof(B) } }))
    local actions = F.step(sim)
    t.eq(F.enables(actions), { B })
    t.eq(F.events(actions, "switch_start")[1].reason, "disabled")
  end,

  ["enabled=false counts but never switches"] = function(t)
    local sim = F.sim(F.cfg({ enabled = false }), near_limit())
    t.eq(F.enables(F.steps(sim, 25, { add = 1000, obs = { reg = "none" } })), {})
    t.eq(F.total(sim, A), 9.5 * GB - 100 + 25000)
  end,

  ["stock_cap mirrors the observation"] = function(t)
    local sim = F.sim()
    F.steps(sim, 3, { obs = { stock_cap = true } })
    t.eq(#F.events(sim.all, "alert"), 1)
    t.eq(sim.state.alerts.stock_cap, true)
    F.step(sim)
    t.eq(sim.state.alerts.stock_cap, true, "nil reading keeps it")
    F.step(sim, { obs = { stock_cap = false } })
    t.eq(sim.state.alerts.stock_cap, false)
  end,

  ["tick never mutates its inputs"] = function(t)
    local cfg = F.cfg()
    local obs = F.obs({ bytes = { rx = 5000, tx = 7 }, signal = { rsrp = -90, sinr = 12, rat = "LTE" },
      adjust = { id = "j1", iccid = A, total_bytes = 9.6 * GB }, enable_result = "ok", stock_cap = true })
    local switching = F.state({ switch = { from = A, to = B, started_at = T0 }, switch_times = { T0 } })
    local states = { F.state({ profiles = { [A] = FULL, [B] = { total = 1, roaming = 0 } } }), switching }
    for _, state in ipairs(states) do
      local before = util.deep_copy({ cfg = cfg, state = state, obs = obs })
      local s = engine.tick(cfg, state, obs)
      t.eq({ cfg = cfg, state = state, obs = obs }, before)
      t.ok(s ~= state and s.profiles ~= state.profiles, "a new state")
      t.eq(obs.signal.at, nil, "signal copied before stamping")
    end
  end,
}
