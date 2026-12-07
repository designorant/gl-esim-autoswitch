-- F11: a name shown on the page or written to an event never carries a run of 12 or more digits (an ICCID used as
-- a nickname): the run becomes "…" and its last 4 digits. One helper, util.display_name.
local util = require("esim_autoswitch.util")
local panel = require("esim_autoswitch.panel")
local EF = require("engine_fixtures")
local P = require("panel_fixtures")
local F, C = P.F, P.C

local E = "\226\128\166" -- U+2026 HORIZONTAL ELLIPSIS in UTF-8

local function no_long_digits(t, s, what)
  t.ok(type(s) ~= "string" or not s:find("%d%d%d%d%d%d%d%d%d%d%d%d"), what .. ": " .. tostring(s))
end

return {
  ["display_name cuts every run of 12 or more digits to an ellipsis and its last 4"] = function(t)
    t.eq(util.display_name("eSIM " .. F.A), "eSIM " .. E .. F.A:sub(-4))
    t.eq(util.display_name(F.A .. "/" .. F.B), E .. F.A:sub(-4) .. "/" .. E .. F.B:sub(-4))
    t.eq(util.display_name("Plan 12345678901"), "Plan 12345678901", "11 digits stay")
    t.eq(util.display_name("Alpha"), "Alpha")
    t.eq(util.display_name(nil), nil)
  end,

  ["get_status masks names everywhere: profiles, active label and name, unconfigured, target, events"] = function(t)
    local card = { { iccid = F.SEED, class = 1, name = F.SEED, active = true },
      { iccid = F.A, class = 2, name = "A " .. F.A, active = false },
      { iccid = F.C, class = 2, name = F.C, active = false } }
    local live = C.state({ card = card, card_at = C.T0 - 10, saved_at = C.T0 - 10, active_iccid = F.SEED,
      seed = { iccid = F.SEED, dead_since = C.T0 - 60, since_mono = 4940, last_mono = 4990, readings = 3,
        target = F.A } })
    local events = F.json.encode({ at = C.T0 - 5, kind = "seed_active", iccid = F.SEED, label = F.SEED }) .. "\n"
    local main = { [".type"] = "main", [".index"] = 0, leave_seed = "1" }
    local st = panel.get_status(P.router({ [C.LIVE] = live, [C.EVENTS] = events, ["/proc/uptime"] = "5000 1\n" },
      nil, { uci = { main = main, a = C.UCI.a, b = C.UCI.b } }))
    t.eq(st.active_label, E .. F.SEED:sub(-4))
    t.eq(st.active_name, E .. F.SEED:sub(-4))
    t.eq(st.seed.target_name, "A " .. E .. F.A:sub(-4))
    for _, r in ipairs(st.profiles) do
      no_long_digits(t, r.name, "profile")
    end
    for _, r in ipairs(st.unconfigured) do
      no_long_digits(t, r.name, "unconfigured")
    end
    t.eq(#st.unconfigured, 2)
    t.eq(st.events[1].label, E .. F.SEED:sub(-4), "an event logged before the fix")
  end,

  ["the seed_active event's label is masked when it is written"] = function(t)
    local x = EF.sim(EF.cfg(), EF.state({ active_iccid = EF.S }))
    local rows = { { iccid = EF.S, class = 1, name = "Seed " .. EF.S }, EF.row(EF.A) }
    local actions = EF.step(x, { card = EF.S, obs = { esim = EF.esim(EF.S, rows) } })
    t.eq(EF.events(actions, "seed_active")[1].label, "Seed " .. E .. EF.S:sub(-4))
  end,
}
