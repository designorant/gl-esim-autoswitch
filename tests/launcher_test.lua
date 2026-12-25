-- bin/esim-autoswitchd run as a process with cjson.safe stubbed and nixio unavailable: the locking commands
-- refuse to start instead of running without a lock.

local function launch(...)
  local lua = os.getenv("LUA") or "luajit"
  local argv = {}
  for i, a in ipairs({ ... }) do
    argv[i] = "'" .. a .. "'"
  end
  local boot = "package.preload['cjson.safe']=function() return {} end;"
    .. "package.preload['nixio']=function() error('nixio absent') end;"
    .. "arg={" .. table.concat(argv, ",") .. "};dofile('bin/esim-autoswitchd')"
  local f = io.popen(lua .. " -e \"" .. boot .. "\" 2>&1; echo \"rc=$?\"")
  local out = f:read("*a")
  f:close()
  return out:match("^(.-)rc=(%d+)%s*$")
end

return {
  ["run, once, flush and mqtt refuse to start without nixio"] = function(t)
    for _, argv in ipairs({ { "run" }, { "once" }, { "flush" }, { "mqtt" } }) do
      local out, rc = launch(unpack(argv))
      local who = argv[1] == "mqtt" and "mqtt: " or ""
      t.eq(out, "esim-autoswitchd: " .. who .. "nixio is required\n", argv[1])
      t.eq(rc, "1", argv[1])
    end
  end,
}
