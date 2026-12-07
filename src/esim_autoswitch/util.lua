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

-- s with every run of 12 or more digits (an ICCID, an EID, any identifier) cut to "..." and its last 4 digits.
function M.mask(s)
  return (tostring(s):gsub("%d+", function(d)
    if #d >= 12 then
      return "..." .. d:sub(-4)
    end
    return nil
  end))
end

-- A name for display (the page, an event's label): every run of 12 or more digits (an ICCID used as a nickname)
-- becomes "…" (U+2026) and its last 4 digits. Non-strings are returned as they are.
function M.display_name(s)
  if type(s) ~= "string" then
    return s
  end
  return (s:gsub("%d+", function(d)
    if #d >= 12 then
      return "\226\128\166" .. d:sub(-4)
    end
    return nil
  end))
end

-- A mobile country code: exactly 3 decimal digits, as a string ("234").
function M.valid_mcc(s)
  return type(s) == "string" and s:match("^%d%d%d$") ~= nil
end

-- 18-22 decimal digits, compared as a string.
function M.valid_iccid(s)
  return type(s) == "string" and s:match("^%d+$") ~= nil and #s >= 18 and #s <= 22
end

-- A Linux interface name: 1-15 of [A-Za-z0-9._-], not "." or "..". Safe in a path and a shell word.
function M.valid_ifname(s)
  return type(s) == "string" and #s <= 15 and s:match("^[%w%._%-]+$") ~= nil and s ~= "." and s ~= ".."
end

-- A setup-profile attempt id or a rearm request id (seed.lua, rearm.lua): 1-40 of [A-Za-z0-9._-], starting with a
-- letter or digit (never read as an option). Safe in a file name and a shell word.
function M.valid_token(s)
  return type(s) == "string" and #s <= 40 and s:match("^[A-Za-z0-9][A-Za-z0-9._%-]*$") ~= nil
end

-- A dotted-quad IPv4 literal: four parts 0-255, no leading zeros (some parsers read 010 as octal). Safe in a
-- shell word.
function M.valid_ipv4(s)
  if type(s) ~= "string" then
    return false
  end
  local parts = { s:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$") }
  if #parts ~= 4 then
    return false
  end
  for _, p in ipairs(parts) do
    if #p > 3 or (#p > 1 and p:sub(1, 1) == "0") or tonumber(p) > 255 then
      return false
    end
  end
  return true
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

-- The number of keys in t, whatever their type.
local function key_count(t)
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  return n
end

-- The active rows of a valid reading, in list order, or nil when the reading is not valid. Valid: profiles is a
-- plain list (keys exactly 1..n, so no row hides behind a gap; `#` is not used, it is unspecified on a table with
-- holes); every row is a table with a well-formed, unique ICCID; esim.active, when set, is one of them. A row is
-- active when it is esim.active or carries active=true.
function M.active_rows(esim)
  if type(esim) ~= "table" or type(esim.profiles) ~= "table" or (esim.active ~= nil and not M.valid_iccid(esim.active)) then
    return nil
  end
  local seen, found, active = {}, esim.active == nil, {}
  for i = 1, key_count(esim.profiles) do
    local row = esim.profiles[i]
    if type(row) ~= "table" or not M.valid_iccid(row.iccid) or seen[row.iccid] then
      return nil
    end
    seen[row.iccid] = true
    if row.iccid == esim.active then
      found = true
    end
    if row.iccid == esim.active or row.active == true then
      active[#active + 1] = row
    end
  end
  return found and active or nil
end

-- The active ICCID when the reading is valid (active_rows), esim.active is set and no other row is active, else nil.
function M.esim_active(esim)
  local rows = type(esim) == "table" and esim.active ~= nil and M.active_rows(esim) or nil
  if rows == nil or #rows ~= 1 then
    return nil
  end
  return esim.active
end

return M
