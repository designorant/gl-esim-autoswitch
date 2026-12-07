-- io/esim: the active profile's home MCC, learned from the IMSI in the status reply's env (data.env.imsi beside
-- data.env.iccid). Only the IMSI's first three digits leave the adapter. The IMSIs here are fake.
local esim = require("esim_autoswitch.io.esim")
local F = require("io_fixtures")

local IMSI = "234159876543210"

local function prow(iccid, state)
  return { iccid = iccid, sp_name = "SP", nk_name = "", class = 2, state = state }
end

local function status(env)
  local list = { prow(F.SEED, 0), prow(F.A, 1), prow(F.B, 0) }
  list[1].class = 1
  local out = F.json.encode({ tx_id = "", code = 200, message = "ok",
    data = { eid = "00000000000000000000000000000000", env = env, profile_list = list } })
  local run = F.runner({ { "^curl ", { rc = 0, out = out } } })
  return esim.new({ run = run, json = F.json }).status()
end

return {
  ["home_mcc is the IMSI's first three digits when env.iccid is the active profile"] = function(t)
    local s = status({ iccid = F.A, imsi = IMSI })
    t.eq(s.active, F.A)
    t.eq(s.home_mcc, "234")
    t.eq(status({ iccid = F.A, imsi = "31026012345678" }).home_mcc, "310", "14 digits")
  end,

  ["the IMSI itself is never returned"] = function(t)
    local s = status({ iccid = F.A, imsi = IMSI })
    t.ok(not F.json.encode(s):find("9876543210", 1, true), "no IMSI digits beyond the MCC")
    t.eq(s.imsi, nil)
    t.eq(s.env, nil)
  end,

  ["no home_mcc when env names another profile or none"] = function(t)
    t.eq(status({ iccid = F.B, imsi = IMSI }).home_mcc, nil, "env describes B, A is active")
    t.eq(status({ imsi = IMSI }).home_mcc, nil, "no env.iccid")
    t.eq(status({}).home_mcc, nil, "empty env, as the router sends for a wrong-typed env")
    t.eq(status(nil).home_mcc, nil, "no env")
  end,

  ["no home_mcc for an IMSI that is not 14-15 digits"] = function(t)
    t.eq(status({ iccid = F.A, imsi = "2341598765432" }).home_mcc, nil, "13 digits")
    t.eq(status({ iccid = F.A, imsi = "2341598765432101" }).home_mcc, nil, "16 digits")
    t.eq(status({ iccid = F.A, imsi = "23415987654321x" }).home_mcc, nil, "not all digits")
    t.eq(status({ iccid = F.A, imsi = 234159876543210 }).home_mcc, nil, "a number, not a string")
    t.eq(status({ iccid = F.A, imsi = "" }).home_mcc, nil, "empty")
  end,
}
