-- Engine: switching, failover, alerts and the no-decision rules.
local engine = require("esim_autoswitch.engine")
local util = require("esim_autoswitch.util")
local F = require("engine_fixtures")
local A, B, C, D, S, GB, T0 = F.A, F.B, F.C, F.D, F.S, F.GB, F.T0

local FULL = { total = 10 * GB, roaming = 0 }

-- A state whose active profile A sits just under its 9.5 GB limit.
local function near_limit()
  return F.state({ profiles = { [A] = { total = 9.5 * GB - 100, roaming = 0 } } })
end

local function switching(over)
  return F.state(F.merge({ switch = { from = A, to = B, started_at = T0 }, switch_times = { T0 } }, over))
end

return {
  ["limit switch: start emits log, save, enable in that order"] = function(t)
    local sim = F.sim(nil, near_limit())
    local actions = F.step(sim, { add = 200 })
    t.eq(F.types(actions), { "log:switch_start", "save", "enable" })
    t.eq(F.events(actions, "switch_start")[1], { at = T0 + 30, kind = "switch_start", from = A, to = B, reason = "total" })
    t.eq(F.enables(actions), { B })
    t.eq(sim.state.switch, { from = A, to = B, started_at = T0 + 30 })
    t.eq(sim.state.switch_times, { T0 + 30 })
  end,

  ["limit switch end to end: wait, done, baseline cleared"] = function(t)
    local sim = F.sim(nil, near_limit())
    F.step(sim, { add = 200 })
    t.eq(F.types(F.step(sim, { add = 1000 })), {}, "waiting")
    local done = F.step(sim, { add = 500, card = B })
    t.eq(F.types(done), { "log:switch_done", "save" })
    t.eq(F.events(done, "switch_done")[1].seconds, 60)
    t.eq(sim.state.switch, nil)
    t.eq(sim.state.last, nil, "baseline cleared")
    t.eq(sim.state.active_iccid, B)
    t.eq(F.total(sim, A), 9.5 * GB + 1600, "every byte up to done booked to A")
    F.step(sim, { add = 700, card = B })
    t.eq(F.total(sim, B), 0, "first sample after done only sets the baseline")
    F.step(sim, { add = 300, card = B })
    t.eq(F.total(sim, B), 300)
    t.eq(#F.events(sim.all, "adopted"), 0, "the daemon's own switch is not an adoption")
  end,

  ["bytes during a switch go to from"] = function(t)
    local sim = F.sim(nil, switching({ active_iccid = B }))
    F.step(sim, { add = 400, card = C })
    t.eq(F.total(sim, A), 400)
    t.eq(F.total(sim, B), nil)
    t.eq(F.total(sim, C), nil)
  end,

  ["no new decision in a tick that ends a switch"] = function(t)
    local sim = F.sim(nil, switching({ profiles = { [A] = FULL, [B] = FULL } }))
    local actions = F.step(sim, { card = B })
    t.eq(F.enables(actions), {}, "B is full but the switch just completed")
    t.eq(F.enables(F.step(sim, { card = B })), { C }, "decided on the next tick")
  end,

  ["roaming cap reached while roaming switches"] = function(t)
    local sim = F.sim(nil, F.state({ roaming = true, profiles = { [A] = { total = 3.8 * GB, roaming = 3.8 * GB } } }))
    local actions = F.step(sim, { add = 100, obs = { reg = "roaming" } })
    t.eq(F.enables(actions), { B })
    t.eq(F.events(actions, "switch_start")[1].reason, "roaming")
  end,

  ["the same usage at home does not switch"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = { total = 3.8 * GB, roaming = 3.8 * GB } } }))
    t.eq(F.enables(F.steps(sim, 5, { add = 100 })), {})
    t.eq(sim.state.profiles[A].roaming, 3.8 * GB, "home bytes do not count as roaming")
  end,

  ["switch timeout sets cooldown and clears switch"] = function(t)
    local sim = F.sim(nil, switching({ profiles = { [A] = FULL } }))
    t.eq(F.types(F.steps(sim, 5)), {}, "150 s: still waiting")
    local actions = F.step(sim)
    t.eq(F.types(actions), { "log:switch_failed", "save" })
    t.eq(F.events(actions, "switch_failed")[1].reason, "timeout")
    t.eq(sim.state.switch, nil)
    t.eq(sim.state.profiles[B].cooldown_until, T0 + 180 + 3600)
    t.eq(F.enables(F.step(sim)), { C }, "next tick skips B in cooldown")
  end,

  ["enable_result fail sets cooldown and clears switch"] = function(t)
    local sim = F.sim(nil, switching())
    local actions = F.step(sim, { obs = { enable_result = "fail" } })
    t.eq(F.events(actions, "switch_failed")[1].reason, "fail")
    t.eq(sim.state.switch, nil)
    t.eq(sim.state.profiles[B].cooldown_until, T0 + 30 + 3600)
  end,

  ["restart mid-switch with the target active completes, however late"] = function(t)
    local sim = F.sim(nil, switching({ switch = { from = A, to = B, started_at = T0 - 86400 } }))
    local actions = F.step(sim, { card = B, obs = { enable_result = "fail" } })
    t.eq(#F.events(actions, "switch_done"), 1)
    t.eq(#F.events(actions, "switch_failed"), 0)
    t.eq(sim.state.profiles[B], nil, "no cooldown on the working target")
  end,

  ["restart mid-switch with the old profile active fails after the timeout"] = function(t)
    local sim = F.sim(nil, switching())
    t.eq(#F.events(F.step(sim), "switch_failed"), 0, "30 s in")
    F.steps(sim, 5)
    t.eq(#F.events(sim.all, "switch_failed"), 1)
    t.eq(sim.state.switch, nil)
  end,

  ["fuse allows the 6th switch in an hour"] = function(t)
    local times = { T0 - 3000, T0 - 2000, T0 - 1000, T0 - 500, T0 - 100 }
    local sim = F.sim(nil, F.state({ switch_times = times, profiles = { [A] = FULL } }))
    t.eq(F.enables(F.step(sim)), { B })
  end,

  ["fuse blocks the 7th switch in an hour and alerts once"] = function(t)
    local times = { T0 - 3000, T0 - 2000, T0 - 1000, T0 - 500, T0 - 100, T0 - 50 }
    local sim = F.sim(nil, F.state({ switch_times = times, profiles = { [A] = FULL } }))
    local blocked = F.steps(sim, 10)
    t.eq(F.enables(blocked), {})
    t.eq(#F.events(blocked, "alert"), 1)
    t.eq(F.events(blocked, "alert")[1].alert, "fuse")
    t.eq(sim.state.alerts.fuse, true)
    F.step(sim, { dt = 3000 })
    t.eq(F.enables(sim.all), { B }, "the oldest entry aged out")
    t.eq(sim.state.alerts.fuse, false)
  end,

  ["switch_times keeps only the last hour"] = function(t)
    local sim = F.sim(nil, F.state({ switch_times = { T0 - 4000, T0 - 3570, T0 - 10 } }))
    F.step(sim)
    t.eq(sim.state.switch_times, { T0 - 10 })
  end,

  ["outage fires after outage_minutes and fails over"] = function(t)
    local sim = F.sim()
    local before = F.steps(sim, 20, { obs = { reg = "none", has_ip = false } })
    t.eq(F.enables(before), {}, "first reading at T0+30; 9.5 minutes later")
    local actions = F.step(sim, { obs = { reg = "none", has_ip = false } })
    t.eq(F.events(actions, "outage")[1], { at = T0 + 630, kind = "outage", iccid = A, since = T0 + 30 })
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
    F.step(sim)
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

  ["a configured profile with seed class is never switched away from"] = function(t)
    local rows = { F.row(A, 1), F.row(B) }
    local sim = F.sim(nil, F.state({ profiles = { [A] = FULL } }))
    t.eq(F.enables(F.steps(sim, 3, { obs = { esim = F.esim(A, rows) } })), {})
    t.eq(sim.state.alerts.unmanaged, true)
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
    local states = { F.state({ profiles = { [A] = FULL, [B] = { total = 1, roaming = 0 } } }), switching() }
    for _, state in ipairs(states) do
      local before = util.deep_copy({ cfg = cfg, state = state, obs = obs })
      local s = engine.tick(cfg, state, obs)
      t.eq({ cfg = cfg, state = state, obs = obs }, before)
      t.ok(s ~= state and s.profiles ~= state.profiles, "a new state")
      t.eq(obs.signal.at, nil, "signal copied before stamping")
    end
  end,
}
