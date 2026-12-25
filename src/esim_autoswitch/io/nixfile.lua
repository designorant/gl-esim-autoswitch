-- File primitives on nixio for the launcher: the single-instance lock and a synced write.
-- M.new({nixio}) -> {lock, write_file, write_private, read_strict, sync_dir, link, mtime, lstat, list}
--   lock(path) -> true | false[, err]   an exclusive non-blocking lock (nixio file:lock("tlock"), which is lockf)
--                                        on path. true: this process holds it until it exits; the object keeps the
--                                        open file, because closing or collecting it drops the lock. false alone:
--                                        another process holds it. false, err: the file would not open or lock.
--   write_file(path, data) -> true | false, err   open (create, truncate), write every byte (nixio may write
--                                        fewer than asked), sync (fsync; a file object without sync is an error)
--                                        and close. The store renames only after this returns true, so a power cut
--                                        cannot leave a renamed file whose data never reached flash.
--   write_private(path, data) -> true | false, err   write_file for a secret: the file is new and 0600 from its first
--                                        moment, whatever the umask and the directory's mode. An old file is unlinked
--                                        first, because it would keep its own mode; then open(2) with O_CREAT|O_EXCL,
--                                        which also refuses a symlink, and the mode (nixio.open's third argument,
--                                        luci-lib-nixio src/file.c nixio_open, src/fs.c nixio__check_mode).
--   read_strict(path) -> text | nil, err   the whole file; a failed open or read is an error, never "" (nixio's read
--                                        returns "" at the end, or nil, errno, message: src/file.c nixio_file_read).
--   sync_dir(path) -> true | false, err   opens the directory read-only (nixio.open(path, "r") is O_RDONLY) and
--                                        fsyncs it (file:sync()), so a rename in it reaches flash. nixio's sync
--                                        returns true, or nil, errno, message (luci-lib-nixio src/file.c).
--   link(src, dst) -> true | false, err, exists   a hard link (nixio.fs.link: true, or nil, errno, message);
--                                        exists: dst was there (errno 17 EEXIST), and it is left as it was.
--   mtime(path) -> epoch | nil           the file's modification time (nixio.fs.stat(path, "mtime")).
--   lstat(path) -> {type, uid, modestr...} | nil, errno   the path itself, a symlink not followed (nixio.fs.lstat): type
--                                        "dir", "reg", "lnk"..., modestr like "rwx------".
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

  -- Writes data to the open file f, syncs and closes it.
  local function fill(f, data)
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

  function obj.write_file(path, data)
    local f, _, msg = nixio.open(path, "w")
    if not f then
      return false, tostring(msg)
    end
    return fill(f, data)
  end

  function obj.write_private(path, data)
    nixio.fs.unlink(path) -- none there, or one that cannot go: O_EXCL decides
    local f, _, msg = nixio.open(path, nixio.open_flags("wronly", "creat", "excl"), "rw-------")
    if not f then
      return false, tostring(msg)
    end
    return fill(f, data)
  end

  function obj.read_strict(path)
    local f, _, msg = nixio.open(path, "r")
    if not f then
      return nil, tostring(msg)
    end
    local parts = {}
    while true do
      local part, _, rmsg = f:read(4096)
      if type(part) ~= "string" then
        f:close()
        return nil, tostring(rmsg)
      elseif part == "" then
        f:close()
        return table.concat(parts)
      end
      parts[#parts + 1] = part
    end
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

  function obj.lstat(path)
    local okcall, st, code = pcall(nixio.fs.lstat, path)
    if okcall and type(st) == "table" then
      return st
    end
    return nil, okcall and code or nil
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
