--[[
    @object-name: esim_autoswitch
    @object-desc: The eSIM Auto Switch admin page: status, profile settings and usage corrections.

    Installed as /usr/lib/oui-httpd/rpc/esim_autoswitch. The router's RPC loader (/usr/share/gl-ngx/oui-rpc.lua)
    loads it inside nginx and lets only a logged-in admin session call it (rpc.access: aclgroup root). The logic
    is in esim_autoswitch.panel; this file only wires the router's real I/O into it.
    Methods: get_status {}, set_config {enabled, profiles}, set_usage {iccid, total_gb, roaming_gb}.
--]]

local M = {}

-- nginx keeps a loaded module for the life of its worker. Dropping the project's modules before each call makes an
-- upgrade by scripts/install.sh take effect without restarting nginx. They are small; loading them is cheap.
local function fresh_panel()
  for name in pairs(package.loaded) do
    if type(name) == "string" and name:find("^esim_autoswitch%.") then
      package.loaded[name] = nil
    end
  end
  return require("esim_autoswitch.panel")
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local data = f:read("*a")
  f:close()
  return data or ""
end

local function write_file(path, data)
  local f, err = io.open(path, "wb")
  if not f then
    return false, err
  end
  local ok, werr = f:write(data)
  local closed = f:close()
  if not ok or not closed then
    return false, werr or "close failed"
  end
  return true
end

local function prims()
  local json = require("cjson.safe")
  local exec = require("esim_autoswitch.io.exec")
  local run = exec.new({ popen = io.popen }).run
  return {
    run = run, read_file = read_file, write_file = write_file, rename = os.rename, remove = os.remove,
    json = json, now = os.time, date = os.date,
    new_cursor = function()
      return require("uci").cursor()
    end,
    -- The init script's own check; a fixed command line, nothing from the request.
    service_running = function()
      local r = run("/etc/init.d/esim_autoswitch running >/dev/null 2>&1", 5)
      if type(r) ~= "table" or r.rc == nil then
        return nil
      end
      return r.rc == 0
    end,
  }
end

local function log(msg)
  if ngx and ngx.log then
    -- ICCIDs stay out of the system log: a run of 12 or more digits keeps its last 4.
    local text = tostring(msg):gsub("%d%d%d%d%d%d%d%d%d%d%d%d+", function(d)
      return "..." .. d:sub(-4)
    end)
    ngx.log(ngx.ERR, "esim_autoswitch: ", text)
  end
end

-- Runs one panel method. Always returns a table: a number would be read as an RPC error code.
local function call(method, params)
  local ok, panel = pcall(fresh_panel)
  if not ok then
    log(panel)
    return { ok = false, errors = { "esim_autoswitch is not installed correctly" } }
  end
  local ok2, res = pcall(panel[method], prims(), type(params) == "table" and params or {})
  if not ok2 or type(res) ~= "table" then
    log(res)
    return { ok = false, errors = { "internal error; see logread" } }
  end
  return res
end

M.get_status = function(params)
  return call("get_status", params)
end

M.set_config = function(params)
  return call("set_config", params)
end

M.set_usage = function(params)
  return call("set_usage", params)
end

return M
