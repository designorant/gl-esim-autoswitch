-- Config: main options, defaults and input handling.
local config = require("esim_autoswitch.config")
local util = require("esim_autoswitch.util")
local F = require("config_fixtures")
local A, DEFAULTS, run, main_with = F.A, F.DEFAULTS, F.run, F.main_with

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

  ["leave_seed is opt-in: off by default, garbage reads as off with an error"] = function(t)
    t.eq((run({ main = {} })).leave_seed, false)
    t.eq((run({ main = { leave_seed = "1" } })).leave_seed, true)
    local cfg, errors = run({ main = { leave_seed = "yes" } })
    t.eq(cfg.leave_seed, false)
    t.eq(errors, { "main.leave_seed: 'yes' is not 0 or 1; using 0" })
  end,

  ["save_roaming is opt-in: off by default, garbage reads as off with an error"] = function(t)
    t.eq((run({ main = {} })).save_roaming, false)
    t.eq((run({ main = { save_roaming = "1" } })).save_roaming, true)
    local cfg, errors = run({ main = { save_roaming = "yes" } })
    t.eq(cfg.save_roaming, false)
    t.eq(errors, { "main.save_roaming: 'yes' is not 0 or 1; using 0" })
  end,

  ["save_roaming stays off, with an error, when a dead target could not be left again"] = function(t)
    for _, main in ipairs({ { outage_minutes = "0" }, { max_switches_per_hour = "1" } }) do
      t.eq(select(2, run({ main = main })), {}, "fine without save_roaming")
      main.save_roaming = "1"
      local cfg, errors, joined = run({ main = main })
      t.eq({ cfg.save_roaming, #errors }, { false, 1 })
      t.ok(joined:find("^main.save_roaming: needs outage_minutes above 0"), joined)
    end
    t.eq((run({ main = { save_roaming = "1", outage_minutes = "1", max_switches_per_hour = "2" } })).save_roaming, true)
  end,

  ["valid main options are used"] = function(t)
    local cfg, errors = run({ main = {
      enabled = "0", ifname = "wwan0", slot = "2", tick_s = "60", margin_pct = "7.5", location = "roaming",
      outage_minutes = "0", no_data_minutes = "4.5", cooldown_minutes = "30", switch_timeout_s = "240", max_switches_per_hour = "3",
      flush_minutes = "5", flush_mb = "100", bus = "0002:01:00.0", stock_section = "modem_0002_traffic_limit",
      clock_flag = "/var/run/ntp-ok", state_dir = "/overlay/esim", run_dir = "/var/run/esim", probe = "0", leave_seed = "1",
      probe_hosts = "1.1.1.1 10.0.0.1 192.168.255.254",
    } })
    t.eq(errors, {})
    t.eq(cfg, {
      enabled = false, ifname = "wwan0", slot = 2, tick_s = 60, margin_pct = 7.5, location = "roaming",
      outage_minutes = 0, no_data_minutes = 4.5, cooldown_minutes = 30, switch_timeout_s = 240, max_switches_per_hour = 3,
      flush_minutes = 5, flush_mb = 100, profiles = {}, bus = "0002:01:00.0",
      stock_section = "modem_0002_traffic_limit", clock_flag = "/var/run/ntp-ok", state_dir = "/overlay/esim",
      run_dir = "/var/run/esim", probe = false, leave_seed = true, save_roaming = false,
      probe_hosts = { "1.1.1.1", "10.0.0.1", "192.168.255.254" },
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

  ["no_data_minutes is 0 or at least 2: a switch itself takes about a minute"] = function(t)
    local off, none = main_with("no_data_minutes", "0")
    t.eq({ off.no_data_minutes, none }, { 0, {} })
    local cfg, errors, joined = main_with("no_data_minutes", "1")
    t.eq({ cfg.no_data_minutes, #errors }, { 2, 1 })
    t.ok(joined:find("main.no_data_minutes", 1, true))
  end,

  ["margin_pct must be 0-50"] = function(t)
    t.eq((main_with("margin_pct", "0")).margin_pct, 0)
    t.eq((main_with("margin_pct", "50")).margin_pct, 50)
    local cfg, _, joined = main_with("margin_pct", "51")
    t.eq(cfg.margin_pct, 5)
    t.ok(joined:find("main.margin_pct", 1, true))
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
    for _, key in ipairs({ "outage_minutes", "no_data_minutes", "switch_timeout_s", "max_switches_per_hour", "flush_minutes",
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
    local snapshot = util.deep_copy(raw)
    config.validate(raw)
    t.eq(raw, snapshot)
  end,
}
