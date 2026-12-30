-- The admin page's backend: the RPC methods, without the router's RPC plumbing (rpc/esim_autoswitch.lua).
-- Pure apart from the injected primitives; runs under Lua 5.1 and LuaJIT.
-- p: the primitives of app.lua (read_file, write_file, rename, remove, json, now, date, new_cursor) plus run_cli
--   (rearm_seed only). run is never called: get_status reads files only (the config, the state copies, the event
--   log, /proc/uptime), so it never blocks nginx on the eSIM service or a shell command. rearm_seed runs one fixed
--   command (rearm.ask), so the page needs no nixio.
-- get_status(p, params) -> status. set_config(p, params) / set_usage(p, params) / rearm_seed(p, params) ->
--   {ok = true} | {ok = false, errors = {...}}. A field that has no value is left out (JSON has no null here: the router's RPC
--   layer rejects a null in the request, so the page never sends one back).
-- roaming_known: whether the daemon has a roaming decision for the active profile (engine.lua's flag, the one it books
--   by). false: none yet, and roaming is then false only because the page needs a value.
-- The card's profile list and whether the service runs come from the daemon's live state copy (card.lua).

local app = require("esim_autoswitch.app")
local daemon = require("esim_autoswitch.daemon")
local state_mod = require("esim_autoswitch.state")
local card = require("esim_autoswitch.card")
local util = require("esim_autoswitch.util")
local rows = require("esim_autoswitch.panel_rows")
local event_text = require("esim_autoswitch.event_text")
local input = require("esim_autoswitch.panel_input")
local store = require("esim_autoswitch.io.store")
local countries = require("esim_autoswitch.countries")
local seed = require("esim_autoswitch.seed")
local latch = require("esim_autoswitch.latch")
local countdown = require("esim_autoswitch.countdown")
local observe = require("esim_autoswitch.io.observe")

local M = {}

M.EVENTS = 20

local function fail(errors)
  return { ok = false, errors = errors }
end

