-- Plain-io file creation for the launcher and the RPC module, which have no injected file system of their own.
-- create_file(path, data) -> true | false, err, exists
--   Creates path and writes data; fails when path already exists (exists = true, errno 17 EEXIST). fopen mode "wx"
--   is O_CREAT|O_EXCL: Lua 5.1 and LuaJIT hand the mode to the C library unchecked, and musl and glibc honour "x".
--   (Lua 5.2 and later reject the mode: io.open raises, and the call fails without creating anything.)
--   A failed write or close removes the file.

local M = {}

local EEXIST = 17

function M.create_file(path, data)
  local okopen, f, err, code = pcall(io.open, path, "wx")
  if not okopen then
    return false, tostring(f)
  end
  if not f then
    return false, err, code == EEXIST
  end
  local ok, werr = f:write(data)
  local closed = f:close()
  if not ok or not closed then
    os.remove(path)
    return false, werr or "close failed"
  end
  return true
end

return M
