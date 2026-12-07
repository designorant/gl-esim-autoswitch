-- The esim-autoswitchd command line. M.main(argv, p) -> exit code; p as in app.lua. All output goes to p.print.
-- status and log never print a full ICCID (view.mask on every line); discover does, because the config needs them.

local app = require("esim_autoswitch.app")
local daemon = require("esim_autoswitch.daemon")
local view = require("esim_autoswitch.view")

local M = {}

M.USAGE = {
  "Usage: esim-autoswitchd [command]",
  "  run               run the daemon (the default; the init script runs this)",
  "  once [--dry-run]  run one tick and print its actions as JSON lines; --dry-run sends no switch and saves",
  "                    no state, but its events go to the event log. Without --dry-run, stop the service first.",
  "  status            usage per profile, alerts and any pending switch",
  "  discover          a config stanza for each profile on the card (prints full ICCIDs)",
  "  log [n]           the last n events, oldest first (default 20)",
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

local commands = {}

function commands.run(p, a, args)
  if args[1] ~= nil then
    return usage(p, 2)
  end
  app.daemon(p, a, false).run()
  return 0
end

function commands.once(p, a, args)
  local dry = args[1] == "--dry-run"
  if (args[1] ~= nil and not dry) or args[2] ~= nil then
    return usage(p, 2)
  end
  local d = app.daemon(p, a, dry)
  local c = d.step(d.start())
  for _, action in ipairs(c.actions or {}) do
    p.print(p.json.encode(action) or "")
  end
  return 0
end

function commands.status(p, a, args)
  if args[1] ~= nil then
    return usage(p, 2)
  end
  local cfg, errors = app.config(a)
  local paths = daemon.paths(cfg)
  local state = a.store.load({ paths.live, paths.flash })
  masked(p, view.status(cfg, state, p.now(), p.date))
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
  local events = a.new_eventlog(daemon.paths(cfg).events).tail(n)
  if #events == 0 then
    p.print("No events yet.")
  end
  for _, e in ipairs(events) do
    p.print(view.mask(view.event(e, p.date)))
  end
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