-- The events newest first, each with its plain-words text (event_text.lua) beside the logged fields.
local function events(list, name_of)
  local out = {}
  for i = #list, 1, -1 do
    local e = util.deep_copy(list[i])
    e.label = util.display_name(e.label) -- one logged before labels were cut
    e.text = event_text.text(e, name_of)
    out[#out + 1] = e
  end
  return out
end

-- The words of every alert that is on, by name.
local function alert_text(s)
  local out = {}
  for name, on in pairs(s.alerts) do
    out[name] = on and event_text.alert(name, s.exhausted_by) or nil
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

-- The setup-profile rule (seed.lua) for the page. attempt_id: the latch's (rearm_seed sends it back).
-- outage_minutes: the minutes the rule waits (seed.minutes). The countdown only while the service runs and is not
-- stopping (no stop flag), switching and leave_seed are both on (seed.on) and the fresh card list's active row is
-- the setup profile the timer runs for: dead_since, and with the
-- countdown target (countdown.of: the latch clear and a target the daemon's pick would accept now), switch_at
-- (with mono_now from /proc/uptime; left out without it) and the target by name and the last 4 digits of its ICCID.
local function seed_of(cfg, s, list, live, kind, active_row, now, mono_now)
  local sd = s.seed
  local used = latch.used(sd)
  local out = { leave_seed = cfg.leave_seed == true, recovery_used = used,
    attempt_id = used and sd.recovery_used.attempt_id or nil, outage_minutes = seed.minutes(cfg) }
  if not (live and seed.on(cfg) and sd.dead_since ~= nil and kind == "seed" and active_row
    and active_row.iccid == sd.iccid) then
    return out
  end
  out.dead_since = sd.dead_since
  local target, switch_at = countdown.of(cfg, s, list, now, mono_now)
  if target then
    out.target_iccid_tail, out.target_name, out.switch_at = target:sub(-4), card.namer(cfg, list)(target), switch_at
  end
  return out
end

function M.get_status(p)
  local a = app.adapters(p)
  local cfg, errors, unreadable = app.config(a)
  local paths = daemon.paths(cfg)
  local live = a.store.load({ paths.live })
  local loaded = a.store.load({ paths.live, paths.flash })
  local s = state_mod.normalize(loaded and card.strip(loaded))
  local now = p.now()
  local saved_at = loaded and loaded.saved_at -- store.load only returns a copy with a finite saved_at
  local list = card.known(live, now, cfg.tick_s)
  local running = card.running(live, now, cfg.tick_s)
  local network = running and s.network_mcc or nil -- a stopped daemon's last network is stale
  local enabled, save_roaming = nil, nil -- unknown when the file cannot be read: the daemon keeps its last good config
  if not unreadable then
    enabled, save_roaming = cfg.enabled, cfg.save_roaming
  end
  -- What the active profile is (card.kind), from the fresh card list only: unknown without one.
  local kind, active_row = card.kind(cfg, list and { profiles = list } or nil)
  local profiles = {}
  for i, cp in ipairs(cfg.profiles) do
    local e = type(s.profiles[cp.iccid]) == "table" and s.profiles[cp.iccid] or {}
    profiles[i] = rows.row(cfg, cp, e, s, list, now)
    local r = card.find(list, cp.iccid)
    profiles[i].is_seed = r ~= nil and tonumber(r.class) == 1 -- the card's setup profile, used as a plan
  end
  return {
    enabled = enabled, save_roaming = save_roaming, config_unreadable = unreadable,
    service_running = running, network_mcc = network, network_country = countries.by_mcc(network),
    has_state = loaded ~= nil,
    state_saved_at = saved_at, state_age_s = saved_at and math.max(0, now - saved_at), card_known = list ~= nil,
    config_errors = errors, alerts = s.alerts, alert_text = alert_text(s), active_iccid = s.active_iccid,
    switch = switch_of(s),
    roaming = s.roaming == true, roaming_known = type(s.roaming) == "boolean", profiles = profiles, tick_s = cfg.tick_s,
    active_name = s.active_iccid and card.namer(cfg, list)(s.active_iccid) or nil,
    active_kind = kind, active_label = active_row and util.display_name(active_row.name) or nil,
    seed = seed_of(cfg, s, list, running and p.read_file(paths.stop) == nil, kind, active_row, now,
      observe.parse_uptime(p.read_file("/proc/uptime"))),
    unconfigured = card.unconfigured(cfg, list),
    events = events(a.new_eventlog(paths.events).tail(M.EVENTS), card.namer(cfg, list)),
    adjust_pending = p.read_file(paths.adjust) ~= nil,
    margin_pct = cfg.margin_pct, now = now, today = p.date("%Y-%m-%d", now),
    version = require("esim_autoswitch.version"),
  }
end

-- set_config: panel_config.lua (saves only what was sent).
M.set_config = require("esim_autoswitch.panel_config").set_config

-- Writes the daemon's correction file (adjust.json); the daemon applies it on its next tick. One correction waits
-- at a time: a second one is refused until the first is applied, so none is lost. A counter the request left out
-- is left out of the file too: the daemon keeps it exactly as counted when it applies the correction.
function M.set_usage(p, params)
  local u, errors = input.usage(params)
  if not u then
    return fail(errors)
  end
  local a = app.adapters(p)
  local cfg = app.config(a)
  local paths = daemon.paths(cfg)
  local path = paths.adjust
  if p.read_file(path) ~= nil then
    return fail({ "a usage correction is still waiting to be applied; try again in a minute" })
  end
  if u.total_bytes == nil then
    local s = state_mod.normalize(a.store.load({ paths.live, paths.flash }))
    local e = s.profiles[u.iccid]
    local counted = type(e) == "table" and state_mod.is_bytes(e.total) and e.total or 0
    if u.roaming_bytes > counted then
      return fail({ string.format("used while roaming cannot be more than used total (%.3f GB)", counted / 1e9) })
    end
  end
  u.id = string.format("panel-%.0f-%s-%.0f-%.0f", p.now(), u.iccid:sub(-4), u.total_bytes or -1,
    u.roaming_bytes or -1)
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

-- Asks the daemon to rearm setup-profile recovery for params.attempt_id, through the CLI (rearm.ask).
function M.rearm_seed(p, params)
  return require("esim_autoswitch.rearm").ask(p, params)
end

return M
