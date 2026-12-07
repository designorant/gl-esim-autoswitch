-- Roaming, eligibility, target selection and outage timing (spec rules 4, 5, 8). Pure: time comes in as arguments.

local util = require("esim_autoswitch.util")

local M = {}

-- location home/roaming forces the answer for every profile; auto gives nil.
local function forced(cfg)
  if cfg.location == "home" then
    return false
  end
  if cfg.location == "roaming" then
    return true
  end
  return nil
end

-- home(profile_cfg, pstate) -> mcc|nil, source: a profile's effective home MCC. The config home_mcc is an override
-- (source "config"); else the MCC learned while the profile was active, pstate.learned_mcc ("learned"); else nil
-- ("unknown"). Shared with the admin page (panel_rows.lua).
function M.home(profile_cfg, pstate)
  if profile_cfg and util.valid_mcc(profile_cfg.home_mcc) then
    return profile_cfg.home_mcc, "config"
  end
  if type(pstate) == "table" and util.valid_mcc(pstate.learned_mcc) then
    return pstate.learned_mcc, "learned"
  end
  return nil, "unknown"
end

-- The serving MCC against the profile's effective home MCC when both are known, else nil.
local function mcc_roaming(profile_cfg, pstate, obs)
  local home_mcc = M.home(profile_cfg, pstate)
  if type(obs.mcc) == "string" and obs.mcc ~= "" and home_mcc then
    return obs.mcc ~= home_mcc
  end
  return nil
end

-- roaming(cfg, profile_cfg, obs, pstate) -> bool|nil: the one roaming rule, for the active profile and for
-- candidates. pstate: the profile's state entry (its learned_mcc), may be nil.
-- location home/roaming forces the answer. auto: the effective home MCC (M.home) and the serving MCC both known ->
-- they differ, whatever the registration code says; else registered roaming -> true, registered home -> false; else
-- nil. For a candidate the registration describes the active profile: the best prediction there is.
function M.roaming(cfg, profile_cfg, obs, pstate)
  obs = obs or {}
  local f = forced(cfg)
  if f ~= nil then
    return f
  end
  local m = mcc_roaming(profile_cfg, pstate, obs)
  if m ~= nil then
    return m
  end
  if obs.reg == "roaming" then
    return true
  end
  if obs.reg == "home" then
    return false
  end
  return nil
end

-- is_roaming(cfg, profile_cfg, obs, last, pstate) -> bool|nil, for the active profile: M.roaming, or last when
-- unknown.
function M.is_roaming(cfg, profile_cfg, obs, last, pstate)
  local r = M.roaming(cfg, profile_cfg, obs, pstate)
  if r == nil then
    return last
  end
  return r
end

-- A candidate's roaming flag if enabled now: M.roaming, or the active profile's flag when the reading is unknown.
local function candidate_roaming(cfg, profile_cfg, pstate, obs, active_roaming)
  local r = M.roaming(cfg, profile_cfg, obs, pstate)
  if r == nil then
    return active_roaming
  end
  return r
end

-- Whether used has reached limit less the margin; no limit: never. Shared with the admin page (panel_rows.lua).
function M.over(used, limit, margin_pct)
  if type(limit) ~= "number" then
    return false -- no limit: never ineligible by usage
  end
  return (used or 0) >= limit * (1 - (margin_pct or 0) / 100)
end
local over = M.over

-- usable(cfg, profile_cfg, pstate, present, roaming) -> ok, reason: whether the active profile may stay.
-- reason: disabled | absent | class | total | roaming, checked in that order. class: the card reports a class
-- other than 1 (its setup profile, usable once configured) or 2 (operational), or none. A cooldown never counts.
function M.usable(cfg, profile_cfg, pstate, present, roaming)
  pstate = pstate or {}
  if not profile_cfg or not profile_cfg.enabled then
    return false, "disabled"
  end
  if not present then
    return false, "absent"
  end
  local class = tonumber(present.class)
  if class ~= 1 and class ~= 2 then
    return false, "class"
  end
  if over(pstate.total, profile_cfg.total_bytes, cfg.margin_pct) then
    return false, "total"
  end
  if roaming == true and over(pstate.roaming, profile_cfg.roaming_bytes, cfg.margin_pct) then
    return false, "roaming"
  end
  return true, nil
end

-- eligibility(cfg, profile_cfg, pstate, present, roaming, now) -> ok, reason: whether a profile may be a switch
-- target. usable, and then not in cooldown (reason cooldown).
function M.eligibility(cfg, profile_cfg, pstate, present, roaming, now)
  local ok, reason = M.usable(cfg, profile_cfg, pstate, present, roaming)
  if not ok then
    return false, reason
  end
  pstate = pstate or {}
  if type(pstate.cooldown_until) == "number" and now < pstate.cooldown_until then
    return false, "cooldown"
  end
  return true, nil
end

-- pick_target(cfg, state, obs, active_roaming, exclude_iccid) -> iccid|nil: the first eligible profile in config
-- order. obs supplies esim, now and mcc; each candidate is judged with its own roaming flag (candidate_roaming).
local function candidate_ok(cfg, p, profiles, obs, active_roaming)
  local roaming = candidate_roaming(cfg, p, profiles[p.iccid], obs, active_roaming)
  return (M.eligibility(cfg, p, profiles[p.iccid], util.find_row(obs.esim, p.iccid), roaming, obs.now))
end

function M.pick_target(cfg, state, obs, active_roaming, exclude_iccid)
  local profiles = (state and state.profiles) or {}
  for _, p in ipairs(cfg.profiles or {}) do
    if p.iccid ~= exclude_iccid and candidate_ok(cfg, p, profiles, obs, active_roaming) then
      return p.iccid
    end
  end
  return nil
end

-- target_ok(cfg, state, obs, active_roaming, iccid) -> bool: whether iccid is a profile in cfg that pick_target
-- would accept now (the same check, for one profile).
function M.target_ok(cfg, state, obs, active_roaming, iccid)
  local p = util.find_profile(cfg, iccid)
  return p ~= nil and candidate_ok(cfg, p, (state and state.profiles) or {}, obs, active_roaming) == true
end

-- service(cfg, obs) -> "out", cause | "ok" | nil: the active profile's service on this reading.
-- out: reg "none" or "limited" (cause no_registration), has_ip false (no_address), or, with cfg.probe on, data_ok false
-- (no_data). ok: reg home or roaming, has_ip true, and data_ok true (or the probe is off). Anything else, such as
-- an unanswered query or a probe that could not run (data_ok nil), is unknown: nil.
function M.service(cfg, obs)
  local probe = cfg.probe == true
  if obs.reg == "none" or obs.reg == "limited" then
    return "out", "no_registration"
  end
  if obs.has_ip == false then
    return "out", "no_address"
  end
  if probe and obs.data_ok == false then
    return "out", "no_data"
  end
  if (obs.reg == "home" or obs.reg == "roaming") and obs.has_ip == true and (not probe or obs.data_ok == true) then
    return "ok"
  end
  return nil
end

-- outage(state, cfg, obs) -> outage_since|nil, fired.
-- An out reading (service) starts the timer, an ok one clears it, an unknown one leaves it. fired: this reading is
-- out and the outage has lasted outage_minutes (0 disables); an unknown reading never fires.
function M.outage(state, cfg, obs)
  local since = state.outage_since
  local status = M.service(cfg, obs)
  if status == "out" then
    since = since or obs.now
  elseif status == "ok" then
    since = nil
  end
  local minutes = cfg.outage_minutes or 0
  local fired = status == "out" and since ~= nil and minutes > 0 and obs.now - since >= minutes * 60
  return since, fired
end

return M
