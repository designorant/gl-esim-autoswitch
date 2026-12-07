-- The router's local eSIM service (esim_lpa): POST http://127.0.0.1:3456/sdk/v1 with a JSON body (spec rule 1, 6).
-- There is deliberately no delete, disable or install call: this project never deletes profiles.
-- M.new({run, json}) -> {status, enable}
--   status() -> {active = <iccid>|nil, home_mcc = "234"|nil, profiles = {{iccid, class, name, active = <bool>}...}}
--     | nil. nil for an empty reply (the service is silent for a few seconds mid-switch), non-JSON, code ~= 200, or
--     a missing profile list, or a row whose state is not 0 or 1 (missing, malformed). active is set only when
--     exactly one row is active; every row keeps its own active flag so the engine can reject a reading with
--     several (util.esim_active).
--     home_mcc: the active profile's home country code, the first 3 digits of its IMSI (data.env.imsi), when
--     data.env.iccid is the active ICCID and the IMSI is 14-15 digits. The IMSI identifies the subscriber: it never
--     leaves this module, only those 3 digits do.
--   enable(iccid) -> "ok" | "fail"   "ok" only on a reply with code 200. An invalid ICCID fails without running.
-- json is cjson.safe-like: decode returns nil on bad input; JSON null decodes to a non-nil non-table value.

local exec = require("esim_autoswitch.io.exec")
local util = require("esim_autoswitch.util")

local M = {}

M.URL = "http://127.0.0.1:3456/sdk/v1"
local STATUS_CURL_S, STATUS_RUN_S = 10, 15
local ENABLE_CURL_S, ENABLE_RUN_S = 90, 100

-- The curl command line for one request. body is a JSON string; it goes through shquote.
function M.curl(body, curl_s)
  return string.format("curl -s -m %d -H 'Content-Type: application/json' -d %s %s", curl_s, exec.shquote(body), M.URL)
end

-- The decoded reply when curl exited 0 and the body is a table with code 200, else nil. A non-zero or missing rc
-- (curl's own -m timeout is 28, the KILL timeout 137) means the body may be cut short.
local function ok_reply(json, r)
  if type(r) ~= "table" or r.rc ~= 0 or type(r.out) ~= "string" or not r.out:find("%S") then
    return nil
  end
  local reply = json.decode(r.out)
  if type(reply) ~= "table" or reply.code ~= 200 then
    return nil
  end
  return reply
end

local function text(v)
  if type(v) == "string" then
    return v
  end
  return nil
end

-- One card row in the engine's shape, or nil when the row is not an object or its state is not 0 (inactive) or
-- 1 (active): a row of unknown state could hide a second active profile.
local function row(raw)
  if type(raw) ~= "table" then
    return nil
  end
  local state = type(raw.state) ~= "boolean" and tonumber(raw.state) or nil
  if state ~= 0 and state ~= 1 then
    return nil
  end
  local nick, sp = text(raw.nk_name), text(raw.sp_name)
  return {
    iccid = text(raw.iccid),
    class = tonumber(raw.class),
    name = (nick and nick ~= "") and nick or sp,
    active = state == 1,
  }
end

-- The first 3 digits of env.imsi when env describes the active profile and the IMSI is 14-15 digits, else nil.
local function home_mcc(env, active)
  if type(env) ~= "table" or active == nil or text(env.iccid) ~= active then
    return nil
  end
  local imsi = text(env.imsi)
  if imsi == nil or not imsi:match("^%d+$") or #imsi < 14 or #imsi > 15 then
    return nil
  end
  return imsi:sub(1, 3)
end

-- The status reply's data as {active, home_mcc, profiles}, or nil.
function M.parse_status(reply)
  local data = type(reply) == "table" and reply.data or nil
  local list = type(data) == "table" and data.profile_list or nil
  if type(list) ~= "table" then
    return nil
  end
  local profiles, active, count = {}, nil, 0
  for i = 1, #list do
    local r = row(list[i])
    if r == nil then
      return nil
    end
    profiles[i] = r
    if r.active then
      active, count = r.iccid, count + 1
    end
  end
  if count ~= 1 then
    active = nil
  end
  return { active = active, home_mcc = home_mcc(data.env, active), profiles = profiles }
end

function M.new(deps)
  local run, json = deps.run, deps.json
  local tx = 0
  local obj = {}

  local function next_tx()
    tx = tx + 1
    return string.format("%d", tx)
  end

  function obj.status()
    local body = string.format('{"txId":"%s","method":"status","env":1}', next_tx())
    local reply = ok_reply(json, run(M.curl(body, STATUS_CURL_S), STATUS_RUN_S))
    return reply and M.parse_status(reply) or nil
  end

  function obj.enable(iccid)
    if not util.valid_iccid(iccid) then
      return "fail"
    end
    local body = string.format('{"txId":"%s","method":"enable","iccid":"%s"}', next_tx(), iccid)
    if ok_reply(json, run(M.curl(body, ENABLE_CURL_S), ENABLE_RUN_S)) then
      return "ok"
    end
    return "fail"
  end

  return obj
end

return M
