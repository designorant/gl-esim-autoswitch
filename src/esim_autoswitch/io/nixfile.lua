-- File primitives on nixio for the launcher: the single-instance lock and a synced write.
-- M.new({nixio}) -> {lock, write_file, sync_dir, link, mtime, list}
--   lock(path) -> true | false[, err]   an exclusive non-blocking lock (nixio file:lock("tlock"), which is lockf)
--                                        on path. true: this process holds it until it exits; the object keeps the
--                                        open file, because closing or collecting it drops the lock. false alone:
--                                        another process holds it. false, err: the file would not open or lock.
--   write_file(path, data) -> true | false, err   open (create, truncate), write every byte (nixio may write
--                                        fewer than asked), sync (fsync; a file object without sync is an error)
--                                        and close. The store renames only after this returns true, so a power cut
--                                        cannot leave a renamed file whose data never reached flash.
--   sync_dir(path) -> true | false, err   opens the directory read-only (nixio.open(path, "r") is O_RDONLY) and
--                                        fsyncs it (file:sync()), so a rename in it reaches flash. nixio's sync
--                                        returns true, or nil, errno, message (luci-lib-nixio src/file.c).
--   link(src, dst) -> true | false, err, exists   a hard link (nixio.fs.link: true, or nil, errno, message);
--                                        exists: dst was there (errno 17 EEXIST), and it is left as it was.
--   mtime(path) -> epoch | nil           the file's modification time (nixio.fs.stat(path, "mtime")).
--   list(dir) -> {name...} | nil, err     the names in a directory, without . and .. (nixio.fs.dir's iterator).
-- lockf locks are POSIX record locks. They do not see BusyBox flock(1) locks, so probe this lock with another
-- `esim-autoswitchd` command (flush exits 3 while it is held), never with flock.

local M = {}

local EAGAIN, EACCES = 11, 13 -- lockf F_TLOCK's "held by another process" (POSIX allows either)
local EEXIST = 17

function M.new(deps)
  local nixio = deps.nixio
  local held = {}
  local obj = {}

  function obj.lock(path)
    local f, _, msg = nixio.open(path, "w")
    if not f then
      return false, "cannot open " .. path .. ": " .. tostring(msg)
    end
    local ok, code, lmsg = f:lock("tlock")
    if ok then
      held[#held + 1] = f
      return true
    end
    f:close()
    if code == EAGAIN or code == EACCES then
      return false
    end
    return false, "cannot lock " .. path .. ": " .. tostring(lmsg)
  end

  function obj.write_file(path, data)
    local f, _, msg = nixio.open(path, "w")
    if not f then
      return false, tostring(msg)
    end
    local rest, err = data, nil
    while #rest > 0 do
      local n, _, wmsg = f:write(rest)
      if type(n) ~= "number" or n <= 0 then
        err = "write failed: " .. tostring(wmsg or "no bytes written")
        break
      end
      rest = rest:sub(n + 1)
    end
    if err == nil then
      local synced, _, smsg = nil, nil, "this nixio has no file sync"
      if type(f.sync) == "function" then
        synced, _, smsg = f:sync()
      end
      if not synced then
        err = "sync failed: " .. tostring(smsg)
      end
    end
    local closed, _, cmsg = f:close()
    if err == nil and not closed then
      err = "close failed: " .. tostring(cmsg)
    end
    if err then
      return false, err
    end
    return true
  end

  function obj.sync_dir(path)
    local d, _, msg = nixio.open(path, "r")
    if not d then
      return false, "cannot open " .. path .. ": " .. tostring(msg)
    end
    local synced, _, smsg = nil, nil, "this nixio has no file sync"
    if type(d.sync) == "function" then
      synced, _, smsg = d:sync()
    end
    d:close()
    if not synced then
      return false, "sync failed: " .. tostring(smsg)
    end
    return true
  end

  function obj.link(src, dst)
    local ok, code, msg = nixio.fs.link(src, dst)
    if ok then
      return true
    end
    return false, "cannot link " .. tostring(dst) .. ": " .. tostring(msg), code == EEXIST
  end

  function obj.mtime(path)
    local okcall, t = pcall(nixio.fs.stat, path, "mtime")
    return (okcall and type(t) == "number") and t or nil
  end

  function obj.list(dir)
    local okcall, iter, _, msg = pcall(nixio.fs.dir, dir)
    if not okcall or type(iter) ~= "function" then
      return nil, "cannot list " .. tostring(dir) .. ": " .. tostring(okcall and msg or iter)
    end
    local names = {}
    for name in iter do
      names[#names + 1] = name
    end
    return names
  end

  return obj
end

return M
