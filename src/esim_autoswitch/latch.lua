-- The setup-profile latch (state.seed.recovery_used) through one attempt, in three stages. Pure.
-- seed.latch records it prepared ({..., state = "prepared"}): it goes to flash in the switch's own save. After the
-- final check the daemon saves it "dispatching" (intent to send) to flash and only then sends the enable; once sent
-- it is used (no state field). Dispatching and used both count as used: an interrupted recovery is never retried
-- without Rearm. A latch with no state field (one saved before this) is used. A prepared latch is an enable that was
-- never sent: the restart undoes it (dispatch.recover) and the engine clears it on a tick with no switch pending
-- (settle), logged once (seed_unsent), so it never blocks or triggers anything.
-- used(sd) -> bool                   whether sd (state.seed) holds a used latch (dispatching included).
-- stage(sd, attempt_id) -> "prepared" | "dispatching" | "used" | nil   the stage of the latch for attempt_id.
-- mark(state, attempt_id, stage) -> state'   a copy whose latch for attempt_id is at stage (nil: used).
-- dispatched(state, attempt_id) -> state'    mark(state, attempt_id, nil).
-- forget(state, attempt_id) -> state'        a copy without the latch for attempt_id while it is prepared.
-- ahead(a, b) -> bool                whether a's latch and b's are the same attempt and a's is further along
--                                    (prepared < dispatching < used).
-- merge(state, other) -> state'      state with other's latch when ahead(other, state): flash and the live copy
--                                    disagree.
-- drop(state) -> state', latch | nil        without a prepared latch (a copy), and the latch dropped; the state
--                                    itself and nil when there is none.
-- settle(ctx)                        the engine's clear: logs seed_unsent {iccid = its target} and saves.

local tick = require("esim_autoswitch.tick")

local M = {}

M.PREPARED, M.DISPATCHING, M.USED = "prepared", "dispatching", "used"

local RANK = { prepared = 1, dispatching = 2, used = 3 }

local function latch_of(sd)
  local used = type(sd) == "table" and sd.recovery_used or nil
  return type(used) == "table" and used or nil
end

local function stage_of(used)
  return (used.state == M.PREPARED or used.state == M.DISPATCHING) and used.state or M.USED
end

local function prepared(sd)
  local used = latch_of(sd)
  return used and used.state == M.PREPARED and used or nil
end

function M.used(sd)
  return type(sd) == "table" and sd.recovery_used ~= nil and prepared(sd) == nil
end

function M.stage(sd, attempt_id)
  local used = latch_of(sd)
  return used and attempt_id ~= nil and used.attempt_id == attempt_id and stage_of(used) or nil
end

local function shallow(t)
  local out = {}
  for k, v in pairs(t) do
    out[k] = v
  end
  return out
end

-- A copy of state with seed.recovery_used replaced by used.
local function with_latch(state, used)
  local s = shallow(state)
  s.seed = shallow(state.seed)
  s.seed.recovery_used = used
  return s
end

function M.mark(state, attempt_id, stage)
  if type(state) ~= "table" or M.stage(state.seed, attempt_id) == nil then
    return state
  end
  local marked = shallow(state.seed.recovery_used)
  marked.state = stage
  return with_latch(state, marked)
end

function M.dispatched(state, attempt_id)
  return M.mark(state, attempt_id, nil)
end

function M.forget(state, attempt_id)
  if type(state) ~= "table" or M.stage(state.seed, attempt_id) ~= M.PREPARED then
    return state
  end
  return with_latch(state, nil)
end

function M.ahead(a, b)
  local mine, theirs = latch_of(type(a) == "table" and a.seed), latch_of(type(b) == "table" and b.seed)
  return mine ~= nil and theirs ~= nil and mine.attempt_id == theirs.attempt_id
    and RANK[stage_of(mine)] > RANK[stage_of(theirs)]
end

function M.merge(state, other)
  if not M.ahead(other, state) then
    return state
  end
  return with_latch(state, shallow(other.seed.recovery_used))
end

function M.drop(state)
  local used = prepared(type(state) == "table" and state.seed)
  if used == nil then
    return state, nil
  end
  return with_latch(state, nil), used
end

function M.settle(ctx)
  local used = prepared(ctx.s.seed)
  if used ~= nil and ctx.s.switch == nil then
    ctx.s.seed.recovery_used = nil
    tick.log(ctx, "seed_unsent", { iccid = used.target })
    tick.save(ctx)
  end
end

return M
