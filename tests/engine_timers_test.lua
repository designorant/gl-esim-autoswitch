-- Engine: the outage timer, stale alerts and clock steps.
local engine = require("esim_autoswitch.engine")
local F = require("engine_fixtures")
local A, B, S, GB, T0 = F.A, F.B, F.S, F.GB, F.T0

local FULL = { total = 10 * GB, roaming = 0 }
local DOWN = { obs = { reg = "none", has_ip = false } }

local function switching()
  return F.state({ switch = { from = A, to = B, started_at = T0 }, switch_times = { T0 } })
end

return {
  ["F9 the outage timer follows service while switching is disabled"] = function(t)
    local sim = F.sim()
    F.steps(sim, 10, DOWN)
    t.eq(sim.state.outage_since, T0 + 30)
    sim.cfg = F.cfg({ enabled = false })
    F.steps(sim, 3)
    t.eq(sim.state.outage_since, nil, "healthy service clears it while disabled")
    F.steps(sim, 30, DOWN)
    t.eq(sim.state.outage_since, T0 + 420, "and starts it while disabled")
    t.eq(F.enables(sim.all), {}, "disabled: no failover")
    sim.cfg = F.cfg()
    t.eq(F.enables(F.step(sim, DOWN)), { B }, "re-enabled during a real outage: fail over at once")
  end,

  ["F9 a recovery while disabled does not leave a stale timer"] = function(t)
    local sim = F.sim()
    F.steps(sim, 10, DOWN)
    sim.cfg = F.cfg({ enabled = false })
    F.steps(sim, 30)
    sim.cfg = F.cfg()
    t.eq(F.enables(F.step(sim, DOWN)), {})
    t.eq(sim.state.outage_since, sim.now, "a new outage starts now")
  end,

  ["F9 the outage timer runs on invalid eSIM ticks and is cleared at switch done"] = function(t)
    local sim = F.sim()
    F.steps(sim, 3, { obs = { esim = F.NONE, reg = "none" } })
    t.eq(sim.state.outage_since, T0 + 30)
    sim = F.sim(nil, switching())
    F.step(sim, DOWN)
    t.eq(sim.state.outage_since, T0 + 30, "tracked while a switch is pending")
    F.step(sim, F.merge(DOWN, { card = B }))
    t.eq(sim.state.outage_since, nil, "cleared at done")
  end,

  ["F12 the seed or a disabled config clears exhausted and fuse"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = FULL, [B] = FULL, [F.C] = FULL } }))
    F.step(sim)
    t.eq(sim.state.alerts.exhausted, true)
    F.step(sim, { card = S })
    t.eq(sim.state.alerts.exhausted, false, "seed active: no selection decision applies")
    local times = { T0 - 3000, T0 - 2000, T0 - 1000, T0 - 500, T0 - 100, T0 - 50 }
    sim = F.sim(nil, F.state({ switch_times = times, profiles = { [A] = FULL } }))
    F.step(sim)
    t.eq(sim.state.alerts.fuse, true)
    sim.cfg = F.cfg({ enabled = false })
    F.step(sim)
    t.eq(sim.state.alerts.fuse, false, "switching disabled")
  end,

  ["F14 a tick whose now is not a number changes nothing"] = function(t)
    local state = F.state({ profiles = { [A] = FULL }, outage_since = T0 - 9999, switch_times = { T0 - 10 } })
    for _, now in ipairs({ "x", F.NONE, 0 / 0, math.huge }) do
      local s, actions = engine.tick(F.cfg(), state, F.obs({ now = now, bytes = { rx = 500, tx = 0 } }))
      t.eq(s, state, tostring(now))
      t.eq(actions, {}, tostring(now))
    end
  end,

  ["F14 a clock step restarts the outage timer"] = function(t)
    local sim = F.sim()
    F.steps(sim, 10, DOWN)
    local actions = F.step(sim, F.merge(DOWN, { dt = 7200 }))
    t.eq(#F.events(actions, "outage"), 0, "no outage fired on the step")
    t.eq(sim.state.outage_since, sim.now)
    t.eq(F.enables(F.steps(sim, 19, DOWN)), {}, "9.5 minutes after the step")
    t.eq(F.enables(F.step(sim, DOWN)), { B }, "10 minutes after the step")
  end,

  ["F14 a clock step restarts the switch timer, either direction"] = function(t)
    for _, dt in ipairs({ 3600, -3600 }) do
      local sim = F.sim(nil, F.merge(switching(), { last_tick_at = T0 }))
      local actions = F.step(sim, { dt = dt })
      t.eq(#F.events(actions, "switch_failed"), 0, "no timeout on the step " .. dt)
      t.eq(sim.state.switch.started_at, sim.now, "restarted " .. dt)
      F.steps(sim, 6)
      t.eq(#F.events(sim.all, "switch_failed"), 1, "times out 180 s later " .. dt)
    end
  end,

  ["F14 the step threshold is max(300, 10 * tick_s); the first tick is not a step"] = function(t)
    local sim = F.sim(F.cfg({ tick_s = 60 }), F.state({ outage_since = T0 - 300, last_tick_at = T0 }))
    t.eq(F.enables(F.step(sim, F.merge(DOWN, { dt = 500 }))), { B }, "500 s < 600 s: not a step")
    sim = F.sim(nil, F.state({ outage_since = T0 - 9000 }))
    t.eq(F.enables(F.step(sim, DOWN)), { B }, "no last_tick_at: the old timer stands")
    t.eq(sim.state.last_tick_at, T0 + 30)
  end,
}
