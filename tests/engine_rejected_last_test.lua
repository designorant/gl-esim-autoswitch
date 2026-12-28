-- Engine: with save_roaming on, a profile that was rejected (no service, over its roaming cap, a failed switch) is
-- taken last (policy.pick_fresh), so each eligible profile gets a turn before a rejected one repeats and a working one
-- is always reached.
local F = require("engine_fixtures")
local W = require("save_roaming_fixtures")
local state = require("esim_autoswitch.state")
local A, B, C, GB, T0 = F.A, F.B, F.C, F.GB, F.T0
local OUT, HOUR, join, plan, used, world, step, run = W.OUT, W.HOUR, W.join, W.plan, W.used, W.world, W.step, W.run

local ROAMING = { obs = { reg = "roaming" } }

-- A, its home data used, last in the list; B and C, listed first, have no coverage unless o.at says otherwise.
local function last_listed(o)
  o = o or {}
  local w = world(o.usage or { [A] = used(19) }, { profiles = o.profiles or { plan(B), plan(C), plan(A) }, cfg = o.cfg })
  w.at, w.fails = o.at or { [B] = OUT, [C] = OUT }, o.fails
  return w
end

-- B and C near their roaming caps, each at home on the network the other one registers on; A works at home.
local function crossed(b_at)
  return last_listed({ usage = { [A] = used(19), [B] = used(28.4, 28.4), [C] = used(29, 29) },
    profiles = { plan(B, { home_mcc = "234" }), plan(C, { home_mcc = "235" }), plan(A, { home_mcc = "234" }) },
    at = { [A] = { mcc = "234" }, [B] = b_at, [C] = { mcc = "234", reg = "roaming" } } })
end

-- C, A, B in the list, C and A with their home data used: saving has moved the daemon from A to B, which then worked
-- at home for a day. B is over its roaming cap, which does not count at home.
local function day_on_b()
  local w = world({ [A] = used(19), [C] = used(19), [B] = used(29, 29) }, { profiles = { plan(C), plan(A), plan(B) } })
  return w, run(w, 24 * HOUR)
end

-- The same moment with saving off since then.
local function saving_off(w)
  local off = F.sim(F.merge(w.cfg, { save_roaming = false }), w.state)
  off.card, off.now, off.mono, off.tick_no, off.rx = w.card, w.now, w.mono, w.tick_no, w.rx
  return off
end

