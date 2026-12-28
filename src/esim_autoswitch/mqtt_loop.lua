-- The MQTT publisher's loop: read-only status to Home Assistant, a discovery message when it is due, then the state.
-- M.new(deps) -> {start, step, run}
--   deps: load_config() -> cfg, errors (mqtt_config); snapshot() -> status, last_switch (M.snapshot);
--   send(cfg, topic, payload, opts) -> ok, err (io/mqtt); memory {load, save} (mqtt_memory); devices {step}
--   (mqtt_device_pass), used only while device_usage is on; json; version;
--   uptime() -> seconds since boot | nil; sleep(seconds); warn(line).
--   start() -> ctx           ctx is plain data: {memory, saved (the memory as the file holds it), sent (the last
--                            discovery that got through: {cfg, message, at}), trouble, interval_s, devices (the
--                            device count, nil while it is off)}.
--   step(ctx) -> ctx'        one pass; never raises and never changes the ctx it is given.
--   run()                    step, then sleep the rest of the interval, until the process is stopped.
-- A pass sends the discovery message at start, when it changed, when the broker or topic changed, and every
-- REPEAT_S; one that fails is due again on the next pass, and the state goes out all the same. With the switcher's
-- settings unreadable the last discovery stays: no component comes or goes and nothing is written.
-- A new entity key is on flash before Home Assistant hears of it: when it cannot be saved, that pass sends nothing
-- and the next one tries again. After a restart an unsaved key could go to another profile, with its history.
-- Off, or with settings that are not valid, it sends nothing and looks again after interval_s.
-- What is wrong (trouble) is logged when it starts, when it changes and when it ends, not on every pass.
-- The device count goes first and cannot hold up the rest: what is sent is its last saved state, whatever this
-- reading gave. A pass that sends nothing drops it, and the next one starts from the file: nobody watched the
-- connection in between. Turned off, its sensors leave the discovery message, and with_removed deletes them once.
-- M.plan(cfg, memory, status, last_switch, version, devices) -> {memory (with the keys it assigned), discovery (nil when the
--   settings are unreadable), state}. devices: a saved device count, or nil. Pure; `mqtt --print` shows it.
-- M.snapshot(p) -> status, last_switch   panel.get_status, and the newest switch_done of the whole event log in words.

local app = require("esim_autoswitch.app")
local card = require("esim_autoswitch.card")
local daemon = require("esim_autoswitch.daemon")
local discovery = require("esim_autoswitch.mqtt_discovery")
local event_text = require("esim_autoswitch.event_text")
local mqtt_devices = require("esim_autoswitch.mqtt_devices")
local mqtt_memory = require("esim_autoswitch.mqtt_memory")
local panel = require("esim_autoswitch.panel")
local payload = require("esim_autoswitch.mqtt_payload")
local util = require("esim_autoswitch.util")

local M = {}

M.REPEAT_S = 3600
M.OFF = "off (enabled is 0): nothing is sent"

function M.snapshot(p)
  local a = app.adapters(p)
  local cfg = app.config(a)
  local paths = daemon.paths(cfg)
  local events = a.new_eventlog(paths.events).tail()
  for i = #events, 1, -1 do
    if events[i].kind == "switch_done" then
      local names = card.namer(cfg, card.known(a.store.load({ paths.live }), p.now(), cfg.tick_s))
      return panel.get_status(p), event_text.text(events[i], names)
    end
  end
  return panel.get_status(p), nil
end

function M.plan(cfg, memory, status, last_switch, version, devices)
  local list = mqtt_devices.published(devices or {})
  local keys = mqtt_memory.assign(memory.keys, status.profiles)
  return {
    memory = { keys = keys, components = memory.components },
    discovery = not status.config_unreadable and discovery.build(cfg, version, status.profiles, keys, list) or nil,
    state = payload.build(status, keys, last_switch, list),
  }
end

local function shallow(t)
  local out = {}
  for k, v in pairs(t) do
    out[k] = v
  end
  return out
end

