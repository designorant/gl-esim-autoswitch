-- The CLI's `mqtt` commands. mode(args) -> fn(p) -> exit code | nil for arguments it does not know. p: cli.lua's
-- primitives plus acquire_mqtt_lock() -> true | false[, err], the publisher's own instance lock, and write_private,
-- read_strict and lstat (io/nixfile.lua).
--   mqtt            publishes until it is stopped (mqtt_loop.lua).
--   mqtt --print    prints each message as "<topic> <JSON>"; sends nothing, writes nothing, takes no lock.
--                   Works while `enabled` is 0, to look before turning it on. Devices: the saved ones only.
--   mqtt --remove   clears the retained discovery message, so Home Assistant deletes the device, and forgets the
--                   components; the entity keys and the device count are kept. Works while `enabled` is 0. A publisher that was stopped can
--                   leave a mosquitto_pub behind, and its late message would bring the device back: so this waits
--                   up to WAIT_S until none is left, and fails when one still is.
-- Exit codes: 0 done, 1 failed (settings not valid, a send or a write failed), 3 the lock is held elsewhere.

local device_pass = require("esim_autoswitch.mqtt_device_pass")
local discovery = require("esim_autoswitch.mqtt_discovery")
local loop = require("esim_autoswitch.mqtt_loop")
local mqtt = require("esim_autoswitch.io.mqtt")
local mqtt_config = require("esim_autoswitch.mqtt_config")
local mqtt_devices = require("esim_autoswitch.mqtt_devices")
local mqtt_memory = require("esim_autoswitch.mqtt_memory")
local observe = require("esim_autoswitch.io.observe")
local util = require("esim_autoswitch.util")

local M = {}

M.WAIT_S = mqtt.TIMEOUT_S + 2 -- a send is killed after TIMEOUT_S

local function warn(p, line)
  p.warn("esim-autoswitchd: mqtt: " .. util.mask(line))
end

-- nil when this process now holds the publisher's lock, else the exit code.
local function lock(p)
  local ok, err = p.acquire_mqtt_lock()
  if ok then
    return nil
  end
  warn(p, err and tostring(err)
    or "already running; stop it first: /etc/init.d/esim_autoswitch_mqtt stop")
  return err and 1 or 3
end

local function memory(p)
  return mqtt_memory.new({ read_file = p.read_file, write_file = p.write_private, rename = p.rename, remove = p.remove,
    sync_dir = p.sync_dir, json = p.json, path = mqtt_memory.PATH })
end

-- The valid settings, or nil after printing what is wrong with them.
local function settings(p)
  local cfg, errors = mqtt_config.load(p.new_cursor)
  for _, e in ipairs(errors) do
    warn(p, e)
  end
  return #errors == 0 and cfg or nil
end

local function run(p)
  local busy = lock(p)
  if busy then
    return busy
  end
  loop.new({
    load_config = function() return mqtt_config.load(p.new_cursor) end,
    snapshot = function() return loop.snapshot(p) end,
    send = mqtt.new(p).send, memory = memory(p), devices = device_pass.new(p), json = p.json,
    version = require("esim_autoswitch.version"),
    uptime = function() return observe.parse_uptime(p.read_file("/proc/uptime")) end,
    sleep = p.sleep, warn = p.warn,
  }).run()
end

-- What the saved devices add to the messages, or nil when their file cannot be read.
local function saved_devices(p, cfg)
  local ok, part = pcall(function()
    local saved = device_pass.load(p)
    return saved and loop.device_part(cfg, saved)
  end)
  return ok and part or nil
end

local function show(p)
  local cfg = settings(p)
  if cfg == nil then
    return 1
  end
  local remembered = memory(p).load()
  local components = remembered.components
  local part = cfg.device_usage and saved_devices(p, cfg) or nil
  if cfg.device_usage and part == nil then
    local ok, rest = pcall(discovery.without_devices, components) -- the publisher would not remove them either
    components = ok and rest or nil
    warn(p, "the devices " .. (ok and "" or "and the discovery message ") .. "are not shown: cannot read "
      .. mqtt_devices.PATH)
  end
  local status, last_switch = loop.snapshot(p)
  local plan = loop.plan(cfg, remembered, status, last_switch, require("esim_autoswitch.version"), part)
  local messages = { { discovery.state_topic(cfg), plan.state } }
  if plan.discovery and components then
    table.insert(messages, 1, { discovery.topic(cfg), discovery.with_removed(plan.discovery, components) })
  elseif not plan.discovery then
    warn(p, "no discovery message while the switcher's settings cannot be read")
  end
  for _, m in ipairs(messages) do
    local text = p.json.encode(m[2])
    if not text then
      warn(p, "a message could not be encoded")
      return 1
    end
    p.print(m[1] .. " " .. text)
  end
  return 0
end

-- Waits until no sender of ours is left. true | false, err.
local function settled(p, adapter)
  local unsure
  for waited = 0, M.WAIT_S do
    local sending, err = adapter.sending()
    unsure = err
    if sending == nil then
      return false, "cannot tell whether a message is still being sent: " .. tostring(err)
    elseif not sending then
      return true
    elseif waited < M.WAIT_S then
      p.sleep(1)
    end
  end
  return false, (unsure and unsure .. ": an earlier message may still be on its way"
    or "an earlier message is still being sent") .. ": try again"
end

local function remove(p)
  local busy = lock(p)
  if busy then
    return busy
  end
  local cfg = settings(p)
  if cfg == nil then
    return 1
  end
  local adapter = mqtt.new(p)
  local ok, err = settled(p, adapter)
  if ok then
    ok, err = adapter.send(cfg, discovery.topic(cfg), nil, { retain = true, qos = 1 })
  end
  local file = memory(p)
  local remembered = file.load()
  if ok and next(remembered.components) ~= nil then
    ok, err = file.save({ keys = remembered.keys, components = {} })
  end
  if not ok then
    warn(p, tostring(err))
    return 1
  end
  p.print("Removed from Home Assistant.")
  return 0
end

function M.mode(args)
  if args[2] ~= nil then
    return nil
  elseif args[1] == nil then
    return run
  end
  return ({ ["--print"] = show, ["--remove"] = remove })[args[1]]
end

return M
