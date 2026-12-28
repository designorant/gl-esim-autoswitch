-- What the MQTT publisher remembers between runs: which entity key each profile has, and which components Home
-- Assistant was last told about.
-- A memory is {keys = {<iccid> = <key>}, components = {<component id> = <platform>}}.
-- assign(keys, profiles) -> keys'   pure. A key for every profile ({iccid}...) that has none: p_<last 4 digits>, or
--   with _2, _3... when another ICCID holds that. An assigned key is never changed or given away, not even when its
--   profile leaves the settings, so two profiles never swap their history.
-- clean(v) -> memory                pure. A decoded file made safe: odd entries dropped, one ICCID per key.
-- new({read_file, write_file, rename, remove, sync_dir, json, path, clean}) -> {load, save}
--   clean: what makes the decoded file safe; default M.clean. The device count (mqtt_device_pass.lua) has its own.
--   load() -> memory (empty when the file is missing or unreadable). save(memory) -> true | false, err (atomic).
-- The file holds full ICCIDs and is never sent. write_file must create it unreadable to others (nixfile's
--   write_private): the directory belongs to the switcher, and its mode is not relied on.

local store = require("esim_autoswitch.io.store")
local util = require("esim_autoswitch.util")

local M = {}

M.PATH = "/etc/esim_autoswitch/mqtt.json"

function M.assign(keys, profiles)
  local out, taken = util.deep_copy(keys), {}
  for _, key in pairs(out) do
    taken[key] = true
  end
  for _, p in ipairs(profiles) do
    if out[p.iccid] == nil then
      local base = "p_" .. p.iccid:sub(-4)
      local key, n = base, 1
      while taken[key] do
        n = n + 1
        key = base .. "_" .. n
      end
      out[p.iccid], taken[key] = key, true
    end
  end
  return out
end

local PLATFORMS = { sensor = true, binary_sensor = true }

function M.clean(v)
  v = type(v) == "table" and v or {}
  local out, iccids, taken = { keys = {}, components = {} }, {}, {}
  for iccid, key in pairs(type(v.keys) == "table" and v.keys or {}) do
    if util.valid_iccid(iccid) and type(key) == "string" and #key <= 16
      and (key == "p_" .. iccid:sub(-4) or key:match("^p_" .. iccid:sub(-4) .. "_%d+$")) then
      iccids[#iccids + 1] = iccid
    end
  end
  table.sort(iccids)
  for _, iccid in ipairs(iccids) do
    local key = v.keys[iccid]
    if not taken[key] then
      out.keys[iccid], taken[key] = key, true
    end
  end
  for id, platform in pairs(type(v.components) == "table" and v.components or {}) do
    if type(id) == "string" and id:match("^[a-z0-9_]+$") and util.mask(id) == id and PLATFORMS[platform] then
      out.components[id] = platform
    end
  end
  return out
end

function M.new(deps)
  local obj = {}

  function obj.load()
    local text = deps.read_file(deps.path)
    return (deps.clean or M.clean)(type(text) == "string" and deps.json.decode(text) or nil)
  end

  function obj.save(memory)
    local text = deps.json.encode(memory)
    if not text then
      return false, "encode failed"
    end
    return store.write_atomic(deps, deps.path, text, deps.sync_dir)
  end

  return obj
end

return M
