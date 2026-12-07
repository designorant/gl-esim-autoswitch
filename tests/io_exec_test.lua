-- io/exec: the command runner with exit codes on Lua 5.1.
local exec = require("esim_autoswitch.io.exec")

-- A fake io.popen returning raw as the command's whole output. seen[1] is the command line it was given.
local function fake_popen(raw)
  local seen = {}
  local function popen(cmd, mode)
    seen[#seen + 1] = cmd
    seen.mode = mode
    return {
      read = function(_, what)
        seen.what = what
        return raw
      end,
      close = function()
        seen.closed = true
        return true
      end,
    }
  end
  return popen, seen
end

local function run_with(raw, cmd, timeout_s)
  local popen, seen = fake_popen(raw)
  local r = exec.new({ popen = popen }).run(cmd or "true", timeout_s or 5)
  return r, seen
end

return {
  ["normal output: rc 0 and the output without the rc line"] = function(t)
    local r, seen = run_with("hello\nrc=0\n", "echo hello", 5)
    t.eq(r, { rc = 0, out = "hello\n" })
    t.eq(seen[1], [[timeout -s KILL 5 sh -c 'echo hello' 2>/dev/null; echo "rc=$?"]])
    t.eq(seen.mode, "r")
    t.eq(seen.what, "*a")
    t.ok(seen.closed, "the pipe is closed")
  end,

  ["non-zero exit code"] = function(t)
    t.eq((run_with("oops\nrc=137\n")), { rc = 137, out = "oops\n" })
    t.eq((run_with("rc=1\n")), { rc = 1, out = "" })
  end,

  ["output without a trailing newline still splits off rc"] = function(t)
    t.eq((run_with("1234rc=0\n")), { rc = 0, out = "1234" })
  end,

  ["missing rc line gives rc nil and the raw output"] = function(t)
    t.eq((run_with("partial")), { rc = nil, out = "partial" })
    t.eq((run_with("")), { rc = nil, out = "" })
  end,

  ["multi-line output keeps every line; only the last rc counts"] = function(t)
    t.eq((run_with("a\nrc=5\nb\nrc=2\n")), { rc = 2, out = "a\nrc=5\nb\n" })
  end,

  ["popen failure or a read error gives rc nil"] = function(t)
    local r = exec.new({ popen = function() return nil, "no fork" end }).run("true", 1)
    t.eq(r, { rc = nil, out = "" })
    r = exec.new({ popen = function() error("boom") end }).run("true", 1)
    t.eq(r, { rc = nil, out = "" })
    local bad = { read = function() error("eio") end, close = function() end }
    r = exec.new({ popen = function() return bad end }).run("true", 1)
    t.eq(r, { rc = nil, out = "" })
  end,

  ["timeout is whole seconds, rounded up, at least 1"] = function(t)
    local function secs(v)
      local popen, seen = fake_popen("rc=0\n")
      exec.new({ popen = popen }).run("true", v)
      return seen[1]:match("^timeout %-s KILL (%d+) ")
    end
    t.eq(secs(6), "6")
    t.eq(secs(2.2), "3")
    t.eq(secs(0.4), "1")
    t.eq(secs(0), "1")
    t.eq(secs(-5), "1")
    t.eq(secs(nil), "1")
    t.eq(secs("x"), "1")
    t.eq(secs(0 / 0), "1")
    t.eq(secs(math.huge), "1")
  end,

  ["shquote escapes single quotes"] = function(t)
    t.eq(exec.shquote("abc"), "'abc'")
    t.eq(exec.shquote("it's"), [['it'\''s']])
    t.eq(exec.shquote(""), "''")
    t.eq(exec.shquote(12), "'12'")
  end,

  ["a command with single quotes is quoted for sh -c"] = function(t)
    local _, seen = run_with("rc=0\n", "gl_modem -B 0001:01:00.0 AT 'AT+CEREG?'", 6)
    t.eq(seen[1], [[timeout -s KILL 6 sh -c 'gl_modem -B 0001:01:00.0 AT '\''AT+CEREG?'\''' 2>/dev/null; echo "rc=$?"]])
  end,

  -- A harmless payload: this test runs a real shell (on the router, as root), so a quoting bug must not delete files.
  ["shquote round-trips hostile strings through a real sh"] = function(t)
    for _, s in ipairs({ "x'; echo pwned; '", "a'b", "''", "$(id) `id` $HOME \\ \" ;|&<>", "line1\nline2" }) do
      local f = io.popen("printf '%s' " .. exec.shquote(s))
      local out = f:read("*a")
      f:close()
      t.eq(out, s, "round trip of " .. s)
    end
  end,
}
