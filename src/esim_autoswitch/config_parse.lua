-- Value parsers for config.lua. Pure: each reads only its arguments. UCI values are strings or missing.

local util = require("esim_autoswitch.util")

local M = {}

M.GB = 1e9
M.MAX_GB = 1e6 -- a larger limit is a typo, not a plan

-- A value for an error message: a string in quotes, anything else its type.
function M.show(v)
  if type(v) == "string" then
    return "'" .. v .. "'"
  end
  return type(v)
end

-- The option's value, or nil when missing or empty.
function M.get(section, key)
  local v = section[key]
  if v == "" then
    return nil
  end
  return v
end

-- A plain non-negative decimal ("5", "0.5", ".5"). tonumber alone would also take "0x10", "1e3", " 5", "inf".
function M.number(s)
  if type(s) ~= "string" then
    return nil
  end
  if not (s:match("^%d+$") or s:match("^%d*%.%d+$")) then
    return nil
  end
  if s:sub(1, 1) == "." then
    s = "0" .. s -- the router's Lua 5.1 (double int32 build) gives tonumber(".25") = nil
  end
  local n = tonumber(s)
  if not n or n ~= n or n == math.huge then
    return nil
  end
  return n
end

-- "1" or "0". Anything else is nil.
function M.bool(s)
  if s == "1" then
    return true
  end
  if s == "0" then
    return false
  end
  return nil
end

-- A space-separated list of 1 to 3 IPv4 literals (util.valid_ipv4) as a list, or nil when any part is invalid.
function M.hosts(s)
  if type(s) ~= "string" then
    return nil
  end
  local list = {}
  for word in s:gmatch("%S+") do
    if not util.valid_ipv4(word) then
      return nil
    end
    list[#list + 1] = word
  end
  if #list < 1 or #list > 3 then
    return nil
  end
  return list
end

-- A limit in GB (0-MAX_GB) as whole bytes. Missing: nil (no limit). Invalid: nil and false.
function M.limit_bytes(value)
  if value == nil then
    return nil, true
  end
  local n = M.number(value)
  if not n or n > M.MAX_GB then
    return nil, false
  end
  local bytes = math.floor(n * M.GB + 0.5)
  if bytes ~= bytes or bytes == math.huge then
    return nil, false
  end
  return bytes, true
end

return M
