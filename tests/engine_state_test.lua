-- Engine: loaded state of the wrong shape, and a tick with no usable time.
local engine = require("esim_autoswitch.engine")
local util = require("esim_autoswitch.util")
local F = require("engine_fixtures")
local A, B, C, T0 = F.A, F.B, F.C, F.T0

local HEALTHY_A = { total = 100, roaming = 0 }

-- One tick 30 s on, 100 bytes after the baseline, A active.
local function tick(state, cfg)
  return engine.tick(cfg or F.cfg(), state, F.obs({ now = T0 + 30, bytes = { rx = 100, tx = 0 } }))
end

return {
  ["G4 non-table profile entries are dropped"] = function(t)
    local cfg = F.cfg({ profiles = { F.prof(A), F.prof(B), F.prof(C, { next_reset = "2027-02-01" }) } })
    local s = tick(F.state({ profiles = { [A] = "x", [B] = 5, [C] = true } }), cfg)
    t.eq(s.profiles, { [A] = HEALTHY_A,
      [C] = { total = 0, roaming = 0, next_reset = "2027-02-01", cfg_next_reset = "2027-02-01" } })
  end,

  ["G4 profiles that is not a table becomes empty"] = function(t)
    local s = tick(F.state({ profiles = "x" }))
    t.eq(s.profiles, { [A] = HEALTHY_A })
  end,

  ["G4 alerts that is not a table becomes all false"] = function(t)
    local s = tick(F.state({ alerts = 7 }))
    t.eq(s.alerts, { exhausted = false, fuse = false, stock_cap = false, unmanaged = false, no_interface = false,
      seed_stuck = false, roaming_spent = false })
  end,

  ["G4 switch_times that is not a table becomes empty"] = function(t)
    local s = tick(F.state({ switch_times = "x" }))
    t.eq(s.switch_times, {})
  end,

  ["G5 an invalid now returns the state as given, before any normalization"] = function(t)
    local state = F.state({ switch = { from = A, to = B, started_at = T0 }, switch_times = { T0 } })
    local before = util.deep_copy(state)
    for _, now in ipairs({ "x", F.NONE, 0 / 0, math.huge, -math.huge }) do
      local s, actions = engine.tick(F.cfg(), state, F.obs({ now = now }))
      t.eq(s, before, tostring(now))
      t.eq(state, before, "input untouched " .. tostring(now))
      t.eq(actions, {}, tostring(now))
    end
    local s, actions = engine.tick(F.cfg(), state, nil)
    t.eq({ s, actions }, { before, {} }, "no observation")
  end,
}
