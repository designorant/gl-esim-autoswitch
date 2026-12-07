-- Engine: roaming accounting and roaming-aware target selection.
local F = require("engine_fixtures")
local A, B, C, GB = F.A, F.B, F.C, F.GB

local FULL = { total = 10 * GB, roaming = 0 }

-- A (home 234) full; B (home 310) with its 4 GB roaming cap spent; C (home 234) fresh.
local function mixed(over)
  local cfg = F.cfg(F.merge({ profiles = { F.prof(A, { home_mcc = "234" }), F.prof(B, { home_mcc = "310" }),
    F.prof(C, { home_mcc = "234" }) } }, over))
  return F.sim(cfg, F.state({ profiles = { [A] = FULL, [B] = { total = 4 * GB, roaming = 4 * GB } } }))
end

return {
  ["F2 a candidate is judged by its own home_mcc"] = function(t)
    local sim = mixed()
    local actions = F.step(sim, { obs = { mcc = "234" } })
    t.eq(sim.state.roaming, false, "A is at home")
    t.eq(F.enables(actions), { C }, "B would roam on MCC 234 and its roaming cap is spent")
  end,

  ["F2 without an MCC a candidate takes the active profile's flag"] = function(t)
    t.eq(F.enables(F.step(mixed(), { obs = { mcc = F.NONE } })), { B }, "home: B's roaming cap does not apply")
  end,

  ["F2 location home judges every candidate at home"] = function(t)
    t.eq(F.enables(F.step(mixed({ location = "home" }), { obs = { mcc = "234" } })), { B })
  end,

  ["roaming cap reached while roaming switches"] = function(t)
    local sim = F.sim(nil, F.state({ roaming = true, profiles = { [A] = { total = 3.8 * GB, roaming = 3.8 * GB } } }))
    local actions = F.step(sim, { add = 100, obs = { reg = "roaming" } })
    t.eq(F.enables(actions), { B })
    t.eq(F.events(actions, "switch_start")[1].reason, "roaming")
  end,

  ["the same usage at home does not switch"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = { total = 3.8 * GB, roaming = 3.8 * GB } } }))
    t.eq(F.enables(F.steps(sim, 5, { add = 100 })), {})
    t.eq(sim.state.profiles[A].roaming, 3.8 * GB, "home bytes do not count as roaming")
  end,
}
