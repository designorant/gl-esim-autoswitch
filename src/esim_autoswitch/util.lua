-- Small pure helpers shared by policy and engine: copies, lookups and the eSIM validity check (spec rule 14).

local M = {}

-- A deep copy of v. Non-table values are returned as they are.
function M.deep_copy(v)
  if type(v) ~= "table" then
    return v
  end
  local out = {}
  for k, x in pairs(v) do
    out[k] = M.deep_copy(x)
  end
  return out
end

-- 18-22 decimal digits, compared as a string.
function M.valid_iccid(s)
  return type(s) == "string" and s:match("^%d+$") ~= nil and #s >= 18 and #s <= 22
end

-- The configured profile with this ICCID, or nil.
function M.find_profile(cfg, iccid)
  for _, p in ipairs(cfg.profiles or {}) do
    if p.iccid == iccid then
      return p
    end
  end
  return nil
end

-- The card's row {iccid, class, name} with this ICCID, or nil.
function M.find_row(esim, iccid)
  if type(esim) ~= "table" or type(esim.profiles) ~= "table" then
    return nil
  end
  for _, row in ipairs(esim.profiles) do
    if type(row) == "table" and row.iccid == iccid then
      return row
    end
  end
  return nil
end

-- The active ICCID when the reading is valid, else nil. Valid: every row has a well-formed, unique ICCID;
-- esim.active is one of them; no other row carries active=true (an adapter may flag rows to expose two active).
function M.esim_active(esim)
  if type(esim) ~= "table" or type(esim.profiles) ~= "table" or not M.valid_iccid(esim.active) then
    return nil
  end
  local seen, found = {}, false
  for _, row in ipairs(esim.profiles) do
    if type(row) ~= "table" or not M.valid_iccid(row.iccid) or seen[row.iccid] then
      return nil
    end
    seen[row.iccid] = true
    if row.iccid == esim.active then
      found = true
    elseif row.active == true then
      return nil
    end
  end
  if not found then
    return nil
  end
  return esim.active
end

return M
