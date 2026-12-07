-- The admin page's backend: the three RPC methods, without the router's RPC plumbing (rpc/esim_autoswitch.lua).
-- Pure apart from the injected primitives; runs under Lua 5.1 and LuaJIT.
-- p: the primitives of app.lua (run, read_file, write_file, rename, remove, json, now, date, new_cursor) plus
--   service_running() -> true | false | nil.
-- get_status(p, params) -> status. set_config(p, params) / set_usage(p, params) -> {ok = true} |
--   {ok = false, errors = {...}}. A field that has no value is left out (JSON has no null here: the router's RPC
--   layer rejects a null in the request, so the page never sends one back).
-- The eSIM service is asked once per get_status and never told to enable, disable or delete anything.

local app = require("esim_autoswitch.app")
local daemon = require("esim_autoswitch.daemon")
local state_mod = require("esim_autoswitch.state")
local util = require("esim_autoswitch.util")
local view = require("esim_autoswitch.view")
local config = require("esim_autoswitch.config")
local input = require("esim_autoswitch.panel_input")
local store = require("esim_autoswitch.io.store")
local uciconf = require("esim_autoswitch.io.uciconf")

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

-- One configured profile as the page shows it. card: the eSIM reading or nil (then on_card is left out: unknown).
local function profile_row(p, e, s, card, now)
  local cooldown = type(e.cooldown_until) == "number" and now < e.cooldown_until and e.cooldown_until or nil
  local on_card = nil
  if card then
    on_card = util.find_row(card, p.iccid) ~= nil
  end
  return {
    iccid = p.iccid, name = p.name, enabled = p.enabled, on_card = on_card, active = s.active_iccid == p.iccid,
    total_bytes = bytes(e.total), total_limit_bytes = p.total_bytes,
    roaming_bytes = bytes(e.roaming), roaming_limit_bytes = p.roaming_bytes,
    next_reset = view.next_reset(p, e), config_next_reset = p.next_reset, ["repeat"] = p.repeat_rule,
    home_mcc = p.home_mcc, cooldown_until = cooldown, signal = signal(e),
  }
end

-- Class 2 (operational) profiles on the card that the config does not list.
local function unconfigured(cfg, card)
  local out = {}
  for _, r in ipairs(card and card.profiles or {}) do
    if tonumber(r.class) == 2 and util.valid_iccid(r.iccid) and not util.find_profile(cfg, r.iccid) then
      out[#out + 1] = { iccid = r.iccid, name = type(r.name) == "string" and r.name or nil }
    end
  end
  return out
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
  local loaded = a.store.load({ paths.live, paths.flash })
  local s = state_mod.normalize(loaded)
  local card = a.esim.status()
  local now = p.now()
  local enabled = nil -- unknown when the file cannot be read: the running daemon keeps its last good config
  if not unreadable then
    enabled = cfg.enabled
  end
  local profiles = {}
  for i, cp in ipairs(cfg.profiles) do
    local e = type(s.profiles[cp.iccid]) == "table" and s.profiles[cp.iccid] or {}
    profiles[i] = profile_row(cp, e, s, card, now)
  end
  return {
    enabled = enabled, config_unreadable = unreadable,
    service_running = p.service_running(), has_state = loaded ~= nil, card_read = card ~= nil,
    config_errors = errors, alerts = s.alerts, active_iccid = s.active_iccid, switch = switch_of(s),
    roaming = s.roaming == true, profiles = profiles, unconfigured = unconfigured(cfg, card),
    events = a.new_eventlog(paths.events).tail(M.EVENTS),
    adjust_pending = p.read_file(paths.adjust) ~= nil,
    margin_pct = cfg.margin_pct, now = now, today = p.date("%Y-%m-%d", now),
  }
end

-- The `main` section's name (found by type, not by name), or nil.
local function main_name(all)
  local found
  for name, sec in pairs(all) do
    if type(sec) == "table" and sec[".type"] == "main" then
      local idx = tonumber(sec[".index"]) or math.huge
      if found == nil or idx < found.idx then
        found = { name = name, idx = idx }
      end
    end
  end
  return found and found.name
end

-- Replaces every `profile` section and main.enabled, then commits. Anything else in the file stays.
local function write_uci(cursor, main, new)
  local pkg = uciconf.PACKAGE
  local all = cursor:get_all(pkg)
  for name, sec in pairs(all) do
    if type(sec) == "table" and sec[".type"] == "profile" then
      if not cursor:delete(pkg, name) then
        return false
      end
    end
  end
  if not cursor:set(pkg, main, "enabled", new.enabled and "1" or "0") then
    return false
  end
  local order = { "iccid", "name", "enabled", "total_gb", "roaming_gb", "home_mcc", "next_reset", "repeat" }
  for _, rp in ipairs(new.profiles) do
    local sec = cursor:add(pkg, "profile")
    if not sec then
      return false
    end
    for _, key in ipairs(order) do
      if rp[key] ~= nil and not cursor:set(pkg, sec, key, rp[key]) then
        return false
      end
    end
  end
  return cursor:commit(pkg) and true or false
end

-- Refusals for a list that would drop a configured profile: the page never deletes one (only the config file
-- does). current: the stored profile option tables; new: the checked request's profiles.
local function dropped(current, new)
  local sent, errors = {}, {}
  for _, rp in ipairs(new) do
    sent[rp.iccid] = true
  end
  if #new == 0 and #current > 0 then
    errors[1] = "the profile list is empty, but the config has " .. #current .. " profiles"
  end
  for _, rp in ipairs(current) do
    if util.valid_iccid(rp.iccid) and not sent[rp.iccid] then
      errors[#errors + 1] = "missing profile ..." .. rp.iccid:sub(-4)
    end
  end
  return errors
end

function M.set_config(p, params)
  local new, errors = input.config(params)
  if not new then
    return fail(errors)
  end
  local a = app.adapters(p)
  local raw, err = a.uciconf.load()
  if err ~= nil then
    return fail({ "the config cannot be read, so it was not changed: " .. util.mask(err) })
  end
  local gone = dropped(raw.profiles, new.profiles)
  if #gone > 0 then
    return fail(gone)
  end
  raw.main.enabled = new.enabled and "1" or "0"
  raw.profiles = new.profiles
  local _, check = config.validate(raw)
  if #check > 0 then
    return fail(check)
  end
  local cursor = p.new_cursor()
  local ok, all = pcall(cursor.get_all, cursor, uciconf.PACKAGE)
  local main = ok and type(all) == "table" and main_name(all) or nil
  if not main then
    return fail({ "the config has no main section, so it was not changed" })
  end
  local wrote, werr = pcall(write_uci, cursor, main, new)
  if not wrote or not werr then
    pcall(cursor.revert, cursor, uciconf.PACKAGE)
    return fail({ "the config could not be saved" .. (wrote and "" or ": " .. util.mask(tostring(werr))) })
  end
  return { ok = true }
end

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
