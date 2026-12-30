-- The engine's state: a fresh one, and a loaded one made safe to tick. Pure.
-- new() -> state. normalize(state) -> a deep copy with missing or odd fields replaced by their defaults.

local util = require("esim_autoswitch.util")

local M = {}

-- The registration readings io/modem gives (state.network_reg keeps the last one).
M.REGS = { home = true, roaming = true, none = true, limited = true }

M.ALERTS = { "exhausted", "fuse", "stock_cap", "unmanaged", "no_interface", "seed_stuck",
  "roaming_spent" }
local ALERTS = M.ALERTS

function M.new()
  return {
    version = 1, switch_times = {}, profiles = {}, unsaved_bytes = 0,
    alerts = { exhausted = false, fuse = false, stock_cap = false, unmanaged = false, no_interface = false,
      seed_stuck = false, roaming_spent = false },
  }
end

-- A finite byte count >= 0.
function M.is_bytes(n)
  return type(n) == "number" and n == n and n >= 0 and n < math.huge
end
local is_bytes = M.is_bytes

-- The setup-profile rule's state (seed.lua): {iccid, dead_since, since_mono, last_mono, last_tick, readings, target,
-- episode, attempts, rearm_id, recovery_used = {seed, target, at, attempt_id, state}}. A timer without its ICCID is dropped,
-- and the target goes with it. rearm_id: the last rearm request the daemon handled (util.valid_token), so a request
-- file left by a failed unlink is never applied twice. A recovery_used that is anything but nil or false stays set
-- (fails closed: no second automatic attempt); its odd fields are dropped, and a latch without a valid attempt_id
-- (one saved before ids existed) gets "legacy". Its state is "prepared", "dispatching" (latch.lua) or absent
-- (used): any other value is dropped, so the latch counts as used.
local function seed_state(v)
  v = type(v) == "table" and v or {}
  local out = {}
  if util.valid_iccid(v.iccid) and type(v.dead_since) == "number" then
    out.iccid, out.dead_since = v.iccid, v.dead_since
    out.target = util.valid_iccid(v.target) and v.target or nil
    for _, k in ipairs({ "since_mono", "last_mono", "last_tick", "readings" }) do
      out[k] = type(v[k]) == "number" and v[k] or nil
    end
  end
  out.episode = util.valid_iccid(v.episode) and v.episode or nil
  out.attempts = (type(v.attempts) == "number" and v.attempts >= 0 and v.attempts < 1e15) and v.attempts or nil
  out.rearm_id = util.valid_token(v.rearm_id) and v.rearm_id or nil
  local used = v.recovery_used
  if used ~= nil and used ~= false then
    used = type(used) == "table" and used or {}
    out.recovery_used = { seed = util.valid_iccid(used.seed) and used.seed or nil,
      target = util.valid_iccid(used.target) and used.target or nil, at = type(used.at) == "number" and used.at or nil,
      attempt_id = util.valid_token(used.attempt_id) and used.attempt_id or "legacy",
      state = (used.state == "prepared" or used.state == "dispatching") and used.state or nil }
  end
  return out
end

-- The save hold (tick.hold) of a profile entry or an undo record is two fields, always written together: its end,
-- save_hold_until, and its number in the order of rejection, save_hold_seq. copy_hold(to, from) gives `to` the hold of
-- `from`; from nil, or an odd end: none. A hold saved before the numbers has none.
function M.copy_hold(to, from)
  local ends, seq = from and from.save_hold_until, from and from.save_hold_seq
  to.save_hold_until = type(ends) == "number" and ends or nil
  to.save_hold_seq = to.save_hold_until and type(seq) == "number" and seq or nil
end

-- The outage timers (policy.outage, policy.no_data) are two times, always written together. copy_timers(to, from) gives
-- `to` those of `from`; from nil, or an odd time: none.
function M.copy_timers(to, from)
  for _, name in ipairs({ "outage_since", "no_data_since" }) do
    local at = from and from[name]
    to[name] = type(at) == "number" and at or nil
  end
end

-- A pending switch's dispatch fields (dispatch.lua): state "prepared" or absent (sent); undo {outage_since,
-- no_data_since, cooldown_until, cooldown_from, save_hold_until, save_hold_seq, attempt, slot} with odd fields dropped. A prepared
-- record keeps an undo table, even an empty one.
local function undo_state(sw)
  local u = sw.state == "prepared" and (type(sw.undo) == "table" and sw.undo or {}) or nil
  sw.state = u and "prepared" or nil
  sw.undo = u and { cooldown_until = type(u.cooldown_until) == "number" and u.cooldown_until or nil,
    cooldown_from = type(u.cooldown_from) == "number" and u.cooldown_from or nil,
    attempt = util.valid_token(u.attempt) and u.attempt or nil,
    slot = type(u.slot) == "number" and u.slot or nil } or nil
  if u then
    M.copy_timers(sw.undo, u)
    M.copy_hold(sw.undo, u)
  end
end

-- A deep copy of a state as loaded from JSON, with missing or odd fields replaced by their defaults and profile
-- entries that are not tables dropped. A learned_mcc (the home MCC learned while the profile was active) that is
-- not 3 digits is dropped, and so is save_switch, which an earlier version kept.
function M.normalize(state)
  local s = util.deep_copy(type(state) == "table" and state or {})
  s.version = s.version or 1
  if type(s.switch_times) ~= "table" then
    s.switch_times = {}
  end
  local profiles = {}
  for iccid, e in pairs(type(s.profiles) == "table" and s.profiles or {}) do
    profiles[iccid] = type(e) == "table" and e or nil
    if type(e) == "table" then
      e.learned_mcc = util.valid_mcc(e.learned_mcc) and e.learned_mcc or nil
      M.copy_hold(e, e)
    end
  end
  s.profiles = profiles
  local alerts = type(s.alerts) == "table" and s.alerts or {}
  s.alerts = {}
  for _, name in ipairs(ALERTS) do
    s.alerts[name] = alerts[name] == true
  end
  -- Why no profile can be used (policy.blocked), only while exhausted is on; event_text.lua ignores odd fields in it.
  s.exhausted_by = s.alerts.exhausted and type(s.exhausted_by) == "table" and s.exhausted_by or nil
  s.exhausted_basis = s.exhausted_by and type(s.exhausted_basis) == "string" and s.exhausted_basis or nil
  if type(s.unsaved_bytes) ~= "number" then
    s.unsaved_bytes = 0
  end
  if not util.valid_mcc(s.network_mcc) then
    s.network_mcc = nil
  end
  if not M.REGS[s.network_reg] then
    s.network_reg = nil
  end
  if type(s.last_tick_at) ~= "number" then
    s.last_tick_at = nil
  end
  M.copy_timers(s, s)
  local sw = s.switch
  if type(sw) ~= "table" or type(sw.from) ~= "string" or type(sw.to) ~= "string"
    or type(sw.started_at) ~= "number" then
    s.switch = nil
  else
    sw.bytes = is_bytes(sw.bytes) and sw.bytes or 0
    sw.roaming_bytes = is_bytes(sw.roaming_bytes) and sw.roaming_bytes or 0
    sw.unsampled = sw.unsampled == true or nil
    sw.resumed = sw.resumed == true or nil
    undo_state(sw)
  end
  s.save_switch = nil
  s.seed = seed_state(s.seed)
  return s
end

return M
