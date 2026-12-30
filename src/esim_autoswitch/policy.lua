-- Roaming, eligibility, target selection and outage timing (spec rules 4, 5, 8). Pure: time comes in as arguments.
-- Also the save_roaming rule: at home, leave a profile whose home data is used while another still has some, so
-- the roaming data stays for a trip. home_spent judges one profile, save_target decides the switch. The rule is apart
-- from usable, eligibility and pick_target, which never look at it. While it is on, every other switch but a Seed
-- Profile recovery picks its target with pick_fresh, which takes a recently rejected profile last.

local util = require("esim_autoswitch.util")
local state_mod = require("esim_autoswitch.state")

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

-- candidate_roaming(cfg, profile_cfg, pstate, obs, active_roaming) -> bool|nil: a candidate's roaming flag if enabled
-- now: M.roaming, or the active profile's flag when the reading is unknown. Shared with the admin page
-- (panel_rows.lua).
function M.candidate_roaming(cfg, profile_cfg, pstate, obs, active_roaming)
  local r = M.roaming(cfg, profile_cfg, obs, pstate)
  if r == nil then
    return active_roaming
  end
  return r
end
local candidate_roaming = M.candidate_roaming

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

-- A router without a clock of its own can start with an old time and correct it a tick later. While save_roaming is on, a
-- cooldown or a switch recorded further ahead than this does not keep the daemon off a working profile: the clock is wrong,
-- and waiting for it could take days. The record itself stays, so it counts again once the clock is right.
local CLOCK_SLACK_S = 300

-- cooldown_end(cfg, pstate, now) -> epoch|nil: the end of the cooldown a state entry is in, or nil. The one rule for the
-- daemon, the admin page (panel_rows.lua) and `status` (view.lua). cooldown_from is written only while save_roaming is on.
function M.cooldown_end(cfg, pstate, now)
  local from, ends = pstate.cooldown_from, pstate.cooldown_until
  if type(ends) ~= "number" or now >= ends then
    return nil
  end
  if cfg.save_roaming and type(from) == "number" and from - now > CLOCK_SLACK_S then
    return nil
  end
  return ends
end

-- eligibility(cfg, profile_cfg, pstate, present, roaming, now) -> ok, reason: whether a profile may be a switch
-- target. usable, and then not in cooldown (reason cooldown).
function M.eligibility(cfg, profile_cfg, pstate, present, roaming, now)
  local ok, reason = M.usable(cfg, profile_cfg, pstate, present, roaming)
  if not ok then
    return false, reason
  end
  pstate = pstate or {}
  if M.cooldown_end(cfg, pstate, now) then
    return false, "cooldown"
  end
  return true, nil
end

-- pick_target(cfg, state, obs, active_roaming, exclude_iccid) -> iccid|nil: the first eligible profile in config
-- order. obs supplies esim, now and mcc; each candidate is judged with its own roaming flag (candidate_roaming).
local function candidate_ok(cfg, p, profiles, obs, active_roaming)
  local roaming = candidate_roaming(cfg, p, profiles[p.iccid], obs, active_roaming)
  return M.eligibility(cfg, p, profiles[p.iccid], util.find_row(obs.esim, p.iccid), roaming, obs.now)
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

-- A state entry for the explanation below, which also reads profiles that the switching decision rejects before it looks at
-- their counters: a copy without the counters that are no byte count (a damaged state file), and whether it had none.
local function readable(e)
  local out, sound = util.deep_copy(e or {}), true
  for _, k in ipairs({ "total", "roaming" }) do
    if out[k] ~= nil and not state_mod.is_bytes(out[k]) then
      out[k], sound = nil, false
    end
  end
  return out, sound
end

local function limit_reached(cfg, p, e)
  return over(e.total, p.total_bytes, cfg.margin_pct) or over(e.roaming, p.roaming_bytes, cfg.margin_pct)
end

