-- Engine: the no_interface alert, and outage failover paused while stock_cap or no_interface is set (K4).
local F = require("engine_fixtures")
local B = F.B

local GONE = { obs = { bytes = F.NONE, has_ip = F.NONE, data_ok = F.NONE } } -- the interface does not exist

return {
  ["K4 an interface with no counters raises no_interface once, and it clears when they return"] = function(t)
    local sim = F.sim()
    local actions = F.steps(sim, 20, GONE)
    t.eq(#F.events(actions, "alert"), 1)
    t.eq(F.events(actions, "alert")[1].alert, "no_interface")
    t.eq(sim.state.alerts.no_interface, true)
    t.eq(sim.state.outage_since, nil, "a missing interface is unknown, not an outage")
    F.step(sim)
    t.eq(sim.state.alerts.no_interface, false)
  end,

  ["K4 no registration with the interface missing never fails over until the interface returns"] = function(t)
    local sim = F.sim()
    local gone = { obs = F.merge(GONE.obs, { reg = "none" }) }
    t.eq(F.enables(F.steps(sim, 30, gone)), {}, "900 s out, interface missing")
    t.eq(#F.events(sim.all, "outage"), 0)
    t.eq(sim.state.outage_since, F.T0 + 30, "the timer still runs")
    t.eq(F.enables(F.step(sim, { obs = { reg = "none", has_ip = false } })), { B }, "back: fails over at once")
  end,

  ["K4 the stock data cap pauses outage failover"] = function(t)
    local sim = F.sim()
    F.step(sim, { obs = { stock_cap = true, reg = "none" } })
    t.eq(F.enables(F.steps(sim, 30, { obs = { reg = "none" } })), {}, "930 s out under the stock cap")
    t.eq(sim.state.alerts.stock_cap, true)
    t.eq(F.enables(F.step(sim, { obs = { stock_cap = false, reg = "none" } })), { B }, "cap off: fails over")
  end,

  ["K4 the stock cap reading on the outage tick itself pauses failover"] = function(t)
    local sim = F.sim()
    F.steps(sim, 20, { obs = { reg = "none" } })
    t.eq(F.enables(F.step(sim, { obs = { stock_cap = true, reg = "none" } })), {})
  end,
}
