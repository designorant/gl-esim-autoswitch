-- A Seed Profile recovery with save_roaming on: it has one attempt, so it goes to the profile its countdown names, the
-- first eligible one in the list, held or not.
local F = require("engine_fixtures")
local W = require("save_roaming_fixtures")
local countdown = require("esim_autoswitch.countdown")
local A, B, S = F.A, F.B, F.S

local DEAD = { reg = "home", has_ip = false, has_ip4 = false, has_ip6 = false, data_ok = false }

return {
  ["it enables the profile the countdown names, although that one was rejected before"] = function(t)
    local w = W.world({}, { profiles = { W.plan(A), W.plan(B) }, cfg = { leave_seed = true, cooldown_minutes = 1 } })
    w.at = { [A] = W.OUT, [S] = DEAD }
    t.eq(W.run(w, 900), { B }, "A has an outage")
    w.card = S
    t.eq(W.run(w, 300), {})
    t.ok(w.state.profiles[A].save_hold_until > w.now, "A's hold runs, its cooldown is over")
    local list = { F.row(S, 1), F.row(A), F.row(B) }
    t.eq((countdown.of(w.cfg, w.state, list, w.now, w.mono)), A)
    t.eq(W.run(w, 600), { A })
    t.eq({ w.card, w.state.seed.recovery_used.target, w.state.alerts.seed_stuck }, { A, A, false })
  end,
}
