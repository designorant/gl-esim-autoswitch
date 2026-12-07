-- seed.dead: the dead-bearer predicate (S2).
local seed = require("esim_autoswitch.seed")

local function dead(o)
  return seed.dead(o)
end

return {
  -- Ruling F1 flips the earlier "not registered is dead, whatever the addresses": an address now vetoes.
  ["not registered with no address of either family is dead"] = function(t)
    t.eq(dead({ reg = "none", has_ip4 = false, has_ip6 = false }), true)
  end,

  ["any address vetoes, even when registration says not registered"] = function(t)
    t.eq(dead({ reg = "none", has_ip4 = true }), false, "IPv4")
    t.eq(dead({ reg = "none", has_ip4 = false, has_ip6 = true }), false, "global IPv6")
    t.eq(dead({ reg = nil, has_ip6 = true }), false, "IPv6 with registration unknown")
  end,

  ["not registered with an address family unknown is unknown"] = function(t)
    t.eq(dead({ reg = "none" }), nil)
    t.eq(dead({ reg = "none", has_ip4 = false }), nil)
    t.eq(dead({ reg = "none", has_ip6 = false }), nil)
  end,

  ["registered with no IPv4 and no global IPv6 is dead"] = function(t)
    t.eq(dead({ reg = "home", has_ip4 = false, has_ip6 = false }), true)
    t.eq(dead({ reg = "roaming", has_ip4 = false, has_ip6 = false }), true)
  end,

  ["an address of either family is a bearer"] = function(t)
    t.eq(dead({ reg = "home", has_ip4 = false, has_ip6 = true }), false, "IPv6 only")
    t.eq(dead({ reg = "home", has_ip4 = true, has_ip6 = false }), false)
    t.eq(dead({ reg = "home", has_ip4 = true, has_ip6 = nil }), false)
  end,

  ["a failed ping alone is never dead"] = function(t)
    t.eq(dead({ reg = "home", has_ip4 = true, has_ip6 = false, data_ok = false }), false)
    t.eq(dead({ reg = "home", has_ip4 = true, data_ok = false }), false)
  end,

  ["any unknown input is unknown"] = function(t)
    t.eq(dead({ reg = nil, has_ip4 = false, has_ip6 = false }), nil, "registration unknown")
    t.eq(dead({ reg = "home", has_ip4 = false, has_ip6 = nil }), nil, "IPv6 unknown")
    t.eq(dead({ reg = "home", has_ip4 = nil, has_ip6 = false }), nil, "IPv4 unknown")
    t.eq(dead({ reg = "weird", has_ip4 = false, has_ip6 = false }), nil)
    t.eq(dead(nil), nil)
  end,

  ["limited registration is unknown to the seed rule, never dead"] = function(t)
    t.eq(dead({ reg = "limited", has_ip4 = false, has_ip6 = false }), nil)
  end,
}
