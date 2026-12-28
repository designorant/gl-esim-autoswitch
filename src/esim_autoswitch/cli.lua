-- The esim-autoswitchd command line. M.main(argv, p) -> exit code; p as in app.lua plus
-- acquire_lock() -> true | false[, err]: the single-instance lock, held until the process exits. Output goes to
-- p.print, errors to p.warn (stderr).
-- run, once (without --dry-run) and flush take the lock first: held by another process, they print
-- "esim-autoswitchd: already running" and exit 3; a lock that cannot be taken for another reason exits 1.
-- status, log, discover, rearm, version, once --dry-run and mqtt --print take no lock. mqtt and mqtt --remove take
-- the publisher's own lock, p.acquire_mqtt_lock() (mqtt_cli.lua), never this one.
-- status, once and log never print a full ICCID: status and once mask every line, log prints each event in plain
-- words, masked (view.event, event_text.lua). discover prints full ICCIDs, because the config needs them.

local app = require("esim_autoswitch.app")
local daemon = require("esim_autoswitch.daemon")
local view = require("esim_autoswitch.view")
local card = require("esim_autoswitch.card")
local dispatch = require("esim_autoswitch.dispatch")
local observe = require("esim_autoswitch.io.observe")

local M = {}

M.USAGE = {
  "Usage: esim-autoswitchd [command]",
  "  run               run the daemon (the default; the init script runs this)",
  "  once [--dry-run]  run one tick and print its actions as JSON lines. --dry-run writes nothing (no switch,",
  "                    state, event log or adjust.json change) and also prints the events it would log.",
  "                    Without --dry-run it exits 3 while the service runs.",
  "  flush             copy the live state to flash if it is newer (the init script runs this on stop)",
  "  status            usage per profile, alerts and any pending switch",
  "  discover          a config stanza for each profile on the card (prints full ICCIDs)",
  "  log [n]           the last n events, oldest first (default 20)",
  "  rearm             let the service leave the Seed Profile again after its one attempt (leave_seed)",
  "  rearm --attempt <id>  the same, only for that attempt (get_status's seed.attempt_id); prints one JSON line",
  "  mqtt              publish read-only status to an MQTT broker for Home Assistant, until stopped (the",
  "                    esim_autoswitch_mqtt init script runs this; settings: /etc/config/esim_autoswitch_mqtt)",
  "  mqtt --print      print both messages; sends and writes nothing",
  "  mqtt --remove     remove the device from Home Assistant; exits 3 while the publisher runs",
  "  version           the installed version",
}

local function usage(p, code)
  for _, line in ipairs(M.USAGE) do
    p.print(line)
  end
  return code
end

local function masked(p, lines)
  for _, line in ipairs(lines) do
    p.print(view.mask(line))
  end
end

-- nil when this process now holds the instance lock, else the exit code.
local function lock(p)
  local ok, err = p.acquire_lock()
  if ok then
    return nil
  end
  p.warn("esim-autoswitchd: " .. (err and tostring(err) or "already running"))
  return err and 1 or 3
end

local commands = {}

function commands.run(p, a, args)
  if args[1] ~= nil then
    return usage(p, 2)
  end
  local busy = lock(p)
  if busy then
    return busy
  end
  app.daemon(p, a, false).run()
  return 0
end

