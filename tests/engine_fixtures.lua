-- Builders shared by the engine suites. Not a suite itself (the runner loads tests/*_test.lua only).

local engine = require("esim_autoswitch.engine")
local dispatch = require("esim_autoswitch.dispatch")

local F = {}

F.A = "89000000000000000011"
F.B = "89000000000000000022"
F.C = "89000000000000000033"
F.D = "89000000000000000044" -- on the card, not in the config
F.S = "89000000000000000099" -- the seed profile (class 1)
F.GB = 1e9
F.MB = 1e6
F.T0 = 1800000000
F.TODAY = "2027-01-15"
F.NONE = {} -- in an override, sets the field to nil

-- A shallow merge; a NONE value removes the key.
function F.merge(base, over)
  local out = {}
  for k, v in pairs(base or {}) do
    out[k] = v
  end
  for k, v in pairs(over or {}) do
    if v == F.NONE then
      out[k] = nil
    else
      out[k] = v
    end
  end
  return out
end

function F.prof(iccid, over)
  return F.merge({ iccid = iccid, name = "p", enabled = true, total_bytes = 10 * F.GB, roaming_bytes = 4 * F.GB,
    repeat_rule = "none" }, over)
end

-- Main defaults as config.validate gives them; profiles A, B, C in that order unless over.profiles.
function F.cfg(over)
  return F.merge({
    enabled = true, ifname = "rmnet_mhi0", slot = 1, tick_s = 30, margin_pct = 5, location = "auto",
    outage_minutes = 10, cooldown_minutes = 60, switch_timeout_s = 180, max_switches_per_hour = 6,
    flush_minutes = 10, flush_mb = 50, probe = true, probe_hosts = { "8.8.8.8", "9.9.9.9" },
    profiles = { F.prof(F.A), F.prof(F.B), F.prof(F.C) },
  }, over)
end

function F.row(iccid, class)
  return { iccid = iccid, class = class or 2, name = "p" }
end

function F.esim(active, rows)
  return { active = active, profiles = rows or { F.row(F.S, 1), F.row(F.A), F.row(F.B), F.row(F.C) } }
end

function F.obs(over)
  return F.merge({ now = F.T0, today = F.TODAY, clock_ok = true, bytes = { rx = 0, tx = 0 }, esim = F.esim(F.A),
    reg = "home", has_ip = true, has_ip4 = true, has_ip6 = false, data_ok = true }, over)
end

-- A running state: A active at home, counter baseline 0, saved at T0.
function F.state(over)
  return F.merge(F.merge(engine.new_state(), { active_iccid = F.A, last = { rx = 0, tx = 0, ifname = "rmnet_mhi0" },
    roaming = false, last_save_at = F.T0 }), over)
end

-- A simulator: time starts at T0, the monotonic clock at 1000, the tick number at 0 and the rx counter at 0.
-- sim.all collects every action.
function F.sim(cfg, state)
  return { cfg = cfg or F.cfg(), state = state or F.state(), now = F.T0, mono = 1000, tick_no = 0, rx = 0, all = {} }
end

-- One tick: o.dt seconds later (default 30) on the wall clock, o.mono_dt on the monotonic clock (default o.dt),
-- the next tick number, o.add more bytes, o.card active (default A), o.obs overrides (mono, tick_no included).
-- Every enable counts as sent, as the daemon sends it (dispatch.sent): the switch record is no longer prepared and
-- a setup-profile latch it carries becomes used.
function F.step(sim, o)
  o = o or {}
  sim.now = sim.now + (o.dt or 30)
  sim.mono = sim.mono + (o.mono_dt or o.dt or 30)
  sim.tick_no = sim.tick_no + 1
  sim.rx = sim.rx + (o.add or 0)
  local ob = F.merge(F.obs({ now = sim.now, mono = sim.mono, tick_no = sim.tick_no, bytes = { rx = sim.rx, tx = 0 },
    esim = F.esim(o.card or F.A) }), o.obs)
  local s, actions = engine.tick(sim.cfg, sim.state, ob)
  for _, a in ipairs(actions) do
    sim.all[#sim.all + 1] = a
    if a.type == "enable" then
      s = dispatch.sent(s, a.seed_attempt)
    end
  end
  sim.state = s
  return actions
end

-- Runs n ticks with the same options; returns their actions joined.
function F.steps(sim, n, o)
  local out = {}
  for _ = 1, n do
    for _, a in ipairs(F.step(sim, o)) do
      out[#out + 1] = a
    end
  end
  return out
end

-- The log events of one kind.
function F.events(actions, kind)
  local out = {}
  for _, a in ipairs(actions) do
    if a.type == "log" and a.event.kind == kind then
      out[#out + 1] = a.event
    end
  end
  return out
end

-- Action types in order; logs appear as "log:<kind>".
function F.types(actions)
  local out = {}
  for _, a in ipairs(actions) do
    out[#out + 1] = a.type == "log" and ("log:" .. a.event.kind) or a.type
  end
  return out
end

function F.count(actions, type_name)
  local n = 0
  for _, a in ipairs(actions) do
    if a.type == type_name then
      n = n + 1
    end
  end
  return n
end

-- The ICCIDs of the enable actions.
function F.enables(actions)
  local out = {}
  for _, a in ipairs(actions) do
    if a.type == "enable" then
      out[#out + 1] = a.iccid
    end
  end
  return out
end

function F.total(sim, iccid)
  local e = sim.state.profiles[iccid]
  return e and e.total
end

return F
