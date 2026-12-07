-- daemon: the want_signal question it passes to observe.build (signal_rule), computed from the state and the
-- previous tick's active profile.
local EF = require("engine_fixtures")
local D = require("daemon_fixtures")
local A, B = EF.A, EF.B

-- Ticks whose first observation carries a reading that shows service (the activation is then no longer due).
local function reads_service_first(h, n)
  return EF.obs({ now = h.clock, signal = n == 1 and { rat = "LTE", rsrp = -90 } or nil })
end

local function with_signal(iccid, sig)
  local s = D.full_state()
  s.profiles[iccid] = s.profiles[iccid] or { total = 10 * EF.GB, roaming = 0 }
  s.profiles[iccid].signal = sig
  return s
end

return {
  ["the first tick on a profile asks for a signal even when one is stored; the next does not"] = function(t)
    local h = D.harness({ state = with_signal(A, { rat = "LTE", rsrp = -100, at = EF.T0 - 60 }),
      build = reads_service_first })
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
    local h = D.harness({ state = with_signal(A, { rat = "NR5G-SA", raw = { -90 }, at = EF.T0 - 60 }),
      build = reads_service_first })
    local c = h.d.step(h.d.start())
    c = h.d.step(c)
    c = h.d.step(c)
    t.eq({ h.builds[1].want_signal(A), h.builds[2].want_signal(A), h.builds[3].want_signal(A) },
      { true, false, false })
  end,

  -- A harness whose ticks read the card and signal from the lists: script[i] = {active, signal}.
  ["an old LTE reading on B is refreshed after its first activation tick returns NOSERVICE"] = function(t)
    local old = { rat = "LTE", rsrp = -100, at = EF.T0 - 1000 }
    local script = { { A, nil }, { B, { rat = "NOSERVICE", raw = {} } }, { B, nil }, { B, nil }, { B, { rat = "LTE", rsrp = -90 } },
      { B, nil } }
    local h
    h = D.harness({ state = with_signal(B, old), build = function(hh, n)
      local step = script[n]
      return EF.obs({ now = hh.clock, esim = EF.esim(step[1]), signal = step[2] })
    end })
    local c = h.d.start()
    local asked = {}
    for i = 1, #script do
      c = h.d.step(c)
      asked[i] = h.builds[i].want_signal(script[i][1])
    end
    t.eq(asked, { true, true, true, true, true, false }, "B asked on every tick until a service reading lands")
  end,

  ["the signal_due flag clears after the first service reading and no extra read is asked after it"] = function(t)
    local lte = { rat = "LTE", rsrp = -90 }
    local h
    h = D.harness({ state = with_signal(A, { rat = "LTE", rsrp = -100, at = EF.T0 - 60 }), build = function(hh, n)
      return EF.obs({ now = hh.clock, esim = EF.esim(A), signal = n == 1 and lte or nil })
    end })
    local c = h.d.start()
    t.eq(c.signal_due, true, "a new run starts an activation")
    c = h.d.step(c)
    t.eq(c.signal_due, false)
    c = h.d.step(c)
    t.eq({ h.builds[1].want_signal(A), h.builds[2].want_signal(A) }, { true, false })
  end,

  ["an unreadable signal (nil) keeps the activation due"] = function(t)
    local h = D.harness({ state = with_signal(A, { rat = "LTE", rsrp = -100, at = EF.T0 - 60 }) })
    local c = h.d.step(h.d.start())
    c = h.d.step(c)
    t.eq(c.signal_due, true)
    t.eq(h.builds[2].want_signal(A), true)
  end,

  ["a valid card reading with no active profile makes the profile's return a first tick"] = function(t)
    local esims = { EF.esim(A), { profiles = { { iccid = A }, { iccid = B } } }, EF.esim(A) }
    local h = D.harness({ state = with_signal(A, { rat = "LTE", rsrp = -100, at = EF.T0 - 60 }), build = function(hh, n)
      return EF.obs({ now = hh.clock, esim = esims[n], signal = n == 1 and { rat = "LTE", rsrp = -90 } or nil })
    end })
    local c = h.d.start()
    for _ = 1, 3 do
      c = h.d.step(c)
    end
    t.eq(h.builds[3].want_signal(A), true, "A returned after a confirmed zero-active tick")
  end,

  ["an unreadable card tick keeps the previous active profile"] = function(t)
    local esims = { EF.esim(A), EF.NONE, EF.esim(A) }
    local h = D.harness({ state = with_signal(A, { rat = "LTE", rsrp = -100, at = EF.T0 - 60 }), build = function(hh, n)
      return EF.obs({ now = hh.clock, esim = esims[n], signal = n == 1 and { rat = "LTE", rsrp = -90 } or nil })
    end })
    local c = h.d.start()
    for _ = 1, 3 do
      c = h.d.step(c)
    end
    t.eq(c.prev_active, A)
    t.eq(h.builds[3].want_signal(A), false, "same profile, service stored, activation settled")
  end,
}
