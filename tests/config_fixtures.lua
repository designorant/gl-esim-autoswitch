-- Builders shared by the config suites. Not a suite itself (the runner loads tests/*_test.lua only).

local config = require("esim_autoswitch.config")

local C = {}

C.A = "89000000000000000011"
C.B = "89000000000000000022"
C.C = "89000000000000000033"

C.DEFAULTS = {
  enabled = true, ifname = "rmnet_mhi0", slot = 1, tick_s = 30, margin_pct = 5, location = "auto",
  outage_minutes = 10, no_data_minutes = 3, cooldown_minutes = 60, switch_timeout_s = 180, max_switches_per_hour = 6,
  flush_minutes = 10, flush_mb = 50, profiles = {}, probe = true, leave_seed = false, save_roaming = false,
  probe_hosts = { "8.8.8.8", "9.9.9.9" },
  bus = "0001:01:00.0", stock_section = "modem_0001_traffic_limit", clock_flag = "/tmp/modem-ntp-valid",
  state_dir = "/etc/esim_autoswitch", run_dir = "/tmp/esim_autoswitch",
}

-- Validates and returns cfg, errors and the errors joined with "\n" for pattern checks.
function C.run(raw)
  local cfg, errors = config.validate(raw)
  return cfg, errors, table.concat(errors, "\n")
end

function C.main_with(key, value)
  return C.run({ main = { [key] = value } })
end

-- Validates one profile (ICCID A plus opts); returns the validated profile, errors and the joined errors.
function C.profile(opts)
  local p = { iccid = C.A }
  for k, v in pairs(opts or {}) do
    p[k] = v
  end
  local cfg, errors, joined = C.run({ profiles = { p } })
  return cfg.profiles[1], errors, joined
end

return C
