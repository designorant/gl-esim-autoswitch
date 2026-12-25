-- scripts/uninstall.sh, with a stub ssh that points the remote script at a scratch root and runs it there.
local shell = require("shell_fixtures")

local FILES = "etc/config/esim_autoswitch etc/config/esim_autoswitch_mqtt etc/esim_autoswitch/state.json"

-- opts: args (uninstall.sh's options), host (the broker in the config), sending (how many checks still find a
-- mosquitto_pub), remove_rc (the exit code of `mqtt --remove`).
-- Returns rc, the script's output, the calls in order, and every file left on the router.
local function uninstall(opts)
  local raw, rc = shell.sh(shell.ROUTER .. "SENDING=" .. opts.sending .. " REMOVE_RC=" .. (opts.remove_rc or 0) .. [[

export SENDING REMOVE_RC
mkdir -p "$R/usr/lib/lua/esim_autoswitch" "$R/etc/esim_autoswitch" "$R/tmp/esim_autoswitch_mqtt" "$R/var/lock"
for n in esim_autoswitch esim_autoswitch_mqtt; do
  service old $n "$R/etc/init.d/$n"
  : >"$R/etc/init.d/$n.new"
  : >"$R/var/lock/$n.lock"
done
: >"$R/usr/lib/lua/esim_autoswitch/cli.lua"
: >"$R/tmp/esim_autoswitch_mqtt/mosquitto_pub"
: >"$R/etc/esim_autoswitch/state.json"
: >"$R/etc/config/esim_autoswitch"
echo "	option host ']] .. opts.host .. [['" >"$R/etc/config/esim_autoswitch_mqtt"
stub "$T/bin/ssh" <<'EOF'
#!/bin/sh
sed -E "s#(^|[^[:alnum:]_.-])/(etc|usr|lib|var|tmp|www)/#\1$R/\2/#g" | sh -s
EOF
stub "$T/bin/pgrep" <<'EOF'
#!/bin/sh
[ "$*" = "-f $R/tmp/esim_autoswitch_mqtt" ] || exit 1
echo check >>"$S/log"
[ "$(grep -c check "$S/log")" -le "$SENDING" ]
EOF
stub "$T/bin/timeout" <<'EOF'
#!/bin/sh
shift 3
exec "$@"
EOF
stub "$R/usr/sbin/esim-autoswitchd" <<'EOF'
#!/bin/sh
[ -e "$R/usr/lib/lua/esim_autoswitch/cli.lua" ] && [ -d "$R/tmp/esim_autoswitch_mqtt" ] && echo "$*" >>"$S/log"
exit "$REMOVE_RC"
EOF
rc=0
sh scripts/uninstall.sh root@example ]] .. (opts.args or "") .. [[ || rc=$?
echo "log=$(cat "$S/log")"
echo "files=$(cd "$R" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')"
exit $rc
]])
  local out, log, files = raw:match("^(.-)log=(.-)\nfiles=(.-) ?\n$")
  assert(out, raw)
  return rc, out, log, files
end

local function calls(checks, remove)
  return "old esim_autoswitch_mqtt stop\n" .. ("check\n"):rep(checks) .. (remove and "mqtt --remove\n" or "")
    .. "old esim_autoswitch_mqtt disable\nold esim_autoswitch stop\nold esim_autoswitch disable"
end

return {
  ["waits for a message being sent, removes the device, then deletes; the configs and the state stay"] = function(t)
    local rc, out, log, files = uninstall({ host = "broker", sending = 2 })
    t.eq(rc, 0, out)
    t.eq(log, calls(3, true))
    t.eq(files, FILES)
    t.ok(out:find("/etc/config/esim_autoswitch_mqtt\n", 1, true), out)
    t.ok(not out:find("Could not", 1, true), out)
  end,

  ["no broker in the config: nothing to remove; --purge deletes the configs and the state too"] = function(t)
    local rc, out, log, files = uninstall({ host = "", sending = 0, args = "--purge" })
    t.eq(rc, 0, out)
    t.eq(log, calls(1, false))
    t.eq(files, "")
  end,

  ["a sender that never ends and a failed removal are reported and do not stop the uninstall"] = function(t)
    local rc, out, log, files = uninstall({ host = "broker", sending = 99, remove_rc = 1 })
    t.eq(rc, 0, out)
    t.eq(log, calls(10, true))
    t.ok(out:find("Could not remove the device", 1, true), out)
    t.eq(files, FILES)
  end,
}
