-- The setup-profile latch in two durable steps: the attempt's flash save holds it prepared; it is used only once
-- the enable is dispatched. A prepared latch found at start-up, or with no switch pending, is cleared and logged
-- once: a crash can never leave a used latch for an enable that was not sent.
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local latch = require("esim_autoswitch.latch")
local A, S = EF.A, EF.S

local RAW = D.raw({ enabled = "1", leave_seed = "1", outage_minutes = "1" })
local OFF = D.raw({ enabled = "1", leave_seed = "0", outage_minutes = "1" })

-- Every tick 30 s later, on the seed with no bearer.
local function seed_harness(o)
  o = o or {}
  return D.harness({ raw = RAW, state = o.state or EF.state({ active_iccid = S }), fail = o.fail, on_save = o.on_save,
    build = function(h)
      h.clock = h.clock + 30
      return EF.obs({ now = h.clock, mono = h.clock - EF.T0, tick_no = #h.builds, esim = EF.esim(S), reg = "none",
        has_ip = false, has_ip4 = false, has_ip6 = false })
    end })
end

local function run(h, n, c)
  c = c or h.d.start()
  for _ = 1, n do
    c = h.d.step(c)
  end
  return c
end

local function count(h, pattern)
  local n = 0
  for _, call in ipairs(h.calls) do
    n = n + (call:find(pattern) and 1 or 0)
  end
  return n
end

-- The flash state as a restart loads it.
local function reloaded(h)
  local st = EF.merge(h.saved[D.FLASH], { saved_at = h.clock })
  return st
end

return {
  ["normal path: the prepared flash save, then the dispatching one, before the enable; used once it is sent"] =
    function(t)
      local h = seed_harness()
      local c = run(h, 3)
      local before = #h.calls
      c = run(h, 1, c)
      local due = {}
      for i = before + 1, #h.calls do
        due[#due + 1] = h.calls[i]
      end
      t.eq(due, { "save:" .. D.FLASH, "save:" .. D.LIVE, "save:" .. D.FLASH, "enable:" .. A, "log:switch_start",
        "save:" .. D.LIVE })
      t.eq(h.saved[D.FLASH].seed.recovery_used.state, "dispatching", "flash: the intent to send")
      t.eq(c.state.seed.recovery_used.state, nil, "used once dispatched")
      t.eq(h.saved[D.LIVE].seed.recovery_used.state, nil, "the live copy holds it used")
      t.ok(latch.used(c.state.seed), "it counts as used")
    end,

  ["crash after the attempt's save, before the enable: the restart clears the latch; recovery still works"] =
    function(t)
      local first
      local h = seed_harness({ on_save = function(hh, path, st)
        if path == D.FLASH and st.switch ~= nil and first == nil then
          first = EF.merge(st, { saved_at = hh.clock }) -- the attempt's save; the dispatching save never ran
        end
      end })
      run(h, 4)
      local flash = first
      t.eq(flash.seed.recovery_used.state, "prepared")
      local h2 = seed_harness({ state = flash })
      local c = h2.d.start()
      t.eq(c.state.seed.recovery_used, nil, "the prepared latch is cleared at start-up")
      t.eq(#D.kinds(h2, "seed_unsent"), 1, "logged once")
      t.eq(h2.saved[D.FLASH].seed.recovery_used, nil, "the clear is on flash")
      c = run(h2, 8, c)
      t.eq(#D.kinds(h2, "seed_unsent"), 1, "never logged again")
      t.eq(count(h2, "^enable:" .. A), 1, "recovery is still available")
    end,

  ["final veto whose undo saves fail, then a restart: the latch on flash is prepared and cleared"] = function(t)
    local fail = {}
    local h = seed_harness({ fail = fail, on_save = function(hh, path, st)
      if path == D.FLASH and st.switch ~= nil and st.seed.recovery_used ~= nil then
        hh.raw = OFF
        fail[D.FLASH] = true -- the attempt reached flash; every undo save fails
      end
    end })
    run(h, 6)
    t.eq(#D.kinds(h, "seed_cancel"), 1)
    t.eq(h.saved[D.FLASH].seed.recovery_used.state, "prepared", "flash still holds the unsent attempt")
    local h2 = seed_harness({ state = reloaded(h) })
    local c = h2.d.start()
    t.eq(c.state.seed.recovery_used, nil, "the restart clears it: the attempt is not used up")
  end,

  ["a prepared latch with no switch pending never blocks or triggers anything: cleared once, then recovery runs"] =
    function(t)
      local prepared = { seed = S, target = A, at = EF.T0, attempt_id = "1800000000.1", state = "prepared" }
      local h = seed_harness({ state = EF.state({ active_iccid = S, seed = { recovery_used = prepared } }) })
      local c = h.d.step({ cfg = nil, tick_no = 0, errors_at = {}, actions = {}, dry_events = {},
        state = EF.state({ active_iccid = S, seed = { recovery_used = prepared } }) })
      t.eq(c.state.seed.recovery_used, nil)
      t.eq(c.state.alerts.seed_stuck, false, "no seed_stuck")
      t.eq(#D.kinds(h, "seed_unsent"), 1)
      t.eq(h.saved[D.FLASH].seed.recovery_used, nil, "saved")
      c = run(h, 6, c)
      t.eq(#D.kinds(h, "seed_unsent"), 1, "logged once")
      t.eq(count(h, "^enable:" .. A), 1, "the timer ran and recovery switched")
    end,

  ["a vetoed attempt logs no switch_start"] = function(t)
    local h = seed_harness({ on_save = function(hh, path, st)
      if path == D.FLASH and st.switch ~= nil then
        hh.raw = OFF
      end
    end })
    run(h, 4)
    t.eq({ #D.kinds(h, "seed_cancel"), #D.kinds(h, "switch_start") }, { 1, 0 })
  end,
}
