-- Engine: one roaming rule for the active profile and for candidates (K3), and no roaming flag carried from one
-- profile to the next (K2). Profiles have 10 GB total and a 4 GB roaming cap (3.8 GB with the 5% margin).
local F = require("engine_fixtures")
local A, B, C, GB = F.A, F.B, F.C, F.GB

local OVER_CAP = { total = 5 * GB, roaming = 4 * GB } -- over the roaming cap, 5 GB of total left

return {
  ["K3 registration roaming on the home MCC is home: no switch at all"] = function(t)
    local cfg = F.cfg({ profiles = { F.prof(A, { home_mcc = "234" }), F.prof(B, { home_mcc = "234" }) } })
    local sim = F.sim(cfg, F.state({ roaming = true, profiles = { [A] = OVER_CAP, [B] = OVER_CAP } }))
    local actions = F.steps(sim, 20, { add = 1000, obs = { reg = "roaming", mcc = "234" } })
    t.eq(F.enables(actions), {})
    t.eq(sim.state.roaming, false)
    t.eq(sim.state.profiles[A].roaming, 4 * GB + 1000, "only the first tick, which started with the old flag")
  end,

  ["K3 without home_mcc a roaming registration predicts roaming for candidates: no ping-pong"] = function(t)
    local cfg = F.cfg({ profiles = { F.prof(A), F.prof(B) } })
    local sim = F.sim(cfg, F.state({ profiles = { [A] = OVER_CAP, [B] = OVER_CAP } }))
    local actions = F.steps(sim, 20, { obs = { reg = "roaming" } })
    t.eq(F.enables(actions), {})
    t.eq(sim.state.alerts.exhausted, true)
  end,

  ["K2 the roaming flag does not follow a switch to a profile at home"] = function(t)
    local cfg = F.cfg({ profiles = { F.prof(A, { home_mcc = "262" }), F.prof(B, { home_mcc = "234" }), F.prof(C) } })
    local sim = F.sim(cfg, F.state({ roaming = true, profiles = { [A] = OVER_CAP, [B] = OVER_CAP } }))
    local first = F.step(sim, { obs = { reg = "roaming", mcc = "234" } })
    t.eq(F.enables(first), { B }, "A roams on 234; B is at home there")
    local done = F.step(sim, { card = B, obs = { reg = "none", mcc = F.NONE } })
    t.eq(#F.events(done, "switch_done"), 1)
    t.eq(sim.state.roaming, nil, "cleared on the profile change")
    local waiting = F.steps(sim, 10, { add = 1000, card = B, obs = { reg = "none", mcc = F.NONE } })
    t.eq(F.enables(waiting), {}, "300 s without a reading: B stays")
    t.eq(sim.state.profiles[B].roaming, 4 * GB, "booked as not roaming")
    t.eq(F.total(sim, B), 5 * GB + 10000)
    t.eq(F.enables(F.steps(sim, 10, { card = B, obs = { reg = "home", mcc = "234" } })), {}, "home: stays")
    t.eq(sim.state.roaming, false)
  end,

  ["K2 an adopted profile starts with no roaming flag"] = function(t)
    local sim = F.sim(nil, F.state({ roaming = true, profiles = { [B] = OVER_CAP } }))
    local actions = F.steps(sim, 5, { add = 100, card = B, obs = { reg = F.NONE } })
    t.eq(#F.events(actions, "adopted"), 1)
    t.eq(F.enables(actions), {}, "no roaming-cap decision without a reading")
    t.eq(sim.state.profiles[B].roaming, 4 * GB, "booked as not roaming")
    t.eq(sim.state.roaming, nil)
  end,
}