-- blocked(cfg, state, obs, active_roaming, active, reason) -> by: with no target, why no configured profile can be used.
-- by.active: the reason to leave the active one (switching.decide: usable's, or outage); by[reason]: how many others
-- eligibility bars for that reason; by.unlisted = 1: no profile is configured; by.no_limit: some are, and none has
-- reached its limit or roaming cap (left out when a counter cannot be read), also where that is not the reason.
function M.blocked(cfg, state, obs, active_roaming, active, reason)
  local profiles = (state and state.profiles) or {}
  local list = cfg.profiles or {}
  if #list == 0 then
    return { unlisted = 1 }
  end
  local out = { no_limit = true }
  for _, p in ipairs(list) do
    if p.iccid == active then
      out.active = reason
    else
      local _, why = candidate_ok(cfg, p, profiles, obs, active_roaming)
      if why then
        out[why] = (out[why] or 0) + 1
      end
    end
    local e, sound = readable(profiles[p.iccid])
    if not sound or limit_reached(cfg, p, e) then
      out.no_limit = nil
    end
  end
  return out
end

-- blocked_basis(cfg, state, obs, active_roaming, active) -> string: what blocked's answer rests on apart from the card, for
-- each configured profile. While it stays the same, a missed card reading leaves that answer true (switching.keep_cause).
-- The active profile's service counts only once it is back: an unread one changes nothing.
function M.blocked_basis(cfg, state, obs, active_roaming, active)
  local profiles = (state and state.profiles) or {}
  local on_card = { class = 2 }
  local out = {}
  for i, p in ipairs(cfg.profiles or {}) do
    local e, sound = readable(profiles[p.iccid])
    local ok, why
    if p.iccid == active then
      ok, why = M.usable(cfg, p, e, on_card, active_roaming)
      why = ok and M.service(cfg, obs) == "ok" and "service" or why
    else
      ok, why = M.eligibility(cfg, p, e, on_card, candidate_roaming(cfg, p, e, obs, active_roaming), obs.now)
    end
    out[i] = p.iccid .. ":" .. (why or "-") .. ":" .. ((not sound or limit_reached(cfg, p, e)) and "limit" or "-")
  end
  return table.concat(out, " ")
end

-- save_hold_s(cfg) -> seconds: how long a rejected profile (no service, over its roaming cap, a failed switch) is held
-- (tick.hold). 6 h, or a full turn of the list when that is longer: each profile's outage_minutes and switch timeout,
-- and an hour for a wait at the hourly switch limit. So no hold ends before every other profile had its turn.
function M.save_hold_s(cfg)
  local per_profile = (cfg.outage_minutes or 0) * 60 + (cfg.switch_timeout_s or 180) + 3600
  return math.max(6 * 3600, #(cfg.profiles or {}) * per_profile)
end

-- Whether a save hold runs on a state entry.
local function held(e, now)
  local ends = e and e.save_hold_until
  return type(ends) == "number" and now < ends
end

-- pick_fresh(cfg, state, obs, active_roaming, exclude_iccid) -> iccid|nil: pick_target for save_roaming, over the same
-- eligible profiles: the first in config order with no save hold running. All held: the one rejected first, by the
-- number of its hold (save_hold_seq, tick.hold; none: 0), never by a time, which a clock step or a changed setting would
-- reorder. So each eligible profile gets a turn before a rejected one repeats, and a working one is always reached, also
-- after a failed switch to it or a restart.
function M.pick_fresh(cfg, state, obs, active_roaming, exclude_iccid)
  local profiles = (state and state.profiles) or {}
  local oldest, oldest_seq = nil, math.huge
  for _, p in ipairs(cfg.profiles or {}) do
    if p.iccid ~= exclude_iccid and candidate_ok(cfg, p, profiles, obs, active_roaming) then
      local e = profiles[p.iccid]
      if not held(e, obs.now) then
        return p.iccid
      elseif (e.save_hold_seq or 0) < oldest_seq then
        oldest, oldest_seq = p.iccid, e.save_hold_seq or 0
      end
    end
  end
  return oldest
end

-- target_ok(cfg, state, obs, active_roaming, iccid) -> bool: whether iccid is a profile in cfg that pick_target
-- would accept now (the same check, for one profile).
function M.target_ok(cfg, state, obs, active_roaming, iccid)
  local p = util.find_profile(cfg, iccid)
  return p ~= nil and candidate_ok(cfg, p, (state and state.profiles) or {}, obs, active_roaming) == true
end

-- home_spent(cfg, profile_cfg, pstate, roaming) -> bool: whether use at home would now come out of the profile's
-- roaming data. Only with save_roaming on, at home (roaming false; unknown never counts) and with both a total and a
-- roaming cap: the total less the cap is the home allowance, the usage less the roaming usage is counted against it,
-- less the margin. A cap as large as the total leaves no home allowance: spent at once. Shared with the admin page
-- (panel_rows.lua).
function M.home_spent(cfg, profile_cfg, pstate, roaming)
  local p, e = profile_cfg, pstate or {}
  if cfg.save_roaming ~= true or roaming ~= false or not p or not p.total_bytes or not p.roaming_bytes then
    return false
  end
  return over((e.total or 0) - (e.roaming or 0), p.total_bytes - p.roaming_bytes, cfg.margin_pct)
end

-- failover_paused(state) -> bool: outage failover waits while the stock cap is on (it cuts every profile alike) or the
-- interface has no counters (nothing can be judged).
function M.failover_paused(state)
  local alerts = state.alerts or {}
  return alerts.stock_cap == true or alerts.no_interface == true
end

-- fuse_allows(cfg, state, n, now) -> bool: whether n more switches fit in max_switches_per_hour (state.switch_times holds
-- the last hour's, a prepared one included). Each may start while fewer than the limit are recorded, so a limit of 2.5
-- allows a third. now nil: every recorded switch counts, whatever the clock says; a save_roaming switch asks so, as it can
-- wait and must leave a slot that still counts as free once the clock is right.
function M.fuse_allows(cfg, state, n, now)
  local used = 0
  for _, at in ipairs(state.switch_times or {}) do
    if now == nil or not cfg.save_roaming or at - now <= CLOCK_SLACK_S then
      used = used + 1
    end
  end
  return used + n - 1 < (cfg.max_switches_per_hour or 6)
end

local function save_candidate(cfg, p, e, obs, active_roaming)
  local roaming = candidate_roaming(cfg, p, e, obs, active_roaming)
  return roaming == false and not held(e, obs.now) and not M.home_spent(cfg, p, e, roaming)
    and M.eligibility(cfg, p, e, util.find_row(obs.esim, p.iccid), roaming, obs.now)
end

-- save_target(cfg, state, obs, active) -> iccid|nil: the whole save_roaming decision, for the engine and for the
-- final check before the enable (dispatch.check). The active profile's roaming flag is read again under cfg. nil
-- unless switching and save_roaming are on, active is configured, usable and home_spent, and outage failover is not
-- paused (a target without service could not be left). Then the first other profile in config order that is
-- eligible, would be at home, has home data left and has no save hold running (tick.hold).
function M.save_target(cfg, state, obs, active)
  local profiles = state.profiles or {}
  local p, e = util.find_profile(cfg, active), profiles[active]
  if not (cfg.enabled and cfg.save_roaming and p) or M.failover_paused(state) then
    return nil
  end
  local roaming = M.is_roaming(cfg, p, obs, state.roaming, e)
  if not M.home_spent(cfg, p, e, roaming) or not M.usable(cfg, p, e, util.find_row(obs.esim, active), roaming) then
    return nil
  end
  for _, c in ipairs(cfg.profiles) do
    if c.iccid ~= active and save_candidate(cfg, c, profiles[c.iccid], obs, roaming) then
      return c.iccid
    end
  end
  return nil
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

-- One reply does not mean that a link works: a nearly dead one still answers now and then. So a tick with service takes
-- back OK_WEIGHT times its own length instead of clearing the timer. It then grows on a link that fails about nine checks in
-- ten, rarely gets far on a patchy one, and takes as long as ever on a dead one.
local OK_WEIGHT = 4

-- recovered(since, last, now, limit_s) -> outage_since|nil after a tick with service. The timer counts for limit_s at
-- most, so steady service clears an outage of any length within a quarter of that.
local function recovered(since, last, now, limit_s)
  if since == nil or last == nil then
    return nil
  end
  local tick_s = math.max(now - last, 0) -- a clock set back is no time at all
  local out_s = math.min(now - tick_s - since, limit_s) - OK_WEIGHT * tick_s
  return out_s > 0 and now - out_s or nil
end

-- outage(state, cfg, obs) -> outage_since|nil, fired.
-- An out reading (service) starts the timer, an ok one turns it back (recovered), an unknown one leaves it. fired: this
-- reading is out and the timer has reached outage_minutes (0 disables); an unknown reading never fires.
function M.outage(state, cfg, obs)
  local since = state.outage_since
  local status = M.service(cfg, obs)
  local minutes = cfg.outage_minutes or 0
  if status == "out" then
    since = since or obs.now
  elseif status == "ok" then
    since = recovered(since, state.last_tick_at, obs.now, minutes * 60)
  end
  local fired = status == "out" and since ~= nil and minutes > 0 and obs.now - since >= minutes * 60
  return since, fired
end

-- no_data(state, cfg, obs) -> no_data_since|nil, fired. The shorter timer for a profile that is connected and has an
-- address but passes no data (service's cause no_data): there a switch helps, also where the next profile uses the same
-- network. It turns back like the outage timer. Lost coverage (any other cause) ends it: outage counts that. An unread registration
-- leaves it. Off with
-- no_data_minutes 0, and with outage_minutes 0, which turns all failover off.
function M.no_data(state, cfg, obs)
  local limit_s = (cfg.outage_minutes or 0) > 0 and (cfg.no_data_minutes or 0) * 60 or 0
  if limit_s <= 0 then
    return nil, false
  end
  local since = state.no_data_since
  local status, cause = M.service(cfg, obs)
  local dead = cause == "no_data" and (obs.reg == "home" or obs.reg == "roaming")
  if status == "ok" then
    since = recovered(since, state.last_tick_at, obs.now, limit_s)
  elseif dead then
    since = since or obs.now
  elseif status == "out" and cause ~= "no_data" then
    since = nil
  end
  return since, dead and since ~= nil and obs.now - since >= limit_s
end

return M
