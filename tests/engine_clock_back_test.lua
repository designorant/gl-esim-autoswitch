-- Engine: with save_roaming on, a clock that goes back keeps the daemon off the working profile for no longer than an
-- outage takes, and the saved cooldowns and hourly slots count again once the clock is right.
local F = require("engine_fixtures")
local W = require("save_roaming_fixtures")
local policy = require("esim_autoswitch.policy")
local rows = require("esim_autoswitch.panel_rows")
local view = require("esim_autoswitch.view")
local A, B, C, HOUR = F.A, F.B, F.C, W.HOUR

-- A, last in the list, works and has its home data used; the others have no coverage.
local function left_a(others, cfg, fails, state)
  local profiles = {}
  for _, iccid in ipairs(others) do
    profiles[#profiles + 1] = W.plan(iccid)
  end
  profiles[#profiles + 1] = W.plan(A)
  local w = W.world({ [A] = W.used(19) }, { profiles = profiles, cfg = cfg, state = state })
  w.at, w.fails = { [B] = W.OUT, [C] = W.OUT }, fails
  return w
end

local MIN = 60

return {
  ["the hourly limit reached before the clock went back a day does not block the way to a working profile"] = function(t)
    local w = left_a({ B, C }, { max_switches_per_hour = 2, cooldown_minutes = 1 })
    t.eq(W.run(w, 720), { B, C }, "saving, then an outage")
    W.step(w, { dt = -24 * HOUR })
    t.eq({ W.run(w, 15 * MIN), w.card }, { { A }, A })
  end,

  ["a failed switch back before the clock went back a day: tried again after the next outage wait"] = function(t)
    local w = left_a({ B }, nil, { [A] = { "fail" } })
    t.eq(W.run(w, 720), { B, A })
    t.eq(w.card, B, "the switch to A failed")
    W.step(w, { dt = -24 * HOUR })
    t.eq({ W.run(w, 15 * MIN), w.card }, { { A }, A })
  end,

  ["a wrong clock that is corrected on the next tick: the hourly limit and the cooldowns still hold"] = function(t)
    local w = left_a({ B, C }, { max_switches_per_hour = 2, outage_minutes = 1 })
    t.eq(W.run(w, 4 * MIN), { B, C })
    local slots, ends = w.state.switch_times, w.state.profiles[B].cooldown_until
    W.step(w, { dt = -24 * HOUR })
    W.step(w, { dt = 24 * HOUR })
    t.eq({ w.state.switch_times, w.state.profiles[B].cooldown_until }, { slots, ends }, "never rewritten")
    t.eq({ W.run(w, 50 * MIN), w.state.alerts.fuse }, { {}, true })
    t.eq({ W.run(w, 15 * MIN), w.card }, { { A }, A })
  end,

  ["a saving switch counts a slot the wrong clock left in the future: one stays free for a failover"] = function(t)
    local w = left_a({ B }, { max_switches_per_hour = 2 }, nil, { switch_times = { F.T0 + 6 * MIN } })
    t.eq({ W.run(w, 30 * MIN), w.card }, { {}, A })
  end,

  ["a cooldown keeps its length when cooldown_minutes is lowered, from its first minute to its last"] = function(t)
    local cfg = F.cfg({ save_roaming = true, cooldown_minutes = 1 })
    local e = { cooldown_from = F.T0, cooldown_until = F.T0 + HOUR }
    local function ends(at)
      return policy.cooldown_end(cfg, e, at)
    end
    t.eq({ ends(F.T0), ends(F.T0 + 5 * MIN), ends(F.T0 + HOUR - 1) }, { F.T0 + HOUR, F.T0 + HOUR, F.T0 + HOUR })
    t.eq(ends(F.T0 + HOUR), nil)
  end,

  ["while the clock is a day behind, the page and status show no cooldown the daemon ignores"] = function(t)
    local w = left_a({ B }, nil, { [A] = { "fail" } })
    W.run(w, 720)
    local function shown(now)
      local p, e = w.cfg.profiles[2], w.state.profiles[A]
      local row = rows.row(w.cfg, p, e, w.state, nil, now)
      local lines = view.status(w.cfg, w.state, now, function() return "" end)
      return { row.state == "cooldown", row.cooldown_until ~= nil, table.concat(lines):find("cooldown", 1, true) ~= nil }
    end
    t.eq(w.cfg.profiles[2].iccid, A)
    t.eq({ shown(w.now), shown(w.now - 24 * HOUR) }, { { true, true, true }, { false, false, false } })
  end,

  ["with saving off a cooldown and a slot in the future count as before"] = function(t)
    local later = F.T0 + 1800
    local w = left_a({ B }, { save_roaming = false, max_switches_per_hour = 1 }, nil, { switch_times = { later } })
    w.state.profiles[B] = { total = 0, roaming = 0, cooldown_until = later }
    W.step(w, { dt = -24 * HOUR })
    t.eq({ w.state.switch_times, w.state.profiles[B].cooldown_until }, { { later }, later })
    w.at[A] = W.OUT
    t.eq(W.run(w, 2 * HOUR), {}, "B is in cooldown and the hourly limit is reached")
  end,
}
