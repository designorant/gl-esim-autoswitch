-- The cellular interface: byte counters from sysfs (spec rule 2) and whether it holds an IPv4 address (rule 5) or a
-- global IPv6 address (the setup-profile rule, seed.lua).
-- M.new({read_file, run}) -> {bytes, has_ip, has_ip6}
--   bytes(ifname) -> {rx = <n>, tx = <n>} | nil   nil when either counter is missing or not a decimal string.
--   has_ip(ifname) -> true | false | nil          false: the device exists without an IPv4 address (feeds the
--                                                  outage timer). nil: unknown (no such device, command did not
--                                                  run or was killed, or the name is invalid).
--   has_ip6(ifname) -> true | false | nil         as has_ip, for an IPv6 address of global scope. A link-local
--                                                  (fe80::, scope link) address is not a bearer: it reads false.
-- ifname must pass util.valid_ifname: it goes into a path and a command line.

local exec = require("esim_autoswitch.io.exec")
local util = require("esim_autoswitch.util")

local M = {}

local IP_TIMEOUT_S = 5

-- A sysfs counter: decimal digits with optional surrounding whitespace.
local function counter(text)
  if type(text) ~= "string" then
    return nil
  end
  local digits = text:match("^%s*(%d+)%s*$")
  return digits and tonumber(digits) or nil
end

function M.new(deps)
  local read_file, run = deps.read_file, deps.run
  local obj = {}

  function obj.bytes(ifname)
    if not util.valid_ifname(ifname) then
      return nil
    end
    local dir = "/sys/class/net/" .. ifname .. "/statistics/"
    local rx, tx = counter(read_file(dir .. "rx_bytes")), counter(read_file(dir .. "tx_bytes"))
    if rx == nil or tx == nil then
      return nil
    end
    return { rx = rx, tx = tx }
  end

  -- rc 0: the device exists; an " inet " line means it has an address. rc 1-125: ip ran and failed, which for
  -- `show dev` means the device does not exist: unknown, so a missing interface never reads as an outage (the
  -- engine raises no_interface instead). rc nil or >= 126: not run, not found, or killed by the timeout.
  -- The output of `ip -<family> -o addr show dev <ifname>` when it ran with rc 0, else nil.
  local function addr_lines(family, ifname)
    if not util.valid_ifname(ifname) then
      return nil
    end
    local r = run("ip -" .. family .. " -o addr show dev " .. exec.shquote(ifname), IP_TIMEOUT_S)
    if type(r) ~= "table" or r.rc ~= 0 then
      return nil
    end
    return type(r.out) == "string" and r.out or ""
  end

  function obj.has_ip(ifname)
    local out = addr_lines("4", ifname)
    if out == nil then
      return nil
    end
    return out:find(" inet ", 1, true) ~= nil
  end

  -- One line per address: "<n>: <dev>    inet6 <addr>/<len> scope global ...". The scope is read from the line,
  -- not filtered by the command, so BusyBox ip and iproute2 read alike.
  function obj.has_ip6(ifname)
    local out = addr_lines("6", ifname)
    if out == nil then
      return nil
    end
    for line in (out .. "\n"):gmatch("([^\n]*)\n") do
      if line:find(" inet6 ", 1, true) and line:find(" scope global", 1, true) then
        return true
      end
    end
    return false
  end

  return obj
end

return M
