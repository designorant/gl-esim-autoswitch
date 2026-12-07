-- Usage corrections from the admin page or by hand (spec rule 11): adjust.json, read into obs.adjust. Pure:
-- apply(ctx) changes only the tick context (tick.lua).

local util = require("esim_autoswitch.util")
local tick = require("esim_autoswitch.tick")
local is_bytes = require("esim_autoswitch.state").is_bytes

local M = {}

-- A correction sets total_bytes, roaming_bytes or both; a counter it leaves out keeps its value at apply time.
local function valid(a)
  return type(a) == "table" and (type(a.id) == "string" or type(a.id) == "number") and util.valid_iccid(a.iccid)
    and (a.total_bytes == nil or is_bytes(a.total_bytes)) and (a.roaming_bytes == nil or is_bytes(a.roaming_bytes))
    and (a.total_bytes ~= nil or a.roaming_bytes ~= nil)
end

-- Rule 11: apply a usage correction once per id. A new one: log, the tick's one save, adjust_done (delete only after
-- the save); a save already emitted this tick (switch end, reset) comes before the log. Seen or invalid: adjust_done.
function M.apply(ctx)
  local a = ctx.obs.adjust
  if a == nil then
    return
  end
  if not valid(a) then
    tick.log(ctx, "adjust", { error = "invalid" })
  elseif a.id ~= ctx.s.last_adjust_id then
    local e = tick.profile(ctx, a.iccid)
    local total = a.total_bytes ~= nil and math.floor(a.total_bytes) or (e.total or 0)
    local roaming = a.roaming_bytes ~= nil and math.floor(a.roaming_bytes) or (e.roaming or 0)
    if roaming > total then
      roaming = total
    end
    e.total, e.roaming = total, roaming
    ctx.s.last_adjust_id = a.id
    tick.log(ctx, "adjust", { id = a.id, iccid = a.iccid, total = total, roaming = roaming })
    tick.save(ctx)
  end
  tick.emit(ctx, { type = "adjust_done" })
end

return M