function M.new(deps)
  local obj = {}

  local function encoded(message)
    return assert(deps.json.encode(message), "a message could not be encoded")
  end

  -- Whether the discovery message must go out: never got through, another destination, changed, or an hour old.
  local function due(sent, cfg, message, now)
    if sent == nil or not discovery.same(sent.message, message) then
      return true
    end
    return sent.cfg.host ~= cfg.host or sent.cfg.port ~= cfg.port or discovery.topic(sent.cfg) ~= discovery.topic(cfg)
      or (now ~= nil and sent.at ~= nil and now - sent.at >= M.REPEAT_S)
  end

  -- Writes the memory file when it differs from what the file holds. Whether the file now holds c.memory.keys.
  local function persist(c, troubles)
    if discovery.same(c.memory, c.saved) then
      return true
    end
    local ok, err = deps.memory.save(c.memory)
    if ok then
      c.saved = c.memory
      return true
    end
    local trouble = "cannot save " .. mqtt_memory.PATH .. ": " .. tostring(err)
    if troubles[#troubles] ~= trouble then -- a pass can try twice
      troubles[#troubles + 1] = trouble
    end
    return discovery.same(c.memory.keys, c.saved.keys)
  end

  local function announce(c, cfg, message, troubles)
    local now = deps.uptime()
    if not due(c.sent, cfg, message, now) then
      return
    end
    local ok, err = deps.send(cfg, discovery.topic(cfg),
      encoded(discovery.with_removed(message, c.memory.components)), { retain = true, qos = 1 })
    if not ok then
      c.sent = nil
      troubles[#troubles + 1] = "discovery: " .. tostring(err)
      return
    end
    c.sent = { cfg = cfg, message = message, at = now }
    c.memory = { keys = c.memory.keys, components = discovery.platforms(message) }
    persist(c, troubles)
  end

  -- Logs what is wrong when it starts, when it changes and when it ends. Returns what was logged last.
  local function report(before, trouble, prefix, ended)
    trouble = trouble and util.mask(trouble) or nil
    if trouble ~= before then
      deps.warn("esim-autoswitchd: mqtt: " .. prefix .. (trouble or ended))
    end
    return trouble
  end

  -- The next device count after d (nil: from the file), its trouble logged.
  local function count(d)
    local out = deps.devices.step(d, deps.uptime())
    out.trouble = report(d and d.trouble, out.trouble, "devices: ", "counting again")
    if out.left_out and not (d and d.left_out) then
      deps.warn(string.format("esim-autoswitchd: mqtt: devices: only the first %d get a sensor, the others are left out",
        mqtt_devices.MAX_DEVICES))
    end
    return out
  end

  -- One pass over c, which it changes. Returns what is wrong, or nil.
  local function pass(c)
    local counted = c.devices
    c.devices = nil
    local cfg, errors = deps.load_config()
    c.interval_s = cfg.interval_s
    if #errors > 0 then
      return "nothing is sent: " .. table.concat(errors, "; ")
    elseif not cfg.enabled then
      return M.OFF
    end
    c.devices = cfg.device_usage and count(counted) or nil
    local status, last_switch = deps.snapshot()
    local plan = M.plan(cfg, c.memory, status, last_switch, deps.version, c.devices and c.devices.saved)
    local troubles = {}
    if plan.discovery then
      local before = c.memory
      c.memory = plan.memory
      if not persist(c, troubles) then
        c.memory = before
        return table.concat(troubles, "; ") .. "; nothing is sent while a new entity key is not saved"
      end
      announce(c, cfg, plan.discovery, troubles)
    end
    local ok, err = deps.send(cfg, discovery.state_topic(cfg), encoded(plan.state), { qos = 0 })
    if not ok then
      troubles[#troubles + 1] = "state: " .. tostring(err)
    end
    return #troubles > 0 and table.concat(troubles, "; ") or nil
  end

  function obj.start()
    local memory = deps.memory.load()
    return { memory = memory, saved = memory, interval_s = 60 }
  end

  function obj.step(ctx)
    local c = shallow(ctx)
    local ok, trouble = pcall(pass, c)
    c.trouble = report(c.trouble, ok and trouble or not ok and ("error: " .. tostring(trouble)) or nil, "",
      "publishing again")
    return c
  end

  function obj.run()
    local c = obj.start()
    while true do
      local t0 = deps.uptime()
      c = obj.step(c)
      local t1 = deps.uptime()
      deps.sleep(math.max(1, c.interval_s - ((t0 and t1) and math.max(0, t1 - t0) or 0)))
    end
  end

  return obj
end

return M
