-- The setup-profile timer (S3): state.seed.dead_since runs only across consecutive dead-bearer ticks.
local F = require("engine_fixtures")
local daemon = require("esim_autoswitch.daemon")
local A, D, S, T0 = F.A, F.D, F.S, F.T0

local ON = { leave_seed = true }
local DEAD = { reg = "home", has_ip = false, has_ip4 = false, has_ip6 = false, data_ok = false }

-- DEAD with over's keys set as they are (an F.NONE stays, so F.step removes that key from the reading).
local function dead(over)
  local o = F.merge(DEAD, {})
  for k, v in pairs(over) do
    o[k] = v
  end
  return o
end

-- A seed-active simulator whose first tick has run (the first tick ever never starts the timer).
local function sim(over)
  local x = F.sim(F.cfg(F.merge(ON, over)), F.state({ active_iccid = S }))
  F.step(x, { card = S, obs = DEAD })
  return x
end

local function since(x)
  return x.state.seed.dead_since
end

return {
  ["the timer starts on a dead tick and keeps its start while every tick is dead"] = function(t)
    local x = sim()
    t.eq(since(x), nil, "the first tick ever")
    F.steps(x, 5, { card = S, obs = DEAD })
    t.eq(since(x), T0 + 60)
    t.eq(x.state.seed.iccid, S)
    t.eq(x.state.seed.target, A, "the first eligible profile")
    F.step(x, { card = S, obs = { reg = "none", has_ip = false, has_ip4 = false, has_ip6 = false } })
    t.eq(since(x), T0 + 60, "not registered with no address counts as dead")
    -- Ruling F1 flips the earlier "not registered (with an IPv4 address) counts as dead": an address vetoes.
    F.step(x, { card = S, obs = { reg = "none", has_ip = true, has_ip4 = true } })
    t.eq(since(x), nil, "not registered with an address is a bearer")
  end,

  ["a failed ping alone never starts it"] = function(t)
    local x = sim()
    F.step(x, { card = S, obs = { data_ok = false } })
    t.eq(since(x), nil)
    F.steps(x, 30, { card = S, obs = { data_ok = false } })
    t.eq(since(x), nil)
  end,

  ["a global IPv6 address is a bearer: no timer"] = function(t)
    local x = sim()
    F.steps(x, 30, { card = S, obs = dead({ has_ip6 = true }) })
    t.eq(since(x), nil)
  end,

  ["an unknown reading resets it; the next dead tick starts from zero"] = function(t)
    local x = sim()
    F.steps(x, 5, { card = S, obs = DEAD })
    t.ok(since(x) ~= nil)
    F.step(x, { card = S, obs = dead({ reg = F.NONE }) })
    t.eq(since(x), nil, "registration unknown")
    F.step(x, { card = S, obs = DEAD })
    t.eq(since(x), x.now)
    F.step(x, { card = S, obs = dead({ has_ip6 = F.NONE }) })
    t.eq(since(x), nil, "IPv6 unknown")
    F.step(x, { card = S, obs = dead({ esim = F.esim(S, { F.row(A), { iccid = S, name = "x" } }) }) })
    t.eq(since(x), nil, "class nil: unknown kind")
  end,

  ["a restart resets it and keeps the latch"] = function(t)
    local x = sim()
    x.state.seed.recovery_used = { seed = S, target = A, at = T0 }
    local s = daemon.restarted(x.state)
    t.eq(s.seed.dead_since, nil)
    t.eq(s.seed.recovery_used, { seed = S, target = A, at = T0 })
  end,

  ["a missed tick or a clock jump resets it"] = function(t)
    local x = sim()
    F.step(x, { card = S, obs = DEAD })
    t.ok(since(x) ~= nil, "running")
    -- Ruling H1 flips "more than 3 ticks since the last one" (nil, then a fresh start on the next reading): a gap
    -- over 1.5 ticks restarts the interval at the later reading.
    F.step(x, { card = S, obs = DEAD, dt = 91 })
    t.eq({ since(x), x.state.seed.readings }, { x.now, 1 }, "more than 1.5 ticks since the last one: restarted here")
    F.step(x, { card = S, obs = DEAD })
    t.eq(x.state.seed.readings, 2, "the restarted run continues")
    F.step(x, { card = S, obs = DEAD, dt = -5 })
    t.eq(since(x), nil, "time went backwards")
    F.step(x, { card = S, obs = DEAD, dt = 90 })
    t.eq(since(x), x.now, "a fresh start after the break")
  end,

  ["a missed scheduled check restarts the interval: two dead readings 60 s apart never switch"] = function(t)
    local x = sim({ outage_minutes = 1 })
    F.step(x, { card = S, obs = DEAD })
    local actions = F.step(x, { card = S, obs = DEAD, dt = 60 }) -- the next tick number, one check missed
    t.eq(F.enables(actions), {}, "60 s with one check missed is not a continuous minute")
    t.eq({ since(x), x.state.seed.readings, x.state.seed.since_mono }, { x.now, 1, x.mono }, "restarted here")
    t.eq(F.enables(F.step(x, { card = S, obs = DEAD })), {}, "30 s into the restarted run")
    t.eq(F.enables(F.step(x, { card = S, obs = DEAD })), { A }, "a continuous minute")
  end,

  ["the gap bound is 1.5 ticks on the monotonic clock, whatever the wall clock says"] = function(t)
    local x = sim({ tick_s = 20 })
    F.step(x, { card = S, obs = DEAD, dt = 20 })
    local start = since(x)
    F.step(x, { card = S, obs = DEAD, dt = 30, mono_dt = 30 })
    t.eq({ since(x), x.state.seed.readings }, { start, 2 }, "exactly 1.5 ticks continues")
    F.step(x, { card = S, obs = DEAD, dt = 20, mono_dt = 31 })
    t.eq({ since(x), x.state.seed.readings }, { x.now, 1 }, "31 s on a 20 s tick restarts")
    F.step(x, { card = S, obs = DEAD, dt = 200, mono_dt = 20 })
    t.eq(x.state.seed.readings, 2, "a wall clock jump alone is no gap")
  end,

  ["a guard resets it; when it clears a fresh interval starts"] = function(t)
    local x = sim()
    F.steps(x, 5, { card = S, obs = DEAD })
    t.ok(since(x) ~= nil)
    F.step(x, { card = S, obs = dead({ stock_cap = true }) })
    t.eq(since(x), nil, "stock_cap")
    F.step(x, { card = S, obs = dead({ stock_cap = false }) })
    t.eq(since(x), x.now, "starts again from the clearing tick")
    F.step(x, { card = S, obs = dead({ bytes = F.NONE }) })
    t.eq(since(x), nil, "no_interface")
    x.state.switch_times = { x.now - 10, x.now - 20, x.now - 30, x.now - 40, x.now - 50, x.now - 60 }
    F.step(x, { card = S, obs = DEAD })
    t.eq(since(x), nil, "the hourly fuse is blown")
  end,

  ["a pending switch resets it"] = function(t)
    local x = sim()
    x.state.switch = { from = S, to = A, started_at = x.now, bytes = 0, roaming_bytes = 0 }
    F.step(x, { card = S, obs = DEAD })
    t.eq(since(x), nil)
  end,

  ["switching disabled or leave_seed off never runs it"] = function(t)
    for _, over in ipairs({ { enabled = false }, { leave_seed = false }, { leave_seed = F.NONE } }) do
      local x = sim(over)
      F.steps(x, 40, { card = S, obs = DEAD })
      t.eq(since(x), nil)
    end
  end,

  ["an unmanaged class-2 profile, a configured profile or no active profile never runs it"] = function(t)
    local x = sim()
    F.steps(x, 5, { card = D, obs = dead({ esim = F.esim(D, { F.row(A), F.row(D) }) }) })
    t.eq(since(x), nil, "unmanaged")
    F.steps(x, 5, { card = A, obs = DEAD })
    t.eq(since(x), nil, "managed")
    F.steps(x, 5, { obs = dead({ esim = { profiles = { F.row(A), F.row(S, 1) } } }) })
    t.eq(since(x), nil, "none active")
  end,

  ["the ICCID binds it: another seed restarts it"] = function(t)
    local S2 = "89000000000000000098"
    local x = sim()
    F.steps(x, 3, { card = S, obs = DEAD })
    F.step(x, { card = S2, obs = dead({ esim = F.esim(S2, { F.row(S2, 1), F.row(A) }) }) })
    t.eq({ x.state.seed.iccid, since(x) }, { S2, x.now })
  end,


  ["the span is measured on the monotonic clock: a wall clock jump forward never makes it due"] = function(t)
    local x = sim({ outage_minutes = 1 })
    F.step(x, { card = S, obs = DEAD })
    local actions = F.step(x, { card = S, obs = DEAD, dt = 90, mono_dt = 30 })
    t.eq(F.enables(actions), {}, "30 real seconds, 90 on the wall clock")
    t.eq(F.enables(F.step(x, { card = S, obs = DEAD })), { A }, "60 real seconds")
  end,

  ["a discarded (untimed) tick between two dead readings breaks the run"] = function(t)
    local x = sim({ outage_minutes = 1 })
    F.step(x, { card = S, obs = DEAD })
    local start = since(x)
    F.step(x, { card = S, obs = dead({ now = F.NONE, has_ip6 = true }) }) -- the engine returns the state as it was
    F.step(x, { card = S, obs = DEAD })
    t.eq(since(x), nil, "the skipped tick number stops the timer")
    t.ok(start ~= nil)
    F.step(x, { card = S, obs = DEAD })
    t.eq(since(x), x.now, "a fresh run")
    t.eq(F.enables(F.step(x, { card = S, obs = DEAD })), {}, "30 s into the fresh run")
  end,

  ["a tick without a monotonic time, or a monotonic clock that went back, resets it"] = function(t)
    local x = sim()
    F.steps(x, 3, { card = S, obs = DEAD })
    F.step(x, { card = S, obs = dead({ mono = F.NONE }) })
    t.eq(since(x), nil, "no monotonic time")
    F.steps(x, 2, { card = S, obs = DEAD })
    t.ok(since(x) ~= nil)
    F.step(x, { card = S, obs = DEAD, mono_dt = -500 })
    t.eq(since(x), nil, "monotonic time went backwards (a reboot)")
  end,

  ["the timer fields survive normalize and a restart drops them"] = function(t)
    local x = sim()
    F.steps(x, 3, { card = S, obs = DEAD })
    local sd = x.state.seed
    t.eq({ sd.readings, sd.last_tick, sd.last_mono - sd.since_mono }, { 3, x.tick_no, 60 })
    local r = daemon.restarted(x.state).seed
    t.eq({ r.dead_since, r.since_mono, r.last_mono, r.last_tick, r.readings }, {})
  end,
}
