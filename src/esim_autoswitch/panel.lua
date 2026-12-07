-- The admin page's backend: the three RPC methods, without the router's RPC plumbing (rpc/esim_autoswitch.lua).
-- Pure apart from the injected primitives; runs under Lua 5.1 and LuaJIT.
-- p: the primitives of app.lua (read_file, write_file, rename, remove, json, now, date, new_cursor). run is never
--   called: get_status reads files only (the config, the state copies, the event log), so it never blocks nginx
--   on the eSIM service or a shell command.
-- get_status(p, params) -> status. set_config(p, params) / set_usage(p, params) -> {ok = true} |
--   {ok = false, errors = {...}}. A field that has no value is left out (JSON has no null here: the router's RPC
--   layer rejects a null in the request, so the page never sends one back).
-- The card's profile list and whether the service runs come from the daemon's live state copy (card.lua).

local app = require("esim_autoswitch.app")
local daemon = require("esim_autoswitch.daemon")
local state_mod = require("esim_autoswitch.state")
local card = require("esim_autoswitch.card")
local util = require("esim_autoswitch.util")
local view = require("esim_autoswitch.view")
local input = require("esim_autoswitch.panel_input")
local store = require("esim_autoswitch.io.store")

local M = {}

M.EVENTS = 20

local function fail(errors)
  return { ok = false, errors = errors }
end

local function signal(e)
  local s = e.signal
  if type(s) ~= "table" or type(s.at) ~= "number" then
    return nil
  end
  return { rat = type(s.rat) == "string" and s.rat or nil, rsrp = type(s.rsrp) == "number" and s.rsrp or nil,
    at = s.at }
end

local function bytes(n)
  return state_mod.is_bytes(n) and n or 0
end

-- One configured profile as the page shows it. list: the card list or nil (then on_card is left out: unknown).
local function profile_row(p, e, s, list, now)
  local cooldown = type(e.cooldown_until) == "number" and now < e.cooldown_until and e.cooldown_until or nil
  local on_card = nil
  if list then
    on_card = card.find(list, p.iccid) ~= nil
  end
  return {
    iccid = p.iccid, name = card.name(p.iccid, p, list), config_name = p.name ~= p.iccid and p.name or nil,
    enabled = p.enabled, on_card = on_card, active = s.active_iccid == p.iccid,
    total_bytes = bytes(e.total), total_limit_bytes = p.total_bytes,
    roaming_bytes = bytes(e.roaming), roaming_limit_bytes = p.roaming_bytes,
    next_reset = view.next_reset(p, e), config_next_reset = p.next_reset, ["repeat"] = p.repeat_rule,
    home_mcc = p.home_mcc, cooldown_until = cooldown, signal = signal(e),
  }
end

local function switch_of(s)
  local sw = s.switch
  if type(sw) ~= "table" then
    return nil
  end
  return { from = sw.from, to = sw.to, started_at = sw.started_at }
end

function M.get_status(p)
  local a = app.adapters(p)
  local cfg, errors, unreadable = app.config(a)
  local paths = daemon.paths(cfg)
  local live = a.store.load({ paths.live })
  local loaded = a.store.load({ paths.live, paths.flash })
  local s = state_mod.normalize(loaded and card.strip(loaded))
  local now = p.now()
  local list = card.known(live, now, cfg.tick_s)
  local enabled = nil -- unknown when the file cannot be read: the running daemon keeps its last good config
  if not unreadable then
    enabled = cfg.enabled
  end
  local profiles = {}
  for i, cp in ipairs(cfg.profiles) do
    local e = type(s.profiles[cp.iccid]) == "table" and s.profiles[cp.iccid] or {}
    profiles[i] = profile_row(cp, e, s, list, now)
  end
  return {
    enabled = enabled, config_unreadable = unreadable,
    service_running = card.running(live, now, cfg.tick_s), has_state = loaded ~= nil, card_known = list ~= nil,
    config_errors = errors, alerts = s.alerts, active_iccid = s.active_iccid, switch = switch_of(s),
    roaming = s.roaming == true, profiles = profiles, unconfigured = card.unconfigured(cfg, list),
    events = a.new_eventlog(paths.events).tail(M.EVENTS),
    adjust_pending = p.read_file(paths.adjust) ~= nil,
    margin_pct = cfg.margin_pct, now = now, today = p.date("%Y-%m-%d", now),
  }
end

-- set_config: panel_config.lua (saves only what was sent).
M.set_config = require("esim_autoswitch.panel_config").set_config

-- Writes the daemon's correction file (adjust.json); the daemon applies it on its next tick. One correction waits
-- at a time: a second one is refused until the first is applied, so none is lost.
function M.set_usage(p, params)
  local u, errors = input.usage(params)
  if not u then
    return fail(errors)
  end
  local a = app.adapters(p)
  local cfg = app.config(a)
  local path = daemon.paths(cfg).adjust
  if p.read_file(path) ~= nil then
    return fail({ "a usage correction is still waiting to be applied; try again in a minute" })
  end
  u.id = string.format("panel-%.0f-%s-%.0f-%.0f", p.now(), u.iccid:sub(-4), u.total_bytes, u.roaming_bytes or -1)
  local text = p.json.encode(u)
  if not text then
    return fail({ "the correction could not be encoded" })
  end
  local ok, werr = store.write_atomic(p, path, text)
  if not ok then
    return fail({ "the correction could not be saved: " .. util.mask(tostring(werr)) })
  end
  return { ok = true }
end

return M
