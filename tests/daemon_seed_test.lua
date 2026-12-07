-- The daemon and the setup-profile rule: the latch goes to flash before the enable, a failed save sends no enable
-- and uses up no attempt, a restart keeps the latch and restarts the timer, rearm.json is deleted after the save.
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, S = EF.A, EF.S

local RAW = D.raw({ enabled = "1", leave_seed = "1", outage_minutes = "1" })

-- Every tick 30 s later, on the seed with no bearer; o.over adds to the reading.
local function seed_harness(o)
  o = o or {}
  return D.harness({ raw = RAW, state = o.state or EF.state({ active_iccid = S }), fail = o.fail,
    dry_run = o.dry_run, build = function(h)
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
    t.eq(h.calls[i - 2], "save:" .. D.FLASH)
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
    run(h, 4)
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
        -- The owner saves during the tick's readings: the daemon's copy (loaded before them) still says on.
        local h = seed_harness({ over = function(hh) hh.raw = D.raw(main) end })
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
}
