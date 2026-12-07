-- Runs a shell command with a hard timeout and reports its exit code (spec rule 10).
-- Lua 5.1's io.popen():close() does not return the exit status, so the command line appends `echo "rc=$?"` and the
-- runner parses that last line off the output.
-- M.new({popen = io.popen}) -> {run = fn}; run(cmd, timeout_s) -> {rc = <number|nil>, out = <string>}.
-- rc is nil when the rc line is missing: the shell did not finish, or popen failed.

local M = {}

-- s inside sh single quotes. An embedded ' becomes '\'' (close, escaped quote, reopen).
function M.shquote(s)
  return "'" .. (tostring(s):gsub("'", "'\\''")) .. "'"
end

-- Whole seconds, at least 1. Rounds up, so the limit is never shorter than asked.
local function seconds(timeout_s)
  local n = tonumber(timeout_s)
  if not n or n ~= n or n == math.huge then
    return 1
  end
  return math.max(1, math.ceil(n))
end

-- The command line popen runs. Exposed for tests.
function M.command_line(cmd, timeout_s)
  return string.format('timeout -s KILL %d sh -c %s 2>/dev/null; echo "rc=$?"', seconds(timeout_s), M.shquote(cmd))
end

-- Splits the trailing "rc=<n>" line off the output. No rc line: rc nil, the output as read.
function M.parse(raw)
  local out, rc = raw:match("^(.*)rc=(%d+)%s*$")
  if not out then
    return { rc = nil, out = raw }
  end
  return { rc = tonumber(rc), out = out }
end

function M.new(deps)
  local popen = deps.popen
  local obj = {}

  function obj.run(cmd, timeout_s)
    local ok, f = pcall(popen, M.command_line(cmd, timeout_s), "r")
    if not ok or not f then
      return { rc = nil, out = "" }
    end
    local read_ok, raw = pcall(f.read, f, "*a")
    pcall(f.close, f)
    if not read_ok or type(raw) ~= "string" then
      return { rc = nil, out = "" }
    end
    return M.parse(raw)
  end

  return obj
end

return M
