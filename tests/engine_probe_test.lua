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

  ["no_data_minutes: connected without data leaves after its own, shorter time"] = function(t)
    local sim = F.sim(F.cfg({ no_data_minutes = 3 }))
    t.eq(F.enables(F.steps(sim, 6, NO_DATA)), {}, "150 s")
    local actions = F.step(sim, NO_DATA)
    t.eq(F.enables(actions), { B }, "180 s")
    t.eq(F.events(actions, "outage")[1].cause, "no_data")
    t.eq({ sim.state.outage_since, sim.state.no_data_since }, {}, "the next profile starts from zero")
  end,

  ["no_data_minutes: lost coverage waits outage_minutes and starts the short time again"] = function(t)
    local sim = F.sim(F.cfg({ no_data_minutes = 3 }))
    t.eq(F.enables(F.steps(sim, 20, { obs = { reg = "none" } })), {}, "570 s without a network")
    sim = F.sim(F.cfg({ no_data_minutes = 3 }))
    F.steps(sim, 5, NO_DATA)
    F.step(sim, { obs = { reg = "none" } })
    t.eq(F.enables(F.steps(sim, 6, NO_DATA)), {}, "a tunnel in between")
    t.eq(F.enables(F.step(sim, NO_DATA)), { B })
  end,

  ["no_data_minutes: one reply does not start the wait again, a patchy link stays"] = function(t)
    local sim = F.sim(F.cfg({ no_data_minutes = 3 }))
    F.steps(sim, 6, NO_DATA)
    F.step(sim)
    t.eq(F.enables(F.steps(sim, 4, NO_DATA)), {})
    t.eq(F.enables(F.steps(sim, 2, NO_DATA)), { B })
    sim = F.sim(F.cfg({ no_data_minutes = 3 }))
    for _ = 1, 100 do
      F.steps(sim, 2, NO_DATA)
      F.step(sim)
    end
    t.eq(F.enables(sim.all), {})
  end,

  ["no_data_minutes: off with 0, with outage_minutes 0 and with the probe off"] = function(t)
    for _, over in ipairs({ { no_data_minutes = 0 }, { no_data_minutes = 3, outage_minutes = 0 },
      { no_data_minutes = 3, probe = false } }) do
      local sim = F.sim(F.cfg(over))
      t.eq(F.enables(F.steps(sim, 20, NO_DATA)), {})
      t.eq(sim.state.no_data_since, nil)
    end
  end,

  ["no_data_minutes: an unread registration neither counts, clears nor fires"] = function(t)
    local sim = F.sim(F.cfg({ no_data_minutes = 3 }))
    local unread = { obs = { reg = F.NONE, data_ok = false } }
    t.eq(F.enables(F.steps(sim, 20, unread)), {}, "nobody knows whether it is connected")
    t.eq(sim.state.no_data_since, nil)
    sim = F.sim(F.cfg({ no_data_minutes = 3 }))
    F.steps(sim, 6, NO_DATA)
    t.eq(F.enables(F.steps(sim, 2, unread)), {})
    t.eq(F.enables(F.step(sim, NO_DATA)), { B })
  end,

  ["no_data_minutes: a clock step does not fire it"] = function(t)
    local sim = F.sim(F.cfg({ no_data_minutes = 3 }))
    F.steps(sim, 3, NO_DATA)
    sim.now = sim.now + 7200
    t.eq(F.enables(F.step(sim, NO_DATA)), {})
    t.eq(sim.state.no_data_since, sim.now)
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
