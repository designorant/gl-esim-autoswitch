-- Engine: learning each profile's home MCC from the active profile's IMSI (io/esim home_mcc), and keeping the
-- IMSI out of everything the daemon writes. The IMSI here is fake.
local esim = require("esim_autoswitch.io.esim")
local observe = require("esim_autoswitch.io.observe")
local engine = require("esim_autoswitch.engine")
local state_mod = require("esim_autoswitch.state")
local IO = require("io_fixtures")
local F = require("engine_fixtures")
local A, B = F.A, F.B

local IMSI = "234159876543210"

-- The card reading with A (or card) active and its home MCC as io/esim reports it.
local function esim_with(mcc, card)
  local e = F.esim(card or A)
  e.home_mcc = mcc
  return e
end

-- Whether any 14-digit run of the IMSI appears in text.
local function leaks(text)
  for i = 1, #IMSI - 13 do
    if text:find(IMSI:sub(i, i + 13), 1, true) then
      return true
    end
  end
  return false
end

return {
  ["the active profile's home MCC is learned into its state entry"] = function(t)
    local sim = F.sim()
    F.step(sim, { obs = { esim = esim_with("234") } })
    t.eq(sim.state.profiles[A].learned_mcc, "234")
    t.eq(sim.state.profiles[B], nil, "only the active profile")
  end,

  ["learning needs no flash write of its own"] = function(t)
    local sim = F.sim()
    local actions = F.step(sim, { obs = { esim = esim_with("234") } })
    t.eq(F.count(actions, "save"), 0)
    t.eq(sim.state.profiles[A].learned_mcc, "234", "kept for the next normal save")
  end,

  ["a reading without home_mcc keeps the learned value"] = function(t)
    local sim = F.sim()
    F.step(sim, { obs = { esim = esim_with("234") } })
    F.step(sim, {})
    t.eq(sim.state.profiles[A].learned_mcc, "234")
  end,

  ["a new home MCC replaces the learned one"] = function(t)
    local sim = F.sim()
    F.step(sim, { obs = { esim = esim_with("234") } })
    F.step(sim, { obs = { esim = esim_with("262") } })
    t.eq(sim.state.profiles[A].learned_mcc, "262")
  end,

  ["an invalid card reading teaches nothing"] = function(t)
    local sim = F.sim()
    local bad = esim_with("234")
    bad.active = nil
    F.step(sim, { obs = { esim = bad } })
    t.eq((sim.state.profiles[A] or {}).learned_mcc, nil)
  end,

  ["a usage reset keeps the learned home MCC"] = function(t)
    local cfg = F.cfg({ profiles = { F.prof(A, { next_reset = "2027-01-15" }), F.prof(B) } })
    local sim = F.sim(cfg, F.state({ profiles = { [A] = { total = 5, roaming = 0, learned_mcc = "234" } } }))
    local actions = F.step(sim, {})
    t.eq(#F.events(actions, "reset"), 1)
    t.eq(sim.state.profiles[A].learned_mcc, "234")
  end,

  ["normalize drops a learned_mcc that is not 3 digits"] = function(t)
    local s = state_mod.normalize({ profiles = { [A] = { learned_mcc = "2345" }, [B] = { learned_mcc = 234 } } })
    t.eq(s.profiles[A].learned_mcc, nil)
    t.eq(s.profiles[B].learned_mcc, nil)
    t.eq(state_mod.normalize({ profiles = { [A] = { learned_mcc = "234" } } }).profiles[A].learned_mcc, "234")
  end,

  ["the IMSI never reaches the observation, the state or the events"] = function(t)
    local reply = IO.json.encode({ tx_id = "", code = 200, message = "ok", data = { eid = "0",
      env = { iccid = A, imsi = IMSI }, profile_list = { { iccid = A, sp_name = "SP", nk_name = "", class = 2,
      state = 1 }, { iccid = B, sp_name = "SP", nk_name = "", class = 2, state = 0 } } } })
    local run = IO.runner({ { "^curl ", { rc = 0, out = reply } } })
    local ob = observe.new({ esim = esim.new({ run = run, json = IO.json }), json = IO.json,
      read_file = function() return nil end, now = function() return F.T0 + 30 end,
      date = function() return F.TODAY end })
    local obs = ob.build({ clock_flag = "none" }, 1)
    t.eq(obs.esim.home_mcc, "234")
    t.ok(not leaks(IO.json.encode(obs)), "observation")
    local s, actions = engine.tick(F.cfg(), F.state(), obs)
    t.eq(s.profiles[A].learned_mcc, "234")
    t.ok(not leaks(IO.json.encode(s)), "state")
    t.ok(not leaks(IO.json.encode(actions)), "actions and events")
  end,
}
