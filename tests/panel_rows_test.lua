-- panel_rows: signal bars, usage percentages and the one-word state of each profile; get_status's top-level fields.
local rows = require("esim_autoswitch.panel_rows")
local panel = require("esim_autoswitch.panel")
local P = require("panel_fixtures")
local F, C = P.F, P.C

local CFG = { margin_pct = 5 }

local function prof(over)
  local p = { iccid = F.A, name = "A", enabled = true, total_bytes = 100, roaming_bytes = 40 }
  for k, v in pairs(over or {}) do
    p[k] = v
  end
  return p
end

return {
  ["signal_level: 4 bars at -90 dBm or better, one fewer per 10 dB, 0 below -120 or unknown"] = function(t)
    local cases = { { -60, 4 }, { -90, 4 }, { -90.5, 3 }, { -100, 3 }, { -101, 2 }, { -110, 2 }, { -111, 1 },
      { -120, 1 }, { -121, 0 }, { -140, 0 } }
    for _, c in ipairs(cases) do
      t.eq(rows.signal_level(c[1]), c[2], tostring(c[1]))
    end
    t.eq(rows.signal_level(nil), 0)
    t.eq(rows.signal_level(0 / 0), 0)
  end,

  ["percent: nil without a limit, 100 for a zero limit, clamped to 0-100, one decimal"] = function(t)
    t.eq(rows.percent(5, nil), nil)
    t.eq(rows.percent(0, 0), 100)
    t.eq(rows.percent(1234, 10000), 12.3)
    t.eq(rows.percent(500, 100), 100)
    t.eq(rows.percent(0, 100), 0)
  end,

  ["state: each value, in the documented order"] = function(t)
    local s = { active_iccid = F.B }
    local now = 1000
    t.eq(rows.state(CFG, prof(), {}, { active_iccid = F.A }, true, now), "active")
    t.eq(rows.state(CFG, prof(), { total = 100, cooldown_until = now + 1 }, s, true, now), "cooldown")
    t.eq(rows.state(CFG, prof(), { total = 95 }, s, true, now), "exhausted", "the margin counts")
    t.eq(rows.state(CFG, prof(), { total = 94, roaming = 38 }, s, true, now), "roaming_capped")
    t.eq(rows.state(CFG, prof({ enabled = false }), { total = 1 }, s, false, now), "disabled")
    t.eq(rows.state(CFG, prof(), { total = 1, cooldown_until = now }, s, false, now), "not_on_card")
    t.eq(rows.state(CFG, prof(), { total = 1 }, s, nil, now), "ready", "card unknown")
    local unlimited = prof()
    unlimited.total_bytes, unlimited.roaming_bytes = nil, nil
    t.eq(rows.state(CFG, unlimited, { total = 9e12, roaming = 9e12 }, s, true, now), "ready")
  end,

  ["get_status: signal_level, percentages, state per profile; now, tick_s, roaming, active_name on top"] =
  function(t)
    local s = C.state({ roaming = true, card = P.CARD, card_at = C.T0,
      profiles = { [F.A] = { total = 5e9, roaming = 1e9, signal = { rat = "LTE", rsrp = -105, at = C.T0 } } } })
    local st = panel.get_status(P.router({ [C.LIVE] = s }))
    local a, b = st.profiles[1], st.profiles[2]
    t.eq({ a.signal_level, a.used_percent, a.roaming_percent, a.state }, { 2, 50, 25, "active" })
    t.eq({ b.signal_level, b.used_percent, b.roaming_percent, b.state }, { 0, nil, nil, "ready" })
    t.eq({ st.now, st.tick_s, st.roaming, st.active_name }, { C.T0, 30, true, "Alpha" })
    t.ok(P.F.json.encode(st), "the reply encodes as JSON")
  end,

  ["rat_label: the modem's system mode in plain words; unknown words pass through"] = function(t)
    local got = {}
    for _, w in ipairs({ "NOSERVICE", "LTE", "NR5G-SA", "NR5G-NSA", "WCDMA", "CDMA" }) do
      got[#got + 1] = rows.rat_label(w)
    end
    t.eq(got, { "No service", "LTE", "5G", "5G NSA", "3G", "CDMA" })
    t.eq(rows.rat_label(nil), nil)
  end,

  ["get_status: signal keeps the raw rat and adds rat_label"] = function(t)
    local s = C.state({ card = P.CARD, card_at = C.T0,
      profiles = { [F.A] = { total = 1, roaming = 0, signal = { rat = "NOSERVICE", at = C.T0 } } } })
    local st = panel.get_status(P.router({ [C.LIVE] = s }))
    t.eq(st.profiles[1].signal, { rat = "NOSERVICE", rat_label = "No service", at = C.T0 })
  end,
}
