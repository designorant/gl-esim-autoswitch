-- The exhausted alert says why no profile can be used: from the engine's decision to the log, the status command, the
-- admin page's status and the MQTT message.
local cli = require("esim_autoswitch.cli")
local et = require("esim_autoswitch.event_text")
local panel = require("esim_autoswitch.panel")
local payload = require("esim_autoswitch.mqtt_payload")
local state_mod = require("esim_autoswitch.state")
local F = require("engine_fixtures")
local Q = require("mqtt_fixtures")
local C = Q.C
local A, B, CC, D = F.A, F.B, F.C, F.D

local WAITING = "No profile can be used now: the active one has no service and 3 wait out a cooldown. "
  .. "No limit set here is reached."
local OUT = { reg = "none", has_ip = false }
local ROWS = { F.row(F.S, 1), F.row(A), F.row(B), F.row(CC), F.row(D) }

local function used(total, roaming)
  return { total = total * F.GB, roaming = (roaming or 0) * F.GB }
end

-- Ticks until the clock is `minutes` further; the card follows every enable. Returns the actions.
local function run(sim, minutes, obs)
  local out, till = {}, sim.now + minutes * 60
  while sim.now < till do
    local actions = F.step(sim, { obs = F.merge(obs, { esim = F.esim(sim.card or A, ROWS) }) })
    for _, a in ipairs(actions) do
      out[#out + 1] = a
    end
    sim.card = F.enables(actions)[1] or sim.card
  end
  return out
end

-- What every reader says about a state: problem_text, the page's words, the status command's lines.
local function readers(s)
  local files = { [C.LIVE] = Q.live({ alerts = s.alerts, exhausted_by = s.exhausted_by }) }
  local st = panel.get_status((Q.router(files)))
  local p, out = C.router({ [C.LIVE] = C.state({ alerts = s.alerts, exhausted_by = s.exhausted_by }) })
  cli.main({ "status" }, p)
  return payload.build(st, {}).problem_text, st.alert_text.exhausted, table.concat(out, "\n")
end

-- One tick with the profiles' config overrides and usage; returns the alert's words in the log and in problem_text.
local function words(o)
  local list = {}
  for i, iccid in ipairs({ A, B, CC }) do
    list[i] = F.prof(iccid, o.cfg and o.cfg[i])
  end
  if o.only then
    list = { list[1] }
  end
  local sim = F.sim(F.cfg(F.merge({ profiles = list }, o.main)),
    F.state(F.merge({ profiles = { [A] = o[1], [B] = o[2], [CC] = o[3] } }, o.state)))
  local alerts = F.events(F.step(sim, { obs = o.obs }), "alert")
  local logged = nil
  for _, e in ipairs(alerts) do
    logged = e.alert == "exhausted" and et.text(e) or logged
  end
  return { logged, (readers(sim.state)) }
end

local COOLING = { total = 0, roaming = 0, cooldown_until = F.T0 + 9999 }

return {
  ["three wait out a cooldown and the active one has no service: every reader says so, and it is logged once"] = function(t)
    local sim = F.sim(F.cfg({ profiles = { F.prof(A), F.prof(B), F.prof(CC), F.prof(D) } }))
    local actions = run(sim, 50, OUT)
    t.eq(F.enables(actions), { B, CC, D })
    local alerts = F.events(actions, "alert")
    t.eq({ #alerts, alerts[1].alert, et.text(alerts[1]) }, { 1, "exhausted", WAITING })
    local problem, page, status = readers(sim.state)
    t.eq({ problem, page }, { WAITING, WAITING })
    t.ok(status:find("Alerts: exhausted\n" .. WAITING, 1, true), status)
  end,

  ["one cause for all: its own sentence"] = function(t)
    local function same(o, want)
      t.eq(words(o), { want, want })
    end
    same({ used(10), used(10), used(10) }, "Every profile has reached its limit.")
    same({ used(5, 4), used(5, 4), used(5, 4), state = { roaming = true }, obs = { reg = "roaming" } },
      "Every profile has reached its roaming cap.")
    same({ cfg = { { enabled = false }, { enabled = false }, { enabled = false } } },
      "Every profile is disabled in the settings. No limit set here is reached.")
    same({ only = true, state = { outage_since = F.T0 - 600 }, obs = OUT },
      "No profile can be used now: the active one has no service. No limit set here is reached.")
  end,

  ["several causes: one sentence that names and counts each"] = function(t)
    local function same(o, want)
      t.eq(words(o), { want, want })
    end
    same({ used(10), used(10), COOLING }, "No profile can be used now: the active one has reached its limit, 1 has reached its limit and 1 waits out a cooldown.")
    same({ used(5, 4), used(10), COOLING, state = { roaming = true }, obs = { reg = "roaming" } },
      "No profile can be used now: the active one has reached its roaming cap, 1 has reached its limit and 1 waits out a "
      .. "cooldown.")
    same({ nil, COOLING, used(10), state = { outage_since = F.T0 - 600 }, obs = OUT },
      "No profile can be used now: the active one has no service, 1 has reached its limit and 1 waits out a cooldown.")
    same({ used(10), obs = { esim = F.esim(A, { F.row(A), F.row(B, 0) }) } },
      "No profile can be used now: the active one has reached its limit, 1 is not on the card and 1 has no usable class on "
      .. "the card.")
  end,

  ["the present cause is followed without a new event, and it goes with the alert"] = function(t)
    local sim = F.sim(nil, F.state({ profiles = { [A] = used(10), [B] = used(10), [CC] = COOLING } }))
    F.step(sim)
    sim.state.profiles[CC] = used(10)
    t.eq(F.events(F.step(sim), "alert"), {})
    t.eq((readers(sim.state)), "Every profile has reached its limit.")
    sim.state.profiles[B] = used(0)
    F.step(sim)
    t.eq({ sim.state.alerts.exhausted, sim.state.exhausted_by }, { false })
  end,

  ["a roaming cap reached but not in force at home, or a disabled profile's limit: no word on limits"] = function(t)
    local out = { outage_since = F.T0 - 600 }
    local capped = { total = 5 * F.GB, roaming = 4 * F.GB, cooldown_until = F.T0 + 9999 }
    t.eq(words({ nil, capped, COOLING, state = out, obs = OUT })[2],
      "No profile can be used now: the active one has no service and 2 wait out a cooldown.")
    t.eq(words({ nil, used(10), COOLING, cfg = { [2] = { enabled = false } }, state = out, obs = OUT })[2],
      "No profile can be used now: the active one has no service, 1 waits out a cooldown and 1 is disabled in the settings.")
  end,

  ["a missed card reading keeps the cause only while nothing it says has changed"] = function(t)
    local FULL = "Every profile has reached its limit."
    local function missed(change, state, before)
      local sim = F.sim(nil, F.state(state or { profiles = { [A] = used(10), [B] = used(10), [CC] = used(10) } }))
      F.step(sim, { obs = before })
      local obs = F.merge(before, change and change(sim))
      obs.esim = F.NONE
      t.eq(F.events(F.step(sim, { obs = obs }), "alert"), {}, "no new event")
      t.eq(sim.state.alerts.exhausted, true, "the alert stays")
      return (readers(sim.state))
    end
    local UNKNOWN = "No profile can be used now."
    t.eq(missed(), FULL, "nothing changed")
    t.eq(missed(function(sim)
      sim.cfg = F.cfg({ profiles = { F.prof(A), F.prof(B, { next_reset = F.TODAY, repeat_rule = "monthly" }), F.prof(CC) } })
    end), UNKNOWN, "a reset")
    t.eq(missed(function() return { adjust = { id = "x1", iccid = B, total_bytes = 0 } } end), UNKNOWN, "an adjustment")
    t.eq(missed(function(sim)
      sim.cfg = F.cfg({ profiles = { F.prof(A), F.prof(B, { total_bytes = 50 * F.GB }), F.prof(CC) } })
    end), UNKNOWN, "a higher limit")
    t.eq(missed(function(sim) sim.cfg = F.cfg({ profiles = { F.prof(A), F.prof(B) } }) end), UNKNOWN, "one removed")
    local cooling = { outage_since = F.T0 - 600, profiles = { [B] = COOLING, [CC] = COOLING } }
    local waiting = "No profile can be used now: the active one has no service and 2 wait out a cooldown. No limit set here is reached."
    t.eq(missed(nil, cooling, OUT), waiting, "no service: nothing changed")
    t.eq(missed(function() return { reg = "home", has_ip = true } end, cooling, OUT), UNKNOWN, "service is back")
    t.eq(missed(function(sim) sim.now = F.T0 + 9999 end, cooling, OUT), UNKNOWN, "the cooldowns ended")
  end,

  ["a damaged counter of a profile that is no candidate never stops the tick, and leaves the limits unsaid"] = function(t)
    local ACTIVE = "No profile can be used now: the active one has no service, 1 waits out a cooldown and 1 "
    local LIMITS = " No limit set here is reached."
    local OFF, GONE = "is disabled in the settings.", "is not on the card."
    local gone_rows = { F.row(A), F.row(CC) }
    local function case(entry, off, want)
      local sim = F.sim(F.cfg({ profiles = { F.prof(A), F.prof(B, { enabled = not off }), F.prof(CC) } }),
        F.state({ outage_since = F.T0 - 600, profiles = { [B] = entry, [CC] = COOLING } }))
      local obs = F.merge(OUT, { esim = F.esim(A, not off and gone_rows or nil) })
      local actions = F.step(sim, { obs = obs })
      t.eq({ F.enables(actions), #F.events(actions, "alert"), sim.state.last_tick_at }, { {}, 1, sim.now })
      t.eq((readers(sim.state)), ACTIVE .. want)
      obs.esim = F.NONE
      F.step(sim, { obs = obs })
      t.eq({ sim.state.last_tick_at, (readers(sim.state)) }, { sim.now, ACTIVE .. want }, "a missed card reading")
      sim.state.profiles[CC] = nil
      obs.esim = F.esim(A, not off and gone_rows or nil)
      t.eq(F.enables(F.step(sim, { obs = obs })), { CC }, "a free profile is still switched to")
    end
    for _, off in ipairs({ true, false }) do
      local why = off and OFF or GONE
      case({ total = "damaged", roaming = 0 }, off, why)
      case({ total = 0, roaming = "damaged" }, off, why)
      case({ total = {}, roaming = 0 / 0 }, off, why)
      case({}, off, why .. LIMITS)
      case(nil, off, why .. LIMITS)
    end
  end,

  ["Seed Profile recovery with no profile in the settings names that"] = function(t)
    local sim = F.sim(F.cfg({ leave_seed = true, profiles = {} }), F.state({ active_iccid = F.S, last_tick_at = F.T0 }))
    local dead = { reg = "none", has_ip = false, has_ip4 = false, has_ip6 = false }
    local alerts = F.events(F.steps(sim, 25, { card = F.S, obs = dead }), "alert")
    local want = "No profile can be used now: none is in the settings."
    t.eq({ #alerts, et.text(alerts[1]) }, { 1, want })
    t.eq((readers(sim.state)), want)
  end,

  ["with no known cause (an earlier version's alert, a damaged state) it claims none"] = function(t)
    t.eq(et.text({ kind = "alert", alert = "exhausted" }), "No profile can be used now.")
    for _, by in ipairs({ "x", 7, { total = "x", cooldown = -1, other = 2, active = "odd" } }) do
      local s = state_mod.normalize({ alerts = { exhausted = true }, exhausted_by = by })
      local problem, _, status = readers(s)
      t.eq(problem, "No profile can be used now.")
      t.ok(status:find("No profile can be used now.", 1, true), status)
    end
  end,
}
