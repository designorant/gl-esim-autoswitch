-- The data probe: does the cellular interface pass traffic? A profile whose allowance the carrier has cut stays
-- registered and keeps its address, but no reply comes back.
-- M.new({run}) -> {check}
--   check(ifname, hosts) -> true | false | nil
--     Pings each host in turn, once, out of ifname: `ping -c 1 -W 3 -I <ifname> <host>`, 5 s timeout each.
--     true: the first rc 0 (the rest are not tried). false: every host gave rc 1 (no reply). Any other rc
--     moves on to the next host but makes the result nil unless a later host replies.
--     nil: unknown. The list is empty, a host is not an IPv4 literal, the ifname is invalid, a command did not run
--     (rc nil or >= 126: not found, killed by the timeout) or failed for another reason (rc 2-125).
-- ifname must pass util.valid_ifname and every host util.valid_ipv4: both reach a command line.

local exec = require("esim_autoswitch.io.exec")
local util = require("esim_autoswitch.util")

local M = {}

M.TIMEOUT_S = 5

function M.new(deps)
  local run = deps.run
  local obj = {}

  function obj.check(ifname, hosts)
    if not util.valid_ifname(ifname) or type(hosts) ~= "table" or #hosts == 0 then
      return nil
    end
    for _, host in ipairs(hosts) do
      if not util.valid_ipv4(host) then
        return nil
      end
    end
    local all_failed = true
    for _, host in ipairs(hosts) do
      local r = run("ping -c 1 -W 3 -I " .. exec.shquote(ifname) .. " " .. host, M.TIMEOUT_S)
      local rc = type(r) == "table" and r.rc or nil
      if rc == 0 then
        return true
      end
      all_failed = all_failed and rc == 1
    end
    if all_failed then
      return false
    end
    return nil
  end

  return obj
end

return M
