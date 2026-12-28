-- Engine: save_roaming. At home the daemon leaves a profile once its home data (total less roaming cap, less the
-- margin) is used, so the roaming data stays for a trip. Profiles: 50 GB with 30 GB of it for roaming; at a margin of
-- 5% the 20 GB for home use is spent at 19 GB.
local F = require("engine_fixtures")
local tick = require("esim_autoswitch.tick")
local A, B, C, D, S, GB, T0 = F.A, F.B, F.C, F.D, F.S, F.GB, F.T0

local OUT = { reg = "none", has_ip = false, has_ip4 = false }
local HOUR = 3600

-- The tables joined, later ones winning; unlike F.merge it keeps F.NONE for the fixture it is passed to.
local function join(...)
  local out = {}
  for _, t in ipairs({ ... }) do
    for k, v in pairs(t) do
      out[k] = v
    end
  end
  return out
end

local function plan(iccid, over)
  return F.prof(iccid, join({ total_bytes = 50 * GB, roaming_bytes = 30 * GB }, over or {}))
end

local function used(total, roaming, over)
  return F.merge({ total = total * GB, roaming = (roaming or 0) * GB }, over)
end

-- A simulator whose card follows the enables. usage: iccid -> state entry; o: {profiles, cfg, state}.
local function world(usage, o)
  o = o or {}
  local cfg = F.cfg(join({ save_roaming = true, profiles = o.profiles or { plan(A), plan(B), plan(C), plan(D) } },
    o.cfg or {}))
  local w = F.sim(cfg, F.state(join({ profiles = usage }, o.state or {})))
  w.card = o.card or A
  return w
end

-- One tick. o as F.step's; w.at (iccid -> obs overrides) applies while that profile is active.
local function step(w, o)
  o = o or {}
  local rows = { F.row(S, 1), F.row(A), F.row(B), F.row(C), F.row(D) }
  local obs = join({ esim = F.esim(w.card, rows) }, (w.at or {})[w.card] or {}, o.obs or {})
  local actions = F.step(w, join(o, { obs = obs }))
  w.card = F.enables(actions)[1] or w.card
  return actions
end

