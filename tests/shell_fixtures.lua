-- Runs shell scripts for the tests of files/ and scripts/, in scratch directories only.
local M = {}

-- Runs a script in /bin/sh. Returns its output (stdout and stderr) and its exit code.
function M.sh(script)
  local f = io.popen("sh -c '" .. script:gsub("'", "'\\''") .. "' 2>&1; echo \"rc=$?\"")
  local raw = f:read("*a")
  f:close()
  local out, rc = raw:match("^(.*)rc=(%d+)%s*$")
  return out, tonumber(rc)
end

-- Shell lines that make a scratch tree: $T (removed at exit), $R (the router's root), $T/bin first in PATH with
-- stubs that never wait, and $S (the stubs' state: $S/log has one line per call, $S/<service>.up exists while the
-- service runs). `service <version> <name> <file>` writes a stub init script; $S/<version>.<name>.dies makes its
-- start leave nothing running, $S/<version>.<name>.fails makes it exit 1 as well.
M.ROUTER = [[
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
R=$T/root S=$T/state PATH=$T/bin:$PATH
export R S PATH LC_ALL=C
mkdir -p "$T/bin" "$S" "$R/etc/init.d" "$R/etc/config" "$R/usr/sbin" "$R/usr/lib/lua"
: >"$S/log"
stub() { cat >"$1"; chmod 755 "$1"; }
service() {
  { printf '#!/bin/sh\nV=%s N=%s\n' "$1" "$2"; cat <<'EOF'
[ "$1" = running ] || echo "$V $N $1" >>"$S/log"
case "$1" in
start)
  [ ! -e "$S/$V.$N.fails" ] || exit 1
  [ -e "$S/$V.$N.dies" ] || : >"$S/$N.up"
  ;;
stop) rm -f "$S/$N.up" ;;
running) [ -e "$S/$N.up" ] ;;
esac
EOF
  } | stub "$3"
}
stub "$T/bin/sleep" <<'EOF'
#!/bin/sh
EOF
# uci -q [-c <dir>] get esim_autoswitch_mqtt.mqtt.<option>
stub "$T/bin/uci" <<'EOF'
#!/bin/sh
for a in "$@"; do key=$a; done
sed -n "s/^.*option ${key##*.} '\(.*\)'.*/\1/p" "$R/etc/config/${key%%.*}" 2>/dev/null
EOF
]]

return M
