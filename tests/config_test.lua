local config = require("esim_autoswitch.config")

local A = "89000000000000000011"
local B = "89000000000000000022"
local C = "89000000000000000033"

local DEFAULTS = {
  enabled = true, ifname = "rmnet_mhi0", slot = 1, tick_s = 30, margin_pct = 5, location = "auto",
  outage_minutes = 10, cooldown_minutes = 60, switch_timeout_s = 180, max_switches_per_hour = 6,
  flush_minutes = 10, flush_mb = 50, profiles = {},
}

local function deep_copy(v)
  if type(v) ~= "table" then
    return v
  end
  local out = {}
  for k, x in pairs(v) do
    out[k] = deep_copy(x)
  end
  return out
end

-- Validates and returns cfg, errors and the errors joined with "\n" for pattern checks.
local function run(raw)
  local cfg, errors = config.validate(raw)
  return cfg, errors, table.concat(errors, "\n")
end

local function main_with(key, value)
  return run({ main = { [key] = value } })
end

local function profile(opts)
  local p = { iccid = A }
  for k, v in pairs(opts or {}) do
    p[k] = v
  end
  local cfg, errors, joined = run({ profiles = { p } })
  return cfg.profiles[1], errors, joined
end

return {
  ["defaults from an empty raw"] = function(t)
    local cfg, errors = run({})
    t.eq(cfg, DEFAULTS)
    t.eq(errors, {})
  end,

  ["defaults from nil and from non-table sections"] = function(t)
    t.eq((run(nil)), DEFAULTS, "nil raw")
    t.eq((run({ main = "x", profiles = 5 })), DEFAULTS, "odd sections")
  end,

  ["empty strings count as missing"] = function(t)
    local cfg, errors = run({ main = { tick_s = "", location = "", enabled = "" } })
    t.eq(cfg, DEFAULTS)
    t.eq(errors, {})
  end,

  ["valid main options are used"] = function(t)
    local cfg, errors = run({ main = {
      enabled = "0", ifname = "wwan0", slot = "2", tick_s = "60", margin_pct = "7.5", location = "roaming",
      outage_minutes = "0", cooldown_minutes = "30", switch_timeout_s = "240", max_switches_per_hour = "3",
      flush_minutes = "5", flush_mb = "100",
    } })
    t.eq(errors, {})
    t.eq(cfg, {
      enabled = false, ifname = "wwan0", slot = 2, tick_s = 60, margin_pct = 7.5, location = "roaming",
      outage_minutes = 0, cooldown_minutes = 30, switch_timeout_s = 240, max_switches_per_hour = 3,
      flush_minutes = 5, flush_mb = 100, profiles = {},
    })
  end,

  ["tick_s must be 10-300"] = function(t)
    t.eq((main_with("tick_s", "10")).tick_s, 10, "lower bound")
    t.eq((main_with("tick_s", "300")).tick_s, 300, "upper bound")
    local cfg, errors, joined = main_with("tick_s", "5")
    t.eq(cfg.tick_s, 30, "below: default")
    t.eq(#errors, 1)
    t.ok(joined:find("main.tick_s", 1, true), "error names the option")
    t.eq((main_with("tick_s", "301")).tick_s, 30, "above: default")
  end,

  ["margin_pct must be 0-50"] = function(t)
    t.eq((main_with("margin_pct", "0")).margin_pct, 0)
    t.eq((main_with("margin_pct", "50")).margin_pct, 50)
    local cfg, _, joined = main_with("margin_pct", "51")
    t.eq(cfg.margin_pct, 5)
    t.ok(joined:find("main.margin_pct", 1, true))
  end,

  ["switch_timeout_s must be 30-900"] = function(t)
    t.eq((main_with("switch_timeout_s", "30")).switch_timeout_s, 30, "lower bound")
    t.eq((main_with("switch_timeout_s", "900")).switch_timeout_s, 900, "upper bound")
    for _, v in ipairs({ "0", "29", "901" }) do
      local cfg, errors, joined = main_with("switch_timeout_s", v)
      t.eq(cfg.switch_timeout_s, 180, "value " .. v .. ": default")
      t.eq(#errors, 1, "one error for " .. v)
      t.ok(joined:find("main.switch_timeout_s", 1, true), "error names the option")
    end
  end,

  ["max_switches_per_hour must be 1-60"] = function(t)
    t.eq((main_with("max_switches_per_hour", "1")).max_switches_per_hour, 1, "lower bound")
    t.eq((main_with("max_switches_per_hour", "60")).max_switches_per_hour, 60, "upper bound")
    for _, v in ipairs({ "0", "61" }) do
      local cfg, errors, joined = main_with("max_switches_per_hour", v)
      t.eq(cfg.max_switches_per_hour, 6, "value " .. v .. ": default")
      t.eq(#errors, 1, "one error for " .. v)
      t.ok(joined:find("main.max_switches_per_hour", 1, true), "error names the option")
    end
  end,

  ["garbage numbers fall back to the default with an error"] = function(t)
    local garbage = { "abc", "-1", "inf", "nan", "0x10", "1e3", " 5", "5 ", "1.", "1,5", string.rep("9", 400) }
    for _, g in ipairs(garbage) do
      local cfg, errors, joined = main_with("cooldown_minutes", g)
      t.eq(cfg.cooldown_minutes, 60, "value " .. g)
      t.eq(#errors, 1, "one error for " .. g)
      t.ok(joined:find("main.cooldown_minutes", 1, true), "names the option for " .. g)
    end
  end,

  ["every main number option rejects garbage"] = function(t)
    for _, key in ipairs({ "outage_minutes", "switch_timeout_s", "max_switches_per_hour", "flush_minutes",
      "flush_mb", "slot" }) do
      local cfg, _, joined = main_with(key, "-3")
      t.eq(cfg[key], DEFAULTS[key], key)
      t.ok(joined:find("main." .. key, 1, true), key .. " named")
    end
  end,

  ["slot must be a whole number >= 1"] = function(t)
    t.eq((main_with("slot", "0")).slot, 1)
    t.eq((main_with("slot", "1.5")).slot, 1)
  end,

  ["enabled accepts 0 or 1; anything else disables switching"] = function(t)
    t.eq((main_with("enabled", "1")).enabled, true)
    local cfg, _, joined = main_with("enabled", "yes please")
    t.eq(cfg.enabled, false)
    t.ok(joined:find("main.enabled", 1, true))
  end,

  ["location must be auto, home or roaming"] = function(t)
    t.eq((main_with("location", "home")).location, "home")
    local cfg, _, joined = main_with("location", "abroad")
    t.eq(cfg.location, "auto")
    t.ok(joined:find("main.location", 1, true))
  end,

  ["ifname must be a plain interface name"] = function(t)
    for _, bad in ipairs({ "../etc", "a/b", "..", "rmnet mhi0", "averyveryverylongname" }) do
      local cfg, _, joined = main_with("ifname", bad)
      t.eq(cfg.ifname, "rmnet_mhi0", bad)
      t.ok(joined:find("main.ifname", 1, true), bad)
    end
  end,

  ["non-string values and UCI metadata keys do not throw"] = function(t)
    local cfg, errors = run({
      main = { [".name"] = "main", [".type"] = "main", [".anonymous"] = false, tick_s = { "1", "2" } },
      profiles = { { [".name"] = "cfg01", [".type"] = "profile", [".index"] = 1, iccid = A, total_gb = 7 } },
    })
    t.eq(cfg.tick_s, 30)
    t.eq(cfg.profiles[1].enabled, false, "a non-string limit disables the profile")
    t.eq(#errors, 2)
  end,

  ["validate does not modify raw"] = function(t)
    local raw = { main = { tick_s = "999" }, profiles = { { iccid = A, total_gb = "1", roaming_gb = "5" }, { iccid = A } } }
    local snapshot = deep_copy(raw)
    config.validate(raw)
    t.eq(raw, snapshot)
  end,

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
