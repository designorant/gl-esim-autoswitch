-- The Seed Profile countdown, one rule for the admin page (panel.lua) and `status` (view.lua). Pure.
-- of(cfg, s, list, now, mono_now) -> target, switch_at | nil: the profile the countdown names and when the daemon
--   would switch (seed.switch_at; nil without mono_now). A target only while the rule is on (seed.on), the latch is
--   clear, the timer runs (seed.dead_since) with a target, and that target is eligible (policy.target_ok) with the
--   inputs the daemon's own pick uses: the current config, the fresh card list (list) and the daemon's last readings
--   in s (roaming, network_mcc, network_reg). So neither caller names a profile absent from the current config.
--   s: the saved state (s.seed may be missing).

local seed = require("esim_autoswitch.seed")
local latch = require("esim_autoswitch.latch")
local policy = require("esim_autoswitch.policy")

local M = {}

function M.of(cfg, s, list, now, mono_now)
  local sd = type(s) == "table" and type(s.seed) == "table" and s.seed or {}
  local target = sd.target
  if latch.used(sd) or not seed.on(cfg) or type(sd.dead_since) ~= "number" or type(target) ~= "string" then
    return nil
  end
  local obs = { esim = { profiles = list }, now = now, mcc = s.network_mcc, reg = s.network_reg }
  if not policy.target_ok(cfg, s, obs, s.roaming, target) then
    return nil
  end
  return target, seed.switch_at(cfg, sd, now, mono_now)
end

return M
