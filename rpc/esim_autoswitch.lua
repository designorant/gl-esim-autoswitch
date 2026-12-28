--[[
    @object-name: esim_autoswitch
    @object-desc: The eSIM Auto Switch admin page: status, profile settings and usage corrections.

    Installed as /usr/lib/oui-httpd/rpc/esim_autoswitch. The router's RPC loader (/usr/share/gl-ngx/oui-rpc.lua)
    loads it inside nginx and applies the firmware's own access rule (rpc.access), as for every stock page: a
    logged-in admin session, or a request from the router itself. The logic is in esim_autoswitch.panel; this
    file only wires the router's real I/O into it. Only rearm_seed runs a command: the CLI, with an argument list
    built from the validated attempt_id alone (esim_autoswitch.rearm), so this module never needs nixio.
    Methods: get_status {}, set_config {enabled?, leave_seed?, save_roaming?, profiles (optional with partial),
    remove?, partial?, order?}, set_usage {iccid, total_gb?, roaming_gb?}, rearm_seed {attempt_id}.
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

-- run fails loudly if a method ever tries a modem or eSIM command (the call returns "internal error"). run_cli is
-- rearm_seed's runner (io/exec.lua: a hard timeout, the exit code); rearm.ask builds its only command line.
local function prims()
  return {
    run = function()
      error("esim_autoswitch: the page never runs a command")
    end,
    run_cli = require("esim_autoswitch.io.exec").new({ popen = io.popen }).run,
    read_file = read_file, write_file = write_file, rename = os.rename, remove = os.remove,
    json = require("cjson.safe"), now = os.time, date = os.date,
    new_cursor = function()
      return require("uci").cursor()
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

M.rearm_seed = function(params)
  return call("rearm_seed", params)
end

return M
