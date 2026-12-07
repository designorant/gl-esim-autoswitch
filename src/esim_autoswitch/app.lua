-- Builds the adapters and the daemon from primitive dependencies. No logic beyond wiring.
-- p: {run (exec.run), read_file, write_file, rename, remove, sync_dir (io/nixfile.lua; the store's durable save
--     needs it), json (cjson.safe-like), now, date (os.date),
--     new_cursor (uci.cursor), sleep(seconds), warn(line), print(line), mtime(path) (io/nixfile.lua; the
--     observation's rearm request), random_id and link (rearm.lua's writer), run_cli (rearm.ask, the admin page)}

local config = require("esim_autoswitch.config")
local util = require("esim_autoswitch.util")
local daemon = require("esim_autoswitch.daemon")
local netdev = require("esim_autoswitch.io.netdev")
local modem = require("esim_autoswitch.io.modem")
local esim = require("esim_autoswitch.io.esim")
local uciconf = require("esim_autoswitch.io.uciconf")
local observe = require("esim_autoswitch.io.observe")
local probe = require("esim_autoswitch.io.probe")
local store = require("esim_autoswitch.io.store")
local eventlog = require("esim_autoswitch.io.eventlog")

local M = {}

function M.adapters(p)
  local a = {}
  local files = { read_file = p.read_file, write_file = p.write_file, rename = p.rename, remove = p.remove,
    json = p.json }
  a.netdev = netdev.new({ read_file = p.read_file, run = p.run })
  a.modem = modem.new({ run = p.run })
  a.esim = esim.new({ run = p.run, json = p.json })
  a.uciconf = uciconf.new({ new_cursor = p.new_cursor, run = p.run })
  a.probe = probe.new({ run = p.run })
  a.observe = observe.new({ netdev = a.netdev, modem = a.modem, esim = a.esim, uciconf = a.uciconf,
    probe = a.probe, read_file = p.read_file, json = p.json, now = p.now, date = p.date, mtime = p.mtime,
    uptime = function()
      return observe.parse_uptime(p.read_file("/proc/uptime"))
    end })
  a.store = store.new({ read_file = p.read_file, write_file = p.write_file, rename = p.rename,
    remove = p.remove, sync_dir = p.sync_dir, json = p.json, now = p.now })
  function a.new_eventlog(path)
    local d = { path = path }
    for k, v in pairs(files) do
      d[k] = v
    end
    return eventlog.new(d)
  end
  return a
end

-- The validated config, its errors and whether the file was unreadable (then the defaults with switching off, and
-- the reason). A running daemon keeps its last good config in that case: callers must not report the defaults as
-- the live setting.
function M.config(a)
  local raw, err = a.uciconf.load()
  if err ~= nil then
    return config.unreadable(), { util.mask(err) }, true
  end
  local cfg, errors = config.validate(raw)
  return cfg, errors, false
end

function M.daemon(p, a, dry_run)
  return daemon.new({
    uciconf = a.uciconf, observe = a.observe, store = a.store, esim = a.esim, new_eventlog = a.new_eventlog,
    remove = p.remove, now = p.now, sleep = p.sleep, warn = p.warn, dry_run = dry_run,
    list_dir = p.list, file_mtime = p.mtime,
    should_stop = function(cfg)
      return p.read_file(daemon.paths(cfg).stop) ~= nil
    end,
  })
end

return M
