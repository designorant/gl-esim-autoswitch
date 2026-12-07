-- daemon: the want_signal question it passes to observe.build (signal_rule), computed from the state and the
-- previous tick's active profile.
local EF = require("engine_fixtures")
local D = require("daemon_fixtures")
local A, B = EF.A, EF.B

local function with_signal(iccid, sig)
  local s = D.full_state()
  s.profiles[iccid].signal = sig
  return s
end

return {
  ["the first tick on a profile asks for a signal even when one is stored; the next does not"] = function(t)
    local h = D.harness({ state = with_signal(A, { rat = "LTE", rsrp = -100, at = EF.T0 - 60 }) })
    local c = h.d.step(h.d.start())
    c = h.d.step(c)
    t.eq(type(h.builds[1].want_signal), "function")
    t.eq(h.builds[1].want_signal(A), true, "no previous tick")
    t.eq(h.builds[2].want_signal(A), false, "same profile, stored reading shows service")
    t.eq(h.builds[2].want_signal(B), true, "another profile than last tick")
  end,

  ["a profile whose stored signal is NOSERVICE is asked about on every tick"] = function(t)
    local h = D.harness({ state = with_signal(A, { rat = "NOSERVICE", raw = {}, at = EF.T0 - 60 }) })
    local c = h.d.step(h.d.start())
    c = h.d.step(c)
    c = h.d.step(c)
    t.eq({ h.builds[2].want_signal(A), h.builds[3].want_signal(A) }, { true, true })
  end,

  ["a profile with a stored NR5G-SA reading (no rsrp) is not asked about on a later tick"] = function(t)
    local h = D.harness({ state = with_signal(A, { rat = "NR5G-SA", raw = { -90 }, at = EF.T0 - 60 }) })
    local c = h.d.step(h.d.start())
    c = h.d.step(c)
    c = h.d.step(c)
    t.eq({ h.builds[1].want_signal(A), h.builds[2].want_signal(A), h.builds[3].want_signal(A) },
      { true, false, false })
  end,
}
