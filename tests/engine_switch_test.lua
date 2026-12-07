-- Engine: switch start, progress, timeout, restart and the hourly fuse.
local F = require("engine_fixtures")
local A, B, C, GB, T0 = F.A, F.B, F.C, F.GB, F.T0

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
    t.eq(sim.state.switch, { from = A, to = B, started_at = T0 + 30, bytes = 0, roaming_bytes = 0 })
    t.eq(sim.state.switch_times, { T0 + 30 })
    t.eq(F.total(sim, A), 9.5 * GB + 100, "the dispatch tick's bytes go to A")
  end,

  ["F1 limit switch end to end: bytes after dispatch go to the target"] = function(t)
    local sim = F.sim(nil, near_limit())
    F.step(sim, { add = 200 })
    t.eq(F.types(F.step(sim, { add = 1000 })), {}, "waiting")
    t.eq(sim.state.switch.bytes, 1000, "held in the switch, booked to nobody yet")
    local done = F.step(sim, { add = 500, card = B })
    t.eq(F.types(done), { "log:switch_done", "save" })
    t.eq(F.events(done, "switch_done")[1].seconds, 60)
    t.eq(sim.state.switch, nil)
    t.eq(sim.state.last.rx, 1700, "baseline kept through the switch")
    t.eq(sim.state.active_iccid, B)
    t.eq(F.total(sim, A), 9.5 * GB + 100, "A pays only up to the dispatch tick")
    t.eq(F.total(sim, B), 1500, "B pays for the switch window")
    F.step(sim, { add = 700, card = B })
    t.eq(F.total(sim, B), 2200, "the first tick after done books normally")
    t.eq(#F.events(sim.all, "adopted"), 0, "the daemon's own switch is not an adoption")
  end,

  ["F1 bytes during a switch wait in the switch"] = function(t)
    local sim = F.sim(nil, switching({ active_iccid = B, roaming = true }))
    F.step(sim, { add = 400, card = C })
    t.eq({ sim.state.switch.bytes, sim.state.switch.roaming_bytes }, { 400, 400 })
    t.eq({ F.total(sim, A), F.total(sim, B), F.total(sim, C) }, { nil, nil, nil })
    t.eq(sim.state.unsaved_bytes, 400, "pending bytes still count toward a flush")
  end,

  ["F1 switch bytes go to from on a timeout"] = function(t)
    local sim = F.sim(nil, switching({ profiles = { [A] = { total = 5, roaming = 1 } } }))
    F.steps(sim, 6, { add = 100 })
    t.eq(#F.events(sim.all, "switch_failed"), 1)
    t.eq(sim.state.profiles[A], { total = 605, roaming = 1 })
    t.eq(F.total(sim, B), 0, "only the cooldown entry")
  end,

  ["F1 switch bytes go to from on enable failure, roaming split kept"] = function(t)
    local sim = F.sim(nil, switching({ roaming = true }))
    F.step(sim, { add = 300, obs = { reg = "home" } })
    F.step(sim, { add = 50, obs = { enable_result = "fail" } })
    t.eq(sim.state.switch, nil)
    t.eq(sim.state.profiles[A], { total = 350, roaming = 300 }, "roaming by the flag at the start of each tick")
  end,

  ["G1 a switch dispatched without a byte sample books its pending bytes to from on done"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = FULL } }))
    F.step(sim, { add = 500, obs = { bytes = F.NONE } })
    t.eq(sim.state.switch, { from = A, to = B, started_at = T0 + 30, bytes = 0, roaming_bytes = 0, unsampled = true })
    F.step(sim, { card = B })
    t.eq(sim.state.switch, nil)
    t.eq(F.total(sim, A), 10 * GB + 500, "the interval cannot be split, so from pays")
    t.eq(F.total(sim, B), nil, "B pays nothing for it")
    F.step(sim, { add = 70, card = B })
    t.eq(F.total(sim, B), 70, "the next tick books normally")
  end,

  ["G1 an unsampled switch books its pending bytes to from on failure"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = FULL } }))
    F.step(sim, { add = 500, obs = { bytes = F.NONE } })
    F.step(sim, { add = 40, obs = { enable_result = "fail" } })
    t.eq(sim.state.switch, nil)
    t.eq(F.total(sim, A), 10 * GB + 540)
  end,

  ["G1 a loaded unsampled mark survives a restart; any other value is dropped"] = function(t)
    for _, case in ipairs({ { true, A }, { "yes", B } }) do
      local sim = F.sim(nil, switching({ switch = { from = A, to = B, started_at = T0, bytes = 500, roaming_bytes = 0,
        unsampled = case[1] } }))
      F.step(sim, { card = B })
      t.eq(F.total(sim, case[2]), 500, tostring(case[1]))
    end
  end,

  ["G2 a reset on the confirmation tick leaves the target at 0"] = function(t)
    local cfg = F.cfg({ profiles = { F.prof(A), F.prof(B, { next_reset = F.TODAY, repeat_rule = "30d" }), F.prof(C) } })
    local sim = F.sim(cfg, switching({ profiles = { [B] = { total = 7, roaming = 0 } },
      switch = { from = A, to = B, started_at = T0, bytes = 500, roaming_bytes = 0 } }))
    local actions = F.step(sim, { card = B })
    t.eq(F.total(sim, B), 0, "the pending bytes belong to the old period")
    t.eq(F.types(actions), { "log:switch_done", "save", "log:reset" })
  end,

  ["G2 an absolute correction on the confirmation tick wins"] = function(t)
    local sim = F.sim(nil, switching({ switch = { from = A, to = B, started_at = T0, bytes = 500, roaming_bytes = 0 } }))
    local actions = F.step(sim, { card = B, obs = { adjust = { id = "c1", iccid = B, total_bytes = 123 } } })
    t.eq(sim.state.profiles[B], { total = 123, roaming = 0 }, "the correction is absolute")
    t.eq(F.types(actions), { "log:switch_done", "save", "log:adjust", "adjust_done" })
  end,

  ["no new decision in a tick that ends a switch"] = function(t)
    local sim = F.sim(nil, switching({ profiles = { [A] = FULL, [B] = FULL } }))
    local actions = F.step(sim, { card = B })
    t.eq(F.enables(actions), {}, "B is full but the switch just completed")
    t.eq(F.enables(F.step(sim, { card = B })), { C }, "decided on the next tick")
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
    t.eq(sim.state.profiles[B], { total = 0, roaming = 0 }, "booked, no cooldown on the working target")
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
}