-- Ticks for `seconds`; returns the profiles enabled, in order.
local function run(w, seconds, o)
  local out = {}
  for _ = 1, math.ceil(seconds / 30) do
    for _, iccid in ipairs(F.enables(step(w, o))) do
      out[#out + 1] = iccid
    end
  end
  return out
end

local function alerts(w)
  local n = 0
  for _, e in ipairs(F.events(w.all, "alert")) do
    n = n + (e.alert == "roaming_spent" and 1 or 0)
  end
  return n
end

return {
  ["at home each profile is left at 19 GB for the next; the last one stays and the others keep their roaming data"] =
    function(t)
      local w = world({ [A] = used(18.9) })
      t.eq(F.enables(step(w)), {}, "18.9 GB: stays")
      local actions = step(w, { add = 0.1 * GB })
      t.eq(F.enables(actions), { B }, "19 GB")
      t.eq(F.events(actions, "switch_start")[1].reason, "save_roaming")
      t.eq(w.state.profiles[A].cooldown_until, nil, "no cooldown on the profile left")
      t.eq(w.state.profiles[A].save_hold_until, nil, "nor a hold")
      step(w)
      t.eq({ F.enables(step(w, { add = 19 * GB })), run(w, 30), F.enables(step(w, { add = 19 * GB })), run(w, 30) },
        { { C }, {}, { D }, {} })
      t.eq(F.enables(step(w, { add = 25 * GB })), {}, "D: the last one stays past its home data")
      for _, iccid in ipairs({ A, B, C }) do
        t.eq(F.total(w, iccid), 19 * GB, "30 GB and more left on " .. iccid)
      end
      t.eq({ w.state.alerts.roaming_spent, w.state.alerts.exhausted }, { true, false })
    end,

  ["save_roaming off: the profile runs to its total, as before"] = function(t)
    local w = world({ [A] = used(47.4) }, { cfg = { save_roaming = false } })
    t.eq(F.enables(step(w)), {})
    t.eq(w.state.alerts.roaming_spent, false)
    local actions = step(w, { add = 0.1 * GB })
    t.eq({ F.enables(actions), F.events(actions, "switch_start")[1].reason }, { { B }, "total" })
  end,

  ["all home data spent: stays, one alert and no ping-pong; at its total the next profile takes over"] = function(t)
    local w = world({ [A] = used(19), [B] = used(19), [C] = used(20), [D] = used(19) })
    t.eq(run(w, 200 * 30), {}, "200 ticks")
    t.eq({ w.state.alerts.roaming_spent, w.state.alerts.exhausted, w.state.alerts.fuse }, { true, false, false })
    t.eq(alerts(w), 1, "logged once")
    local actions = step(w, { add = 28.5 * GB })
    t.eq({ F.enables(actions), F.events(actions, "switch_start")[1].reason }, { { B }, "total" })
  end,

  ["abroad, or with roaming unknown, home use never moves it; the roaming cap still does"] = function(t)
    local w = world({ [A] = used(30, 5) }, { state = { roaming = true } })
    t.eq(run(w, 600, { obs = { reg = "roaming" } }), {})
    t.eq(w.state.alerts.roaming_spent, false)
    local actions = step(w, { add = 23.5 * GB, obs = { reg = "roaming" } })
    t.eq({ F.enables(actions), F.events(actions, "switch_start")[1].reason }, { { B }, "total" }, "53.5 GB in all")
    w = world({ [A] = used(35, 28.4) }, { state = { roaming = true } })
    actions = step(w, { add = 0.1 * GB, obs = { reg = "roaming" } })
    t.eq({ F.enables(actions), F.events(actions, "switch_start")[1].reason }, { { B }, "roaming" })
    w = world({ [A] = used(30) }, { state = { roaming = F.NONE } })
    t.eq(run(w, 600, { obs = { reg = F.NONE } }), {}, "roaming unknown")
    t.eq(w.state.alerts.roaming_spent, false)
    t.eq(F.enables(step(w)), { B }, "known to be at home")
  end,

  ["roaming use does not move the 19 GB home threshold"] = function(t)
    local w = world({ [A] = used(28.9, 10) })
    t.eq(F.enables(step(w)), {})
    t.eq(F.enables(step(w, { add = 0.1 * GB })), { B })
  end,

  ["a profile without a total or a cap is never left for it, and can take over; a cap as large as the total is"] =
    function(t)
      for _, over in ipairs({ { total_bytes = F.NONE }, { roaming_bytes = F.NONE } }) do
        local w = world({ [A] = used(45) }, { profiles = { plan(A, over), plan(B) } })
        t.eq(run(w, 300), {})
        w = world({ [A] = used(19), [B] = used(45) }, { profiles = { plan(A), plan(B, over) } })
        t.eq(F.enables(step(w)), { B })
      end
      local all = { roaming_bytes = 50 * GB }
      t.eq(F.enables(step(world({}, { profiles = { plan(A, all), plan(B) } }))), { B }, "all of it is roaming data")
      t.eq(run(world({ [A] = used(19) }, { profiles = { plan(A), plan(B, all) } }), 300), {}, "never a target")
    end,

  ["a target that would roam on this network is skipped"] = function(t)
    local w = world({ [A] = used(19) }, { profiles = { plan(A, { home_mcc = "234" }), plan(B, { home_mcc = "214" }),
      plan(C, { home_mcc = "234" }) } })
    t.eq(F.enables(step(w, { obs = { mcc = "234" } })), { C })
  end,

  ["after a reset the profile is used again only once the active one is spent"] = function(t)
    local w = world({ [A] = used(19), [B] = used(18) }, { card = B, state = { active_iccid = B },
      profiles = { plan(A, { next_reset = "2027-01-16", repeat_rule = "monthly" }), plan(B) } })
    t.eq(run(w, 300), {})
    local after = { obs = { today = "2027-01-16" } }
    t.eq(run(w, 300, after), {}, "A has its home data back; B still has some")
    t.eq(F.total(w, A), 0)
    t.eq(F.enables(step(w, join(after, { add = 1 * GB }))), { A })
  end,

  ["a target without coverage: back by outage failover, then not tried again for 6 h, not even after its reset"] =
    function(t)
      local w = world({ [A] = used(19) }, { profiles = { plan(A),
        plan(B, { next_reset = "2027-01-16", repeat_rule = "monthly" }) } })
      w.at = { [B] = OUT }
      t.eq(run(w, 900), { B, A })
      local left = F.events(w.all, "outage")[1].at
      t.eq(w.state.profiles[B].save_hold_until, left + 6 * HOUR)
      t.eq(run(w, 2 * HOUR), {}, "its cooldown of 60 minutes is over")
      t.eq(w.state.alerts.roaming_spent, true)
      local after = { obs = { today = "2027-01-16" } }
      t.eq(run(w, left + 6 * HOUR - 30 - w.now, after), {}, "reset, still held")
      t.eq(w.state.profiles[B].cooldown_until, nil)
      t.eq(F.enables(step(w, after)), { B }, "6 h later: tried again")
    end,

  ["with every other profile dead the daemon ends on the working one"] = function(t)
    local w = world({ [A] = used(19) }, { cfg = { cooldown_minutes = 1 } })
    w.at = { [B] = OUT, [C] = OUT, [D] = OUT }
    t.eq(run(w, 5 * HOUR), { B, A, C, A, D, A })
    t.eq({ w.state.active_iccid, w.state.alerts.roaming_spent }, { A, true })
  end,

  ["a target that roams once active and is over its cap is left, and not tried again for 6 h"] = function(t)
    local w = world({ [A] = used(19), [B] = used(30, 30) }, { profiles = { plan(A), plan(B) } })
    w.at = { [B] = { reg = "roaming" } }
    t.eq(run(w, 5 * HOUR), { B, A })
  end,

  ["a target whose switch fails is not tried again for 6 h; the next one is"] = function(t)
    local w = world({ [A] = used(19) }, { profiles = { plan(A), plan(B), plan(C) } })
    t.eq(F.enables(step(w)), { B })
    w.card = A
    t.eq(F.enables(step(w, { obs = { enable_result = "fail" } })), {})
    t.eq(w.state.profiles[B].save_hold_until, w.now + tick.SAVE_HOLD_S)
    t.eq(F.enables(step(w)), { C })
    w = world({ [A] = used(19) }, { profiles = { plan(A), plan(B) } })
    step(w)
    w.card = A
    step(w, { obs = { enable_result = "fail" } })
    t.eq(run(w, 5 * HOUR), {}, "past its cooldown")
  end,

  ["the owner making a held profile active ends its hold"] = function(t)
    local w = world({ [B] = used(0, 0, { save_hold_until = T0 + 9000 }) })
    step(w)
    t.eq(w.state.profiles[B].save_hold_until, T0 + 9000)
    w.card = B
    step(w)
    t.eq(w.state.profiles[B].save_hold_until, nil)
  end,

  ["no saving switch while an outage timer runs"] = function(t)
    local w = world({ [A] = used(18.9) })
    step(w, { obs = OUT })
    t.eq(F.enables(step(w, { add = 0.1 * GB, obs = OUT })), {})
    t.eq(F.enables(step(w)), { B }, "service is back")
  end,

  ["the last fuse slot is kept for a failover: no saving switch and no fuse alert, but an outage may use it"] =
    function(t)
      local w = world({ [A] = used(19) }, { cfg = { max_switches_per_hour = 2 }, state = { switch_times = { T0 } } })
      t.eq(run(w, 300), {})
      t.eq({ w.state.alerts.fuse, w.state.alerts.exhausted, w.state.alerts.roaming_spent }, { false, false, false })
      t.eq(run(w, 660, { obs = OUT }), { B })
      t.eq(F.events(w.all, "switch_start")[1].reason, "outage")
    end,

  ["no saving switch while outage failover is paused by the stock cap: a dead target could not be left"] = function(t)
    local w = world({ [A] = used(19) })
    t.eq(run(w, 300, { obs = { stock_cap = true } }), {})
    t.eq(F.enables(step(w, { obs = { stock_cap = false } })), { B })
  end,

  ["roaming_spent: a tick without a card or counter reading never raises it; saving off or a reset clears it"] =
    function(t)
      local spent = { [A] = used(19), [B] = used(19), [C] = used(19), [D] = used(19) }
      local blind = { obs = { esim = F.NONE } }
      local w = world(spent)
      step(w, blind)
      step(w, { obs = { bytes = F.NONE } })
      t.eq(w.state.alerts.roaming_spent, false)
      step(w)
      step(w, blind)
      t.eq(w.state.alerts.roaming_spent, true, "stays through a blind tick")
      w.cfg = F.merge(w.cfg, { save_roaming = false })
      step(w, blind)
      t.eq(w.state.alerts.roaming_spent, false, "saving off clears it, card or not")
      w = world(spent, { profiles = { plan(A, { next_reset = "2027-01-16", repeat_rule = "monthly" }), plan(B) } })
      step(w)
      t.eq(w.state.alerts.roaming_spent, true)
      step(w, { obs = { today = "2027-01-16" } })
      t.eq(w.state.alerts.roaming_spent, false)
      t.eq(alerts(w), 1)
    end,

  ["an outage, a spent total and Seed Profile recovery pick the first eligible profile, saving on or off"] = function(t)
    local function scenarios(save)
      local cfg = { save_roaming = save, leave_seed = true, outage_minutes = 1 }
      local usage = { [A] = used(10), [B] = used(25), [C] = used(0) } -- B is spent for home use, C is not
      local outage = world(usage, { cfg = cfg })
      run(outage, 120, { obs = OUT })
      local total = world(F.merge(usage, { [A] = used(48) }), { cfg = cfg })
      step(total)
      local seed = world(F.merge(usage, { [A] = used(48) }), { cfg = cfg, card = S, state = { active_iccid = S } })
      run(seed, 120, { obs = OUT })
      return { outage, total, seed }
    end
    local on, off, today = scenarios(true), scenarios(false), scenarios(F.NONE)
    for i, name in ipairs({ "outage", "total", "seed" }) do
      t.eq(F.enables(on[i].all), { B }, name)
      t.eq(off[i].all, on[i].all, name .. ": the same actions")
      t.eq({ off[i].all, off[i].state }, { today[i].all, today[i].state }, name)
      for _, e in pairs(off[i].state.profiles) do
        t.eq(e.save_hold_until, nil, "no hold with saving off")
      end
    end
  end,
}
