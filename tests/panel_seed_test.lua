-- The setup-profile rule on the admin page and in `status` (S6): get_status.seed, set_config leave_seed.
local panel = require("esim_autoswitch.panel")
local cli = require("esim_autoswitch.cli")
local P = require("panel_fixtures")
local F, C = P.F, P.C

local SEED_ON = { { iccid = F.SEED, class = 1, name = "Data used up", active = true },
  { iccid = F.A, class = 2, name = "Alpha", active = false } }

local UPTIME = "/proc/uptime"

-- get_status over a live copy (over replaces its top-level keys); uptime: /proc/uptime's text (default 5000 s).
local function status(over, uci, uptime, extra)
  local o = { card = SEED_ON, card_at = C.T0 - 10, saved_at = C.T0 - 10, active_iccid = F.SEED }
  for k, v in pairs(over or {}) do
    o[k] = v
  end
  local files = { [C.LIVE] = C.state(o), [UPTIME] = uptime == nil and "5000.00 9000.00\n" or uptime or nil }
  for k, v in pairs(extra or {}) do
    files[k] = v
  end
  return panel.get_status(P.router(files, nil, uci and { uci = uci } or nil))
end

-- A running timer 120 s old: started at uptime 4880, last reading at 4990.
local function timer(over)
  local sd = { iccid = F.SEED, dead_since = C.T0 - 120, since_mono = 4880, last_mono = 4990, last_tick = 7,
    readings = 5, target = F.A }
  for k, v in pairs(over or {}) do
    sd[k] = v
  end
  return { seed = sd }
end

local function EF_merge(a, b)
  for k, v in pairs(b) do
    a[k] = v
  end
  return a
end

local function main_with(options)
  local main = { [".type"] = "main", [".index"] = 0 }
  for k, v in pairs(options) do
    main[k] = v
  end
  return { main = main, a = C.UCI.a, b = C.UCI.b }
end

