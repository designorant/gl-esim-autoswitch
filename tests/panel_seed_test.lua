-- The setup-profile rule on the admin page and in `status` (S6): get_status.seed, set_config leave_seed.
local panel = require("esim_autoswitch.panel")
local cli = require("esim_autoswitch.cli")
local P = require("panel_fixtures")
local F, C = P.F, P.C

local SEED_ON = { { iccid = F.SEED, class = 1, name = "Data used up", active = true },
  { iccid = F.A, class = 2, name = "Alpha", active = false } }

local function status(over, uci)
  local o = { card = SEED_ON, card_at = C.T0 - 10, saved_at = C.T0 - 10, active_iccid = F.SEED }
  for k, v in pairs(over or {}) do
    o[k] = v
  end
  return panel.get_status(P.router({ [C.LIVE] = C.state(o) }, nil, uci and { uci = uci } or nil))
end

local function main_with(options)
  local main = { [".type"] = "main", [".index"] = 0 }
  for k, v in pairs(options) do
    main[k] = v
  end
  return { main = main, a = C.UCI.a, b = C.UCI.b }
end

return {
  ["get_status.seed: while the timer runs, when it fires and to which profile, by tail and name"] = function(t)
    local st = status({ seed = { iccid = F.SEED, dead_since = C.T0 - 120, target = F.A } },
      main_with({ leave_seed = "1", outage_minutes = "15" }))
    t.eq({ st.active_kind, st.active_label }, { "seed", "Data used up" })
    t.eq(st.seed, { leave_seed = true, dead_since = C.T0 - 120, switch_at = C.T0 - 120 + 900, recovery_used = false,
      target_iccid_tail = F.A:sub(-4), target_name = "Alpha" })
  end,

  ["get_status.seed: no switch_at without a running timer, a target, or with the latch set"] = function(t)
    local st = status(nil, main_with({}))
    t.eq(st.seed, { leave_seed = false, recovery_used = false })
    st = status({ seed = { iccid = F.SEED, dead_since = C.T0 - 60 } }, main_with({ leave_seed = "1" }))
    t.eq(st.seed.switch_at, nil, "no target")
    st = status({ seed = { recovery_used = { seed = F.SEED, target = F.A, at = C.T0 - 900 } } })
    t.eq({ st.seed.recovery_used, st.seed.switch_at }, { true, nil })
  end,

  ["get_status.seed.attempt_id: the latch's own id, the literal legacy for an id-less one, none when clear"] =
    function(t)
      local used = { seed = F.SEED, target = F.A, at = C.T0 - 900, attempt_id = "1800000000.4" }
      t.eq(status({ seed = { recovery_used = used } }).seed.attempt_id, "1800000000.4")
      used.attempt_id = nil
      t.eq(status({ seed = { recovery_used = used } }).seed.attempt_id, "legacy")
      t.eq(status().seed.attempt_id, nil)
    end,

  ["set_config writes leave_seed; absent keeps the stored value; garbage is refused"] = function(t)
    local p, cur = P.router({})
    local profiles = { { iccid = F.A }, { iccid = F.B } }
    t.eq(panel.set_config(p, { enabled = true, leave_seed = true, profiles = profiles }), { ok = true })
    t.eq(cur.committed.main.leave_seed, "1")
    t.eq(panel.set_config(p, { enabled = true, profiles = profiles }), { ok = true })
    t.eq(cur.committed.main.leave_seed, "1", "not sent: kept")
    t.eq(panel.set_config(p, { enabled = true, leave_seed = 0, profiles = profiles }), { ok = true })
    t.eq(cur.committed.main.leave_seed, "0")
    local r = panel.set_config(p, { enabled = true, leave_seed = "yes", profiles = profiles })
    t.eq(r.ok, false)
    t.eq(r.errors, { "leave_seed must be true or false (or 1 or 0)" })
  end,

  ["status prints one line for a setup-profile episode"] = function(t)
    local live = C.state({ card = SEED_ON, card_at = C.T0 - 10, saved_at = C.T0 - 10, active_iccid = F.SEED,
      seed = { iccid = F.SEED, dead_since = C.T0 - 60, target = F.A } })
    local p, out = C.router({ [C.LIVE] = live }, nil, { uci = main_with({ leave_seed = "1" }) })
    t.eq(cli.main({ "status" }, p), 0)
    t.eq(C.find(out, "^Setup profile"), "Setup profile active (Data used up): no connection since "
      .. "2027-01-15 07:59:00; switching to Alpha at 2027-01-15 08:09:00.")
    local p2, out2 = C.router({ [C.LIVE] = C.state({ card = P.CARD, card_at = C.T0 - 10, saved_at = C.T0 - 10 }) })
    cli.main({ "status" }, p2)
    t.eq(C.find(out2, "^Setup profile"), nil, "not on the setup profile")
  end,
}
