-- daemon: one tick's actions, enable gating, error isolation, config reload, dry run, sleep and stop.
local engine = require("esim_autoswitch.engine")
local EF = require("engine_fixtures")
local A, B, GB, T0 = EF.A, EF.B, EF.GB, EF.T0

local D = require("daemon_fixtures")

local FLASH, LIVE, ADJUST, EVENTS = D.FLASH, D.LIVE, D.ADJUST, D.EVENTS
local raw, full_state, harness, kinds, total = D.raw, D.full_state, D.harness, D.kinds, D.total

return {
  ["step runs the actions in order: flash save, live copy, the enable, then switch_start, live copy"] = function(t)
    local h = harness({ state = full_state() })
    local c = h.d.step(h.d.start())
    t.eq(h.calls, { "save:" .. FLASH, "save:" .. LIVE, "enable:" .. B, "log:switch_start", "save:" .. LIVE })
    t.eq(h.events[1].path, EVENTS)
    t.eq(c.state.switch.to, B, "the switch intent stays while the enable runs")
    t.eq(c.enable_result, "ok")
  end,

  ["the enable result reaches the next tick's observation, once"] = function(t)
    local h = harness({ state = full_state(), enable_result = "fail" })
    local c = h.d.step(h.d.start())
    c = h.d.step(c)
    c = h.d.step(c)
    t.eq({ h.builds[1].enable_result, h.builds[2].enable_result, h.builds[3].enable_result }, { nil, "fail", nil })
    t.eq({ h.builds[1].tick_no, h.builds[2].tick_no, h.builds[3].tick_no }, { 0, 1, 2 })
    t.eq(#kinds(h, "switch_failed"), 1, "the engine saw the failure")
  end,

  ["a failed flash save blocks the enable and clears the intent"] = function(t)
    local h = harness({ state = full_state(), fail = { [FLASH] = true } })
    local start = h.d.start()
    local c = h.d.step(start)
    for _, call in ipairs(h.calls) do
      t.ok(not call:find("^enable"), "no enable sent: " .. call)
    end
    t.eq(c.state.switch, nil)
    t.eq(h.saved[LIVE].switch, nil, "the live copy has no switch either")
    t.ok(start.state.switch == nil and start.errors_at.save == nil, "the input ctx is unchanged")
    local errs = kinds(h, "error")
    t.eq(#errs, 1)
    t.eq({ errs[1].what, errs[1].message, errs[1].at }, { "save", "disk full", T0 })
  end,

  ["save errors are logged at most once per 10 minutes"] = function(t)
    local h = harness({ state = full_state(), fail = { [FLASH] = true } })
    local c = h.d.step(h.d.start())
    h.clock = h.clock + 300
    c = h.d.step(c)
    t.eq(#kinds(h, "error"), 1, "within 10 minutes")
    h.clock = h.clock + 300
    h.d.step(c)
    t.eq(#kinds(h, "error"), 2, "after 10 minutes")
  end,

  ["a throwing adapter does not end the loop"] = function(t)
    local h = harness({ stop_after = 70, build = function(hh, n)
      if n <= 2 then
        error("modem gone")
      end
      return EF.obs({ now = hh.clock })
    end })
    h.d.run()
    t.ok(#h.builds >= 3, "steps went on after the errors: " .. #h.builds)
    local errs = kinds(h, "error")
    t.eq(#errs, 1, "two failing ticks 30 s apart log once")
    t.eq(errs[1].what, "tick")
    t.ok(errs[1].message:find("modem gone"), errs[1].message)
    t.ok(h.saved[LIVE] ~= nil, "a later tick wrote the live copy")
  end,

  ["config reloads on an mtime change, not every tick"] = function(t)
    local h = harness({ raw = raw({ tick_s = "30" }) })
    local c = h.d.step(h.d.start())
    c = h.d.step(c)
    t.eq(h.loads, 1)
    h.mtime, h.raw = 2, raw({ tick_s = "60" })
    c = h.d.step(c)
    t.eq(h.loads, 2)
    t.eq(c.cfg.tick_s, 60)
    t.eq(h.builds[3].tick_s, 60, "the tick used the new config")
  end,

  ["config errors are logged once per load"] = function(t)
    local h = harness({ raw = raw({ tick_s = "fast", margin_pct = "99" }) })
    local c = h.d.step(h.d.step(h.d.start()))
    local errs = kinds(h, "config")
    t.eq(#errs, 2)
    t.ok(errs[1].error:find("tick_s"), errs[1].error)
    h.mtime = 2
    h.d.step(c)
    t.eq(#kinds(h, "config"), 4, "a new load logs them again")
  end,

  ["an unknown mtime reloads every tick but logs the same errors once"] = function(t)
    local h = harness({ raw = raw({ tick_s = "fast" }) })
    h.mtime = nil
    h.d.step(h.d.step(h.d.start()))
    t.eq(h.loads, 3)
    t.eq(#kinds(h, "config"), 1)
  end,

  ["nothing to load: a fresh state and a logged event"] = function(t)
    local h = harness()
    local c = h.d.start()
    t.eq(h.load_paths, { FLASH, LIVE })
    t.eq(c.state, engine.new_state())
    t.eq(kinds(h, "state")[1], { at = T0, kind = "state", what = "fresh" })
  end,

  ["a loaded state is used, less its counter baseline, and logs nothing"] = function(t)
    local h = harness({ state = full_state() })
    local want = full_state()
    want.last = nil
    t.eq(h.d.start().state, want)
    t.eq(#h.events, 0)
  end,

  ["dry run: no enable, no state file, adjust kept, the enable logged as dry_run"] = function(t)
    local h = harness({ state = full_state(), dry_run = true, build = function(hh)
      return EF.obs({ now = hh.clock, adjust = { id = "x1", iccid = A, total_bytes = 10 * GB } })
    end })
    local c = h.d.step(h.d.start())
    for _, call in ipairs(h.calls) do
      t.ok(not call:find("^enable") and not call:find("^save") and not call:find("^remove"), call)
    end
    t.eq(h.saved[FLASH], nil)
    t.eq(c.dry_events[#c.dry_events], { at = T0, kind = "dry_run", iccid = B }, "returned, not logged")
    t.eq(h.events, {})
    t.eq(c.state.switch, nil)
    t.eq(c.actions[#c.actions], { type = "enable", iccid = B, reason = "total" },
      "the engine's actions are kept for printing")
  end,

  ["adjust_done removes adjust.json after the save"] = function(t)
    local h = harness({ state = EF.state(), build = function(hh)
      return EF.obs({ now = hh.clock, adjust = { id = "x1", iccid = A, total_bytes = GB } })
    end })
    h.d.step(h.d.start())
    t.eq(h.calls, { "log:adjust", "save:" .. FLASH, "save:" .. LIVE, "remove:" .. ADJUST, "save:" .. LIVE })
  end,

  ["sleep is tick_s minus the step's time"] = function(t)
    local h = harness({ state = EF.state(), tick_cost = 7, stop_after = 1 + 23 })
    h.d.run()
    t.eq(#h.builds, 1)
    t.eq(total(h.sleeps), 23)
    for _, s in ipairs(h.sleeps) do
      t.ok(s <= 1, "slices of at most 1 s")
    end
  end,

  ["a step longer than tick_s still sleeps 1 s"] = function(t)
    local h = harness({ state = EF.state(), tick_cost = 45, stop_after = 4 })
    h.d.run()
    t.eq(#h.builds, 2)
    t.eq(h.sleeps, { 1, 1 })
  end,

  ["the stop flag ends the loop within a second, and before the first step"] = function(t)
    local h = harness({ stop_after = 4 })
    h.d.run()
    t.eq(#h.builds, 1)
    t.eq(h.sleeps, { 1, 1, 1 })
    local early = harness({ stop_after = 0 })
    early.d.run()
    t.eq(#early.builds, 0)
    t.eq(early.saved, {}, "nothing written")
  end,
}
