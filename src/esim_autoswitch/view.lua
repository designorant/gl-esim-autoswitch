-- Text for the CLI: the status table, event lines and discover stanzas. Pure: time formatting comes in as
-- date(format, epoch) (os.date). Numbers are formatted with %.0f and %.2f, never %d: the router's Lua 5.1 raises on
-- %d above 2^31 or for a fraction.

local util = require("esim_autoswitch.util")
local event_text = require("esim_autoswitch.event_text")
local policy = require("esim_autoswitch.policy")
local countries = require("esim_autoswitch.countries")
local seed = require("esim_autoswitch.seed")
local latch = require("esim_autoswitch.latch")
local countdown = require("esim_autoswitch.countdown")
local ALERTS = require("esim_autoswitch.state").ALERTS

local M = {}

local TIME = "%Y-%m-%d %H:%M:%S"

-- s with every run of 12 or more digits cut to "..." and its last 4 digits (util.mask).
M.mask = util.mask

local function gb(bytes)
  return string.format("%.2f", (tonumber(bytes) or 0) / 1e9)
end

local function pad(s, n)
  s = tostring(s)
  if #s > n then
    s = s:sub(1, n)
  end
  return s .. string.rep(" ", n - #s)
end

local function when(date, at)
  if type(at) ~= "number" then
    return "-"
  end
  local ok, s = pcall(date, TIME, at)
  return ok and s or "-"
end

local function used_of(used, limit)
  return gb(used) .. " / " .. (limit and gb(limit) or "none")
end

-- The next scheduled reset (YYYY-MM-DD), or nil. The engine resets only profiles with a config date; once it has
-- taken that date over (cfg_next_reset), the state's date rules, and a spent one-time reset has none.
-- p: a validated config profile; e: its state entry. Shared with the admin page (panel.lua).
function M.next_reset(p, e)
  if p.next_reset == nil then
    return nil
  end
  if e.cfg_next_reset == p.next_reset then
    return e.next_reset
  end
  return p.next_reset
end

-- A country as the CLI shows it: its name, else the MCC itself, else "-".
local function country(mcc)
  local c = countries.by_mcc(mcc)
  return c and c.name or mcc or "-"
end

local function row(cfg, p, e, state, now, name)
  local flags = {}
  if state.active_iccid == p.iccid then
    flags[#flags + 1] = "active"
  end
  if policy.cooldown_end(cfg, e, now) then
    flags[#flags + 1] = "cooldown"
  end
  if not p.enabled then
    flags[#flags + 1] = "disabled"
  end
  -- Masked before padding: a cut ICCID used as a name would be too short for the caller's mask.
  return pad(M.mask(name), 16) .. "  " .. pad("..." .. p.iccid:sub(-4), 7) .. "  "
    .. pad(country((policy.home(p, e))), 16) .. "  " .. pad(used_of(e.total, p.total_bytes), 20) .. "  "
    .. pad(used_of(e.roaming, p.roaming_bytes), 20) .. "  "
    .. pad(M.next_reset(p, e) or "-", 10) .. "  " .. (#flags > 0 and table.concat(flags, ",") or "-")
end

-- seed_line(cfg, state, label, date, name_of, now, mono_now, list) -> the status line while the card is on an
-- unconfigured setup profile (card.kind "seed"; label: its card name or nil). state as status() takes it; list: the
-- fresh card list. The target and switch time come from countdown.of, as on the admin page (mono_now:
-- /proc/uptime); without a switch time the line names the wait instead.
function M.seed_line(cfg, state, label, date, name_of, now, mono_now, list)
  local sd = type(state) == "table" and type(state.seed) == "table" and state.seed or {}
  local head = "Seed Profile active" .. (label and (" (" .. label .. ")") or "") .. ": "
  if latch.used(sd) then
    return head .. "one recovery attempt used; run `esim-autoswitchd rearm` to allow another."
  elseif not (cfg.enabled and cfg.leave_seed) then
    return head .. "left alone (leave_seed is 0 or switching is off)."
  end
  local target, at = countdown.of(cfg, state, list, now, mono_now)
  if target then
    return head .. "no mobile connection since " .. when(date, sd.dead_since) .. "; switching to " .. name_of(target)
      .. (at and (" at " .. when(date, at)) or (" after " .. seed.minutes(cfg) .. " minutes without a mobile connection"))
      .. "."
  elseif type(sd.dead_since) == "number" then
    return head .. "no mobile connection since " .. when(date, sd.dead_since) .. "; no eligible profile to switch to."
  end
  return head .. "waiting for a continuous loss of mobile connection."
end

-- status(cfg, state, now, date, unreadable, name_of) -> lines. state may be nil (nothing saved yet). The header shows
-- state.network_mcc's country when set (the CLI clears it unless the daemon runs); each row its home country
-- (policy.home: the config home_mcc, else the learned one). Callers mask
-- the lines. unreadable: the config file could not be read, so cfg is only the defaults and the running service may
-- differ from it: the switching and saving lines are left out. name_of(iccid) -> the name shown (card.namer); default: the
-- config name.
function M.status(cfg, state, now, date, unreadable, name_of)
  name_of = name_of or function(iccid)
    local p = util.find_profile(cfg, iccid)
    return p and p.name or iccid
  end
  local lines = {}
  local function add(s)
    lines[#lines + 1] = s
  end
  if unreadable then
    add("config: unreadable (the running service keeps its last good config)")
  else
    add("Switching: " .. (cfg.enabled and "on" or "off (main.enabled is 0: counting only)"))
    if cfg.save_roaming then
      add("Saving roaming data: on")
    end
  end
  if type(state) ~= "table" then
    add("No state yet: the daemon has not saved one.")
    state = {}
  else
    local network = util.valid_mcc(state.network_mcc)
      and "  Network: " .. country(state.network_mcc) .. " (" .. state.network_mcc .. ")" or ""
    add("State saved: " .. when(date, state.saved_at) .. network)
  end
  local profiles = type(state.profiles) == "table" and state.profiles or {}
  add(pad("Profile", 16) .. "  " .. pad("ICCID", 7) .. "  " .. pad("Home", 16) .. "  "
    .. pad("Used / limit GB", 20) .. "  "
    .. pad("Roaming / cap GB", 20) .. "  " .. pad("Next reset", 10) .. "  Flags")
  for _, p in ipairs(cfg.profiles or {}) do
    add(row(cfg, p, type(profiles[p.iccid]) == "table" and profiles[p.iccid] or {}, state, now, name_of(p.iccid)))
  end
  if type(state.active_iccid) == "string" and not util.find_profile(cfg, state.active_iccid) then
    add("Active profile " .. state.active_iccid .. " is not in the config.")
  end
  local on = {}
  for _, name in ipairs(ALERTS) do
    if type(state.alerts) == "table" and state.alerts[name] == true then
      on[#on + 1] = name
    end
  end
  add("Alerts: " .. (#on > 0 and table.concat(on, ", ") or "none"))
  if type(state.alerts) == "table" and state.alerts.exhausted == true then
    add(event_text.alert("exhausted", state.exhausted_by))
  end
  local sw = state.switch
  if type(sw) == "table" then
    add("Pending switch: " .. tostring(sw.from) .. " -> " .. tostring(sw.to) .. ", started " .. when(date, sw.started_at))
  end
  return lines
end

-- One event as "YYYY-MM-DD HH:MM:SS  <plain words>" (event_text.lua). Already masked: no run of 12 or more digits.
-- name_of (optional, card.namer) turns ICCIDs into profile names.
function M.event(e, date, name_of)
  return when(date, e.at) .. "  " .. event_text.text(e, name_of)
end

-- A name safe inside UCI single quotes.
local function safe_name(s)
  s = type(s) == "string" and s:gsub("[^%w %._%-]", "") or ""
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- discover(status) -> lines: a `config profile` stanza for every class-2 profile, in card order, full ICCIDs. The
-- card's setup profile (class 1) is listed commented out: it is managed only if the owner adds it.
function M.discover(status)
  local lines = {
    "# Full ICCIDs below. They identify your eSIM profiles: keep them private.",
    "# Paste into /etc/config/esim_autoswitch in priority order (the first is used first).",
  }
  local n = 0
  for _, r in ipairs(type(status) == "table" and status.profiles or {}) do
    if type(r) == "table" and tonumber(r.class) == 2 and util.valid_iccid(r.iccid) then
      n = n + 1
      local name = safe_name(r.name)
      lines[#lines + 1] = ""
      lines[#lines + 1] = "config profile"
      lines[#lines + 1] = "\toption iccid '" .. r.iccid .. "'"
      lines[#lines + 1] = "\toption name '" .. (name ~= "" and name or ("profile " .. n)) .. "'"
      lines[#lines + 1] = "\toption enabled '1'"
      lines[#lines + 1] = "\t# option total_gb ''"
      lines[#lines + 1] = "\t# option roaming_gb ''"
      lines[#lines + 1] = "\t# option home_mcc ''"
      lines[#lines + 1] = "\t# option next_reset ''"
      lines[#lines + 1] = "\t# option repeat 'monthly'"
    end
  end
  if n == 0 then
    lines[#lines + 1] = "# No usable (class 2) profiles on the card."
  end
  for _, r in ipairs(type(status) == "table" and status.profiles or {}) do
    if type(r) == "table" and tonumber(r.class) == 1 and util.valid_iccid(r.iccid) then
      local name = safe_name(r.name)
      lines[#lines + 1] = ""
      lines[#lines + 1] = "# The card's Seed Profile" .. (name ~= "" and (" (" .. name .. ")") or "")
        .. ": not managed unless you add it. Uncomment to use it as a data plan."
      lines[#lines + 1] = "#config profile"
      lines[#lines + 1] = "#\toption iccid '" .. r.iccid .. "'"
      lines[#lines + 1] = "#\toption name '" .. (name ~= "" and name or "Seed Profile") .. "'"
      lines[#lines + 1] = "#\toption enabled '1'"
    end
  end
  return lines
end

return M
