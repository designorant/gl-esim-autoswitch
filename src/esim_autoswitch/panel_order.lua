-- The profile list a set_config request asks for (panel_config.lua): its order, its staleness and the profiles it
-- would drop. Pure.
-- STALE: the error text for a request made from a list that changed on the router.
-- stale(req, current, removing) -> bool   req.order (when sent) leaves out a stored ICCID the request keeps, or names
--   one that is neither kept nor added by req.profiles. current: the stored option tables in file order; removing:
--   iccid -> true.

local util = require("esim_autoswitch.util")

local M = {}

M.STALE = "The list changed on the router. Reload and try again."

function M.stale(req, current, removing)
  if req.order == nil then
    return false
  end
  local known, named = {}, {}
  for _, rp in ipairs(req.profiles) do
    known[rp.iccid] = not removing[rp.iccid] or nil
  end
  for _, o in ipairs(current) do
    known[o.iccid] = not removing[o.iccid] or nil
  end
  for _, iccid in ipairs(req.order) do
    if not known[iccid] then
      return true
    end
    named[iccid] = true
  end
  for _, o in ipairs(current) do
    if not removing[o.iccid] and not named[o.iccid] then
      return true
    end
  end
  return false
end

-- The profiles after the request, in order: {iccid, sent (the request's profile, or {} when not listed)}...
-- current: the stored option tables in file order; removing: iccid -> true. -> list | nil, errors.
function M.sequence(req, current, removing)
  local listed, out = {}, {}
  for _, rp in ipairs(req.profiles) do
    listed[rp.iccid] = rp
  end
  if req.partial then
    local stored = {}
    for _, o in ipairs(current) do
      stored[o.iccid] = true
      if not removing[o.iccid] then
        out[#out + 1] = { iccid = o.iccid, sent = listed[o.iccid] or {} }
      end
    end
    for _, rp in ipairs(req.profiles) do
      if not stored[rp.iccid] then
        out[#out + 1] = { iccid = rp.iccid, sent = rp }
      end
    end
  else
    for _, rp in ipairs(req.profiles) do
      out[#out + 1] = { iccid = rp.iccid, sent = rp }
    end
  end
  if req.order == nil then
    return out
  end
  local at = {}
  for _, e in ipairs(out) do
    at[e.iccid] = e
  end
  local sorted = {}
  for i, iccid in ipairs(req.order) do
    sorted[i] = at[iccid]
    if not at[iccid] then
      return nil, { M.STALE }
    end
  end
  if #sorted ~= #out then
    return nil, { M.STALE }
  end
  return sorted
end

-- Refusals for a request that would drop a configured profile it does not remove. current: the stored option
-- tables in file order. remove: the ICCIDs the request removes (optional).
function M.dropped(current, new, remove)
  local sent, errors = {}, {}
  for _, rp in ipairs(new) do
    sent[rp.iccid] = true
  end
  for _, iccid in ipairs(remove or {}) do
    sent[iccid] = true
  end
  if #new == 0 and #current > #(remove or {}) then
    errors[1] = "the profile list is empty, but the config has " .. #current .. " profiles"
  end
  for _, rp in ipairs(current) do
    if util.valid_iccid(rp.iccid) and not sent[rp.iccid] then
      errors[#errors + 1] = "missing profile ..." .. rp.iccid:sub(-4)
    end
  end
  return errors
end

return M
