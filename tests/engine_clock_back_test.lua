-- Engine: with save_roaming on, a clock that goes back a day leaves no cooldown and no hourly slot in the future, where it
-- would keep the daemon off the profile that saving moved it from until the clock had caught up.
local F = require("engine_fixtures")
local W = require("save_roaming_fixtures")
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

return {
  ["the hourly limit reached before the clock went back: free again after an hour, not after a day"] = function(t)
    local w = left_a({ B, C }, { max_switches_per_hour = 2, cooldown_minutes = 1 })
    t.eq(W.run(w, 720), { B, C }, "saving, then an outage")
    W.step(w, { dt = -24 * HOUR })
    t.eq({ W.run(w, 50 * 60), w.state.alerts.fuse }, { {}, true }, "the limit still holds for an hour")
    t.eq({ W.run(w, 15 * 60), w.card }, { { A }, A })
  end,

  ["a failed switch back before the clock went back: tried again after cooldown_minutes, not after a day"] = function(t)
    local w = left_a({ B }, nil, { [A] = { "fail" } })
    t.eq(W.run(w, 720), { B, A })
    t.eq(w.card, B, "the switch to A failed")
    W.step(w, { dt = -24 * HOUR })
    t.eq(W.run(w, 55 * 60), {}, "A is in cooldown")
    t.eq({ W.run(w, 10 * 60), w.card }, { { A }, A })
  end,

  ["with saving off both stay as they were"] = function(t)
    local later = F.T0 + 1800
    local w = left_a({ B }, { save_roaming = false }, nil, { switch_times = { later } })
    w.state.profiles[B] = { total = 0, roaming = 0, cooldown_until = later }
    W.step(w, { dt = -24 * HOUR })
    t.eq({ w.state.switch_times, w.state.profiles[B].cooldown_until }, { { later }, later })
  end,
}