return {
  ["dead profiles listed before the only working one: each is tried once, then it stays put for 6 h"] = function(t)
    for _, minutes in ipairs({ 1, 11, 60 }) do
      local w = last_listed({ cfg = { cooldown_minutes = minutes, outage_minutes = 10 } })
      local name = "cooldown " .. minutes
      t.eq(run(w, 6 * HOUR), { B, C, A }, name)
      local on_a, switches = 0, 3
      for _ = 1, 18 * HOUR / 30 do
        switches = switches + #F.enables(step(w))
        on_a = on_a + (w.card == A and 1 or 0)
      end
      t.ok(switches <= 12, name .. ": 3 per 6 h, got " .. switches)
      t.ok(on_a > 0.9 * 18 * HOUR / 30, name .. ": A is active most of the time")
    end
  end,

  ["the first switch back to the only working profile fails: one more turn of the list, then it is back and stays"] =
    function(t)
      for _, how in ipairs({ "fail", "timeout", "restart" }) do
        local w = last_listed({ cfg = { cooldown_minutes = 1, outage_minutes = 10 }, fails = { [A] = { how } } })
        local enables = run(w, HOUR)
        t.eq(enables, how == "restart" and { B, C, A, A } or { B, C, A, B, A }, how)
        t.eq({ run(w, 5 * HOUR), w.card, w.state.active_iccid }, { {}, A, A }, how .. ": stays")
        local on_a, switches = 0, 0
        for _ = 1, 18 * HOUR / 30 do
          switches = switches + #F.enables(step(w))
          on_a = on_a + (w.card == A and 1 or 0)
        end
        t.ok(switches <= 12 and on_a > 0.9 * 18 * HOUR / 30, how .. ": " .. switches .. " switches in the next 18 h")
      end
    end,

  ["targets that roam against the prediction and reach their cap: each is left once, no alternation"] = function(t)
    local w = crossed({ mcc = "235", reg = "roaming" })
    t.eq(run(w, 90), { B }, "three ticks below its cap")
    t.eq(F.enables(step(w, { add = 0.2 * GB })), { C })
    t.eq(run(w, 5 * HOUR), { A })
    t.eq({ w.state.active_iccid, w.state.alerts.fuse }, { A, false })
  end,

  ["a target that worked at home, then roams and reaches its cap: the same"] = function(t)
    local w = crossed({ mcc = "234" })
    t.eq(run(w, 600), { B })
    w.at[B] = { mcc = "235", reg = "roaming" }
    t.eq(run(w, 90), {}, "three ticks below its cap")
    t.eq(F.enables(step(w, { add = 0.2 * GB })), { C })
    t.eq(run(w, 5 * HOUR), { A })
    t.eq({ w.state.active_iccid, w.state.alerts.fuse }, { A, false })
  end,

  ["after a day at home the list order decides, abroad and at home, as with saving off"] = function(t)
    for name, case in pairs({
      ["the first reading abroad"] = function(w) return F.enables(step(w, ROAMING)) end,
      ["an outage at home"] = function(w) return run(w, 660, { obs = OUT }) end,
    }) do
      local w, first = day_on_b()
      t.eq(first, { B })
      local off = saving_off(w)
      t.eq({ case(w), case(off) }, { { C }, { C } }, name .. ": the first in the list, not where it came from")
    end
  end,

  ["saving turned off: the list order decides at once, whatever was rejected before"] = function(t)
    local w = last_listed({ cfg = { cooldown_minutes = 1 } })
    t.eq(run(w, HOUR), { B, C, A })
    w.cfg = F.merge(w.cfg, { save_roaming = false })
    t.eq(run(w, 660, { obs = OUT }), { B }, "B's hold still runs, saving off does not read it")
  end,

  ["a profile that may not be used is skipped, held or not"] = function(t)
    local w = last_listed()
    step(w)
    w.cfg = F.merge(w.cfg, { profiles = { plan(B), plan(C), plan(A, { enabled = false }) } })
    t.eq(run(w, 660), { C }, "A disabled")
    t.eq(run(w, 660), {}, "B in cooldown")
    t.ok(w.state.alerts.exhausted)
  end,

  ["long outage settings: the hold outlasts a full turn, so the working profile is reached"] = function(t)
    local w = last_listed({ cfg = { cooldown_minutes = 1, outage_minutes = 240 } })
    step(w)
    t.eq(run(w, 5 * HOUR), { C })
    t.eq(w.state.profiles[B].save_hold_until, F.events(w.all, "outage")[1].at + 3 * (4 * HOUR + 180 + HOUR))
    t.eq(run(w, 10 * HOUR), { A })
  end,

  ["outage_minutes changed in the middle of a turn: the order of rejection decides, so the working profile is next but one"] =
    function(t)
      for _, minutes in ipairs({ { 240, 10 }, { 10, 240 } }) do
        local w = last_listed({ cfg = { cooldown_minutes = 1, outage_minutes = minutes[1] }, fails = { [A] = { "fail" } } })
        local name = minutes[1] .. " to " .. minutes[2]
        t.eq(run(w, 2 * minutes[1] * 60 + 180), { B, C, A }, name)
        t.eq(w.card, C, name .. ": the switch to A failed")
        w.cfg = F.merge(w.cfg, { outage_minutes = minutes[2] })
        t.eq(run(w, 2 * minutes[2] * 60 + 300), { B, A }, name)
        t.eq({ w.card, run(w, 5 * HOUR) }, { A, {} }, name .. ": and it stays")
      end
    end,

  ["a clock that jumps a day forward in the middle of a turn: at most one more turn"] = function(t)
    local w = last_listed({ cfg = { cooldown_minutes = 1 } })
    t.eq(run(w, 900), { B, C })
    step(w, { dt = 24 * HOUR })
    t.eq(run(w, HOUR), { B, A })
    t.eq({ w.card, run(w, 5 * HOUR) }, { A, {} }, "and it stays")
  end,

  ["the way back an earlier version saved is dropped from a state file"] = function(t)
    local old = { from = A, to = B, settled = true }
    local s = state.normalize({ save_switch = old, switch = { from = A, to = B, started_at = T0, state = "prepared",
      undo = { save_switch = old, slot = T0 } } })
    t.eq({ s.save_switch, s.switch.undo }, { nil, { slot = T0 } })
    local w = world({ [A] = used(1) }, { state = { save_switch = old } })
    t.eq({ run(w, 60), w.state.save_switch }, { {}, nil })
  end,
}
