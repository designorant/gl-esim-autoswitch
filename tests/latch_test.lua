-- latch.lua: a prepared latch never counts as used; state.normalize keeps "prepared" and drops any other value.
local latch = require("esim_autoswitch.latch")
local state = require("esim_autoswitch.state")
local event_text = require("esim_autoswitch.event_text")
local F = require("engine_fixtures")
local A, S = F.A, F.S

local function latched(st)
  return { seed = { recovery_used = { seed = S, target = A, at = F.T0, attempt_id = "1800000000.1", state = st } } }
end

return {
  ["used: a latch without a state is used, a prepared one is not; normalize fails closed on an odd state"] =
    function(t)
      t.eq({ latch.used({}), latch.used(latched(nil).seed), latch.used(latched("prepared").seed) },
        { false, true, false })
      t.eq(state.normalize(latched("prepared")).seed.recovery_used.state, "prepared")
      t.ok(latch.used(state.normalize(latched("sent")).seed), "an odd state counts as used")
      t.ok(latch.used(state.normalize({ seed = { recovery_used = true } }).seed), "a legacy latch counts as used")
    end,

  ["dispatched marks only its own prepared attempt used, on a copy; drop returns the dropped latch"] = function(t)
    local st = latched("prepared")
    t.eq(latch.dispatched(st, "1800000000.2"), st, "another attempt's id changes nothing")
    t.eq(latch.dispatched(st, nil), st)
    local out = latch.dispatched(st, "1800000000.1")
    t.ok(latch.used(out.seed))
    t.eq(st.seed.recovery_used.state, "prepared", "the argument is not changed")
    local kept, none = latch.drop(latched(nil))
    t.eq({ kept.seed.recovery_used.target, none }, { A, nil }, "a used latch is never dropped")
    local s2, dropped = latch.drop(st)
    t.eq({ s2.seed.recovery_used, dropped.target, st.seed.recovery_used.target }, { nil, A, A })
  end,

  ["seed_unsent reads in plain words"] = function(t)
    t.eq(event_text.text({ kind = "seed_unsent", iccid = A }, function() return "Alpha" end),
      "A Seed Profile recovery switch to Alpha was prepared but never sent: recovery is still available.")
  end,
}
