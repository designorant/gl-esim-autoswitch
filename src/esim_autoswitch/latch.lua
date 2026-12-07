-- The setup-profile latch (state.seed.recovery_used) through one attempt, in two durable steps. Pure.
-- seed.latch records it prepared ({..., state = "prepared"}): it goes to flash in the switch's own save. The daemon
-- marks it used (dispatched) just before it sends the enable; that reaches flash with the next save (the live copy
-- at once), so the attempt costs no extra flash save. Only a used latch counts: a latch with no state field (one
-- saved before this) is used. A prepared latch is an enable that may never have been sent: it is cleared at
-- start-up (drop) and on a tick with no switch pending (settle), and logged once (seed_unsent), so it never blocks
-- or triggers anything. A crash between the enable and the next flash save makes recovery available once more.
-- used(sd) -> bool                   whether sd (state.seed) holds a used latch.
-- dispatched(state, attempt_id) -> state'   a copy whose latch is used when its attempt_id is attempt_id.
-- drop(state) -> state', latch | nil        without a prepared latch (a copy), and the latch dropped; the state
--                                    itself and nil when there is none.
-- settle(ctx)                        the engine's clear: logs seed_unsent {iccid = its target} and saves.

local tick = require("esim_autoswitch.tick")

local M = {}

M.PREPARED = "prepared"

local function prepared(sd)
  local used = type(sd) == "table" and sd.recovery_used or nil
  return type(used) == "table" and used.state == M.PREPARED and used or nil
end

function M.used(sd)
  return type(sd) == "table" and sd.recovery_used ~= nil and prepared(sd) == nil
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

function M.dispatched(state, attempt_id)
  local used = prepared(type(state) == "table" and state.seed)
  if attempt_id == nil or used == nil or used.attempt_id ~= attempt_id then
    return state
  end
  local marked = shallow(used)
  marked.state = nil
  return with_latch(state, marked)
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
