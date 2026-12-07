-- The daemon revalidates a switch's target against the settings as they are now, before the switch is recorded and
-- again just before the enable: a target removed, disabled or no longer eligible is never enabled.
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, B, S = EF.A, EF.B, EF.S

local MAIN = { enabled = "1", leave_seed = "1", outage_minutes = "1" }
local RAW = D.raw(MAIN)

-- Every tick 30 s later, on the seed with no bearer; o.over(h) runs before each reading.
local function seed_harness(o)
  o = o or {}
  return D.harness({ raw = RAW, state = EF.state({ active_iccid = S }), on_save = o.on_save, build = function(h)
    h.clock = h.clock + 30
    if o.over then
      o.over(h)
    end
    return EF.obs({ now = h.clock, mono = h.clock - EF.T0, tick_no = #h.builds, esim = EF.esim(S), reg = "none",
      has_ip = false, has_ip4 = false, has_ip6 = false })
  end })
end

local function run(h, n)
  local c = h.d.start()
  for _ = 1, n do
    c = h.d.step(c)
  end
  return c
end

local function enables(h)
  local out = {}
  for _, call in ipairs(h.calls) do
    if call:find("^enable") then
      out[#out + 1] = call
    end
  end
  return out
end

-- The settings with only B, or with A disabled.
local WITHOUT_A = { main = MAIN, profiles = { { iccid = B, total_gb = "10" } } }
local A_OFF = { main = MAIN, profiles = { { iccid = A, total_gb = "10", enabled = "0" }, { iccid = B, total_gb = "10" } } }

local function vetoed_at_due_tick(t, fresh)
  local h = seed_harness({ over = function(hh)
    if #hh.builds == 4 then -- the due tick's readings; the daemon's copy was loaded before them
      hh.raw = fresh
    end
  end })
  local c = run(h, 4)
  t.eq(enables(h), {})
  t.eq({ c.state.switch, c.state.seed.recovery_used, c.state.seed.attempts }, {}, "no attempt recorded")
  t.eq(c.state.switch_times, {}, "no fuse slot")
  t.eq({ #D.kinds(h, "switch_start"), #D.kinds(h, "seed_cancel") }, { 0, 0 })
end

return {
  ["seed recovery: target removed during the due tick's readings: not recorded, not enabled"] = function(t)
    vetoed_at_due_tick(t, WITHOUT_A)
  end,

  ["seed recovery: target disabled during the due tick's readings: not recorded, not enabled"] = function(t)
    vetoed_at_due_tick(t, A_OFF)
  end,

  ["seed recovery: target removed during the attempt's save: cancelled, latch and fuse slot given back"] = function(t)
    local h = seed_harness({ on_save = function(hh, path, st)
      if path == D.FLASH and st.switch ~= nil then
        hh.raw = WITHOUT_A
      end
    end })
    local c = run(h, 4)
    t.eq(enables(h), {})
    t.eq({ c.state.switch, c.state.seed.recovery_used }, {}, "the latch is not used up")
    t.eq(c.state.switch_times, {})
    t.eq(D.kinds(h, "seed_cancel")[1].reason, "target")
    t.eq(h.saved[D.FLASH].switch, nil, "the undone attempt is saved")
  end,

  ["limit switch: target removed between decision and dispatch: not recorded, not enabled"] = function(t)
    local h = D.harness({ state = D.full_state(), build = function(hh)
      hh.raw = { main = {}, profiles = { { iccid = A, total_gb = "10" } } } -- B removed during the readings
      return EF.obs({ now = hh.clock })
    end })
    local c = run(h, 1)
    t.eq(enables(h), {})
    t.eq({ c.state.switch, c.state.switch_times }, { nil, {} }, "no switch, no fuse slot")
    t.eq(#D.kinds(h, "switch_start"), 0)
  end,

  ["limit switch: target disabled during the switch's save: cancelled and saved, never enabled"] = function(t)
    local h = D.harness({ state = D.full_state(), on_save = function(hh, path, st)
      if path == D.FLASH and st.switch ~= nil then
        hh.raw = { main = {}, profiles = { { iccid = A, total_gb = "10" }, { iccid = B, total_gb = "10", enabled = "0" } } }
      end
    end })
    local c = run(h, 1)
    t.eq(enables(h), {})
    t.eq({ c.state.switch, c.state.switch_times }, { nil, {} })
    t.eq(D.kinds(h, "switch_cancel")[1].reason, "target")
    t.eq(h.saved[D.FLASH].switch, nil, "the undone switch is on flash")
  end,

  ["limit switch: unreadable settings at dispatch count as a veto (fails closed)"] = function(t)
    local h = D.harness({ state = D.full_state(), build = function(hh)
      hh.load_err = "no package"
      return EF.obs({ now = hh.clock })
    end })
    run(h, 1)
    t.eq(enables(h), {})
  end,

  ["limit switch: an unchanged target is enabled as before"] = function(t)
    local h = D.harness({ state = D.full_state() })
    run(h, 1)
    t.eq(enables(h), { "enable:" .. B })
  end,
}
