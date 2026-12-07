-- Config: profile options, ICCIDs and order.
local F = require("config_fixtures")
local A, B, C, run, profile = F.A, F.B, F.C, F.run, F.profile

return {
  ["a full profile converts GB to bytes"] = function(t)
    local p, errors = profile({ name = "Travel", enabled = "1", total_gb = "50", roaming_gb = "30", home_mcc = "234",
      next_reset = "2027-01-05", ["repeat"] = "30d" })
    t.eq(errors, {})
    t.eq(p, { iccid = A, name = "Travel", enabled = true, total_bytes = 50e9, roaming_bytes = 30e9,
      home_mcc = "234", next_reset = "2027-01-05", repeat_rule = "30d" })
  end,

  ["profile defaults: unlimited, no cap, no resets, named by ICCID"] = function(t)
    local p, errors = profile({ total_gb = "", roaming_gb = "" })
    t.eq(errors, {})
    t.eq(p, { iccid = A, name = A, enabled = true, repeat_rule = "none" })
  end,

  ["fractional GB rounds to whole bytes"] = function(t)
    t.eq((profile({ total_gb = "0.5" })).total_bytes, 500000000)
    t.eq((profile({ total_gb = "1.1" })).total_bytes, 1100000000)
    t.eq((profile({ total_gb = ".25" })).total_bytes, 250000000)
    t.eq((profile({ total_gb = "0" })).total_bytes, 0)
  end,

  ["roaming above total is clamped to total"] = function(t)
    local p, errors, joined = profile({ total_gb = "10", roaming_gb = "30" })
    t.eq(p.total_bytes, 10e9)
    t.eq(p.roaming_bytes, 10e9)
    t.eq(p.enabled, true, "clamping keeps the profile enabled")
    t.eq(#errors, 1)
    t.ok(joined:find("profile 1.roaming_gb", 1, true))
    t.eq(errors[1], "profile 1.roaming_gb: '30' is above total_gb '10': a roaming cap cannot be more than the total")
  end,

  ["a roaming cap without a total limit is kept"] = function(t)
    local p, errors = profile({ roaming_gb = "3" })
    t.eq(p.total_bytes, nil)
    t.eq(p.roaming_bytes, 3e9)
    t.eq(errors, {})
  end,

  ["garbage limits disable the profile instead of reading as unlimited"] = function(t)
    local p, errors, joined = profile({ total_gb = "lots" })
    t.eq(p.enabled, false)
    t.eq(p.total_bytes, nil)
    t.eq(#errors, 1)
    t.ok(joined:find("profile 1.total_gb", 1, true))
    local q, _, joined2 = profile({ total_gb = "10", roaming_gb = "-1" })
    t.eq(q.enabled, false)
    t.eq(q.total_bytes, 10e9, "the valid limit is kept")
    t.ok(joined2:find("profile 1.roaming_gb", 1, true))
  end,

  ["profile enabled must be 0 or 1"] = function(t)
    t.eq((profile({ enabled = "0" })).enabled, false)
    local p, _, joined = profile({ enabled = "maybe" })
    t.eq(p.enabled, false)
    t.ok(joined:find("profile 1.enabled", 1, true))
  end,

  ["bad dates disable resets and keep the profile"] = function(t)
    for _, bad in ipairs({ "2026-02-30", "2026-13-01", "tomorrow" }) do
      local p, errors, joined = profile({ next_reset = bad, ["repeat"] = "monthly", total_gb = "5" })
      t.eq(p.next_reset, nil, bad)
      t.eq(p.repeat_rule, "monthly", bad)
      t.eq(p.enabled, true, "still enabled: " .. bad)
      t.eq(#errors, 1, bad)
      t.ok(joined:find("profile 1.next_reset", 1, true), bad)
    end
  end,

  ["an unknown repeat falls back to none"] = function(t)
    local p, _, joined = profile({ next_reset = "2027-01-05", ["repeat"] = "weekly" })
    t.eq(p.repeat_rule, "none")
    t.eq(p.next_reset, "2027-01-05")
    t.ok(joined:find("profile 1.repeat", 1, true))
  end,

  ["home_mcc must be three digits"] = function(t)
    t.eq((profile({ home_mcc = "310" })).home_mcc, "310")
    local p, _, joined = profile({ home_mcc = "23" })
    t.eq(p.home_mcc, nil)
    t.ok(joined:find("profile 1.home_mcc", 1, true))
  end,

  ["ICCID must be 18-22 digits or the profile is dropped"] = function(t)
    local cases = {
      { iccid = string.rep("8", 18), keep = true },
      { iccid = string.rep("8", 22), keep = true },
      { iccid = string.rep("8", 17), keep = false },
      { iccid = string.rep("8", 23), keep = false },
      { iccid = "8900000000000000001F", keep = false },
      { iccid = " 89000000000000000011", keep = false },
      { iccid = nil, keep = false },
    }
    for _, c in ipairs(cases) do
      local cfg, errors = run({ profiles = { { iccid = c.iccid } } })
      t.eq(#cfg.profiles, c.keep and 1 or 0, tostring(c.iccid))
      t.eq(#errors, c.keep and 0 or 1, tostring(c.iccid))
    end
  end,

  ["ICCIDs stay strings, leading digits intact"] = function(t)
    local long = "8900000000000000001122"
    local cfg = run({ profiles = { { iccid = long } } })
    t.ok(cfg.profiles[1].iccid == long and type(cfg.profiles[1].iccid) == "string")
  end,

  ["order is preserved around a dropped profile"] = function(t)
    local cfg, errors, joined = run({ profiles = { { iccid = A }, { iccid = "bad" }, { iccid = B }, "junk", { iccid = C } } })
    t.eq({ cfg.profiles[1].iccid, cfg.profiles[2].iccid, cfg.profiles[3].iccid }, { A, B, C })
    t.eq(#cfg.profiles, 3)
    t.eq(#errors, 2)
    t.ok(joined:find("profile 2.iccid", 1, true) and joined:find("profile 4.iccid", 1, true))
  end,

  ["a duplicate ICCID keeps the first"] = function(t)
    local cfg, errors, joined = run({ profiles = {
      { iccid = A, name = "first" }, { iccid = B }, { iccid = A, name = "second" },
    } })
    t.eq(#cfg.profiles, 2)
    t.eq(cfg.profiles[1].name, "first")
    t.eq(cfg.profiles[2].iccid, B)
    t.eq(#errors, 1)
    t.ok(joined:find("profile 3.iccid", 1, true))
  end,
}
