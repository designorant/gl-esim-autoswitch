-- daemon: a restart starts from a fresh counter baseline (K5) and resolves a switch it interrupted (K6).
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, B, GB, T0 = EF.A, EF.B, EF.GB, EF.T0

local IF = "rmnet_mhi0"

-- A harness whose observations come from obs_for(n) merged over a healthy EF.obs at the harness clock.
local function harness(state, obs_for)
  return D.harness({ state = state, build = function(h, n)
    h.clock = h.clock + 30
    return EF.merge(EF.obs({ now = h.clock }), obs_for(n))
  end })
end

-- A state saved mid-switch from A to B, 100 s before the restart, with 500 bytes pending.
local function mid_switch(over)
  return EF.state(EF.merge({ switch = { from = A, to = B, started_at = T0 - 100, bytes = 500, roaming_bytes = 0 },
    switch_times = { T0 - 100 } }, over))
end

local function kinds(h)
  local out = {}
  for _, e in ipairs(h.events) do
    out[#out + 1] = e.event.kind
  end
  return out
end

return {
  ["K5 a restart books nothing on its first tick, however far the counters moved"] = function(t)
    local saved = EF.state({ last = { rx = 1000, tx = 2000, ifname = IF }, profiles = { [A] = { total = 7, roaming = 0 } } })
    local h = harness(saved, function(n)
      return { bytes = { rx = 1000 + 5 * GB + 100 * (n - 1), tx = 2000 } }
    end)
    local c = h.d.step(h.d.start())
    t.eq(c.state.profiles[A].total, 7, "zero bytes booked")
    t.eq(c.state.last, { rx = 1000 + 5 * GB, tx = 2000, ifname = IF }, "the first tick only sets a baseline")
    t.eq(saved.last, { rx = 1000, tx = 2000, ifname = IF }, "the loaded state is not mutated")
    c = h.d.step(c)
    t.eq(c.state.profiles[A].total, 107, "the next tick books normally")
  end,

  ["K5 bytes pending in an interrupted switch are kept"] = function(t)
    local h = harness(mid_switch({ last = { rx = 9, tx = 0, ifname = IF } }), function()
      return { esim = EF.NONE, bytes = { rx = 5 * GB, tx = 0 } }
    end)
    local c = h.d.step(h.d.start())
    t.eq(c.state.switch.bytes, 500)
  end,

  ["K6 the card shows the target: the interrupted switch completes"] = function(t)
    local h = harness(mid_switch(), function()
      return { esim = EF.esim(B) }
    end)
    local c = h.d.start()
    t.eq(c.state.switch.resumed, true, "marked on start")
    c = h.d.step(c)
    t.eq(kinds(h), { "switch_done" })
    t.eq(c.state.switch, nil)
    t.eq(c.state.profiles[B].total, 500)
  end,

  ["K6 the card still shows the old profile: abandoned, no cooldown, and decided again at once"] = function(t)
    local h = harness(mid_switch({ profiles = { [A] = { total = 10 * GB, roaming = 0 } } }), function()
      return { esim = EF.esim(A) }
    end)
    local c = h.d.step(h.d.start())
    t.eq(kinds(h), { "switch_abandoned", "switch_start" })
    t.eq(D.kinds(h, "switch_abandoned")[1], { at = T0 + 30, kind = "switch_abandoned", from = A, to = B })
    t.eq((c.state.profiles[B] or {}).cooldown_until, nil, "no cooldown on the target")
    t.eq(c.state.profiles[A].total, 10 * GB + 500, "the pending bytes go to the old profile")
    t.eq(h.calls, { "log:switch_abandoned", "save:" .. D.FLASH, "save:" .. D.LIVE, "enable:" .. B,
      "log:switch_start", "save:" .. D.LIVE },
      "saved to flash, then the enable is sent again")
    t.eq(c.state.switch_times, { T0 - 100, T0 + 30 }, "the fuse counts both")
  end,

  ["K6 abandoned with the old profile still usable: no new switch"] = function(t)
    local h = harness(mid_switch(), function()
      return { esim = EF.esim(A) }
    end)
    local c = h.d.step(h.d.start())
    t.eq(kinds(h), { "switch_abandoned" })
    t.eq(c.state.switch, nil)
    t.eq(c.state.active_iccid, A)
  end,

  ["K6 no eSIM reading: the interrupted switch keeps waiting"] = function(t)
    local reading = EF.NONE
    local h = harness(mid_switch(), function()
      return { esim = reading }
    end)
    local c = h.d.start()
    for _ = 1, 10 do
      c = h.d.step(c)
    end
    t.eq(kinds(h), {})
    t.eq(c.state.switch.resumed, true, "300 s without a reading")
    reading = EF.esim(B)
    c = h.d.step(c)
    t.eq(kinds(h), { "switch_done" })
  end,
}
