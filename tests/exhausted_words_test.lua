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

local WAITING = "No profile has service: every one is waiting out a cooldown. No data limit is reached."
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
  ["all four out of service and in cooldown: every reader says so, and it is logged once"] = function(t)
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
      "Every profile is disabled in the settings.")
    same({ only = true, state = { outage_since = F.T0 - 600 }, obs = OUT },
      "No profile has service: there is no other to switch to.")
  end,

  ["several causes: one sentence that names and counts each"] = function(t)
    local function same(o, want)
      t.eq(words(o), { want, want })
    end
    same({ used(10), used(10), COOLING }, "No profile can be used: 2 have reached their limit and 1 waits out a cooldown.")
    same({ used(5, 4), used(10), COOLING, state = { roaming = true }, obs = { reg = "roaming" } },
      "No profile can be used: 1 has reached its limit, 1 has reached its roaming cap and 1 waits out a cooldown.")
    same({ nil, COOLING, used(10), state = { outage_since = F.T0 - 600 }, obs = OUT },
      "No profile can be used: 1 has reached its limit, 1 has no service and 1 waits out a cooldown.")
    same({ used(10), obs = { esim = F.esim(A, { F.row(A), F.row(B, 0) }) } },
      "No profile can be used: 1 has reached its limit, 1 is not on the card and 1 has no usable class on the card.")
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

  ["with no known cause (an earlier version's alert, a damaged state) it claims none"] = function(t)
    t.eq(et.text({ kind = "alert", alert = "exhausted" }), "No profile can be used now.")
    for _, by in ipairs({ "x", 7, { total = "x", cooldown = -1, other = 2 } }) do
      local s = state_mod.normalize({ alerts = { exhausted = true }, exhausted_by = by })
      local problem, _, status = readers(s)
      t.eq(problem, "No profile can be used now.")
      t.ok(status:find("No profile can be used now.", 1, true), status)
    end
  end,
}
