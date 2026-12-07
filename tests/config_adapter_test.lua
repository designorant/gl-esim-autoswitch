-- Config: the adapter options (bus, stock_section, clock_flag, state_dir, run_dir). Their values reach command
-- lines and paths, so anything outside the strict pattern falls back to the default with an error.
local F = require("config_fixtures")
local DEFAULTS, main_with = F.DEFAULTS, F.main_with

local HOSTILE = "x'; rm -rf /; '"

-- Asserts that value falls back to the default with one error naming the option and the default.
local function rejected(t, key, value)
  local cfg, errors, joined = main_with(key, value)
  t.eq(cfg[key], DEFAULTS[key], key .. " " .. tostring(value))
  t.eq(#errors, 1, key .. " " .. tostring(value) .. " errors")
  t.ok(joined:find("main." .. key .. ":", 1, true), joined)
  t.ok(joined:find("using " .. DEFAULTS[key], 1, true), joined)
end

local function accepted(t, key, value)
  local cfg, errors = main_with(key, value)
  t.eq(errors, {}, key .. " " .. value)
  t.eq(cfg[key], value, key)
end

return {
  ["bus takes hex digits, colons and dots"] = function(t)
    accepted(t, "bus", "0001:01:00.0")
    accepted(t, "bus", "0000:ab:CD.1")
    for _, bad in ipairs({ HOSTILE, "1-1.2", "0001:01:00.0 ", "0001;reboot", "$(id)" }) do
      rejected(t, "bus", bad)
    end
  end,

  ["stock_section takes a UCI section name"] = function(t)
    accepted(t, "stock_section", "modem_0001_traffic_limit")
    for _, bad in ipairs({ HOSTILE, "a.b", "a-b", "a b", "@modem[0]" }) do
      rejected(t, "stock_section", bad)
    end
  end,

  ["clock_flag takes an absolute path or none; empty is missing (UCI does not store '')"] = function(t)
    accepted(t, "clock_flag", "/var/state/ntp_ok")
    accepted(t, "clock_flag", "none")
    local cfg, errors = main_with("clock_flag", "")
    t.eq(cfg.clock_flag, DEFAULTS.clock_flag, "empty is the default path")
    t.eq(errors, {})
    for _, bad in ipairs({ HOSTILE, "tmp/flag", "/tmp/a b", "/tmp/$(id)", "/", "~/flag" }) do
      rejected(t, "clock_flag", bad)
    end
  end,

  ["state_dir and run_dir take absolute paths"] = function(t)
    for _, key in ipairs({ "state_dir", "run_dir" }) do
      accepted(t, key, "/overlay/esim_autoswitch-2.d")
      for _, bad in ipairs({ HOSTILE, "relative", "/tmp/a b", "/", "/tmp/x;y" }) do
        rejected(t, key, bad)
      end
      local cfg, errors = main_with(key, "")
      t.eq(cfg[key], DEFAULTS[key], key .. " empty is missing")
      t.eq(errors, {})
    end
  end,

  ["non-string values fall back with an error"] = function(t)
    for _, key in ipairs({ "bus", "stock_section", "clock_flag", "state_dir", "run_dir" }) do
      local cfg, errors = main_with(key, { "/a", "/b" })
      t.eq(cfg[key], DEFAULTS[key], key)
      t.eq(#errors, 1, key)
    end
  end,

  ["location still falls back to auto with its message"] = function(t)
    local cfg, _, joined = main_with("location", "mars")
    t.eq(cfg.location, "auto")
    t.ok(joined:find("main.location: 'mars' is not auto, home or roaming; using auto", 1, true), joined)
  end,
}
