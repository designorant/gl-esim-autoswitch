-- A restart that finds an ordinary switch still prepared does not undo it blindly: it may have been sent. The first
-- valid card reading decides: the target active completes it as sent; the source active undoes it (switch_unsent).
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, B, GB, T0 = EF.A, EF.B, EF.GB, EF.T0

local function count(h, pattern)
  local n = 0
  for _, call in ipairs(h.calls) do
    n = n + (call:find(pattern) and 1 or 0)
  end
  return n
end

-- A at home with no service since T0 - 3600; B has its 4 GB roaming cap spent. The first tick fails over to B.
local function raw(main)
  return { main = main or {}, profiles = { { iccid = A, total_gb = "10" },
    { iccid = B, total_gb = "10", roaming_gb = "4" } } }
end

local DOWN = { reg = "none", has_ip = false, has_ip4 = false }

-- Runs the first daemon until its outage switch to B; returns flash (prepared) and live (sent), both saved at T0 + 30.
-- cooldown: A's cooldown_until before the attempt.
local function switched(main, cooldown)
  local prepared
  local h = D.harness({ raw = raw(main), state = EF.state({ outage_since = T0 - 3600, last_tick_at = T0 - 30,
    profiles = { [A] = { total = 0, roaming = 0, cooldown_until = cooldown },
      [B] = { total = 4 * GB, roaming = 4 * GB } } }), build = function(hh)
      hh.clock = hh.clock + 30
      return EF.obs(EF.merge({ now = hh.clock }, DOWN))
    end, on_save = function(hh, path, st)
      if path == D.FLASH and st.switch ~= nil and st.switch.state == "prepared" then
        prepared = EF.merge(st, { saved_at = hh.clock })
      end
    end })
  h.d.step(h.d.start())
  assert(count(h, "^enable:" .. B) == 1, "the first daemon switched to B")
  return prepared, EF.merge(h.saved[D.LIVE], { saved_at = T0 + 30 })
end

-- A restarted daemon on config r, flash and live; reading(n) gives the n-th tick's reading over a healthy one.
local function restarted(r, flash, live, gap, reading)
  return D.harness({ raw = r, states = { [D.FLASH] = flash, [D.LIVE] = live }, build = function(hh, n)
    hh.clock = (n == 1 and T0 + 30 + gap or hh.clock + 30)
    return EF.merge(EF.obs({ now = hh.clock }), reading(n))
  end })
end

local function run(h, n, c)
  c = c or h.d.start()
  for _ = 1, n do
    c = h.d.step(c)
  end
  return c
end

return {
  ["restart: B active, B at its roaming cap, A failed: no switch back to A; A keeps its cooldown"] = function(t)
    local flash, live = switched()
    local cooldown = flash.profiles[A].cooldown_until
    t.ok(cooldown ~= nil and flash.switch.state == "prepared", "flash holds the prepared switch, A in cooldown")
    t.eq(flash.saved_at, live.saved_at, "a saved_at tie: the restart takes flash")
    local h = restarted(raw(), flash, live, 30, function()
      return { esim = EF.esim(B), reg = "roaming" }
    end)
    local c = run(h, 3)
    t.eq(count(h, "^enable"), 0, "no switch back to A")
    t.eq(c.state.profiles[A].cooldown_until, cooldown, "A keeps its cooldown")
    t.eq({ #D.kinds(h, "switch_done"), #D.kinds(h, "switch_unsent") }, { 1, 0 }, "completed as sent")
    t.eq(c.state.switch_times, { T0 + 30 }, "the fuse slot stays consumed")
    t.eq({ c.state.switch, c.state.outage_since }, { nil, nil })
  end,

  ["restart: A (the source) still active: undone once, slot free, outage timer restored"] = function(t)
    local main = { max_switches_per_hour = "1" }
    local flash, live = switched(main)
    local h = restarted(raw(main), flash, live, 30, function()
      return EF.merge({ esim = EF.esim(A) }, DOWN)
    end)
    local c = h.d.start()
    t.eq(c.state.switch.state, "prepared", "unresolved until the first valid reading")
    t.eq(#D.kinds(h, "switch_unsent"), 0)
    c = run(h, 1, c)
    t.eq(D.kinds(h, "switch_unsent")[1], { at = T0 + 60, kind = "switch_unsent", from = A, to = B }, "logged once")
    t.eq(#D.kinds(h, "switch_unsent"), 1)
    t.eq(count(h, "^enable:" .. B), 1, "a one-slot fuse allows the switch again: the slot was given back")
    t.eq(D.kinds(h, "outage")[1].since, T0 - 3600, "the outage timer as before the attempt")
    t.eq(c.state.switch_times, { T0 + 60 }, "the old slot is gone")
  end,

  ["restart: A (the source) still active, no target left: A's cooldown and the outage timer as before"] = function(t)
    local before = T0 + 300
    local flash, live = switched(nil, before)
    t.ok(flash.profiles[A].cooldown_until > before, "the start put A in a longer cooldown")
    local r = raw()
    r.profiles[2].enabled = "0" -- B disabled while the daemon was down: nothing to switch to
    local h = restarted(r, flash, live, 30, function()
      return EF.merge({ esim = EF.esim(A) }, DOWN)
    end)
    local c = run(h, 1)
    t.eq(count(h, "^enable"), 0)
    t.eq(#D.kinds(h, "switch_unsent"), 1)
    t.eq({ c.state.switch, c.state.switch_times }, { nil, {} }, "undone: the slot is free")
    t.eq({ c.state.outage_since, c.state.profiles[A].cooldown_until }, { T0 - 3600, before })
    t.eq(h.saved[D.FLASH].profiles[A].cooldown_until, before, "the undo is on flash")
  end,

  ["restart: unreadable card on the first ticks decides nothing and sends no enable"] = function(t)
    local flash, live = switched()
    local h = restarted(raw(), flash, live, 600, function(n) -- down 10 minutes: a clock step moves started_at
      return EF.merge({ esim = n <= 3 and EF.NONE or EF.esim(A) }, DOWN)
    end)
    local c = run(h, 3)
    t.eq(count(h, "^enable"), 0)
    t.eq({ #D.kinds(h, "switch_unsent"), #D.kinds(h, "switch_done"), #D.kinds(h, "switch_abandoned") }, { 0, 0, 0 })
    t.eq(c.state.switch.state, "prepared", "still pending and unresolved")
    c = run(h, 1, c)
    t.eq(#D.kinds(h, "switch_unsent"), 1, "the first valid reading decides")
    t.eq(c.state.switch_times, { c.state.switch.started_at }, "slot given back despite the clock steps")
  end,
}
