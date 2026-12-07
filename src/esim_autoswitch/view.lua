-- Text for the CLI: the status table, event lines and discover stanzas. Pure: time formatting comes in as
-- date(format, epoch) (os.date). Numbers are formatted with %.0f and %.2f, never %d: the router's Lua 5.1 raises on
-- %d above 2^31 or for a fraction.

local util = require("esim_autoswitch.util")

local M = {}

local ALERTS = { "exhausted", "fuse", "stock_cap", "unmanaged", "no_interface" }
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

local function row(p, e, state, now, name)
  local flags = {}
  if state.active_iccid == p.iccid then
    flags[#flags + 1] = "active"
  end
  if type(e.cooldown_until) == "number" and now < e.cooldown_until then
    flags[#flags + 1] = "cooldown"
  end
  if not p.enabled then
    flags[#flags + 1] = "disabled"
  end
  -- Masked before padding: a cut ICCID used as a name would be too short for the caller's mask.
  return pad(M.mask(name), 16) .. "  " .. pad("..." .. p.iccid:sub(-4), 7) .. "  "
    .. pad(used_of(e.total, p.total_bytes), 20) .. "  " .. pad(used_of(e.roaming, p.roaming_bytes), 20) .. "  "
    .. pad(M.next_reset(p, e) or "-", 10) .. "  " .. (#flags > 0 and table.concat(flags, ",") or "-")
end

-- status(cfg, state, now, date, unreadable, name_of) -> lines. state may be nil (nothing saved yet). Callers mask
-- the lines. unreadable: the config file could not be read, so cfg is only the defaults and the running service may
-- differ from it: the switching line is left out. name_of(iccid) -> the name shown (card.namer); default: the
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
  end
  if type(state) ~= "table" then
    add("No state yet: the daemon has not saved one.")
    state = {}
  else
    add("State saved: " .. when(date, state.saved_at))
  end
  local profiles = type(state.profiles) == "table" and state.profiles or {}
  add(pad("Profile", 16) .. "  " .. pad("ICCID", 7) .. "  " .. pad("Used / limit GB", 20) .. "  "
    .. pad("Roaming / cap GB", 20) .. "  " .. pad("Next reset", 10) .. "  Flags")
  for _, p in ipairs(cfg.profiles or {}) do
    add(row(p, type(profiles[p.iccid]) == "table" and profiles[p.iccid] or {}, state, now, name_of(p.iccid)))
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
  local sw = state.switch
  if type(sw) == "table" then
    add("Pending switch: " .. tostring(sw.from) .. " -> " .. tostring(sw.to) .. ", started " .. when(date, sw.started_at))
  end
  return lines
end

local function value(v)
  if type(v) == "number" then
    if v == math.floor(v) then
      return string.format("%.0f", v)
    end
    return string.format("%.14g", v)
  end
  if type(v) == "table" then
    return "{...}"
  end
  return tostring(v)
end

-- The event fields that hold a byte count: printed as GB.
local BYTES = { total = true, roaming = true }
-- The event fields that hold an ICCID: printed as the profile's name when a name_of is given.
local ICCIDS = { iccid = true, from = true, to = true }

-- One event field as "key=value". Text (names, ICCIDs, messages) is masked; numbers are not, so a byte count
-- stays readable (GB with two decimals) and a timestamp stays whole.
local function field(k, v, name_of)
  if BYTES[k] and type(v) == "number" then
    return k .. "=" .. gb(v) .. " GB"
  end
  if ICCIDS[k] and name_of and type(v) == "string" then
    return k .. "=" .. M.mask(name_of(v))
  end
  return M.mask(k) .. "=" .. (type(v) == "number" and value(v) or M.mask(value(v)))
end

-- One event as "YYYY-MM-DD HH:MM:SS  kind  key=value ...", keys sorted. Already masked: no run of 12 or more
-- digits in any text field. name_of (optional, card.namer) turns ICCID fields into profile names.
function M.event(e, date, name_of)
  local keys = {}
  for k in pairs(e) do
    if k ~= "at" and k ~= "kind" then
      keys[#keys + 1] = tostring(k)
    end
  end
  table.sort(keys)
  local parts = { when(date, e.at), M.mask(tostring(e.kind)) }
  for _, k in ipairs(keys) do
    parts[#parts + 1] = field(k, e[k], name_of)
  end
  return table.concat(parts, "  ")
end

-- A name safe inside UCI single quotes.
local function safe_name(s)
  s = type(s) == "string" and s:gsub("[^%w %._%-]", "") or ""
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- discover(status) -> lines: a `config profile` stanza for every class-2 profile, in card order, full ICCIDs.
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
  return lines
end

return M
