-- io/netdev: interface byte counters and IPv4 presence.
local netdev = require("esim_autoswitch.io.netdev")
local F = require("io_fixtures")

local DIR = "/sys/class/net/rmnet_mhi0/statistics/"

local function with_files(files)
  local fs = F.fs(files)
  local run, calls = F.runner({})
  return netdev.new({ read_file = fs.read_file, run = run }), calls
end

local function with_reply(reply)
  local run, calls = F.runner({ { "^ip ", reply } })
  return netdev.new({ read_file = function() return nil end, run = run }), calls
end

local INET = "5: rmnet_mhi0    inet 10.1.2.3/30 brd 10.1.2.3 scope global rmnet_mhi0\\       valid_lft forever\n"

return {
  ["bytes reads both counters as numbers"] = function(t)
    local nd = with_files({ [DIR .. "rx_bytes"] = "35696\n", [DIR .. "tx_bytes"] = "39249\n" })
    t.eq(nd.bytes("rmnet_mhi0"), { rx = 35696, tx = 39249 })
  end,

  ["bytes keeps large counters exact"] = function(t)
    local nd = with_files({ [DIR .. "rx_bytes"] = "90000000000000\n", [DIR .. "tx_bytes"] = " 0 " })
    t.eq(nd.bytes("rmnet_mhi0"), { rx = 90000000000000, tx = 0 })
  end,

  ["bytes is nil when a counter is missing or malformed"] = function(t)
    t.eq(with_files({ [DIR .. "rx_bytes"] = "1\n" }).bytes("rmnet_mhi0"), nil, "tx missing")
    t.eq(with_files({ [DIR .. "tx_bytes"] = "1\n" }).bytes("rmnet_mhi0"), nil, "rx missing")
    for _, bad in ipairs({ "", "-1", "1e3", "0x10", "12 34", "abc" }) do
      local nd = with_files({ [DIR .. "rx_bytes"] = bad, [DIR .. "tx_bytes"] = "1" })
      t.eq(nd.bytes("rmnet_mhi0"), nil, "rx " .. bad)
    end
  end,

  ["bytes rejects an invalid interface name without reading"] = function(t)
    local read = {}
    local nd = netdev.new({ read_file = function(p) read[#read + 1] = p return "1" end, run = F.runner({}) })
    t.eq(nd.bytes("../../etc"), nil)
    t.eq(nd.bytes(F.HOSTILE), nil)
    t.eq(read, {})
  end,

  ["has_ip is true with an inet line"] = function(t)
    local nd, calls = with_reply({ rc = 0, out = INET })
    t.eq(nd.has_ip("rmnet_mhi0"), true)
    t.eq(calls[1].cmd, "ip -4 -o addr show dev 'rmnet_mhi0'")
    t.eq(calls[1].timeout, 5)
  end,

  ["has_ip is false when the device has no IPv4 address"] = function(t)
    t.eq(with_reply({ rc = 0, out = "" }).has_ip("rmnet_mhi0"), false)
    t.eq(with_reply({ rc = 0, out = "5: rmnet_mhi0    inet6 fe80::1/64 scope link\n" }).has_ip("rmnet_mhi0"), false)
  end,

  ["has_ip is nil (unknown, not an outage) when the device does not exist"] = function(t)
    t.eq(with_reply({ rc = 1, out = "" }).has_ip("nosuch0"), nil)
  end,

  ["has_ip is nil when the command did not run or was killed"] = function(t)
    t.eq(with_reply({ rc = nil, out = "" }).has_ip("rmnet_mhi0"), nil, "rc missing")
    t.eq(with_reply({ rc = 127, out = "" }).has_ip("rmnet_mhi0"), nil, "ip not found")
    t.eq(with_reply({ rc = 137, out = INET }).has_ip("rmnet_mhi0"), nil, "killed by timeout")
  end,

  ["a hostile interface name never reaches run"] = function(t)
    local nd, calls = with_reply({ rc = 0, out = INET })
    t.eq(nd.has_ip(F.HOSTILE), nil)
    t.eq(nd.has_ip(nil), nil)
    t.eq(#calls, 0)
  end,

  ["has_ip6 is true only for a global-scope IPv6 address"] = function(t)
    local nd, calls = with_reply({ rc = 0,
      out = "5: rmnet_mhi0    inet6 2a01:4f8::1/64 scope global dynamic noprefixroute \\       valid_lft 7000sec\n" })
    t.eq(nd.has_ip6("rmnet_mhi0"), true)
    t.eq(calls[1].cmd, "ip -6 -o addr show dev 'rmnet_mhi0'")
    t.eq(with_reply({ rc = 0, out = "5: rmnet_mhi0    inet6 fe80::1/64 scope link \\       valid_lft forever\n" })
      .has_ip6("rmnet_mhi0"), false, "link-local only")
    t.eq(with_reply({ rc = 0, out = "" }).has_ip6("rmnet_mhi0"), false, "no address")
    t.eq(with_reply({ rc = 0, out = INET }).has_ip6("rmnet_mhi0"), false, "IPv4 only")
  end,

  ["has_ip6 is nil when the device is missing, the command failed or the name is invalid"] = function(t)
    t.eq(with_reply({ rc = 1, out = "" }).has_ip6("nosuch0"), nil)
    t.eq(with_reply({ rc = 137, out = "" }).has_ip6("rmnet_mhi0"), nil)
    local nd, calls = with_reply({ rc = 0, out = "" })
    t.eq(nd.has_ip6(F.HOSTILE), nil)
    t.eq(#calls, 0)
  end,
}
