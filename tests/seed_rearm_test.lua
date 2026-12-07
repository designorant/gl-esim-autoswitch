-- The daemon's side of a rearm request (seed.rearm): bound to the attempt the owner saw, applied once by its id,
-- a request file still being written left alone.
local F = require("engine_fixtures")
local state = require("esim_autoswitch.state")
local A, S, T0 = F.A, F.S, F.T0

local DEAD = { reg = "home", has_ip = false, has_ip4 = false, has_ip6 = false, data_ok = false }
local USED = { seed = S, target = A, at = T0, attempt_id = "1800000000.1" }

-- A seed-active simulator past its first tick, latched; over: config overrides; seed: state.seed overrides.
local function sim(over, seed)
  local x = F.sim(F.cfg(F.merge({ leave_seed = true }, over)),
    F.state({ active_iccid = S, seed = F.merge({ recovery_used = USED }, seed) }))
  F.step(x, { card = S, obs = DEAD })
  return x
end

local function req(x, id, attempt)
  return { id = id, attempt_id = attempt or USED.attempt_id, at = x.now + 30 }
end

return {
  ["a request for another attempt is refused and the latch stays"] = function(t)
    local x = sim()
    local actions = F.step(x, { card = S, obs = F.merge(DEAD, { rearm = req(x, "r1", "1800000000.0") }) })
    t.eq(F.events(actions, "rearm")[1].refused, "attempt")
    t.eq(x.state.seed.recovery_used, USED)
    t.eq(F.count(actions, "rearm_done"), 1)
    t.eq(x.state.seed.rearm_id, "r1", "handled: its id is kept for the save before the delete")
  end,

  ["a request with no id is refused as for another attempt"] = function(t)
    local x = sim()
    local r = req(x, nil)
    t.eq(F.events(F.step(x, { card = S, obs = F.merge(DEAD, { rearm = r }) }), "rearm")[1].refused, "attempt")
    t.eq(x.state.seed.recovery_used, USED)
  end,

  ["the applied request's id is in the save that clears the latch"] = function(t)
    local x = sim()
    local actions = F.step(x, { card = S, obs = F.merge(DEAD, { rearm = req(x, "r1") }) })
    t.eq(F.types(actions), { "log:rearm", "save", "rearm_done" })
    t.eq({ x.state.seed.recovery_used, x.state.seed.rearm_id }, { nil, "r1" })
  end,

  ["a request id already handled is only deleted again, never applied: same attempt or a new latch"] = function(t)
    local x = sim(nil, { rearm_id = "r1" })
    local actions = F.step(x, { card = S, obs = F.merge(DEAD, { rearm = req(x, "r1") }) })
    t.eq(F.types(actions), { "rearm_done" }, "no log, no save of its own")
    t.eq(x.state.seed.recovery_used, USED)
  end,

  ["a request left by a failed delete never clears the next latch (tick_s 120, outage 1 min)"] = function(t)
    local x = F.sim(F.cfg({ leave_seed = true, tick_s = 120, outage_minutes = 1 }),
      F.state({ active_iccid = S, seed = { recovery_used = USED } }))
    F.step(x, { card = S, obs = DEAD })
    local r = req(x, "r1")
    local logs = 0
    local function step(card)
      local actions = F.step(x, { card = card, obs = F.merge(DEAD, { rearm = r }) })
      logs = logs + #F.events(actions, "rearm")
      return actions
    end
    step(S)
    t.eq(x.state.seed.recovery_used, nil, "rearmed once")
    local latched = nil
    for _ = 1, 3 do
      step(S)
      latched = latched or x.state.seed.recovery_used
    end
    t.ok(latched ~= nil, "a new attempt latched while the old request still waits")
    step(A)
    step(S)
    t.ok(x.state.seed.recovery_used ~= nil, "the old request never clears the new latch")
    t.eq(logs, 1, "one rearm logged")
  end,

  ["a request file that did not decode is left alone under 2 s, else refused as invalid and deleted"] = function(t)
    local x = sim()
    local actions = F.step(x, { card = S, obs = F.merge(DEAD, { rearm = { partial = true, mtime = x.now + 30 - 1 } }) })
    t.eq({ F.count(actions, "rearm_done"), #F.events(actions, "rearm") }, { 0, 0 }, "still being written")
    actions = F.step(x, { card = S, obs = F.merge(DEAD, { rearm = { partial = true, mtime = x.now + 30 - 2 } }) })
    t.eq(F.events(actions, "rearm")[1].refused, "invalid")
    t.eq(F.count(actions, "rearm_done"), 1)
    actions = F.step(x, { card = S, obs = F.merge(DEAD, { rearm = { partial = true } }) })
    t.eq(F.count(actions, "rearm_done"), 1, "no mtime: removed, or it would block every later request")
    t.eq(x.state.seed.recovery_used, USED)
  end,

  ["the handled request id survives normalize; an odd one is dropped"] = function(t)
    t.eq(state.normalize({ seed = { rearm_id = "0a1b2c" } }).seed.rearm_id, "0a1b2c")
    t.eq(state.normalize({ seed = { rearm_id = "x y" } }).seed.rearm_id, nil)
    t.eq(state.normalize({ seed = { rearm_id = 7 } }).seed.rearm_id, nil)
  end,
}
