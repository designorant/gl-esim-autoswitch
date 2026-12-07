-- The JSON state file (spec rule 9): load the newest valid copy, save atomically.
-- M.new({read_file, write_file, rename, remove, json, now}) -> {load, save}
--   load(paths) -> state, source | nil   the decoded table with the greatest numeric saved_at among paths, and its
--                                        path; corrupt, missing and saved_at-less files are skipped.
--   save(path, state) -> true | false, err   writes a copy with saved_at = now() to <path>.tmp, then renames it over
--                                        path. On any failure the old file stays as it was. state is not changed.

local util = require("esim_autoswitch.util")

local M = {}

local function finite(n)
  return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- Writes text to <path>.tmp, then renames it over path. On failure removes the tmp and leaves path as it was.
-- deps: {write_file, rename, remove}. Shared with the event log.
function M.write_atomic(deps, path, text)
  local tmp = path .. ".tmp"
  local wrote, werr = deps.write_file(tmp, text)
  if not wrote then
    pcall(deps.remove, tmp)
    return false, "write failed: " .. tostring(werr)
  end
  local moved, merr = deps.rename(tmp, path)
  if not moved then
    pcall(deps.remove, tmp)
    return false, "rename failed: " .. tostring(merr)
  end
  return true
end

function M.new(deps)
  local read_file, json, now = deps.read_file, deps.json, deps.now
  local obj = {}

  function obj.load(paths)
    local best, source = nil, nil
    for _, path in ipairs(paths or {}) do
      local ok, text = pcall(read_file, path)
      local state = ok and type(text) == "string" and json.decode(text) or nil
      if type(state) == "table" and finite(state.saved_at) and (best == nil or state.saved_at > best.saved_at) then
        best, source = state, path
      end
    end
    return best, source
  end

  function obj.save(path, state)
    local copy = util.deep_copy(state)
    if type(copy) ~= "table" then
      return false, "state is not a table"
    end
    copy.saved_at = now()
    local ok, text, err = pcall(json.encode, copy)
    if not ok or type(text) ~= "string" then
      return false, "encode failed: " .. tostring(ok and err or text)
    end
    return M.write_atomic(deps, path, text)
  end

  return obj
end

return M
