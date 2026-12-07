-- daemon: config reload and read failures, corrections across failed saves, sleep under clock steps, silent dry run.
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, GB, T0 = EF.A, EF.GB, EF.T0

local FLASH, LIVE, ADJUST = D.FLASH, D.LIVE, D.ADJUST
local raw, harness, kinds, total = D.raw, D.harness, D.kinds, D.total

local EMPTY = { main = {}, profiles = {} } -- what uciconf.load returns beside a load error

local function steps(h, c, n)
  for _ = 1, n do
    c = h.d.step(c)
  end
  return c
end

local function has(calls, call)
  for _, c in ipairs(calls) do
    if c == call then
      return true
    end
  end
  return false
end

-- An observation with adjust.json present and rx bytes counted so far.
local function with_adjust(adjust, rx)
  return function(hh)
    return EF.obs({ now = hh.clock, adjust = adjust, bytes = { rx = rx or 0, tx = 0 } })
  end
end

return {
  ["config reloads every 10 ticks even when the mtime is unchanged"] = function(t)
    local h = harness({ raw = raw({ tick_s = "30" }) })
    local c = h.d.start()
    h.raw = raw({ tick_s = "60" }) -- an edit within the same second as the load
    c = steps(h, c, 11)
    t.eq(h.loads, 2)
    t.eq({ h.builds[10].tick_s, h.builds[11].tick_s }, { 30, 60 })
    t.eq(c.cfg.tick_s, 60)
  end,

  ["a periodic reload with the same errors logs them once"] = function(t)
    local h = harness({ raw = raw({ tick_s = "fast" }) })
    steps(h, h.d.start(), 25)
    t.eq(h.loads, 3)
    t.eq(#kinds(h, "config"), 1)
  end,

  ["an unreadable config keeps the previous one and logs one error per failed load"] = function(t)
    local h = harness({ raw = raw({ tick_s = "60", enabled = "1" }) })
    local c = h.d.start()
    h.raw, h.load_err, h.mtime = EMPTY, "cannot read: parse error", 2
    c = steps(h, c, 25)
    t.ok(h.loads >= 3, "reloads were tried: " .. h.loads)
    t.eq({ c.cfg.tick_s, c.cfg.enabled, #c.cfg.profiles }, { 60, true, 2 }, "previous config kept")
    local errs = kinds(h, "error")
    t.eq(#errs, 1, "once until the mtime changes")
    t.eq({ errs[1].what, errs[1].message }, { "config", "cannot read: parse error" })
    h.mtime = 3
    c = h.d.step(c)
    t.eq(#kinds(h, "error"), 2, "a new mtime that still fails logs again")
    h.raw, h.load_err, h.mtime = raw({ tick_s = "90" }), nil, 4
    c = h.d.step(c)
    t.eq(c.cfg.tick_s, 90, "a good load replaces it")
    t.eq(#kinds(h, "error"), 2)
  end,

  ["no readable config at the first load: defaults with switching off"] = function(t)
    local h = harness()
    h.raw, h.load_err = EMPTY, "no package"
    local c = h.d.start()
    t.eq({ c.cfg.enabled, c.cfg.tick_s, #c.cfg.profiles }, { false, 30, 0 })
    t.eq(kinds(h, "error")[1].what, "config")
    steps(h, c, 3)
    t.eq(#kinds(h, "error"), 1)
  end,

  ["a correction whose save failed stays on disk and is applied once over two ticks"] = function(t)
    local adj = { id = "x1", iccid = A, total_bytes = GB }
    local rx = 0
    local h = harness({ state = EF.state(), fail = { [FLASH] = true }, build = function(hh)
      return with_adjust(adj, rx)(hh)
    end })
    local c = h.d.step(h.d.start())
    t.ok(not has(h.calls, "remove:" .. ADJUST), "kept after the failed save")
    t.eq(c.state.last_adjust_id, "x1")
    t.eq(#kinds(h, "adjust"), 1)
    h.fail[FLASH], h.calls, rx = nil, {}, 1000
    c = h.d.step(c)
    t.eq(#kinds(h, "adjust"), 1, "not applied a second time")
    t.eq(c.state.profiles[A].total, GB + 1000, "usage booked after the correction survives")
    t.eq(h.calls, { "save:" .. FLASH, "save:" .. LIVE, "remove:" .. ADJUST, "save:" .. LIVE })
    t.eq(h.saved[FLASH].last_adjust_id, "x1", "flash holds the correction")
  end,

  ["an invalid correction file is removed after a flash save"] = function(t)
    local h = harness({ state = EF.state(), build = with_adjust({ id = "x2", iccid = "nope", total_bytes = GB }) })
    h.d.step(h.d.start())
    t.eq(h.calls, { "log:adjust", "save:" .. FLASH, "save:" .. LIVE, "remove:" .. ADJUST, "save:" .. LIVE })
  end,

  ["a correction is never removed while every flash save fails"] = function(t)
    local h = harness({ state = EF.state(), fail = { [FLASH] = true },
      build = with_adjust({ id = "x3", iccid = A, total_bytes = GB }) })
    steps(h, h.d.start(), 3)
    t.ok(not has(h.calls, "remove:" .. ADJUST), table.concat(h.calls, " "))
  end,

  ["a backward clock step during a tick does not lengthen the sleep"] = function(t)
    local h = harness({ state = EF.state(), tick_cost = -3600, stop_after = 1 + 30 + 1 + 1 })
    h.d.run()
    t.eq(#h.builds, 2, "the second tick came after tick_s")
    t.eq(total(h.sleeps), 31)
  end,

  ["dry run writes nothing and returns what it would log"] = function(t)
    local h = harness({ raw = raw({ tick_s = "fast" }), dry_run = true,
      build = with_adjust({ id = "x4", iccid = A, total_bytes = 20 * GB }) })
    local c = h.d.step(h.d.start())
    t.eq(h.logs_opened, 0, "no event log opened")
    t.eq(h.events, {})
    t.eq(h.calls, {})
    local seen = {}
    for _, e in ipairs(c.dry_events) do
      seen[#seen + 1] = e.kind .. ":" .. tostring(e.what or e.iccid or "")
    end
    t.eq(seen[1], "config:", "the config error")
    t.eq(seen[2], "state:fresh")
    t.eq(c.dry_events[1].at, T0)
    local logged = 0
    for _, a in ipairs(c.actions) do
      if a.type == "log" then
        logged = logged + 1
        for _, e in ipairs(c.dry_events) do
          t.ok(e ~= a.event, "an engine log action is not repeated: " .. tostring(a.event.kind))
        end
      end
    end
    t.ok(logged > 0, "the engine's log actions stay in the actions")
  end,
}
