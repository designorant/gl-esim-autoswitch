-- The devices the router knows, their internet traffic and the interface in use. Reads only.
-- M.new({run (exec.run), json, new_cursor}) -> {read, on_mobile}
--   read() -> {<MAC> = {name, total}} | nil, err   gl-clients' list (firmware 4.8.5). total: download plus upload in
--     bytes; the router gives each as a number or a string. name: the owner's alias (UCI package gl-client), else the
--     name in the list, else "". A row without two usable totals is left out; when no row is usable the answer is an
--     error. err never quotes the answer: it holds names and addresses.
--   on_mobile(ifname) -> bool   whether the route to the internet leaves through ifname now. Not known is false.
-- ubus gets its own limit, shorter than exec's: exec kills the shell, and a ubus left behind would hold its output open.

local devices = require("esim_autoswitch.mqtt_devices")
local uciconf = require("esim_autoswitch.io.uciconf")

local M = {}

M.LIST = "ubus -t 5 call gl-clients list"
M.LIST_TIMEOUT_S = 8
M.ROUTE = "ip route get 8.8.8.8" -- a lookup in the routing table: nothing is sent
M.ROUTE_TIMEOUT_S = 5

local function bytes(v)
  local n = type(v) == "string" and v:match("^%d+$") and tonumber(v) or v
  return devices.is_total(n) and n or nil
end

function M.new(deps)
  local obj = {}

  -- MAC -> the name the owner gave. A router without the package has none.
  local function aliases()
    local out = {}
    for _, c in ipairs(uciconf.of_type(uciconf.package(deps.new_cursor, "gl-client") or {}, "client")) do
      local mac, alias = devices.mac(c.section.mac), c.section.alias
      if mac and type(alias) == "string" and alias ~= "" then
        out[mac] = alias
      end
    end
    return out
  end

  function obj.read()
    local r = deps.run(M.LIST, M.LIST_TIMEOUT_S)
    if r.rc ~= 0 then
      return nil, "the router did not give its client list"
    end
    local answer = deps.json.decode(r.out)
    local list = type(answer) == "table" and answer.clients
    if type(list) ~= "table" then
      return nil, "the router's client list cannot be read"
    end
    local out, names = {}, aliases()
    for key, c in pairs(list) do
      local mac = devices.mac(key)
      local rx, tx = bytes(type(c) == "table" and c.total_rx), bytes(type(c) == "table" and c.total_tx)
      if mac and rx and tx and devices.is_total(rx + tx) then
        out[mac] = { name = names[mac] or (type(c.name) == "string" and c.name) or "", total = rx + tx }
      end
    end
    if next(out) == nil and next(list) ~= nil then
      return nil, "the router's client list holds no usable totals"
    end
    return out
  end

  function obj.on_mobile(ifname)
    local r = deps.run(M.ROUTE, M.ROUTE_TIMEOUT_S)
    return ifname ~= nil and r.rc == 0 and r.out:match(" dev (%S+)") == ifname
  end

  return obj
end

return M