return {
  ["get_status.seed: no countdown target when the target is no longer in the settings"] = function(t)
    local main = { [".type"] = "main", [".index"] = 0, leave_seed = "1" }
    local st = status(timer(), { main = main, b = C.UCI.b }) -- A removed; B is not on the card
    t.eq(st.seed, { leave_seed = true, dead_since = C.T0 - 120, recovery_used = false, outage_minutes = 10 })
  end,

  ["get_status.seed: no countdown target when the target is not eligible (disabled)"] = function(t)
    local uci = main_with({ leave_seed = "1" })
    uci.a = EF_merge(EF_merge({}, C.UCI.a), { enabled = "0" })
    local st = status(timer(), uci)
    t.eq(st.seed, { leave_seed = true, dead_since = C.T0 - 120, recovery_used = false, outage_minutes = 10 })
  end,

  ["get_status.seed: while the timer runs, when it fires and to which profile, by tail and name"] = function(t)
    -- Ruling F10: the fixture timer now carries its monotonic fields, and the reply its outage_minutes.
    local st = status(timer(), main_with({ leave_seed = "1", outage_minutes = "15" }))
    t.eq({ st.active_kind, st.active_label }, { "seed", "Data used up" })
    t.eq(st.seed, { leave_seed = true, dead_since = C.T0 - 120, switch_at = C.T0 - 120 + 900, recovery_used = false,
      target_iccid_tail = F.A:sub(-4), target_name = "Alpha", outage_minutes = 15 })
  end,

  ["get_status.seed: no switch_at without a running timer, a target, or with the latch set"] = function(t)
    local st = status(nil, main_with({}))
    t.eq(st.seed, { leave_seed = false, recovery_used = false, outage_minutes = 10 })
    st = status({ seed = { iccid = F.SEED, dead_since = C.T0 - 60 } }, main_with({ leave_seed = "1" }))
    t.eq(st.seed.switch_at, nil, "no target")
    st = status({ seed = { recovery_used = { seed = F.SEED, target = F.A, at = C.T0 - 900 } } })
    t.eq({ st.seed.recovery_used, st.seed.switch_at }, { true, nil })
  end,

  ["get_status.seed: no countdown with the service stopped, leave_seed off or another profile active"] = function(t)
    local on = main_with({ leave_seed = "1" })
    local function countdown(seed)
      return { seed.dead_since, seed.switch_at, seed.target_name, seed.target_iccid_tail }
    end
    t.eq(countdown(status(EF_merge(timer(), { saved_at = C.T0 - 91 }), on).seed), {}, "stopped mid-countdown")
    t.eq(countdown(status(timer(), main_with({})).seed), {}, "leave_seed off")
    local other = { { iccid = F.SEED, class = 1, name = "Data used up", active = false },
      { iccid = F.A, class = 2, name = "Alpha", active = true } }
    t.eq(countdown(status(EF_merge(timer(), { card = other }), on).seed), {}, "the card is on another profile")
    t.eq(countdown(status(EF_merge(timer(), { card_at = C.T0 - 91 }), on).seed), {}, "no fresh card list")
    t.eq(status(timer(), on).seed.outage_minutes, 10, "outage_minutes always")
    t.eq(countdown(status(timer({ target = false }), on).seed), { C.T0 - 120 }, "no target: dead_since alone")
  end,

  ["get_status.seed: no countdown just after a clean stop or with switching turned off"] = function(t)
    local function countdown(seed)
      return { seed.dead_since, seed.switch_at, seed.target_name, seed.target_iccid_tail }
    end
    local on = main_with({ leave_seed = "1" })
    t.eq(#countdown(status(timer(), on).seed), 4, "the countdown with everything on")
    t.eq(countdown(status(timer(), on, nil, { [C.STOP] = "" }).seed), {}, "the stop flag, live copy still fresh")
    t.eq(countdown(status(timer(), main_with({ leave_seed = "1", enabled = "0" })).seed), {}, "switching off")
    t.eq(status(timer(), main_with({ leave_seed = "1", enabled = "0" })).seed.outage_minutes, 10)
  end,

  ["get_status.seed.switch_at follows the monotonic clock, not a stepped wall clock"] = function(t)
    local on = main_with({ leave_seed = "1" })
    -- The wall clock stepped back an hour after the timer started: dead_since is an hour later than it should be.
    local st = status(timer({ dead_since = C.T0 + 3600 - 120 }), on)
    t.eq(st.seed.switch_at, C.T0 + 600 - 120, "600 s after the monotonic start, translated to now")
    t.eq(status(timer(), on, "5600.00 1\n").seed.switch_at, C.T0, "past due: now")
    t.eq(status(timer(), on, false).seed.switch_at, nil, "no uptime")
    t.eq(status(timer(), on, "4000.00 1\n").seed.switch_at, nil, "uptime before the last reading: a reboot")
    t.eq(status(timer({ since_mono = false }), on).seed.switch_at, nil, "no monotonic start")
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
    -- Ruling H6: the fixture timer gains its monotonic fields and /proc/uptime (the "at" time now comes from them).
    local live = C.state({ card = SEED_ON, card_at = C.T0 - 10, saved_at = C.T0 - 10, active_iccid = F.SEED,
      seed = { iccid = F.SEED, dead_since = C.T0 - 60, target = F.A, since_mono = 4940, last_mono = 4990 } })
    local p, out = C.router({ [C.LIVE] = live, [UPTIME] = "5000.00 9000.00\n" }, nil,
      { uci = main_with({ leave_seed = "1" }) })
    t.eq(cli.main({ "status" }, p), 0)
    t.eq(C.find(out, "^Seed Profile"), "Seed Profile active (Data used up): no mobile connection since "
      .. "2027-01-15 07:59:00; switching to Alpha at 2027-01-15 08:09:00.")
    local p2, out2 = C.router({ [C.LIVE] = C.state({ card = P.CARD, card_at = C.T0 - 10, saved_at = C.T0 - 10 }) })
    cli.main({ "status" }, p2)
    t.eq(C.find(out2, "^Seed Profile"), nil, "not on the setup profile")
  end,

  ["status: the switch time comes from the monotonic due time, as get_status's switch_at"] = function(t)
    -- The wall clock was stepped back an hour after the wait began: dead_since reads 07:00, the wait began 60 s ago.
    local sd = { iccid = F.SEED, dead_since = C.T0 - 3600, target = F.A, since_mono = 4940, last_mono = 4990 }
    local live = C.state({ card = SEED_ON, card_at = C.T0 - 10, saved_at = C.T0 - 10, active_iccid = F.SEED,
      seed = sd })
    local uci = main_with({ leave_seed = "1" })
    local p, out = C.router({ [C.LIVE] = live, [UPTIME] = "5000.00 9000.00\n" }, nil, { uci = uci })
    cli.main({ "status" }, p)
    t.eq(C.find(out, "^Seed Profile"), "Seed Profile active (Data used up): no mobile connection since "
      .. "2027-01-15 07:00:00; switching to Alpha at 2027-01-15 08:09:00.")
    t.eq(status({ seed = sd }, uci).seed.switch_at, C.T0 + 540, "the page says the same time")
    local p2, out2 = C.router({ [C.LIVE] = live }, nil, { uci = uci })
    cli.main({ "status" }, p2)
    t.eq(C.find(out2, "^Seed Profile"), "Seed Profile active (Data used up): no mobile connection since "
      .. "2027-01-15 07:00:00; switching to Alpha after 10 minutes without a mobile connection.", "no time since boot")
  end,
}
