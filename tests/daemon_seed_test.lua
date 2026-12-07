-- The daemon and the setup-profile rule: the latch goes to flash before the enable, a failed save sends no enable
-- and uses up no attempt, a restart keeps the latch and restarts the timer, rearm.json is deleted after the save.
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, S = EF.A, EF.S

local RAW = D.raw({ enabled = "1", leave_seed = "1", outage_minutes = "1" })

-- Every tick 30 s later, on the seed with no bearer; o.over adds to the reading.
local function seed_harness(o)
  o = o or {}
  return D.harness({ raw = o.raw or RAW, state = o.state or EF.state({ active_iccid = S }), fail = o.fail,
    dry_run = o.dry_run, on_save = o.on_save, build = function(h)
      h.clock = h.clock + 30
      return EF.obs(EF.merge({ now = h.clock, mono = h.clock - EF.T0, tick_no = #h.builds, esim = EF.esim(S),
        reg = "none", has_ip = false, has_ip4 = false,
        has_ip6 = false }, o.over and o.over(h) or nil))
    end })
end

local function run(h, n)
  local c = h.d.start()
  for _ = 1, n do
    c = h.d.step(c)
  end
  return c
end

return {
  ["the latch is in the flash save that precedes the enable"] = function(t)
    local h = seed_harness()
    local c = run(h, 4)
    local i
    for k, call in ipairs(h.calls) do
      if call == "enable:" .. A then
        i = k
      end
    end
    t.ok(i ~= nil, "enabled A")
    t.eq({ h.calls[i - 3], h.calls[i - 1], h.calls[i + 1] }, { "save:" .. D.FLASH, "save:" .. D.FLASH,
      "log:switch_start" }, "prepared flash save, live copy, dispatching flash save, the enable, then switch_start")
    t.eq(h.saved[D.FLASH].seed.recovery_used.target, A)
    t.eq(h.saved[D.FLASH].switch.to, A)
    t.eq(c.state.seed.recovery_used.seed, S)
  end,

  ["a failed flash save sends no enable and leaves the attempt unused"] = function(t)
    local h = seed_harness({ fail = { [D.FLASH] = true } })
    local c = run(h, 4)
    for _, call in ipairs(h.calls) do
      t.ok(not call:find("^enable"), call)
    end
    t.eq(c.state.switch, nil)
    t.eq(c.state.seed.recovery_used, nil)
  end,

  ["a dry run sends no enable and leaves the attempt unused"] = function(t)
    local c = run(seed_harness({ dry_run = true }), 4)
    t.eq(c.state.seed.recovery_used, nil)
    t.eq(c.dry_events[#c.dry_events].kind, "dry_run")
  end,

  ["a restart keeps the latch from flash and never switches again"] = function(t)
    local h = seed_harness()
    run(h, 11) -- the enable at tick 4 times out at tick 10: that save puts the used latch on flash
    local saved = h.saved[D.FLASH]
    saved.saved_at = h.clock
    local h2 = seed_harness({ state = EF.merge(saved, { switch = EF.NONE, active_iccid = S }) })
    local c = run(h2, 40)
    t.eq(c.state.seed.recovery_used.target, A)
    t.eq(c.state.alerts.seed_stuck, true)
    for _, call in ipairs(h2.calls) do
      t.ok(not call:find("^enable"), call)
    end
  end,

  ["rearm.json is deleted only after the save that clears the latch"] = function(t)
    local used = { seed = S, target = A, at = EF.T0 }
    local h = seed_harness({ state = EF.state({ active_iccid = S, seed = { recovery_used = used } }),
      over = function(hh) return { rearm = { id = "r1", attempt_id = "legacy", at = hh.clock } } end })
    local c = run(h, 1)
    t.eq(c.state.seed.recovery_used, nil)
    local save, remove
    for k, call in ipairs(h.calls) do
      save = save or (call == "save:" .. D.FLASH and k)
      remove = remove or (call == "remove:/etc/esim_autoswitch/rearm.json" and k)
    end
    t.ok(save and remove and save < remove, "save, then remove")
    t.eq(D.kinds(h, "rearm")[1].refused, nil)
  end,

  ["the handled request id is in the flash save before the delete; a failed delete is retried, never re-applied"] =
    function(t)
      local used = { seed = S, target = A, at = EF.T0, attempt_id = "1800000000.1" }
      local h = seed_harness({ state = EF.state({ active_iccid = S, seed = { recovery_used = used } }),
        over = function(hh) return { rearm = { id = "r1", attempt_id = used.attempt_id, at = hh.clock } } end })
      run(h, 3)
      local removes = 0
      for _, call in ipairs(h.calls) do
        removes = removes + (call == "remove:/etc/esim_autoswitch/rearm.json" and 1 or 0)
      end
      t.eq(removes, 3, "the delete is retried on every tick the file is still there")
      t.eq(#D.kinds(h, "rearm"), 1, "applied once")
      t.eq(h.saved[D.FLASH].seed.rearm_id, "r1")
    end,

  ["turned off while the tick ran: the settings are read again before the enable, and the attempt is undone"] =
    function(t)
      for _, main in ipairs({ { enabled = "1", leave_seed = "0", outage_minutes = "1" },
        { enabled = "0", leave_seed = "1", outage_minutes = "1" } }) do
        -- Ruling H4 moves the owner's save from the tick's readings (now vetoed before the attempt is recorded:
        -- see the test below) to the attempt's own flash save, just before the final check.
        local h = seed_harness({ on_save = function(hh, path, st)
          if path == D.FLASH and st.switch ~= nil then
            hh.raw = D.raw(main)
          end
        end })
        local c = run(h, 4)
        for _, call in ipairs(h.calls) do
          t.ok(not call:find("^enable"), call)
        end
        t.eq({ c.state.switch, c.state.seed.recovery_used }, { nil, nil }, "the latch is not used up")
        t.eq(#D.kinds(h, "seed_cancel"), 1)
        t.eq(h.calls[#h.calls - 2], "save:" .. D.FLASH, "the undone attempt is saved")
        t.eq(h.saved[D.FLASH].seed.recovery_used, nil)
      end
    end,

  ["unreadable settings at the enable count as off"] = function(t)
    local h = seed_harness({ over = function(hh) hh.load_err = "no package" end })
    run(h, 4)
    for _, call in ipairs(h.calls) do
      t.ok(not call:find("^enable"), call)
    end
  end,

  ["turned off during the readings: no attempt is recorded, no fuse slot, no switch_start, no cancel"] = function(t)
    for _, main in ipairs({ { enabled = "1", leave_seed = "0", outage_minutes = "1" },
      { enabled = "0", leave_seed = "1", outage_minutes = "1" } }) do
      -- The owner saves during the due tick's readings: the daemon's copy (loaded before them) still says on.
      local h = seed_harness({ over = function(hh)
        if #hh.builds == 4 then -- the due tick
          hh.raw = D.raw(main)
        end
      end })
      local c = run(h, 4)
      for _, call in ipairs(h.calls) do
        t.ok(not call:find("^enable"), call)
      end
      t.eq({ c.state.switch, c.state.seed.recovery_used, c.state.seed.attempts }, {}, "no attempt recorded")
      t.eq(c.state.switch_times, {}, "no fuse slot")
      t.eq({ #D.kinds(h, "switch_start"), #D.kinds(h, "seed_cancel") }, { 0, 0 })
    end
  end,

  ["vetoed during the due reading, on again before the next: no enable until a full new interval"] = function(t)
    local h = seed_harness({ over = function(hh)
      hh.raw = #hh.builds == 4 and D.raw({ enabled = "1", leave_seed = "0", outage_minutes = "1" }) or RAW
    end })
    local c = h.d.start()
    local enabled_at = {}
    for n = 1, 8 do
      local before = #h.calls
      c = h.d.step(c)
      for i = before + 1, #h.calls do
        if h.calls[i] == "enable:" .. A then
          enabled_at[#enabled_at + 1] = n
        end
      end
    end
    t.eq(enabled_at, { 7 }, "ticks 5 and 6 restart the interval; tick 7 is 60 s after tick 5")
  end,

  ["a cancelled attempt gives its fuse slot back: with a one-slot fuse, recovery works once it is on again"] =
    function(t)
      local raw = D.raw({ enabled = "1", leave_seed = "1", outage_minutes = "1", max_switches_per_hour = "1" })
      local flipped = false
      local h = seed_harness({ raw = raw, on_save = function(hh, path, st)
        if path == D.FLASH and st.switch ~= nil and not flipped then
          flipped = true
          hh.raw = D.raw({ enabled = "1", leave_seed = "0", outage_minutes = "1", max_switches_per_hour = "1" })
        end
      end })
      local c = run(h, 4)
      t.eq(#D.kinds(h, "seed_cancel"), 1)
      t.eq(c.state.switch_times, {}, "the slot is given back")
      h.raw, h.mtime = raw, 2
      c = run(h, 4)
      local enables = 0
      for _, call in ipairs(h.calls) do
        enables = enables + (call == "enable:" .. A and 1 or 0)
      end
      t.eq(enables, 1, "the next due tick switches: the fuse is not blown")
    end,

  ["a cancel whose save fails is retried on every tick until it is on flash; no enable meanwhile"] = function(t)
    local off = D.raw({ enabled = "1", leave_seed = "0", outage_minutes = "1" })
    local fail = {}
    local h = seed_harness({ fail = fail, on_save = function(hh, path, st)
      if path == D.FLASH and st.switch ~= nil and st.seed.recovery_used ~= nil then
        hh.raw = off
        fail[D.FLASH] = true -- the attempt reached flash; the cancel's save fails
      end
    end })
    local c = h.d.start()
    for _ = 1, 4 do
      c = h.d.step(c)
    end
    t.eq(#D.kinds(h, "seed_cancel"), 1)
    t.eq(h.saved[D.FLASH].seed.recovery_used ~= nil, true, "flash still holds the attempt")
    t.ok(c.undo ~= nil, "the undo is pending")
    h.raw, h.mtime = RAW, 2 -- on again: the engine may want a new attempt, but flash still fails
    for _ = 1, 3 do
      local before = #h.calls
      c = h.d.step(c)
      local flash = 0
      for i = before + 1, #h.calls do
        flash = flash + (h.calls[i] == "save:" .. D.FLASH and 1 or 0)
        t.ok(not h.calls[i]:find("^enable"), h.calls[i])
      end
      t.ok(flash >= 1, "a flash save is tried on every tick")
    end
    fail[D.FLASH] = nil
    h.raw, h.mtime = off, 3
    c = h.d.step(c)
    t.eq(c.undo, nil, "the undo is on flash")
    t.eq({ h.saved[D.FLASH].switch, h.saved[D.FLASH].seed.recovery_used }, {}, "flash holds the undone state")
    local before = #h.calls
    c = h.d.step(c)
    for i = before + 1, #h.calls do
      t.ok(h.calls[i] ~= "save:" .. D.FLASH, "no extra save once it is on flash")
    end
  end,
}
