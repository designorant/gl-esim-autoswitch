-- io/clients: the router's client list, the owner's names and the interface in use.
local clients = require("esim_autoswitch.io.clients")
local F = require("io_fixtures")

local A, B = "02:00:00:00:00:0A", "02:00:00:00:00:0B"

local function adapter(reply, package)
  local run, calls = F.runner({ { "", reply } })
  return clients.new({ run = run, json = F.json, new_cursor = function()
    return { get_all = function() return package end }
  end }), calls
end

local function list(rows)
  return { rc = 0, out = F.json.encode({ clients = rows }) }
end

return {
  ["totals as numbers or strings, download plus upload; ubus has its own limit inside ours"] = function(t)
    local c, calls = adapter(list({ [A] = { name = "Phone", total_rx = "3000000000", total_tx = "5" },
      [B:lower()] = { name = "TV", total_rx = 7, total_tx = 1 } }))
    t.eq(c.read(), { [A] = { name = "Phone", total = 3000000005 }, [B] = { name = "TV", total = 8 } })
    t.eq(calls, { { cmd = "ubus -t 5 call gl-clients list", timeout = 8 } })
  end,

  ["the owner's alias comes before the name, whatever the case of its MAC"] = function(t)
    local c = adapter(list({ [A] = { name = "android-1", total_rx = 1, total_tx = 1 }, [B] = { total_rx = 1, total_tx = 1 } }),
      { x = { [".type"] = "client", mac = A:lower(), alias = "Kitchen" }, y = { [".type"] = "client", mac = B, alias = "" },
        z = { [".type"] = "other", mac = B, alias = "no" } })
    local rows = c.read()
    t.eq({ rows[A].name, rows[B].name }, { "Kitchen", "" })
  end,

  ["a row without two usable totals is left out; no clients is an answer"] = function(t)
    for _, bad in ipairs({ { total_rx = 1 }, { total_rx = "x", total_tx = 1 }, { total_rx = -1, total_tx = 1 },
      { total_rx = 1e300, total_tx = 1 }, { total_rx = 0.5, total_tx = 1 }, { total_rx = "0x10", total_tx = 1 } }) do
      local rows = adapter(list({ [A] = bad, [B] = { total_rx = 1, total_tx = 1 }, x = { total_rx = 1, total_tx = 1 } })).read()
      t.eq({ rows[A], rows[B].total, rows.x }, { nil, 2, nil })
    end
    t.eq(adapter(list({})).read(), {})
  end,

  ["a failed, killed or malformed answer is nil and a reason that quotes nothing"] = function(t)
    for _, reply in ipairs({ { rc = 4, out = "" }, { rc = nil, out = "" }, { rc = 137, out = "s3cret" },
      { rc = 0, out = '{"clients":{"s3cret' }, { rc = 0, out = "[]" }, { rc = 0, out = '{"clients":"s3cret"}' },
      list({ [A] = { name = "s3cret" } }), list({ [A] = "s3cret" }) }) do
      local rows, err = adapter(reply).read()
      t.eq(rows, nil)
      t.ok(type(err) == "string" and not err:find("s3cret", 1, true), err)
    end
  end,

  ["on_mobile: true only when the route leaves through that interface"] = function(t)
    local function on(reply, ifname)
      return adapter(reply).on_mobile(ifname)
    end
    local mobile = { rc = 0, out = "8.8.8.8 dev rmnet_mhi0 src 192.0.2.2 uid 0 \n    cache \n" }
    t.eq(on(mobile, "rmnet_mhi0"), true)
    t.eq({ on(mobile, "rmnet_mhi"), on(mobile, nil), on({ rc = 0, out = "8.8.8.8 via 192.0.2.1 dev wlan1 src 192.0.2.2" },
      "rmnet_mhi0"), on({ rc = 2, out = mobile.out }, "rmnet_mhi0"), on({ rc = nil, out = "" }, "rmnet_mhi0") },
      { false, false, false, false, false })
  end,
}
