-- The event log (spec rule 11): JSON lines, oldest first, kept to the last 200 once it passes 250.
-- M.new({read_file, write_file, rename, remove, json, path}) -> {append, tail}
--   append(event) -> true | false, err   adds one line. Every append rewrites the file through <path>.tmp and a
--                                        rename, so a crash never leaves half a line; events are rare.
--   tail(n) -> {event...}                the last n decodable events, oldest first. Bad lines are skipped.

local store = require("esim_autoswitch.io.store")

local M = {}

M.KEEP, M.MAX = 200, 250

local function lines_of(text)
  local lines = {}
  if type(text) ~= "string" then
    return lines
  end
  for line in text:gmatch("[^\n]+") do
    lines[#lines + 1] = line
  end
  return lines
end

function M.new(deps)
  local read_file, json, path = deps.read_file, deps.json, deps.path
  local obj = {}

  function obj.append(event)
    local ok, line = pcall(json.encode, event)
    if not ok or type(line) ~= "string" then
      return false, "encode failed"
    end
    local lines = lines_of(read_file(path))
    lines[#lines + 1] = line
    local first = 1
    if #lines > M.MAX then
      first = #lines - M.KEEP + 1
    end
    local kept = {}
    for i = first, #lines do
      kept[#kept + 1] = lines[i]
    end
    return store.write_atomic(deps, path, table.concat(kept, "\n") .. "\n")
  end

  function obj.tail(n)
    local events = {}
    for _, line in ipairs(lines_of(read_file(path))) do
      local e = json.decode(line)
      if type(e) == "table" then
        events[#events + 1] = e
      end
    end
    local out = {}
    for i = math.max(1, #events - (n or #events) + 1), #events do
      out[#out + 1] = events[i]
    end
    return out
  end

  return obj
end

return M
