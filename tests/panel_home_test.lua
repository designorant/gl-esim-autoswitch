-- The home country and the serving network's country: the engine's network_mcc, get_status's home_* and network_*
-- fields, the CLI status, and the IMSI kept out of all of them. The IMSI here is fake.
local panel = require("esim_autoswitch.panel")
local cli = require("esim_autoswitch.cli")
local engine = require("esim_autoswitch.engine")
local state_mod = require("esim_autoswitch.state")
local esim = require("esim_autoswitch.io.esim")
local observe = require("esim_autoswitch.io.observe")
local P = require("panel_fixtures")
local EF = require("engine_fixtures")
local F, C = P.F, P.C

local IMSI = "234159876543210"
local GB = { iso = "GB", name = "United Kingdom" }
local ES = { iso = "ES", name = "Spain" }

-- The fixture UCI package with B's home_mcc set in the config.
local function uci_b(mcc)
  local u = {}
  for k, v in pairs(C.UCI) do
    u[k] = v
  end
  u.b = { [".type"] = "profile", [".index"] = 2, iccid = F.B, home_mcc = mcc }
  return u
end

-- A state file's text: A learned 234, B learned 234, network_mcc as given.
local function state(network, over)
  local o = { network_mcc = network, profiles = { [F.A] = { total = 0, roaming = 0, learned_mcc = "234" },
    [F.B] = { total = 0, roaming = 0, learned_mcc = "234" } } }
  for k, v in pairs(over or {}) do
    o[k] = v
  end
  return C.state(o)
end

local function leaks(text)
  for i = 1, #IMSI - 13 do
    if text:find(IMSI:sub(i, i + 13), 1, true) then
      return true
    end
  end
  return false
end

return {
  ["engine: network_mcc is the serving MCC this tick, nil when unknown, with no save of its own"] = function(t)
    local sim = EF.sim()
    local actions = EF.step(sim, { obs = { mcc = "214" } })
    t.eq(sim.state.network_mcc, "214")
    t.eq(EF.count(actions, "save"), 0)
    EF.step(sim, { obs = { mcc = EF.NONE } })
    t.eq(sim.state.network_mcc, nil, "an unanswered query")
    t.eq(state_mod.normalize({ network_mcc = "21" }).network_mcc, nil, "normalize drops a malformed one")
  end,

  ["get_status: home_mcc is the effective one, with its source and country"] = function(t)
    local p = P.router({ [C.LIVE] = state("214") }, nil, { sections = uci_b("214") })
    local st = panel.get_status(p)
    local a, b = st.profiles[1], st.profiles[2]
    t.eq({ a.home_mcc, a.home_source, a.home_country }, { "234", "learned", GB })
    t.eq({ b.home_mcc, b.home_source, b.home_country }, { "214", "config", ES }, "the config overrides")
  end,

  ["get_status: a profile never active has no home country yet"] = function(t)
    local p = P.router({ [C.LIVE] = C.state() })
    local a = panel.get_status(p).profiles[1]
    t.eq({ a.home_mcc, a.home_source, a.home_country }, { nil, "unknown", nil })
  end,

  ["get_status: a home MCC with no country entry keeps its code"] = function(t)
    local p = P.router({ [C.LIVE] = state(nil, { profiles = { [F.A] = { learned_mcc = "999" } } }) })
    local a = panel.get_status(p).profiles[1]
    t.eq({ a.home_mcc, a.home_source, a.home_country }, { "999", "learned", nil })
  end,

  ["get_status: the network's MCC and country while the service runs"] = function(t)
    local st = panel.get_status(P.router({ [C.LIVE] = state("214") }))
    t.eq({ st.network_mcc, st.network_country }, { "214", ES })
    st = panel.get_status(P.router({ [C.LIVE] = state(nil) }))
    t.eq({ st.network_mcc, st.network_country }, { nil, nil }, "unknown")
  end,

  ["get_status: no network from a stopped service's state"] = function(t)
    local st = panel.get_status(P.router({ [C.FLASH] = state("214") }))
    t.eq(st.service_running, false)
    t.eq({ st.network_mcc, st.network_country }, { nil, nil }, "flash only")
    st = panel.get_status(P.router({ [C.LIVE] = state("214", { saved_at = C.T0 - 3600 }) }))
    t.eq({ st.network_mcc, st.network_country }, { nil, nil }, "a stale live copy")
  end,

  ["cli status: the home country per profile and the network country in the header"] = function(t)
    local p, out = C.router({ [C.LIVE] = state("214") }, nil, { uci = uci_b("214") })
    t.eq(cli.main({ "status" }, p), 0)
    t.eq(out[2], "State saved: 2027-01-15 07:59:00  Network: Spain (214)")
    t.ok(C.find(out, "^Profile .*  Home "), table.concat(out, "\n"))
    t.ok(C.find(out, "^Alpha .*United Kingdom"), table.concat(out, "\n"))
    t.ok(C.find(out, "%.%.%.0022  Spain "), table.concat(out, "\n"))
  end,

  ["cli status: no network part when unknown or stopped; '-' for an unknown home"] = function(t)
    local p, out = C.router({ [C.FLASH] = state("214") })
    t.eq(cli.main({ "status" }, p), 0)
    t.eq(out[2], "State saved: 2027-01-15 07:59:00")
    p, out = C.router({ [C.LIVE] = C.state() })
    t.eq(cli.main({ "status" }, p), 0)
    t.ok(C.find(out, "%.%.%.0011  %-  "), table.concat(out, "\n"))
  end,

  ["the IMSI never reaches the status page or the CLI"] = function(t)
    local reply = F.json.encode({ tx_id = "", code = 200, message = "ok", data = { eid = "0",
      env = { iccid = F.A, imsi = IMSI }, profile_list = { { iccid = F.A, sp_name = "SP", nk_name = "", class = 2,
      state = 1 }, { iccid = F.B, sp_name = "SP", nk_name = "", class = 2, state = 0 } } } })
    local run = F.runner({ { "^curl ", { rc = 0, out = reply } } })
    local obs = observe.new({ esim = esim.new({ run = run, json = F.json }), json = F.json,
      read_file = function() return nil end, now = function() return C.T0 - 30 end,
      date = function() return "2027-01-15" end }).build({ clock_flag = "none" }, 1)
    local s = engine.tick(EF.cfg(), EF.state(), obs)
    s.saved_at = C.T0 - 30
    local text = F.json.encode(s)
    t.ok(text:find('"learned_mcc":"234"', 1, true), text)
    local st = panel.get_status(P.router({ [C.LIVE] = text }))
    t.eq(st.profiles[1].home_mcc, "234")
    t.ok(not leaks(F.json.encode(st)), "get_status")
    local p, out = C.router({ [C.LIVE] = text })
    cli.main({ "status" }, p)
    t.ok(not leaks(table.concat(out, "\n")), "cli status")
  end,
}
