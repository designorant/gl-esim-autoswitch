-- The card's profile list as the daemon last read it, kept in the live state copy only, and the names shown for
-- profiles. Pure: reads only its arguments. Shared by the daemon, the CLI (status, log) and the admin page.
-- The daemon adds {card = {{iccid, name, class, active}...}, card_at = <epoch of that reading>} to each live save.
-- A failed reading (the eSIM service is silent for a few seconds mid-switch) keeps the last good list and its
-- card_at. The flash copy never holds the list: strip() removes it before a state is reused or flushed.

local util = require("esim_autoswitch.util")

local M = {}

-- A list or state older than STALE ticks counts as unknown (card) or stopped (service).
M.STALE = 3

-- The card list from an eSIM reading ({active, profiles}), or nil. name: the nickname, else the provider name.
function M.rows(esim)
  if type(esim) ~= "table" or type(esim.profiles) ~= "table" then
    return nil
  end
  local out = {}
  for _, r in ipairs(esim.profiles) do
    if type(r) == "table" and type(r.iccid) == "string" then
      out[#out + 1] = { iccid = r.iccid, name = type(r.name) == "string" and r.name or nil,
        class = tonumber(r.class), active = r.active == true or (esim.active ~= nil and r.iccid == esim.active) }
    end
  end
  return out
end

-- A shallow copy of state with the card list and its time added (when known).
function M.attach(state, list, at)
  local s = {}
  for k, v in pairs(state or {}) do
    s[k] = v
  end
  s.card, s.card_at = list, list and at or nil
  return s
end

-- A shallow copy of state without the card list: what may go to flash or back into the engine.
function M.strip(state)
  return M.attach(state, nil)
end

local function fresh(at, now, tick_s)
  return type(at) == "number" and type(now) == "number" and math.abs(now - at) <= M.STALE * (tick_s or 30)
end

-- The live copy's card list when it is at most STALE ticks old, else nil (unknown).
function M.known(live, now, tick_s)
  if type(live) ~= "table" or type(live.card) ~= "table" or not fresh(live.card_at, now, tick_s) then
    return nil
  end
  return live.card
end

-- Whether the daemon runs: it saves the live copy every tick, so one at most STALE ticks old means yes.
function M.running(live, now, tick_s)
  return type(live) == "table" and fresh(live.saved_at, now, tick_s)
end

-- The card's row for iccid, or nil.
function M.find(list, iccid)
  for _, r in ipairs(list or {}) do
    if type(r) == "table" and r.iccid == iccid then
      return r
    end
  end
  return nil
end

-- The name shown for a profile: the card's current name (a rename in the stock eSIM page shows on the next
-- tick), else the config name (cfg_profile may be nil), else "..." and the ICCID's last 4 digits. Long digit runs
-- in a name are cut (util.display_name).
function M.name(iccid, cfg_profile, list)
  local row = M.find(list, iccid)
  if row and type(row.name) == "string" and row.name:find("%S") then
    return util.display_name(row.name)
  end
  if cfg_profile and type(cfg_profile.name) == "string" and cfg_profile.name ~= cfg_profile.iccid then
    return util.display_name(cfg_profile.name)
  end
  return "..." .. tostring(iccid):sub(-4)
end

-- name() for any ICCID under a config: the lookup events and the CLI use.
function M.namer(cfg, list)
  return function(iccid)
    return M.name(iccid, util.find_profile(cfg, iccid), list)
  end
end

-- kind(cfg, esim) -> kind, row: what the active profile is, from a fresh eSIM reading ({active?, profiles}; the
-- live card list passes as {profiles = list}). A stale or failed reading is the caller's nil: "unknown".
--   managed    exactly one active row, class 1 or 2, its ICCID in the config
--   unmanaged  exactly one active row, class 2, not in the config
--   seed       exactly one active row, class 1 (the card's setup profile), not in the config
--   none       a valid reading with no active row
--   unknown    anything else: no reading, an invalid list, two active rows, a class that is missing or not 1 or 2
-- row: the active row, when there is exactly one.
function M.kind(cfg, esim)
  local active = util.active_rows(esim)
  if active == nil or #active > 1 then
    return "unknown"
  end
  local row = active[1]
  if row == nil then
    return "none"
  end
  local class, configured = tonumber(row.class), util.find_profile(cfg or {}, row.iccid) ~= nil
  if class ~= 1 and class ~= 2 then
    return "unknown", row
  end
  if configured then
    return "managed", row
  end
  return class == 1 and "seed" or "unmanaged", row
end

-- Profiles on the card that the config does not list: {{iccid, name (util.display_name), is_seed}...}.
-- Operational (class 2) ones, and the card's setup profile (class 1, is_seed = true), which the owner may add to
-- use it as a data plan.
function M.unconfigured(cfg, list)
  local out = {}
  for _, r in ipairs(list or {}) do
    local class = tonumber(r.class)
    if (class == 1 or class == 2) and util.valid_iccid(r.iccid) and not util.find_profile(cfg, r.iccid) then
      out[#out + 1] = { iccid = r.iccid, name = util.display_name(r.name), is_seed = class == 1 or nil }
    end
  end
  return out
end

return M
