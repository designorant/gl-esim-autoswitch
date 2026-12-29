-- Engine: the data probe in the outage rule. Ticks are 30 s apart from T0; the first out reading starts the timer.
local F = require("engine_fixtures")
local A, B = F.A, F.B

local NO_DATA = { obs = { data_ok = false } } -- registered at home, with an address, no reply

return {
  ["registered with an address but no data for 600 s fails over with cause no_data"] = function(t)
    local sim = F.sim()
    t.eq(F.enables(F.steps(sim, 20, NO_DATA)), {}, "T0+30 to T0+600: 570 s out")
    t.eq(sim.state.outage_since, F.T0 + 30)
    local actions = F.step(sim, NO_DATA)
    t.eq(F.enables(actions), { B }, "T0+630: 600 s out")
    t.eq(F.events(actions, "switch_start")[1],
      { at = F.T0 + 630, kind = "switch_start", from = A, to = B, reason = "outage", cause = "no_data" })
    t.eq(F.events(actions, "outage")[1].cause, "no_data")
  end,

  ["a link that answers one check in ten still fails over"] = function(t)
    local sim = F.sim()
    for _ = 1, 5 do
      F.steps(sim, 9, NO_DATA)
      F.step(sim)
    end
    t.eq(F.enables(sim.all), { B })
  end,

  ["a link that answers every third check stays"] = function(t)
    local sim = F.sim()
    for _ = 1, 100 do
      F.steps(sim, 2, NO_DATA)
      F.step(sim)
    end
    t.eq(F.enables(sim.all), {})
  end,

  ["a reply takes back four times its own time"] = function(t)
    local sim = F.sim()
    F.steps(sim, 15, NO_DATA) -- 420 s out
    F.step(sim)
    t.eq(sim.now - sim.state.outage_since, 300)
    F.steps(sim, 2)
    t.eq(sim.state.outage_since ~= nil, true)
    F.step(sim)
    t.eq(sim.state.outage_since, nil, "service held: a new outage starts from zero")
  end,

  ["a clock set back during service does not count as an outage"] = function(t)
    local sim = F.sim()
    F.step(sim, NO_DATA)
    sim.now = sim.now - 7200
    F.step(sim)
    t.eq(sim.state.outage_since, nil)
    t.eq(F.enables(F.step(sim, NO_DATA)), {})
  end,

  ["service ends an outage of any length within a quarter of outage_minutes"] = function(t)
    local sim = F.sim(F.cfg({ enabled = false })) -- nothing switches, so the outage runs on
    F.steps(sim, 400, NO_DATA)
    F.steps(sim, 5)
    t.eq(sim.state.outage_since, nil)
  end,

  ["probe off: no data never starts an outage"] = function(t)
    local sim = F.sim(F.cfg({ probe = false }))
    t.eq(F.enables(F.steps(sim, 60, NO_DATA)), {})
    t.eq(sim.state.outage_since, nil)
  end,

  ["a probe that could not run (data_ok nil) neither fires nor clears"] = function(t)
    local sim = F.sim()
    t.eq(F.enables(F.steps(sim, 60, { obs = { data_ok = F.NONE } })), {})
    t.eq(sim.state.outage_since, nil, "never starts")
    F.steps(sim, 5, NO_DATA)
    F.steps(sim, 30, { obs = { data_ok = F.NONE } })
    t.eq(sim.state.outage_since, sim.now - 34 * 30, "an unknown reading keeps the timer")
    t.eq(F.enables(sim.all), {}, "and never fires it")
    t.eq(F.enables(F.step(sim, NO_DATA)), { B }, "the next out reading fires it")
  end,

  ["no registration and no address name their causes"] = function(t)
    for _, c in ipairs({ { { reg = "none" }, "no_registration" }, { { has_ip = false }, "no_address" } }) do
      local sim = F.sim()
      F.steps(sim, 21, { obs = c[1] })
      t.eq(F.events(sim.all, "switch_start")[1].cause, c[2])
    end
  end,
}