function commands.once(p, a, args)
  local dry = args[1] == "--dry-run"
  if (args[1] ~= nil and not dry) or args[2] ~= nil then
    return usage(p, 2)
  end
  local busy = not dry and lock(p)
  if busy then
    return busy
  end
  local d = app.daemon(p, a, dry)
  local c = d.step(d.start())
  local lines = {}
  for _, event in ipairs(c.dry_events or {}) do
    lines[#lines + 1] = p.json.encode({ type = "log", event = event }) or ""
  end
  for _, action in ipairs(c.actions or {}) do
    lines[#lines + 1] = p.json.encode(action) or ""
  end
  masked(p, lines)
  return 0
end

-- Copies the live state to flash when dispatch.newer says so: a greater saved_at (or no flash), or the same and
-- further along (a sent switch over a prepared one). Exit 1 on a write error.
function commands.flush(p, a, args)
  if args[1] ~= nil then
    return usage(p, 2)
  end
  local busy = lock(p)
  if busy then
    return busy
  end
  local paths = daemon.paths(app.config(a))
  local live, flash = a.store.load({ paths.live }), a.store.load({ paths.flash })
  if not dispatch.newer(live, flash) then
    return 0
  end
  local ok, err = a.store.save(paths.flash, card.strip(live)) -- the card list stays in the live copy
  if not ok then
    p.warn("esim-autoswitchd: flush: " .. tostring(err))
    return 1
  end
  return 0
end

function commands.status(p, a, args)
  if args[1] ~= nil then
    return usage(p, 2)
  end
  local cfg, errors, unreadable = app.config(a)
  local paths = daemon.paths(cfg)
  local state = a.store.load({ paths.live, paths.flash })
  local live = a.store.load({ paths.live })
  local list = card.known(live, p.now(), cfg.tick_s)
  local names = card.namer(cfg, list)
  state = state and card.strip(state)
  if state and not card.running(live, p.now(), cfg.tick_s) then
    state.network_mcc, state.network_reg = nil, nil -- a stopped daemon's last network is stale
  end
  local lines = view.status(cfg, state, p.now(), p.date, unreadable, names)
  local kind, row = card.kind(cfg, list and { profiles = list } or nil)
  if kind == "seed" then
    lines[#lines + 1] = view.seed_line(cfg, state, row.name, p.date, names, p.now(),
      observe.parse_uptime(p.read_file("/proc/uptime")), list)
  end
  masked(p, lines)
  for _, e in ipairs(errors) do
    p.print(view.mask("Config error: " .. e))
  end
  return 0
end

function commands.discover(p, a, args)
  if args[1] ~= nil then
    return usage(p, 2)
  end
  local status = a.esim.status()
  if status == nil then
    p.print("The eSIM service did not answer. Try again in a few seconds.")
    return 1
  end
  for _, line in ipairs(view.discover(status)) do
    p.print(line)
  end
  return 0
end

function commands.log(p, a, args)
  local n = 20
  if args[1] ~= nil then
    if args[2] ~= nil or not tostring(args[1]):match("^%d+$") or tonumber(args[1]) < 1 then
      return usage(p, 2)
    end
    n = tonumber(args[1])
  end
  local cfg = app.config(a)
  local paths = daemon.paths(cfg)
  local names = card.namer(cfg, card.known(a.store.load({ paths.live }), p.now(), cfg.tick_s))
  local events = a.new_eventlog(paths.events).tail(n)
  if #events == 0 then
    p.print("No events yet.")
  end
  for _, e in ipairs(events) do
    p.print(view.event(e, p.date, names))
  end
  return 0
end

-- Leaves a rearm request for the running service (rearm.lua). Exit 1 when refused. With --attempt <id> (the admin
-- page runs this) the answer is one JSON line, {ok} or {ok, errors}, on stdout.
function commands.rearm(p, a, args)
  local machine = args[1] == "--attempt"
  if (args[1] ~= nil and not (machine and args[2] ~= nil)) or args[3] ~= nil then
    return usage(p, 2)
  end
  local res = require("esim_autoswitch.rearm").request(p, a, args[2])
  if machine then
    p.print(p.json.encode(res) or '{"ok":false,"errors":["the answer could not be encoded"]}')
    return res.ok and 0 or 1
  end
  if not res.ok then
    p.warn("esim-autoswitchd: rearm: " .. table.concat(res.errors, "; "))
    return 1
  end
  p.print("Rearm requested: the service applies it on its next check (see `esim-autoswitchd log`).")
  return 0
end

function commands.mqtt(p, _, args)
  local mode = require("esim_autoswitch.mqtt_cli").mode(args)
  if mode == nil then
    return usage(p, 2)
  end
  return mode(p)
end

function commands.version(p, _, args)
  if args[1] ~= nil then
    return usage(p, 2)
  end
  p.print("esim-autoswitchd " .. require("esim_autoswitch.version"))
  return 0
end

function M.main(argv, p)
  argv = argv or {}
  local name = argv[1] or "run"
  if name == "help" or name == "-h" or name == "--help" then
    return usage(p, 0)
  end
  local cmd = commands[name]
  if cmd == nil then
    return usage(p, 2)
  end
  local args = {}
  for i = 2, #argv do
    args[#args + 1] = argv[i]
  end
  return cmd(p, app.adapters(p), args)
end

return M
