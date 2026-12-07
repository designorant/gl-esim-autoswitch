-- Removes the rearm request temp files (rearm.json.<id>.tmp, rearm.lua) that a CLI killed between its write and
-- its own remove left in the state directory. Pure apart from the injected primitives.
-- rearm_temps(io, dir, now) -> the number removed. io: {list(dir) -> names | nil, err; mtime(path) -> epoch | nil;
--   remove(path)}. Only a name rearm.json.<id>.tmp, id a util.valid_token, whose mtime is more than M.AGE_S
--   seconds before now: a younger one may still be written. An unknown mtime, one in the future, a directory that
--   does not list or a missing primitive removes nothing. Never raises.

local util = require("esim_autoswitch.util")

local M = {}

M.AGE_S = 60

function M.rearm_temps(io, dir, now)
  if type(io) ~= "table" or type(io.list) ~= "function" or type(io.mtime) ~= "function"
    or type(io.remove) ~= "function" or type(now) ~= "number" then
    return 0
  end
  local ok, names = pcall(io.list, dir)
  if not ok or type(names) ~= "table" then
    return 0
  end
  local removed = 0
  for _, name in ipairs(names) do
    local id = type(name) == "string" and name:match("^rearm%.json%.(.+)%.tmp$") or nil
    if id and util.valid_token(id) then
      local path = dir .. "/" .. name
      local okm, t = pcall(io.mtime, path)
      if okm and type(t) == "number" and t <= now and now - t > M.AGE_S and pcall(io.remove, path) then
        removed = removed + 1
      end
    end
  end
  return removed
end

return M
