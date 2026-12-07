-- io/probe: the data probe's ping command, its answers and the shell safety of its inputs.
local probe = require("esim_autoswitch.io.probe")
local util = require("esim_autoswitch.util")
local F = require("io_fixtures")

local HOSTS = { "8.8.8.8", "9.9.9.9" }

-- A probe whose ping to each host gives the reply listed for that host.
local function with(replies)
  local list = {}
  for host, reply in pairs(replies) do
    list[#list + 1] = { " " .. host:gsub("%.", "%%.") .. "$", reply }
  end
  local run, calls = F.runner(list)
  return probe.new({ run = run }), calls
end

return {
  ["check pings the first host once out of the interface, with a 5 s timeout"] = function(t)
    local p, calls = with({ ["8.8.8.8"] = { rc = 0, out = "" } })
    t.eq(p.check("rmnet_mhi0", HOSTS), true)
    t.eq(calls, { { cmd = "ping -c 1 -W 3 -I 'rmnet_mhi0' 8.8.8.8", timeout = 5 } }, "the second host is not tried")
  end,

  ["check tries the next host when the first gives no reply"] = function(t)
    local p, calls = with({ ["8.8.8.8"] = { rc = 1, out = "" }, ["9.9.9.9"] = { rc = 0, out = "" } })
    t.eq(p.check("rmnet_mhi0", HOSTS), true)
    t.eq(#calls, 2)
  end,

  ["check is false only when every host gives rc 1"] = function(t)
    local p, calls = with({ ["8.8.8.8"] = { rc = 1, out = "" }, ["9.9.9.9"] = { rc = 1, out = "" } })
    t.eq(p.check("rmnet_mhi0", HOSTS), false)
    t.eq(#calls, 2)
  end,

  ["check is nil when a ping could not run and no host replied"] = function(t)
    for _, r in ipairs({ { rc = nil, out = "" }, { rc = 126, out = "" }, { rc = 127, out = "" },
      { rc = 137, out = "" }, { rc = 2, out = "" } }) do
      local p = with({ ["8.8.8.8"] = { rc = 1, out = "" }, ["9.9.9.9"] = r })
      t.eq(p.check("rmnet_mhi0", HOSTS), nil, "rc " .. tostring(r.rc))
    end
    local p = with({ ["8.8.8.8"] = { rc = 137, out = "" }, ["9.9.9.9"] = { rc = 0, out = "" } })
    t.eq(p.check("rmnet_mhi0", HOSTS), true, "a later reply still counts")
  end,

  ["check is nil for an empty or missing host list, without running anything"] = function(t)
    local p, calls = with({})
    t.eq(p.check("rmnet_mhi0", {}), nil)
    t.eq(p.check("rmnet_mhi0", nil), nil)
    t.eq(#calls, 0)
  end,

  ["hostile values never reach run"] = function(t)
    local p, calls = with({ ["8.8.8.8"] = { rc = 0, out = "" } })
    t.eq(p.check(F.HOSTILE, HOSTS), nil, "ifname")
    t.eq(p.check("rmnet_mhi0", { "8.8.8.8", "1.1.1.1; reboot" }), nil, "host")
    t.eq(p.check("rmnet_mhi0", { "$(reboot)" }), nil, "host substitution")
    t.eq(#calls, 0)
  end,

  ["valid_ipv4 takes dotted quads 0-255 without leading zeros"] = function(t)
    for _, s in ipairs({ "8.8.8.8", "0.0.0.0", "255.255.255.255", "10.0.0.1" }) do
      t.eq(util.valid_ipv4(s), true, s)
    end
    for _, s in ipairs({ "256.1.1.1", "010.0.0.1", "1.2.3", "1.2.3.4.5", " 1.2.3.4", "1.2.3.4 ", "a.b.c.d",
      "1.2.3.-4", "", "dns.google", "::1" }) do
      t.eq(util.valid_ipv4(s), false, s)
    end
    t.eq(util.valid_ipv4(nil), false)
    t.eq(util.valid_ipv4(8), false)
  end,
}
