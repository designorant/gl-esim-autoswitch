-- dispatch.lua: the snapshot's undo, the final check and the restart rule, as pure functions.
local dispatch = require("esim_autoswitch.dispatch")
local latch = require("esim_autoswitch.latch")
local state = require("esim_autoswitch.state")
local F = require("engine_fixtures")
local A, B, S, T0 = F.A, F.B, F.S, F.T0

local ID = "1800000000.1"

-- A state mid-attempt: A left for B at T0 after an outage that began at T0 - 900, A put in cooldown.
local function attempt(over)
  local undo = { outage_since = T0 - 900, cooldown_until = T0 - 5 }
  return F.state(F.merge({ switch_times = { T0 - 2000, T0 }, outage_since = nil,
    profiles = { [A] = { total = 0, roaming = 0, cooldown_until = T0 + 3600 } },
    switch = { from = A, to = B, started_at = T0, bytes = 0, roaming_bytes = 0, state = "prepared", undo = undo } },
    over))
end

local function seed_attempt(stage)
  local st = attempt()
  st.switch.from, st.switch.to, st.switch.undo.attempt = S, A, ID
  st.seed = { recovery_used = { seed = S, target = A, at = T0, attempt_id = ID, state = stage } }
  return st
end

return {
  ["restore puts back the outage timer, the source's cooldown and the fuse slot, and drops the switch"] = function(t)
    local st = attempt()
    local out = dispatch.restore(st)
    t.eq({ out.switch, out.outage_since, out.profiles[A].cooldown_until }, { nil, T0 - 900, T0 - 5 })
    t.eq(out.switch_times, { T0 - 2000 }, "only this attempt's slot")
    t.eq(st.switch.to, B, "the argument is not changed")
  end,

  ["restore clears the latch the attempt set while it is prepared, never a further one"] = function(t)
    t.eq(dispatch.restore(seed_attempt("prepared")).seed.recovery_used, nil)
    t.eq(dispatch.restore(seed_attempt("dispatching")).seed.recovery_used.state, "dispatching")
    local other = seed_attempt("prepared")
    other.seed.recovery_used.attempt_id = "1800000000.2"
    t.eq(dispatch.restore(other).seed.recovery_used.attempt_id, "1800000000.2", "another attempt's latch stays")
  end,

  ["dispatching saves the intent; sent drops the record's undo and uses the latch"] = function(t)
    local d = dispatch.dispatching(seed_attempt("prepared"))
    t.eq({ d.switch.state, d.switch.undo, d.seed.recovery_used.state }, { nil, nil, "dispatching" })
    t.ok(latch.used(d.seed), "dispatching counts as used")
    local s = dispatch.sent(d, ID)
    t.eq({ s.switch.state, s.seed.recovery_used.state }, { nil, nil })
  end,

  ["check: unreadable, off, source, target, in that order; nil sends"] = function(t)
    local raw = { main = {}, profiles = { { iccid = A, total_gb = "10" }, { iccid = B, total_gb = "10" } } }
    local obs = F.obs({ esim = F.esim(A) })
    local st = F.state()
    local a = { iccid = B }
    t.eq(dispatch.check(nil, "no package", a, st, obs), "unreadable")
    t.eq(dispatch.check(raw, "partial", a, st, obs), "unreadable")
    t.eq(dispatch.check({ main = { enabled = "0" }, profiles = raw.profiles }, nil, a, st, obs), "off")
    t.eq(dispatch.check({ main = { leave_seed = "0" }, profiles = raw.profiles }, nil, { iccid = A,
      seed_attempt = ID }, st, F.obs({ esim = F.esim(S) })), "off", "recovery needs leave_seed")
    t.eq(dispatch.check({ main = {}, profiles = { raw.profiles[2] } }, nil, a, st, obs), "source",
      "the source is no longer managed")
    t.eq(dispatch.check({ main = {}, profiles = { raw.profiles[1] } }, nil, a, st, obs), "target")
    t.eq(dispatch.check(raw, nil, a, st, obs), nil)
  end,

  ["recover: prepared switch undone with one event; a further-along latch counts as sent"] = function(t)
    local out, e = dispatch.recover(attempt())
    t.eq({ out.switch, out.switch_times, e }, { nil, { T0 - 2000 }, { kind = "switch_unsent", from = A, to = B } })
    out, e = dispatch.recover(seed_attempt("prepared"))
    t.eq({ out.switch, out.seed.recovery_used, e }, { nil, nil, { kind = "seed_unsent", iccid = A } })
    for _, stage in ipairs({ "dispatching", false }) do -- false: used (no state field)
      out, e = dispatch.recover(seed_attempt(stage or nil))
      t.eq({ out.switch.to, out.switch.state, e }, { A, nil, nil }, tostring(stage))
      t.ok(latch.used(out.seed))
    end
    local sent = attempt()
    sent.switch.state, sent.switch.undo = nil, nil
    t.eq({ dispatch.recover(sent).switch.to, select(2, dispatch.recover(sent)) }, { B, nil }, "a sent switch stays")
  end,

  ["latch.merge: the further-along copy of the same attempt wins; another attempt never"] = function(t)
    local prepared, dispatching = seed_attempt("prepared"), seed_attempt("dispatching")
    t.eq(latch.merge(prepared, dispatching).seed.recovery_used.state, "dispatching")
    t.eq(latch.merge(dispatching, prepared).seed.recovery_used.state, "dispatching")
    local rearmed = seed_attempt("prepared")
    rearmed.seed.recovery_used = nil
    t.eq(latch.merge(rearmed, seed_attempt(nil)).seed.recovery_used, nil, "a cleared latch is not brought back")
  end,

  ["normalize keeps a prepared record's undo and a dispatching latch; drops odd values"] = function(t)
    local n = state.normalize(seed_attempt("dispatching"))
    t.eq({ n.switch.state, n.switch.undo.attempt, n.seed.recovery_used.state }, { "prepared", ID, "dispatching" })
    local odd = attempt()
    odd.switch.state, odd.switch.undo = "sent", { outage_since = "x" }
    n = state.normalize(odd)
    t.eq({ n.switch.state, n.switch.undo }, { nil, nil })
    odd.switch.state = "prepared"
    t.eq(state.normalize(odd).switch.undo, {}, "a prepared record keeps an (empty) undo")
  end,
}
