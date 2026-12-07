-- Engine: a profile removed from the config (set_config `remove`). Its usage stays in state; what was tied to its
-- config (cooldown, outage timer) goes.
local F = require("engine_fixtures")
local config = require("esim_autoswitch.config")
local A, B, C, T0 = F.A, F.B, F.C, F.T0

local OUT = { reg = "none", has_ip = false }
local ALL = F.cfg()
local NO_B = F.cfg({ profiles = { F.prof(A), F.prof(C) } })
local NO_A = F.cfg({ profiles = { F.prof(B), F.prof(C) } })

local function with_b_usage()
  return F.state({ active_iccid = A, profiles = {
    [B] = { total = 5 * F.GB, roaming = F.GB, cooldown_until = T0 + 3600 } } })
end

return {
  ["removed: its usage stays in state and its cooldown goes"] = function(t)
    local x = F.sim(NO_B, with_b_usage())
    F.step(x)
    t.eq({ x.state.profiles[B].total, x.state.profiles[B].roaming }, { 5 * F.GB, F.GB })
    t.eq(x.state.profiles[B].cooldown_until, nil)
  end,

  ["removed and added again: it shows the usage it had"] = function(t)
    local x = F.sim(NO_B, with_b_usage())
    F.steps(x, 3)
    x.cfg = ALL
    F.step(x)
    t.eq({ x.state.profiles[B].total, x.state.profiles[B].roaming }, { 5 * F.GB, F.GB })
    t.eq(x.state.profiles[B].cooldown_until, nil, "the cooldown does not come back")
  end,

  ["a pending switch to a removed target fails: no cooldown survives adding it again; its usage stays"] = function(t)
    local sw = { from = A, to = B, started_at = T0, bytes = 0, roaming_bytes = 0 }
    local x = F.sim(NO_B, F.state({ active_iccid = A, switch = sw,
      profiles = { [B] = { total = 5 * F.GB, roaming = 0 } } }))
    local actions = F.step(x, { card = A, obs = { enable_result = "fail" } })
    t.eq(#F.events(actions, "switch_failed"), 1)
    t.eq(x.state.profiles[B].cooldown_until, nil, "the failed switch's cooldown is dropped with B's config")
    x.cfg = ALL
    F.step(x, { card = A })
    t.eq(x.state.profiles[B].cooldown_until, nil, "B added again has no cooldown")
    t.eq(x.state.profiles[B].total, 5 * F.GB, "B's usage stays")
  end,

  ["the active profile removed: unmanaged on the next tick, with the alert; its outage timer is dropped"] =
    function(t)
      local x = F.sim(ALL, F.state({ active_iccid = A }))
      F.steps(x, 5, { card = A, obs = OUT })
      t.ok(x.state.outage_since ~= nil, "the outage timer runs while A is managed")
      x.cfg = NO_A
      local actions = F.step(x, { card = A, obs = OUT })
      t.eq(x.state.outage_since, nil)
      t.eq(x.state.alerts.unmanaged, true)
      t.eq(#F.events(actions, "alert"), 1)
      t.eq(F.enables(actions), {})
      F.steps(x, 40, { card = A, obs = OUT })
      t.eq(F.enables(x.all), {}, "an unmanaged profile is never left")
    end,

  ["the active setup-class profile removed: it becomes the setup profile"] = function(t)
    local rows = { F.row(A, 1), F.row(B), F.row(C) }
    local x = F.sim(F.cfg({ leave_seed = true, profiles = { F.prof(A), F.prof(B) } }), F.state({ active_iccid = A }))
    F.step(x, { obs = { esim = F.esim(A, rows) } })
    x.cfg = F.cfg({ leave_seed = true, profiles = { F.prof(B) } })
    local actions = F.step(x, { obs = { esim = F.esim(A, rows) } })
    t.eq(#F.events(actions, "seed_active"), 1)
  end,

  ["an unreadable config forgets nothing"] = function(t)
    local x = F.sim(config.unreadable(), with_b_usage())
    F.step(x)
    t.eq(x.state.profiles[B].cooldown_until, T0 + 3600)
  end,
}
