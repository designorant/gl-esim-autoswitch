-- The JSON state file (spec rule 9): load the newest valid copy, save atomically.
-- M.new({read_file, write_file, rename, remove, sync_dir, json, now}) -> {load, save}
--   load(paths) -> state, source | nil   the decoded table with the greatest numeric saved_at among paths, and its
--                                        path; corrupt, missing and saved_at-less files are skipped.
--   save(path, state) -> true | false, err   durable: writes a copy with saved_at = now() to <path>.tmp (write_file
--                                        must sync the file before it returns true), renames it over path, then
--                                        syncs the parent directory (sync_dir(dir) -> true | false, err), so a power
--                                        cut cannot bring back the old directory entry. true only when all three
--                                        succeed; without sync_dir save fails. state is not changed.

local util = require("esim_autoswitch.util")

local M = {}

local function finite(n)
  return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- The directory part of path ("." when it has none).
function M.dir_of(path)
  return path:match("^(.*)/[^/]*$") or "."
end

-- Writes text to <path>.tmp, then renames it over path. On failure removes the tmp and leaves path as it was.
-- deps: {write_file, rename, remove}. sync_dir: when given, the parent directory is synced after the rename and a
-- failed sync fails the write (the new file is in place but may not survive a power cut). Shared with the event log.
function M.write_atomic(deps, path, text, sync_dir)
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
  if sync_dir then
    local okcall, synced, serr = pcall(sync_dir, M.dir_of(path))
    if not okcall or not synced then
      return false, "directory sync failed: " .. tostring(okcall and serr or synced)
    end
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
    if type(deps.sync_dir) ~= "function" then
      return false, "no directory sync: the save would not be durable"
    end
    return M.write_atomic(deps, path, text, deps.sync_dir)
  end

  return obj
end

return M
