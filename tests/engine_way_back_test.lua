-- Engine: the way back from a save_roaming switch. A target that turns out to have no service, or to roam over its
-- cap, is left for the profile the daemon came from, never for the next in a chain of dead or roaming ones.
local F = require("engine_fixtures")
local W = require("save_roaming_fixtures")
local state = require("esim_autoswitch.state")
local A, B, C, GB = F.A, F.B, F.C, F.GB
local OUT, HOUR, join, plan, used, world, step, run = W.OUT, W.HOUR, W.join, W.plan, W.used, W.world, W.step, W.run

local ROAMING = { obs = { reg = "roaming" } }

-- A, its home data used, last in the list; B and C, listed first, have no coverage unless o.at says otherwise.
local function last_listed(o)
  o = o or {}
  local w = world(o.usage or { [A] = used(19) }, { profiles = o.profiles or { plan(B), plan(C), plan(A) }, cfg = o.cfg })
  w.at = o.at or { [B] = OUT, [C] = OUT }
  return w
end

-- C, A, B in the list, C and A with their home data used: saving has moved the daemon from A to B, which had service
-- at home for a while.
local function settled_on_b()
  local w = world({ [A] = used(19), [C] = used(19) }, { profiles = { plan(C), plan(A), plan(B) } })
  local first = run(w, 600)
  return w, first
end

return {
  ["dead profiles listed before the only working one: each is tried once, then it stays put for 6 h"] = function(t)
    for _, minutes in ipairs({ 1, 11, 60 }) do
      local w = last_listed({ cfg = { cooldown_minutes = minutes, outage_minutes = 10 } })
      local name = "cooldown " .. minutes
      t.eq(run(w, 6 * HOUR), { B, A, C, A }, name)
      local on_a, switches = 0, 4
      for _ = 1, 18 * HOUR / 30 do
        switches = switches + #F.enables(step(w))
        on_a = on_a + (w.card == A and 1 or 0)
      end
      t.eq(switches, 16, name .. ": in 24 h")
      t.ok(on_a > 0.9 * 18 * HOUR / 30, name .. ": A is active most of the time")
    end
  end,

  ["targets that roam against the prediction and are near their cap: back once, no alternation"] = function(t)
    local w = last_listed({ usage = { [A] = used(19), [B] = used(29, 29), [C] = used(29, 29) },
      profiles = { plan(B, { home_mcc = "234" }), plan(C, { home_mcc = "235" }), plan(A, { home_mcc = "234" }) },
      at = { [A] = { mcc = "234" }, [B] = { mcc = "235", reg = "roaming" }, [C] = { mcc = "234", reg = "roaming" } } })
    t.eq(run(w, 6 * HOUR), { B, A })
    t.eq({ w.state.active_iccid, w.state.alerts.fuse }, { A, false })
  end,

  ["a target that reads home once and then roams over its cap: back as well, no alternation"] = function(t)
    local w = last_listed({ usage = { [A] = used(19), [B] = used(29, 29), [C] = used(29, 29) },
      profiles = { plan(B, { home_mcc = "234" }), plan(C, { home_mcc = "235" }), plan(A, { home_mcc = "234" }) },
      at = { [A] = { mcc = "234" }, [B] = { mcc = "234" }, [C] = { mcc = "234", reg = "roaming" } } })
    t.eq(run(w, 90), { B })
    t.eq(w.state.save_switch.settled, true)
    w.at[B] = { mcc = "235", reg = "roaming" }
    t.eq(run(w, 5 * HOUR), { A })
  end,

  ["a target that worked and then loses service at home: back to where it came from, not the first in the list"] =
    function(t)
      local w, first = settled_on_b()
      t.eq(first, { B })
      t.eq(run(w, 660, { obs = OUT }), { A })
      t.eq(w.state.save_switch, nil, "used once")
    end,

  ["a target that worked at home and then travels follows list order abroad, as with saving off"] = function(t)
    local w = settled_on_b()
    t.eq(run(w, 600, ROAMING), {})
    local off = F.sim(F.merge(w.cfg, { save_roaming = false }), w.state)
    off.card, off.now, off.mono, off.tick_no, off.rx = w.card, w.now, w.mono, w.tick_no, w.rx
    t.eq({ run(w, 660, { obs = OUT }), run(off, 660, { obs = OUT }) }, { { C }, { C } }, "an outage")
    w = settled_on_b()
    t.eq(F.enables(step(w, { add = 1, obs = { reg = "roaming" } })), {})
    t.eq(F.enables(step(w, { add = 29 * GB, obs = { reg = "roaming" } })), { C }, "its roaming cap")
  end,

  ["the way back is not taken to a profile that may not be used any more: list order decides"] = function(t)
    local w = last_listed()
    step(w)
    w.cfg = F.merge(w.cfg, { profiles = { plan(B), plan(C), plan(A, { enabled = false }) } })
    t.eq(run(w, 660), { C }, "disabled")
    w = last_listed()
    step(w)
    w.state.profiles[A].total = 48 * GB
    t.eq(run(w, 660), { C }, "its total reached")
  end,

  ["saving turned off after the switch: the daemon still goes back to the profile that worked"] = function(t)
    local w = last_listed()
    step(w)
    w.cfg = F.merge(w.cfg, { save_roaming = false })
    t.eq(run(w, 5 * HOUR), { A })
  end,

  ["a switch the owner makes ends the way back"] = function(t)
    local w = last_listed({ at = {} })
    t.eq(run(w, 300), { B })
    t.eq(w.state.save_switch, { from = A, to = B, settled = true })
    w.card = A
    step(w, { obs = OUT })
    t.eq(w.state.save_switch, nil)
    w.card = B
    t.eq(run(w, 690, { obs = OUT }), { C }, "B by hand: list order")
  end,

  ["with saving off no switch records a way back"] = function(t)
    for _, usage in ipairs({ { [A] = used(19) }, { [A] = used(48) } }) do -- left for an outage, for its total
      local w = world(usage, { cfg = { save_roaming = false } })
      t.eq(run(w, 630, { obs = OUT }), { B })
      t.eq(w.state.save_switch, nil)
    end
  end,

  ["a damaged way back in a state file is dropped, a sound one kept"] = function(t)
    local sound = { from = A, to = B, settled = true }
    t.eq(state.normalize({ save_switch = join(sound, { more = 1 }) }).save_switch, sound)
    t.eq(state.normalize({ save_switch = join(sound, { settled = false }) }).save_switch, { from = A, to = B })
    for _, odd in ipairs({ "x", 5, true, {}, { from = A }, { to = B }, { from = A, to = A }, { from = A, to = "x" },
      { from = 1, to = B }, { from = A, to = B, settled = "yes" } }) do
      t.eq(state.normalize({ save_switch = odd }).save_switch, nil)
      local sw = { from = A, to = B, started_at = 1, state = "prepared", undo = { save_switch = odd } }
      t.eq(state.normalize({ switch = sw }).switch.undo.save_switch, nil, "in an undo")
    end
  end,
}
