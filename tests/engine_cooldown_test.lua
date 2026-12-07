-- Engine: a cooldown bars a profile as a switch target only; it never moves the daemon off the active profile.
-- Times are seconds after T0; ticks are 30 s apart.
local F = require("engine_fixtures")
local A, B, C, T0 = F.A, F.B, F.C, F.T0

local OUT = { reg = "none", has_ip = false }
local TWO = F.cfg({ profiles = { F.prof(A), F.prof(B) } })

-- A simulator whose first step lands on t = 0.
local function sim_at_zero(cfg)
  local sim = F.sim(cfg)
  sim.now = T0 - 30
  return sim
end

-- Steps until t reaches t_end (inclusive) with the card on `card` and obs overrides; returns the actions.
local function run_to(sim, t_end, card, obs)
  local out = {}
  while sim.now - T0 < t_end do
    for _, a in ipairs(F.step(sim, { card = card, obs = obs })) do
      out[#out + 1] = a
    end
  end
  return out
end

-- A out from t = 0: the outage fires at t = 600 and the daemon switches to B, which is active from t = 630.
local function failed_over(cfg)
  local sim = sim_at_zero(cfg)
  run_to(sim, 570, A, OUT)
  local fire = run_to(sim, 600, A, OUT)
  return sim, fire
end

return {
  ["K1 a profile in cooldown after its own outage is never left once it recovers"] = function(t)
    local sim, fire = failed_over(TWO)
    t.eq(F.enables(fire), { B }, "t=600: A fails over to B")
    t.eq(sim.state.profiles[A].cooldown_until, T0 + 4200)
    run_to(sim, 630, B)
    run_to(sim, 1230, B, OUT)
    local stuck = run_to(sim, 1260, B, OUT)
    t.eq(sim.state.outage_since, T0 + 660, "t=1260: B's outage fires and its timer is kept")
    t.eq(F.enables(stuck), {}, "no target: A is in cooldown")
    t.eq(sim.state.alerts.exhausted, true)
    run_to(sim, 1320, B, OUT)
    t.eq(sim.state.alerts.exhausted, true, "t=1320: still out, still no target")
    t.eq(#F.events(sim.all, "alert"), 1, "exhausted is raised once")
    t.eq(#F.events(sim.all, "outage"), 1, "an outage is logged only when it fails over")
    run_to(sim, 1350, B)
    t.eq(sim.state.profiles[B].cooldown_until, nil, "t=1350: B recovers; its cooldown is cleared")
    local later = run_to(sim, 6000, B)
    t.eq(F.enables(later), {}, "A's cooldown ends at t=4200: still no switch")
    t.eq(sim.state.alerts.exhausted, false)
    t.eq(sim.state.active_iccid, B)
  end,

  ["K1 still out when the other profile's cooldown ends: fail over at once"] = function(t)
    local sim = failed_over(TWO)
    run_to(sim, 630, B)
    t.eq(F.enables(run_to(sim, 4170, B, OUT)), {}, "A is in cooldown until t=4200")
    t.eq(sim.state.alerts.exhausted, true)
    t.eq(F.enables(run_to(sim, 4200, B, OUT)), { A }, "t=4200")
  end,

  ["K1 an active profile in cooldown with unknown readings is never left"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = { total = 0, roaming = 0, cooldown_until = T0 + 9999 } } }))
    t.eq(F.enables(F.steps(sim, 20, { obs = { data_ok = F.NONE } })), {}, "B is eligible, yet A stays")
    t.eq(sim.state.profiles[A].cooldown_until, T0 + 9999, "unknown readings do not clear it")
  end,

  ["K1 the owner enabling a profile in cooldown is adopted, its cooldown cleared, and kept"] = function(t)
    local sim = failed_over(TWO)
    run_to(sim, 660, B)
    local hand = run_to(sim, 690, A)
    t.eq(#F.events(hand, "adopted"), 1)
    t.eq(sim.state.profiles[A].cooldown_until, nil, "adopted: cooldown cleared")
    t.eq(F.enables(run_to(sim, 3000, A)), {}, "B is eligible, yet A stays")
  end,

  ["K1 a target that becomes active after its switch timed out is adopted and kept"] = function(t)
    local sim = failed_over(TWO)
    local timed_out = run_to(sim, 780, A, OUT)
    t.eq(#F.events(timed_out, "switch_failed"), 1, "t=780: 180 s without B")
    t.eq(sim.state.profiles[B].cooldown_until, T0 + 780 + 3600)
    run_to(sim, 810, A)
    t.eq(sim.state.profiles[A].cooldown_until, nil, "t=810: A recovers; its cooldown is cleared")
    local late = run_to(sim, 840, B)
    t.eq(#F.events(late, "adopted"), 1, "t=840: B shows up on the card")
    t.eq(sim.state.profiles[B].cooldown_until, nil)
    t.eq(F.enables(run_to(sim, 3000, B)), {}, "A is eligible, yet B stays")
  end,

  ["K1 the active profile still leaves at its limit and when disabled"] = function(t)
    local cooling = F.state({ profiles = { [A] = { total = 10 * F.GB, roaming = 0, cooldown_until = T0 + 9999 } } })
    local sim = F.sim(nil, cooling)
    t.eq(F.enables(F.step(sim)), { B }, "over its limit")
    t.eq(F.events(sim.all, "switch_start")[1].reason, "total")
    sim = F.sim(F.cfg({ profiles = { F.prof(A, { enabled = false }), F.prof(B), F.prof(C) } }),
      F.state({ profiles = { [A] = { total = 0, roaming = 0, cooldown_until = T0 + 9999 } } }))
    t.eq(F.enables(F.step(sim)), { B }, "disabled")
    t.eq(F.events(sim.all, "switch_start")[1].reason, "disabled")
  end,
}
