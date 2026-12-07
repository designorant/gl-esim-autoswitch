-- Seed Profile recovery checks the settings again after its `dispatching` flash save, immediately before the
-- modem call: an owner edit that lands during that save cancels the attempt, and the undo goes to flash.
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, B = EF.A, EF.B

local SEED_MAIN = { enabled = "1", leave_seed = "1", outage_minutes = "1" }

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

local function dispatching(path, st)
  return path == D.FLASH and type(st.seed) == "table" and type(st.seed.recovery_used) == "table"
    and st.seed.recovery_used.state == "dispatching"
end

-- Recovery whose settings become raw during the dispatching flash save; o.fail as D.harness's.
local function edited(raw, o)
  o = o or {}
  local done = false
  return D.seed_harness({ fail = o.fail, on_save = function(h, path, st)
    if not done and dispatching(path, st) then
      done = true
      h.raw, h.mtime = raw, h.mtime + 1
      if o.on_dispatching then
        o.on_dispatching(h)
      end
    end
  end })
end

local function main(over)
  return EF.merge(SEED_MAIN, over)
end

local function vetoed(t, raw, reason)
  local h = edited(raw)
  local c = run(h, 4)
  t.eq(count(h, "^enable"), 0, "no enable")
  t.eq(#D.kinds(h, "seed_cancel"), 1, "logged once")
  t.eq(D.kinds(h, "seed_cancel")[1].reason, reason)
  t.eq({ h.saved[D.FLASH].seed.recovery_used, h.saved[D.FLASH].switch, h.saved[D.FLASH].switch_times },
    { nil, nil, {} }, "the undo save cleared the latch and freed the slot")
  t.eq({ c.state.seed.recovery_used, c.state.switch, c.undo }, { nil, nil, nil })
  t.eq(#D.kinds(h, "switch_start"), 0, "nothing held is logged")
end

return {
  ["recovery: switching turned off during the dispatching save: no enable, latch clear after the undo save"] =
    function(t)
      vetoed(t, D.raw(main({ enabled = "0" })), "off")
    end,

  ["recovery: leave_seed turned off during the dispatching save: no enable, latch clear after the undo save"] =
    function(t)
      vetoed(t, D.raw(main({ leave_seed = "0" })), "off")
    end,

  ["recovery: target disabled during the dispatching save: no enable, latch clear after the undo save"] =
    function(t)
      vetoed(t, { main = SEED_MAIN, profiles = { { iccid = A, total_gb = "10", enabled = "0" },
        { iccid = B, total_gb = "10" } } }, "target")
    end,

  ["recovery: target removed during the dispatching save: no enable, latch clear after the undo save"] =
    function(t)
      vetoed(t, { main = SEED_MAIN, profiles = { { iccid = B, total_gb = "10" } } }, "target")
    end,

  ["recovery: vetoed after the dispatching save, undo save fails: retried every tick, no enable meanwhile"] =
    function(t)
      local fail = {}
      local h = edited(D.raw(main({ enabled = "0" })), { fail = fail, on_dispatching = function()
        fail[D.FLASH] = true
      end })
      local c = run(h, 4)
      t.eq(h.saved[D.FLASH].seed.recovery_used.state, "dispatching", "a power cut now spends the attempt")
      t.eq(c.undo, true)
      fail[D.FLASH] = nil
      c = run(h, 1, c)
      t.eq({ h.saved[D.FLASH].seed.recovery_used, c.undo }, { nil, nil }, "the retry put the undo on flash")
      t.eq(count(h, "^enable"), 0)
      t.eq(#D.kinds(h, "seed_cancel"), 1, "logged once")
    end,
}
