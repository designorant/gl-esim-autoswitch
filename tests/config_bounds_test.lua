-- Config: clamped main options and limit ceilings.
local F = require("config_fixtures")
local main_with, profile = F.main_with, F.profile

-- key accepts lo and hi as they are; each of cases {raw, want} clamps to want with one error naming the option.
local function clamps(t, key, lo, hi, cases)
  t.eq((main_with(key, tostring(lo)))[key], lo, key .. " lower bound")
  t.eq((main_with(key, tostring(hi)))[key], hi, key .. " upper bound")
  for _, c in ipairs(cases) do
    local cfg, errors, joined = main_with(key, c[1])
    t.eq(cfg[key], c[2], key .. " " .. c[1])
    t.eq(#errors, 1, "one error for " .. key .. " " .. c[1])
    t.ok(joined:find("main." .. key, 1, true) and joined:find("clamped", 1, true), key .. " error says clamped")
  end
end

return {
  ["F6 switch_timeout_s clamps to 30-900"] = function(t)
    clamps(t, "switch_timeout_s", 30, 900, { { "0", 30 }, { "29", 30 }, { "901", 900 }, { "5000", 900 } })
  end,

  ["F6 max_switches_per_hour clamps to 1-60"] = function(t)
    clamps(t, "max_switches_per_hour", 1, 60, { { "0", 1 }, { "0.5", 1 }, { "61", 60 } })
  end,

  ["F4 cooldown_minutes clamps to 1-1440"] = function(t)
    clamps(t, "cooldown_minutes", 1, 1440, { { "0", 1 }, { "1441", 1440 } })
  end,

  ["F11 flush_minutes clamps to 1-1440"] = function(t)
    clamps(t, "flush_minutes", 1, 1440, { { "0", 1 }, { "2000", 1440 } })
  end,

  ["F11 flush_mb 0 still turns off the byte trigger"] = function(t)
    local cfg, errors = main_with("flush_mb", "0")
    t.eq(cfg.flush_mb, 0)
    t.eq(errors, {})
  end,

  ["F6 garbage in a clamped option falls back to the default"] = function(t)
    for _, key in ipairs({ "switch_timeout_s", "max_switches_per_hour", "cooldown_minutes", "flush_minutes" }) do
      for _, g in ipairs({ "abc", "-5", "1e3", string.rep("9", 400) }) do
        local cfg, errors, joined = main_with(key, g)
        t.eq(cfg[key], F.DEFAULTS[key], key .. " " .. g:sub(1, 10))
        t.eq(#errors, 1, key)
        t.ok(not joined:find("clamped", 1, true), key .. " is not clamped")
      end
    end
  end,

  ["F6 tick_s and margin_pct still fall back to the default"] = function(t)
    t.eq((main_with("tick_s", "301")).tick_s, 30)
    t.eq((main_with("margin_pct", "60")).margin_pct, 5)
  end,

  ["F13 limits above 1000000 GB disable the profile"] = function(t)
    t.eq((profile({ total_gb = "1000000" })).total_bytes, 1e15, "the ceiling itself is valid")
    for _, key in ipairs({ "total_gb", "roaming_gb" }) do
      local p, errors, joined = profile({ [key] = "1000001" })
      t.eq(p.enabled, false, key)
      t.eq(#errors, 1, key)
      t.ok(joined:find("profile 1." .. key, 1, true), key .. " named")
    end
  end,

  ["F13 a limit that would convert to infinity disables the profile"] = function(t)
    local p, errors = profile({ total_gb = string.rep("9", 301) })
    t.eq(p.enabled, false)
    t.eq(p.total_bytes, nil)
    t.eq(#errors, 1)
  end,
}
