-- The setup-profile rule's switch, latch and rearm in the engine (S3, S4).
local F = require("engine_fixtures")
local A, B, D, S, T0 = F.A, F.B, F.D, F.S, F.T0

local DEAD = { reg = "home", has_ip = false, has_ip4 = false, has_ip6 = false, data_ok = false }
local FULL = { total = 10 * F.GB, roaming = 0 }

-- A seed-active simulator past its first tick. over: config overrides; state: state overrides.
local function sim(over, state)
  local x = F.sim(F.cfg(F.merge({ leave_seed = true }, over)), F.state(F.merge({ active_iccid = S }, state)))
  F.step(x, { card = S, obs = DEAD })
  return x
end

local function dead(x, n)
  return F.steps(x, n, { card = S, obs = DEAD })
end

return {
  ["it switches only after outage_minutes of continuous dead ticks, through the switch record"] = function(t)
    local x = sim()
    local start = x.now + 30
    t.eq(F.enables(dead(x, 20)), {}, "timer runs from the first dead tick: 19 x 30 s < 10 min")
    t.eq(x.state.seed.dead_since, start)
    local actions = dead(x, 1)
    t.eq(F.enables(actions), { A })
    t.eq(F.types(actions), { "log:switch_start", "save", "enable" })
    local e = F.events(actions, "switch_start")[1]
    t.eq({ e.from, e.to, e.reason, e.minutes }, { S, A, "seed", 10 })
    t.eq(x.state.seed.recovery_used, { seed = S, target = A, at = x.now, attempt_id = string.format("%.0f.1", x.now) },
      "latched in the switch's own save")
    t.eq(actions[3].seed_attempt, x.state.seed.recovery_used.attempt_id, "the enable names the attempt it latched")
    t.eq(x.state.switch.from, S)
    t.eq(x.state.profiles[S] and x.state.profiles[S].cooldown_until, nil, "no cooldown on the seed")
  end,

  ["outage_minutes 0 still waits 10 minutes"] = function(t)
    local x = sim({ outage_minutes = 0 })
    t.eq(F.enables(dead(x, 20)), {})
    t.eq(F.enables(dead(x, 1)), { A })
  end,

  ["a failed ping alone, or an IPv6 address, never switches"] = function(t)
    local x = sim()
    t.eq(F.enables(F.steps(x, 60, { card = S, obs = { data_ok = false } })), {})
    t.eq(F.enables(F.steps(x, 60, { card = S, obs = F.merge(DEAD, { has_ip6 = true }) })), {})
  end,

  ["no other rule leaves the seed: outage, stock cap, no interface, limits"] = function(t)
    local x = sim({ outage_minutes = 1 }, { profiles = { [S] = FULL } })
    t.eq(F.enables(dead(x, 2)), {}, "outage would fire at 1 minute; the seed rule waits 1 minute too")
    x = sim({ outage_minutes = 1, leave_seed = false })
    t.eq(F.enables(dead(x, 40)), {}, "leave_seed off: never")
    x = sim()
    t.eq(F.enables(F.steps(x, 40, { card = S, obs = F.merge(DEAD, { stock_cap = true }) })), {})
  end,

  ["unknown readings in between restart the interval"] = function(t)
    local x = sim()
    dead(x, 15)
    F.step(x, { card = S, obs = { reg = "home", has_ip = false, has_ip4 = false, has_ip6 = false, esim = F.NONE } })
    t.eq(F.enables(dead(x, 20)), {}, "the card reading failed once: a fresh 10 minutes")
    t.eq(F.enables(dead(x, 1)), { A })
  end,

  ["disabled or leave_seed off never fires; the seed then stays unmanaged as before"] = function(t)
    for _, over in ipairs({ { enabled = false }, { leave_seed = false } }) do
      local x = sim(over)
      t.eq(F.enables(dead(x, 60)), {})
      t.eq(x.state.alerts.unmanaged, true)
    end
    local x = sim()
    dead(x, 1)
    t.eq(x.state.alerts.unmanaged, false, "the rule is on: the seed is not left as unmanaged")
  end,

  ["no eligible target: no switch, exhausted; the timer keeps running"] = function(t)
    local x = sim(nil, { profiles = { [A] = FULL, [B] = FULL, [F.C] = FULL } })
    t.eq(F.enables(dead(x, 30)), {})
    t.eq(x.state.alerts.exhausted, true)
    t.eq(x.state.seed.recovery_used, nil, "no attempt used")
    t.eq(x.state.seed.target, nil)
    x.state.profiles[B] = { total = 0, roaming = 0 }
    t.eq(F.enables(dead(x, 1)), { B }, "a target appears after the bearer has been dead throughout")
  end,

  ["a blown hourly fuse: no switch"] = function(t)
    local x = sim()
    local function blow()
      x.state.switch_times = {}
      for i = 1, 6 do
        x.state.switch_times[i] = x.now - i
      end
    end
    blow()
    for _ = 1, 30 do
      blow()
      t.eq(F.enables(dead(x, 1)), {})
    end
    t.eq(x.state.seed.dead_since, nil)
  end,

  ["one attempt: back on the seed after it raises seed_stuck once and never switches"] = function(t)
    local x = sim()
    dead(x, 21)
    t.eq(x.state.alerts.seed_stuck, false, "not while the switch is pending")
    F.step(x, { card = A })
    t.eq(x.state.switch, nil, "switch done")
    local actions = dead(x, 60)
    t.eq(F.enables(actions), {})
    t.eq(x.state.alerts.seed_stuck, true)
    local alerts = F.events(actions, "alert")
    t.eq(#alerts, 1)
    t.eq(alerts[1].alert, "seed_stuck")
    F.step(x, { card = A })
    t.eq({ x.state.alerts.seed_stuck, x.state.seed.recovery_used ~= nil }, { false, true }, "no automatic rearm")
    t.eq(F.enables(dead(x, 60)), {})
  end,

  ["a rearm clears the latch and the timer starts from zero"] = function(t)
    local x = sim(nil, { seed = { recovery_used = { seed = S, target = A, at = T0 - 9999 } } })
    dead(x, 5)
    local req = { id = "r1", attempt_id = "legacy", at = x.now } -- the fixture latch has no id: it reads as legacy
    local actions = F.step(x, { card = S, obs = F.merge(DEAD, { rearm = req }) })
    t.eq(F.types(actions), { "log:rearm", "save", "rearm_done" })
    t.eq(x.state.seed.recovery_used, nil)
    t.eq(x.state.seed.dead_since, x.now, "the timer starts on the rearm tick")
    t.eq(F.enables(dead(x, 19)), {})
    t.eq(F.enables(dead(x, 1)), { A })
  end,

  ["a rearm is refused while a switch is pending, when stale, or with nothing to rearm"] = function(t)
    local used = { seed = S, target = A, at = T0, attempt_id = "a1" }
    local x = sim(nil, { seed = { recovery_used = used } })
    x.state.switch = { from = A, to = B, started_at = x.now, bytes = 0, roaming_bytes = 0 }
    local actions = F.step(x, { card = S, obs = { rearm = { at = x.now } } })
    t.eq(F.events(actions, "rearm")[1].refused, "switch")
    t.eq(x.state.seed.recovery_used, used)
    t.eq(F.count(actions, "rearm_done"), 1, "the request is used up either way")
    x = sim(nil, { seed = { recovery_used = used } })
    actions = F.step(x, { card = S, obs = { rearm = { at = x.now - 91 } } })
    t.eq(F.events(actions, "rearm")[1].refused, "stale")
    actions = F.step(x, { card = S, obs = { rearm = {} } })
    t.eq(F.events(actions, "rearm")[1].refused, "stale", "no time")
    t.eq(x.state.seed.recovery_used, used)
    x = sim()
    actions = F.step(x, { card = S, obs = { rearm = { at = x.now } } })
    t.eq(F.events(actions, "rearm")[1].refused, "idle")
  end,

  ["an unmanaged class-2 profile is never left, with the rule on"] = function(t)
    local rows = { F.row(A), F.row(D) }
    local x = F.sim(F.cfg({ leave_seed = true }), F.state({ active_iccid = D }))
    t.eq(F.enables(F.steps(x, 60, { card = D, obs = F.merge(DEAD, { esim = F.esim(D, rows) }) })), {})
    t.eq(x.state.alerts.unmanaged, true)
  end,

  ["a nil class is unknown: no action"] = function(t)
    local rows = { F.row(A), { iccid = S, name = "x" } }
    local x = sim()
    t.eq(F.enables(F.steps(x, 60, { card = S, obs = F.merge(DEAD, { esim = F.esim(S, rows) }) })), {})
    t.eq(x.state.seed.dead_since, nil)
  end,

  ["seed_active is logged once per episode, whatever leave_seed says"] = function(t)
    local x = F.sim(F.cfg(), F.state({ active_iccid = S }))
    local rows = { { iccid = S, class = 1, name = "Data used up" }, F.row(A) }
    local actions = F.steps(x, 5, { card = S, obs = F.merge(DEAD, { esim = F.esim(S, rows) }) })
    local ev = F.events(actions, "seed_active")
    t.eq(#ev, 1)
    t.eq({ ev[1].iccid, ev[1].label }, { S, "Data used up" })
    t.eq(#F.events(F.step(x, { card = S, obs = { esim = F.NONE } }), "seed_active"), 0, "an unknown reading")
    t.eq(#F.events(F.step(x, { card = S }), "seed_active"), 0, "same episode")
    F.step(x, { card = A })
    t.eq(#F.events(F.step(x, { card = S }), "seed_active"), 1, "a new episode")
  end,

  ["unsent clears only the latch its own enable created, never one matched on time and target"] = function(t)
    local seed = require("esim_autoswitch.seed")
    local old = { seed = S, target = A, at = T0, attempt_id = "1800000000.1" }
    -- After a clock rollback a managed switch has the old attempt's target and start time.
    local st = { switch = { from = B, to = A, started_at = T0 }, seed = { recovery_used = old } }
    local out = seed.unsent(st, nil)
    t.eq(out.switch, nil)
    t.eq(out.seed.recovery_used, old, "a managed switch's failed save keeps an earlier latch")
    t.eq(seed.unsent(st, "1800000000.2").seed.recovery_used, old, "another attempt's id keeps it too")
    t.eq(seed.unsent(st, "1800000000.1").seed.recovery_used, nil, "its own attempt is undone")
    t.eq(st.seed.recovery_used, old, "the argument is not changed")
  end,

  ["the attempt id and the attempt count survive normalize; an id-less latch reads as legacy"] = function(t)
    local state = require("esim_autoswitch.state")
    local s = state.normalize({ seed = { attempts = 3, recovery_used = { seed = S, attempt_id = "1800000000.3" } } })
    t.eq({ s.seed.attempts, s.seed.recovery_used.attempt_id }, { 3, "1800000000.3" })
    t.eq(state.normalize({ seed = { recovery_used = { seed = S } } }).seed.recovery_used.attempt_id, "legacy")
    t.eq(state.normalize({ seed = { recovery_used = { attempt_id = "x y" } } }).seed.recovery_used.attempt_id, "legacy")
  end,
}
