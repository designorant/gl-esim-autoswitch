-- Engine and policy: the effective home MCC (config home_mcc, else the learned one, else unknown) in the one
-- roaming rule, for the active profile and for candidates. Profiles: 10 GB total, a 4 GB roaming cap.
local policy = require("esim_autoswitch.policy")
local F = require("engine_fixtures")
local A, B, GB = F.A, F.B, F.GB

local OVER_CAP = { total = 5 * GB, roaming = 4 * GB } -- over the roaming cap, 5 GB of total left

local function entry(over)
  return F.merge(OVER_CAP, over)
end

local function two(a, b)
  return F.cfg({ profiles = { F.prof(A, a), F.prof(B, b) } })
end

return {
  ["home: the config home_mcc overrides the learned one"] = function(t)
    t.eq({ policy.home({ home_mcc = "214" }, { learned_mcc = "234" }) }, { "214", "config" })
    t.eq({ policy.home({}, { learned_mcc = "234" }) }, { "234", "learned" })
    t.eq({ policy.home({}, {}) }, { nil, "unknown" })
    t.eq({ policy.home(nil, nil) }, { nil, "unknown" }, "an unconfigured profile with no state")
    t.eq({ policy.home({}, { learned_mcc = "23" }) }, { nil, "unknown" }, "a malformed learned value")
  end,

  ["learned 234 on network 214: the active profile roams, whatever the registration"] = function(t)
    local sim = F.sim(two(), F.state({ profiles = { [A] = { total = 0, roaming = 0, learned_mcc = "234" } } }))
    F.step(sim, { obs = { reg = "home", mcc = "214" } })
    t.eq(sim.state.roaming, true)
  end,

  ["learned 234 on network 234 with a roaming registration: at home"] = function(t)
    local sim = F.sim(two(), F.state({ roaming = true,
      profiles = { [A] = { total = 0, roaming = 0, learned_mcc = "234" } } }))
    F.step(sim, { obs = { reg = "roaming", mcc = "234" } })
    t.eq(sim.state.roaming, false)
  end,

  ["a home MCC learned this tick decides this tick"] = function(t)
    local sim = F.sim(two())
    local esim = F.esim(A)
    esim.home_mcc = "234"
    F.step(sim, { obs = { esim = esim, reg = "roaming", mcc = "234" } })
    t.eq(sim.state.roaming, false)
  end,

  ["the config home_mcc wins over the learned one"] = function(t)
    local sim = F.sim(two({ home_mcc = "214" }), F.state({ profiles = { [A] = { learned_mcc = "234" } } }))
    F.step(sim, { obs = { reg = "roaming", mcc = "214" } })
    t.eq(sim.state.roaming, false)
  end,

  ["a candidate with a learned home MCC is judged by it"] = function(t)
    local sim = F.sim(two(), F.state({ roaming = true, profiles = {
      [A] = entry({ learned_mcc = "234" }), [B] = entry({ learned_mcc = "214" }) } }))
    local actions = F.step(sim, { obs = { reg = "roaming", mcc = "214" } })
    t.eq(F.enables(actions), { B }, "A roams on 214 over its cap; B is at home on 214")
  end,

  ["a never-active candidate keeps the registration prediction: roaming"] = function(t)
    local sim = F.sim(two(), F.state({ roaming = true, profiles = {
      [A] = entry({ learned_mcc = "234" }), [B] = entry() } }))
    local actions = F.step(sim, { obs = { reg = "roaming", mcc = "214" } })
    t.eq(F.enables(actions), {}, "B is predicted to roam and is over its cap")
    t.eq(sim.state.alerts.exhausted, true)
  end,

  ["a never-active candidate keeps the registration prediction: home"] = function(t)
    local sim = F.sim(two(), F.state({ roaming = true, profiles = {
      [A] = entry({ learned_mcc = "234" }), [B] = entry() } }))
    local actions = F.step(sim, { obs = { reg = "home", mcc = "214" } })
    t.eq(sim.state.roaming, true, "A roams on 214")
    t.eq(F.enables(actions), { B }, "B is predicted at home: its roaming cap does not apply")
  end,
}
