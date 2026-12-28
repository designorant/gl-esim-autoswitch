-- mqtt_payload: what is sent, what is left out when it is not known, and that no identifier gets through.
local card = require("esim_autoswitch.card")
local observe = require("esim_autoswitch.io.observe")
local panel = require("esim_autoswitch.panel")
local payload = require("esim_autoswitch.mqtt_payload")
local Q = require("mqtt_fixtures")
local F, C = Q.F, Q.C

local KEYS = { [F.A] = "p_0011", [F.B] = "p_0022" }
local USAGE = { "used", "roaming_used", "used_percent", "roaming_percent" }

local function build(over, files)
  files = files or { [C.LIVE] = Q.live(over) }
  return payload.build(panel.get_status((Q.router(files))), KEYS)
end

local function signal(sig)
  return { profiles = { [F.A] = { total = 0, roaming = 0, signal = sig } } }
end

return {
  ["a running service: the whole message"] = function(t)
    t.eq(build(), {
      running = "ON", problem = "OFF", problem_text = "All good", switching = "OFF", roaming = "OFF",
      active_esim = "Alpha", country = "United Kingdom", network = "LTE", signal = -101, signal_level = 2,
      p_0011_profile = "Alpha", p_0011_state = "active", p_0011_used = 1.235, p_0011_limit = 10,
      p_0011_roaming_used = 0.5, p_0011_roaming_limit = 4, p_0011_used_percent = 12.3, p_0011_roaming_percent = 12.5,
      p_0011_next_reset = "2027-02-01",
      p_0022_profile = "Beta's; x", p_0022_state = "ready", p_0022_used = 0, p_0022_roaming_used = 0,
    })
  end,

  ["a stopped service: usage stays, everything live is left out"] = function(t)
    local out = build({ saved_at = C.T0 - 3600, card_at = C.T0 - 3600,
      switch = { from = F.A, to = F.B, started_at = C.T0 - 3600 } })
    t.eq(out.running, "OFF")
    for _, f in ipairs({ "active_esim", "network", "signal", "signal_level", "country", "roaming", "switching",
      "p_0011_state" }) do
      t.eq(out[f], nil, f)
    end
    t.eq({ out.p_0011_used, out.p_0022_state }, { 1.235, "ready" })
  end,

  ["no saved state: no usage and no percents, the limits stay"] = function(t)
    local out = build(nil, {})
    for _, f in ipairs(USAGE) do
      t.eq(out["p_0011_" .. f], nil, f)
    end
    t.eq(out.p_0011_limit, 10)
  end,

  ["the signal stays between two scheduled readings and goes once one was missed"] = function(t)
    local tick = 30 -- config.lua's tick_s default
    local function at(age)
      local out = build(signal({ rat = "LTE", rsrp = -101, at = C.T0 - age }))
      return { out.network, out.signal, out.signal_level }
    end
    t.eq(at(observe.SLOW_EVERY * tick), { "LTE", -101, 2 }, "one full reading interval old")
    t.eq(at((observe.SLOW_EVERY + card.STALE) * tick), { "LTE", -101, 2 }, "at the limit")
    t.eq(at((observe.SLOW_EVERY + card.STALE) * tick + 1), {}, "past it")
  end,

  ["a reading without an RSRP (5G) sends the network, never zero bars"] = function(t)
    local out = build(signal({ rat = "NR5G-SA", at = C.T0 }))
    t.eq({ out.network, out.signal, out.signal_level }, { "5G" })
  end,

  ["roaming is unknown without a serving network"] = function(t)
    t.eq(build({ network_mcc = F.NULL, roaming = false }).roaming, nil)
    t.eq(build({ roaming = true }).roaming, "ON")
  end,

  ["roaming is unknown until the switcher has decided, also with a serving network"] = function(t)
    t.eq(build({ roaming = F.NULL }).roaming, nil)
    t.eq(build({ roaming = false }).roaming, "OFF")
  end,

  ["an RSRP outside -200 to 0 dBm is unknown, and so is the level; one inside is a whole number"] = function(t)
    local function at(rsrp)
      local st = panel.get_status((Q.router({ [C.LIVE] = Q.live(signal({ rat = "LTE", rsrp = -101, at = C.T0 })) })))
      st.profiles[1].signal.rsrp = rsrp
      local out = payload.build(st, KEYS)
      return { out.network, out.signal, out.signal_level }
    end
    for _, bad in ipairs({ -123456789012, -201, 1, 1e300, math.huge, -math.huge, 0 / 0 }) do
      t.eq(at(bad), { "LTE" }, tostring(bad))
    end
    t.eq({ at(-200)[2], at(0)[2], at(-0.12345678901234)[2], at(-100.6)[2] }, { -200, 0, 0, -101 })
  end,

  ["problem: an alert in words, else the settings' errors"] = function(t)
    local out = build({ alerts = { fuse = true } })
    t.eq({ out.problem, out.problem_text }, { "ON", "Too many switches in the last hour: switching waits." })
    local p, h = Q.router()
    h.o.uci_missing = true
    out = payload.build(panel.get_status(p), KEYS)
    t.eq({ out.problem, out.problem_text },
      { "ON", "cannot read /etc/config/esim_autoswitch: no such package" })
  end,

  ["saving roaming data: the kept profile's state and the roaming_spent alert reach the message"] = function(t)
    local function plan(i, iccid)
      return { [".type"] = "profile", [".index"] = i, iccid = iccid, total_gb = "50", roaming_gb = "30" }
    end
    local p = Q.router({ [C.LIVE] = Q.live({ network_reg = "home", alerts = { roaming_spent = true },
      profiles = { [F.A] = { total = 19e9, roaming = 0 }, [F.B] = { total = 19e9, roaming = 0 } } }) },
      { sections = { main = { [".type"] = "main", [".index"] = 0, save_roaming = "1" }, a = plan(1, F.A),
        b = plan(2, F.B) } })
    local out = payload.build(panel.get_status(p), KEYS)
    t.eq({ out.p_0011_state, out.p_0022_state, out.problem }, { "active", "roaming_saved", "ON" })
    t.eq(out.problem_text, "This profile has used its home data and no other can take over now: use at home comes "
      .. "out of its roaming data.")
  end,

  ["the last event: its words and its time in UTC"] = function(t)
    local out = build(nil, { [C.LIVE] = Q.live(), [C.EVENTS] = F.json.encode({ at = C.T0 + 3723, kind = "reset",
      iccid = F.A }) .. "\n" })
    t.eq({ out.last_event, out.last_event_at },
      { "Alpha: usage reset to zero. No further reset.", "2027-01-15T09:02:03Z" })
  end,

  ["text: digits masked, control characters out, broken UTF-8 replaced, cut between characters"] = function(t)
    t.eq(payload.text("a " .. F.A .. "\n\1b"), "a ...0011  b")
    t.eq(payload.text("caf\195\169 \255\195"), "caf\195\169 ??")
    t.eq(payload.text("\237\160\128"), "???", "a UTF-16 surrogate is not UTF-8")
    t.eq(payload.text(("a"):rep(254) .. "\195\169"), ("a"):rep(254))
    t.eq(payload.text(("a"):rep(253) .. "\195\169"), ("a"):rep(253) .. "\195\169")
  end,

  ["an absurd counter from a damaged state file is unknown, not a long number"] = function(t)
    local out = build({ profiles = { [F.A] = { total = 9e20, roaming = 0 } } })
    t.eq({ out.p_0011_used, out.p_0011_used_percent }, {})
    t.eq({ out.p_0011_roaming_used, out.p_0011_roaming_percent }, { 0, 0 })
    local st = panel.get_status((Q.router()))
    st.profiles[1].used_percent, st.profiles[1].roaming_percent = 0 / 0, 123456789012
    out = payload.build(st, KEYS)
    t.eq({ out.p_0011_used_percent, out.p_0011_roaming_percent }, {}, "percents")
  end,

  ["nothing of the status passes through unnamed"] = function(t)
    local st = panel.get_status((Q.router()))
    st.secret, st.profiles[1].secret = "x", "x"
    t.eq(payload.build(st, KEYS), build())
    t.eq(payload.build(st, {}).p_0011_used, nil, "no key, no profile")
  end,
}
