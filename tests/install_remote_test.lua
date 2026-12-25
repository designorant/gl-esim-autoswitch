-- scripts/install-remote.sh, run in a scratch root (ESIM_AUTOSWITCH_ROOT) with stub services and a stub launcher:
-- what happens to the MQTT publisher when the daemon is installed, upgraded or rolled back.
local shell = require("shell_fixtures")

local DAEMON, PUB = "esim_autoswitch", "esim_autoswitch_mqtt"

-- An installed old version: daemon only, or daemon and publisher.
local OLD_DAEMON = [[
service old esim_autoswitch "$R/etc/init.d/esim_autoswitch"
: >"$S/esim_autoswitch.up"
mkdir "$R/usr/lib/lua/esim_autoswitch"
echo old >"$R/usr/lib/lua/esim_autoswitch/cli.lua"
echo old >"$R/usr/sbin/esim-autoswitchd"
]]
local OLD_PUB = OLD_DAEMON .. [[
service old esim_autoswitch_mqtt "$R/etc/init.d/esim_autoswitch_mqtt"
: >"$S/esim_autoswitch_mqtt.up"
]]
local function pub_config(mode)
  return [[
printf "config mqtt 'mqtt'\n\toption enabled '1'\n\toption password 'kept'\n" >"$R/etc/config/esim_autoswitch_mqtt"
chmod ]] .. mode .. [[ "$R/etc/config/esim_autoswitch_mqtt"
]]
end

-- Installs over the router the shell lines in before make. Returns {rc, out (the script's output), log (the services'
-- calls), up (what runs), version (of the publisher's init script), config ("<mode> <password line count>" or ""),
-- left (*.old and *.new files)}.
local function install(before)
  local raw, rc = shell.sh(shell.ROUTER .. before .. [[
mkdir -p "$T/src/lua"
echo new >"$T/src/lua/cli.lua"
echo cli.lua >"$T/src/modules"
echo keep >"$T/src/keep"
stub "$T/src/esim-autoswitchd" <<'EOF'
#!/bin/sh
EOF
service new esim_autoswitch "$T/src/esim_autoswitch.init"
service new esim_autoswitch_mqtt "$T/src/esim_autoswitch_mqtt.init"
cp files/esim_autoswitch.config files/esim_autoswitch_mqtt.config "$T/src/"
cp scripts/install-remote.sh "$T/src/remote.sh"
rc=0
ESIM_AUTOSWITCH_ROOT=$R ESIM_AUTOSWITCH_HEALTH_S=3 sh "$T/src/remote.sh" || rc=$?
echo "log=$(cat "$S/log")"
echo "up=$(cd "$S" && echo *.up)"
echo "version=$(sed -n 's/^V=\([a-z]*\) .*/\1/p' "$R/etc/init.d/esim_autoswitch_mqtt" 2>/dev/null)"
c=$R/etc/config/esim_autoswitch_mqtt
echo "config=$([ ! -e "$c" ] || echo "$(ls -l "$c" | cut -c1-10) $(grep -c kept "$c")")"
echo "left=$(find "$R" -name '*.old' -o -name '*.new')"
exit $rc
]])
  local r = { rc = rc }
  r.out, r.log, r.up, r.version, r.config, r.left =
    raw:match("^(.-)log=(.-)\nup=(.-)\nversion=(.-)\nconfig=(.-)\nleft=(.-)\n$")
  assert(r.out, raw)
  return r
end

local function lines(...)
  return table.concat({ ... }, "\n")
end

local NEW_LOG = lines("new " .. DAEMON .. " start", "new " .. DAEMON .. " enable", "new " .. PUB .. " enable",
  "new " .. PUB .. " start")
local BOTH_UP = "esim_autoswitch.up esim_autoswitch_mqtt.up"

return {
  ["fresh install: the publisher starts last, with a private default config"] = function(t)
    local r = install("")
    t.eq(r.rc, 0, r.out)
    t.eq(r.log, NEW_LOG)
    t.eq(r.config, "-rw------- 0")
    t.eq(r.left, "")
  end,

  ["upgrade from a version without a publisher"] = function(t)
    local r = install(OLD_DAEMON)
    t.eq(r.rc, 0, r.out)
    t.eq(r.log, lines("old " .. DAEMON .. " stop", NEW_LOG))
    t.eq(r.version, "new")
    t.eq(r.config, "-rw------- 0")
    t.eq(r.left, "")
  end,

  ["upgrade with a running publisher: stopped first, running again last; its config is kept and made private"] =
    function(t)
      local r = install(OLD_PUB .. pub_config("644"))
      t.eq(r.rc, 0, r.out)
      t.eq(r.log, lines("old " .. PUB .. " stop", "old " .. DAEMON .. " stop", NEW_LOG))
      t.eq(r.up, BOTH_UP)
      t.eq(r.version, "new")
      t.eq(r.config, "-rw------- 1")
      t.eq(r.left, "")
      t.ok(not r.out:find("Warning", 1, true), r.out)
    end,

  ["an existing config is never made more open"] = function(t)
    t.eq(install(OLD_PUB .. pub_config("400")).config, "-r-------- 1")
  end,

  ["the new daemon fails: the old publisher is back and running, and the new config is gone"] = function(t)
    local r = install(OLD_PUB .. ': >"$S/new.esim_autoswitch.dies"\n')
    t.eq(r.rc, 1)
    t.eq(r.log, lines("old " .. PUB .. " stop", "old " .. DAEMON .. " stop", "new " .. DAEMON .. " start",
      "new " .. DAEMON .. " stop", "old " .. DAEMON .. " start", "old " .. PUB .. " start"))
    t.eq(r.up, BOTH_UP)
    t.eq(r.version, "old")
    t.eq(r.config, "")
    t.eq(r.left, "")
  end,

  ["the new daemon fails where no publisher was: none is left behind"] = function(t)
    local r = install(OLD_DAEMON .. ': >"$S/new.esim_autoswitch.dies"\n')
    t.eq(r.rc, 1)
    t.eq(r.up, "esim_autoswitch.up")
    t.eq({ r.version, r.config, r.left }, { "", "", "" })
  end,

  ["a publisher that dies or fails at start: a warning, exit 0, the new daemon stays"] = function(t)
    for _, how in ipairs({ "dies", "fails" }) do
      local r = install(OLD_PUB .. pub_config("600") .. ': >"$S/new.esim_autoswitch_mqtt.' .. how .. '"\n')
      t.eq(r.rc, 0, how)
      t.ok(r.out:find("logread -e esim-autoswitchd", 1, true), r.out)
      t.eq(r.log, lines("old " .. PUB .. " stop", "old " .. DAEMON .. " stop", NEW_LOG), how)
      t.eq(r.up, "esim_autoswitch.up", how)
      t.eq(r.version, "new", how)
      t.eq(r.left, "", how)
    end
  end,
}
