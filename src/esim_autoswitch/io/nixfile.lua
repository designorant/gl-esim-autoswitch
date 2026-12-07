-- File primitives on nixio for the launcher: the single-instance lock.
-- M.new({nixio}) -> {lock}
--   lock(path) -> true | false[, err]   an exclusive non-blocking lock (nixio file:lock("tlock"), which is lockf)
--                                        on path. true: this process holds it until it exits; the object keeps the
--                                        open file, because closing or collecting it drops the lock. false alone:
--                                        another process holds it. false, err: the file would not open or lock.
-- lockf locks are POSIX record locks. They do not see BusyBox flock(1) locks, so probe this lock with another
-- `esim-autoswitchd` command (flush exits 3 while it is held), never with flock.

local M = {}

local EAGAIN, EACCES = 11, 13 -- lockf F_TLOCK's "held by another process" (POSIX allows either)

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

  return obj
end

return M
