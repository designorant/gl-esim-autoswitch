-- One countdown rule for the admin page (get_status.seed) and `status`: the same inputs as the daemon's target pick,
-- the modem registration reading included; never a target absent from the current config.
local panel = require("esim_autoswitch.panel")
local cli = require("esim_autoswitch.cli")
local engine = require("esim_autoswitch.engine")
local policy = require("esim_autoswitch.policy")
local config = require("esim_autoswitch.config")
local P = require("panel_fixtures")
local EF = require("engine_fixtures")
local F, C = P.F, P.C

local SEED_ON = { { iccid = F.SEED, class = 1, name = "Data used up", active = true },
  { iccid = F.A, class = 2, name = "Alpha", active = false } }
local FILES_UPTIME = "5000.00 9000.00\n"

local function uci(main)
  local m = { [".type"] = "main", [".index"] = 0 }
  for k, v in pairs(main) do
    m[k] = v
  end
  return { main = m, a = C.UCI.a, b = C.UCI.b }
end

-- A live copy on the Seed Profile with a running timer for A; over replaces top-level keys.
local function live(over)
  local o = { card = SEED_ON, card_at = C.T0 - 10, saved_at = C.T0 - 10, active_iccid = F.SEED,
    seed = { iccid = F.SEED, dead_since = C.T0 - 60, target = F.A, since_mono = 4940, last_mono = 4990 } }
  for k, v in pairs(over or {}) do
    o[k] = v
  end
  return C.state(o)
end

local function page(over, u)
  return panel.get_status(P.router({ [C.LIVE] = live(over), ["/proc/uptime"] = FILES_UPTIME }, nil, { uci = u })).seed
end

local function line(over, u)
  local p, out = C.router({ [C.LIVE] = live(over), ["/proc/uptime"] = FILES_UPTIME }, nil, { uci = u })
  cli.main({ "status" }, p)
  return C.find(out, "^Seed Profile")
end

-- The Seed Profile roams by MCC; A has used its roaming allowance and has no known home MCC. With home registration
-- A counts as not roaming: the daemon's pick accepts it.
local ROAMING_SEED = { roaming = true, network_mcc = "234", network_reg = "home",
  profiles = { [F.A] = { total = 0, roaming = 4e9 } } }

return {
  ["status names no target absent from the current config"] = function(t)
    local without_a = { main = { [".type"] = "main", [".index"] = 0, leave_seed = "1" }, b = C.UCI.b }
    t.eq(line(nil, without_a), "Seed Profile active (Data used up): no mobile connection since "
      .. "2027-01-15 07:59:00; no eligible profile to switch to.")
    t.eq(page(nil, without_a).target_name, nil)
  end,

  ["the daemon keeps the registration reading in its state, for the countdown"] = function(t)
    local cfg = EF.cfg()
    local s = engine.tick(cfg, EF.state(), EF.obs({ reg = "roaming" }))
    t.eq(s.network_reg, "roaming")
    s = engine.tick(cfg, s, EF.obs({ now = EF.T0 + 30, reg = EF.NONE }))
    t.eq(s.network_reg, nil, "an unknown reading is not kept")
  end,

  ["home registration, a Seed Profile roaming by MCC, a roaming-capped target: page and status match the daemon"] =
    function(t)
      local u = uci({ leave_seed = "1" })
      local cfg = config.validate({ main = { leave_seed = "1" }, profiles = { { iccid = F.A, name = "Alpha",
        total_gb = "10", roaming_gb = "4" }, { iccid = F.B } } })
      local obs = { esim = { profiles = SEED_ON }, now = C.T0, mcc = "234", reg = "home" }
      t.eq(policy.pick_target(cfg, ROAMING_SEED, obs, true, F.SEED), F.A, "the daemon accepts A")
      t.eq(page(ROAMING_SEED, u).target_name, "Alpha")
      t.ok(line(ROAMING_SEED, u):find("switching to Alpha", 1, true), "status names it too")
      local unknown = { roaming = true, network_mcc = "234", profiles = ROAMING_SEED.profiles }
      t.eq(page(unknown, u).target_name, nil, "no registration reading: A counts as roaming, over its cap")
      t.ok(line(unknown, u):find("no eligible profile", 1, true))
    end,
}
