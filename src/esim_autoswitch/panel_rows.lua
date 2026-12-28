-- One configured profile as the admin page shows it. Pure: reads only its arguments.
-- row(cfg, p, e, s, list, now) -> row. p: a validated config profile; e: its state entry ({} when none); s: the
-- normalized state; list: the card list (card.lua) or nil when unknown.
-- home_mcc is the effective home MCC (policy.home): the config's, else the learned one; home_source says which
-- ("config" | "learned" | "unknown"); home_country is its {iso, name} (countries.lua) or nil.
-- signal = {rat, rat_label, rsrp, at}: rat is the modem's word as stored; rat_label its display form (rat_label).
-- rat_label(rat) -> string | nil: RAT_LABELS' word for the modem's AT+QCSQ system mode; any other string unchanged.

local card = require("esim_autoswitch.card")
local countries = require("esim_autoswitch.countries")
local policy = require("esim_autoswitch.policy")
local state_mod = require("esim_autoswitch.state")
local view = require("esim_autoswitch.view")

local M = {}

-- RSRP (dBm) to 0-4 bars: 4 at >= -90, 3 at >= -100, 2 at >= -110, 1 at >= -120, else 0. These bands are this
-- project's own choice (round 10 dB steps over the usual LTE RSRP range), not taken from the firmware.
M.RSRP_BARS = { -90, -100, -110, -120 }

-- The AT+QCSQ system modes this code has seen or maps (io/modem.lua keeps the word as the modem sends it).
M.RAT_LABELS = { NOSERVICE = "No service", LTE = "LTE", ["NR5G-SA"] = "5G", ["NR5G-NSA"] = "5G NSA", WCDMA = "3G" }

function M.rat_label(rat)
  if type(rat) ~= "string" then
    return nil
  end
  return M.RAT_LABELS[rat] or rat
end

function M.signal_level(rsrp)
  if type(rsrp) ~= "number" or rsrp ~= rsrp then
    return 0
  end
  for i, floor in ipairs(M.RSRP_BARS) do
    if rsrp >= floor then
      return 5 - i
    end
  end
  return 0
end

-- used as a percentage of limit, 0-100 with one decimal; nil without a limit. A limit of 0 is full.
function M.percent(used, limit)
  if type(limit) ~= "number" then
    return nil
  end
  if limit <= 0 then
    return 100
  end
  local pct = math.floor((used or 0) * 1000 / limit + 0.5) / 10
  return math.max(0, math.min(100, pct))
end

local function signal(e)
  local s = e.signal
  if type(s) ~= "table" or type(s.at) ~= "number" then
    return nil
  end
  return { rat = type(s.rat) == "string" and s.rat or nil, rat_label = M.rat_label(s.rat), rsrp = type(s.rsrp) == "number" and s.rsrp or nil,
    at = s.at }
end

local function bytes(n)
  return state_mod.is_bytes(n) and n or 0
end

-- Whether save_roaming keeps the rest of p's data for a trip: policy.home_spent, with the roaming flag the daemon
-- predicts for a candidate, from its last readings in s (as countdown.lua).
local function roaming_saved(cfg, p, e, s)
  local network = { mcc = s.network_mcc, reg = s.network_reg }
  return policy.home_spent(cfg, p, e, policy.candidate_roaming(cfg, p, e, network, s.roaming))
end

-- The first that holds, in this order: active, cooldown, exhausted (total limit less the margin reached),
-- roaming_capped (roaming cap less the margin reached), roaming_saved, disabled, not_on_card (only when the card
-- list is known), ready.
function M.state(cfg, p, e, s, on_card, now)
  if s.active_iccid == p.iccid then
    return "active"
  elseif type(e.cooldown_until) == "number" and now < e.cooldown_until then
    return "cooldown"
  elseif policy.over(e.total, p.total_bytes, cfg.margin_pct) then
    return "exhausted"
  elseif policy.over(e.roaming, p.roaming_bytes, cfg.margin_pct) then
    return "roaming_capped"
  elseif roaming_saved(cfg, p, e, s) then
    return "roaming_saved"
  elseif not p.enabled then
    return "disabled"
  elseif on_card == false then
    return "not_on_card"
  end
  return "ready"
end

function M.row(cfg, p, e, s, list, now)
  local cooldown = type(e.cooldown_until) == "number" and now < e.cooldown_until and e.cooldown_until or nil
  local on_card = nil
  if list then
    on_card = card.find(list, p.iccid) ~= nil
  end
  local sig = signal(e)
  local home, home_source = policy.home(p, e)
  return {
    iccid = p.iccid, name = card.name(p.iccid, p, list), config_name = p.name ~= p.iccid and p.name or nil,
    enabled = p.enabled, on_card = on_card, active = s.active_iccid == p.iccid,
    state = M.state(cfg, p, e, s, on_card, now),
    total_bytes = bytes(e.total), total_limit_bytes = p.total_bytes,
    roaming_bytes = bytes(e.roaming), roaming_limit_bytes = p.roaming_bytes,
    used_percent = M.percent(bytes(e.total), p.total_bytes),
    roaming_percent = M.percent(bytes(e.roaming), p.roaming_bytes),
    next_reset = view.next_reset(p, e), config_next_reset = p.next_reset, ["repeat"] = p.repeat_rule,
    home_mcc = home, home_source = home_source, home_country = countries.by_mcc(home),
    cooldown_until = cooldown, signal = sig, signal_level = M.signal_level(sig and sig.rsrp),
  }
end

return M
