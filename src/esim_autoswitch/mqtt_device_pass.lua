-- The device part of a publisher pass: read, count, save. What to count is in mqtt_devices.lua.
-- M.file(p) -> {load, save}   devices.json. It holds the MACs and is never sent (0600, atomic).
-- M.new(p) -> {step}   p: cli.lua's primitives with write_private.
--   step(d, now) -> d'   never raises and never changes d. d: nil at first (the file is loaded), then plain data:
--     state     the count as it is now (mqtt_devices.lua)
--     saved     the count as the file holds it: only this may be sent, so Home Assistant never sees a value go back
--               after a power cut, and a key is on flash before anyone hears of it
--     saved_at  now at the last save, or at the first step; now: seconds since boot, or nil
--     mobile    whether every reading since the last good one found the router on mobile data
--     trouble   what is wrong, or nil: no name, no address, no raw answer and no exception's text
--     left_out  a device did not fit in mqtt_devices.MAX_DEVICES
-- Saved every SAVE_S, to spare the flash, and at once for a new device. A failed save is tried again on the next pass.

local app = require("esim_autoswitch.app")
local clients = require("esim_autoswitch.io.clients")
local devices = require("esim_autoswitch.mqtt_devices")
local mqtt_memory = require("esim_autoswitch.mqtt_memory")
local util = require("esim_autoswitch.util")

local M = {}

M.SAVE_S = 600

function M.file(p)
  return mqtt_memory.new({ read_file = p.read_file, write_file = p.write_private, rename = p.rename, remove = p.remove,
    sync_dir = p.sync_dir, json = p.json, path = devices.PATH, clean = devices.clean })
end

function M.new(p)
  local file, router = M.file(p), clients.new(p)
  local obj = {}

  -- The switcher's interface, or nil while its settings cannot be read.
  local function ifname()
    local cfg, _, unreadable = app.config(app.adapters(p))
    return not unreadable and cfg.ifname or nil
  end

  -- Changes d. Returns what is wrong, or nil.
  local function count(d)
    local known, mobile = pcall(function() return router.on_mobile(ifname()) end)
    mobile = known and mobile
    local both = d.mobile and mobile
    d.mobile = both
    local ok, rows, err = pcall(router.read)
    if not ok or rows == nil then
      return ok and err or "reading the router's client list failed"
    end
    local state, left_out = devices.account(d.state, rows, both)
    local keyed, all = devices.keyed(state, p.random_id)
    d.state, d.mobile, d.left_out = keyed, mobile, d.left_out or left_out > 0
    return not all and "no random number for a new device's key" or nil
  end

  local function has_new(d)
    for mac in pairs(d.state) do
      if d.saved[mac] == nil then
        return true
      end
    end
    return false
  end

  -- Changes d. Returns what is wrong, or nil.
  local function save(d, now)
    local due = now ~= nil and d.saved_at ~= nil and now - d.saved_at >= M.SAVE_S
    if not due and not has_new(d) then
      return nil
    end
    local ok, err = file.save(d.state)
    if not ok then
      return "cannot save " .. devices.PATH .. ": " .. tostring(err)
    end
    d.saved, d.saved_at = d.state, now
    return nil
  end

  local function guarded(fn, d, now)
    local ok, trouble = pcall(fn, d, now)
    if ok then
      return trouble
    end
    return "an unexpected error"
  end

  function obj.step(before, now)
    local d = util.deep_copy(before)
    if d == nil then
      local ok, state = pcall(file.load)
      state = ok and state or {}
      d = { state = state, saved = state, mobile = false, left_out = false }
    end
    d.saved_at = d.saved_at or now
    local troubles = {}
    for _, fn in ipairs({ count, save }) do
      troubles[#troubles + 1] = guarded(fn, d, now)
    end
    d.trouble = #troubles > 0 and table.concat(troubles, "; ") or nil
    return d
  end

  return obj
end

return M
