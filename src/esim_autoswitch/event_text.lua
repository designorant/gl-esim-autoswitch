-- One event in plain words, for people: the CLI's `log` and the admin page. Pure: reads only its arguments.
-- text(e, name_of) -> string, masked (util.mask: no run of 12 or more digits). name_of(iccid) -> the profile's name
-- (card.namer). Covers every kind the daemon logs: switch_start, switch_done, switch_failed, switch_abandoned,
-- adopted, reset, adjust, alert, outage, error, config, state, dry_run, seed_active, rearm, seed_cancel,
-- switch_cancel, seed_unsent, switch_unsent. Any other
-- kind reads as "<kind> event".

local util = require("esim_autoswitch.util")

local M = {}

-- Why a switch started (policy.usable's reasons, and save_roaming; outage reads from CAUSES).
M.REASONS = {
  total = "its data limit is reached",
  roaming = "its roaming cap is reached",
  disabled = "it is disabled in the settings",
  absent = "it is no longer on the card",
  class = "the card reports no usable class for it",
  save_roaming = "the rest of its data is kept for roaming",
}

-- Why the service counts as lost (policy.service).
M.CAUSES = {
  no_registration = "not connected to a mobile network",
  no_address = "no IP address",
  no_data = "no data gets through",
}

M.ALERTS = {
  exhausted = "Every profile has reached its limit.",
  fuse = "Too many switches in the last hour: switching waits.",
  stock_cap = "The firmware's own data limit is on for this SIM: it may cut data before this service switches.",
  unmanaged = "The active profile is not in the settings: it is counted but never switched away from.",
  no_interface = "The cellular interface was not found: nothing is counted.",
  seed_stuck = "The card went back to its Seed Profile after a recovery attempt. Automatic recovery is stopped "
    .. "until you rearm it.",
  roaming_spent = "This profile has used its home data and no other can take over now: use at home comes out of its "
    .. "roaming data.",
}

-- Why a rearm request was not applied (seed.rearm).
M.REARM_REFUSED = {
  stale = "the request was too old",
  switch = "a switch was in progress",
  idle = "recovery was not stopped",
  attempt = "it was for an earlier recovery attempt",
  invalid = "the request file could not be read",
}

-- Why a switch was cancelled before its enable (daemon_act: a veto, or "save" for a failed flash save), other than
-- recovery turned off.
M.CANCELLED = {
  target = "it is no longer an eligible plan in the settings",
  unreadable = "the settings could not be read",
  source = "the active profile's settings changed",
  saving = "the settings no longer call for it to save roaming data",
  save = "the attempt could not be saved",
}

-- The daemon's error sources (daemon.report and reload).
M.WHATS = {
  config = "reading the settings file",
  save = "saving usage to flash",
  live = "saving the live copy",
  action = "carrying out an action",
  tick = "during a check",
}

local function gb(bytes)
  return string.format("%.3f GB", (tonumber(bytes) or 0) / 1e9)
end

local function str(v, default)
  return v ~= nil and tostring(v) or default
end

local function texts(e, n)
  local k = e.kind
  if k == "switch_start" and e.reason == "seed" then
    return "Seed Profile had no mobile connection for " .. str(e.minutes, "?") .. " minutes: switching to " .. n(e.to)
      .. "."
  elseif k == "seed_active" then
    local label = type(e.label) == "string" and e.label:find("%S") and e.label or n(e.iccid)
    return "The card is on its Seed Profile (" .. label .. "). No data plan is active."
  elseif k == "rearm" and e.refused then
    return "Seed Profile recovery was not rearmed: " .. (M.REARM_REFUSED[e.refused] or str(e.refused, "refused"))
      .. "."
  elseif k == "rearm" then
    return "Seed Profile recovery rearmed."
  elseif k == "seed_cancel" and M.CANCELLED[e.reason] then
    return "Seed Profile recovery did not switch to " .. n(e.iccid) .. ": " .. M.CANCELLED[e.reason] .. "."
  elseif k == "seed_unsent" then
    return "A Seed Profile recovery switch to " .. n(e.iccid) .. " was prepared but never sent: recovery is still "
      .. "available."
  elseif k == "switch_cancel" then
    local why = e.reason == "off" and "switching was turned off" or M.CANCELLED[e.reason] or "the settings changed"
    return "Did not switch to " .. n(e.iccid) .. ": " .. why .. "."
  elseif k == "switch_unsent" then
    return "A switch from " .. n(e.from) .. " to " .. n(e.to) .. " was prepared but not confirmed sent: it was "
      .. "undone after a restart."
  elseif k == "seed_cancel" then
    return "Seed Profile recovery was turned off before the switch to " .. n(e.iccid)
      .. ": not switched."
  elseif k == "switch_start" then
    local why = e.reason == "outage" and ("no service: " .. (M.CAUSES[e.cause] or str(e.cause, "unknown cause")))
      or M.REASONS[e.reason] or str(e.reason, "no reason given")
    return "Switching from " .. n(e.from) .. " to " .. n(e.to) .. ": " .. why .. "."
  elseif k == "switch_done" then
    return "Switched from " .. n(e.from) .. " to " .. n(e.to) .. " in " .. str(e.seconds, "?") .. " s."
  elseif k == "switch_failed" then
    local why = e.reason == "timeout" and ("it was not active after " .. str(e.seconds, "?") .. " s")
      or "the eSIM service reported an error"
    return "Switch from " .. n(e.from) .. " to " .. n(e.to) .. " failed: " .. why .. ". " .. n(e.to)
      .. " waits out a cooldown."
  elseif k == "switch_abandoned" then
    return "A switch from " .. n(e.from) .. " to " .. n(e.to) .. " was dropped after a restart."
  elseif k == "adopted" then
    return n(e.to) .. " was made active outside this service (it was " .. n(e.from) .. ")."
  elseif k == "reset" then
    return n(e.iccid) .. ": usage reset to zero. " .. (e.next_reset and ("Next reset " .. e.next_reset .. ".")
      or "No further reset.")
  elseif k == "adjust" and e.error then
    return "A usage correction was not valid and was ignored."
  elseif k == "adjust" then
    return n(e.iccid) .. ": usage set to " .. gb(e.total) .. ", " .. gb(e.roaming) .. " of it while roaming."
  elseif k == "alert" then
    return M.ALERTS[e.alert] or ("Alert: " .. str(e.alert, "unknown") .. ".")
  elseif k == "outage" then
    return n(e.iccid) .. " lost service: " .. (M.CAUSES[e.cause] or str(e.cause, "unknown cause")) .. "."
  elseif k == "error" then
    return "Problem " .. (M.WHATS[e.what] or ("with " .. str(e.what, "something"))) .. ": " .. str(e.message, "")
  elseif k == "config" then
    return "Settings problem: " .. str(e.error, "")
  elseif k == "state" and e.what == "fresh" then
    return "Started counting with no saved usage."
  elseif k == "dry_run" then
    return "Dry run: would switch to " .. n(e.iccid) .. "."
  end
  return str(k, "unknown") .. " event"
end

function M.text(e, name_of)
  local function n(iccid)
    if type(iccid) ~= "string" then
      return "an unknown profile"
    end
    return name_of and name_of(iccid) or ("..." .. iccid:sub(-4))
  end
  return util.mask(texts(type(e) == "table" and e or {}, n))
end

return M
