#!/bin/sh
# Installs esim-autoswitch on a router over one SSH session.
# Usage: scripts/install.sh [--dry-run] <user@host>
# --dry-run prints the files, the archive listing and the remote commands, and connects to nothing.
# The router side touches only this project's files; /etc/config/esim_autoswitch is installed only when missing.
set -eu

usage() {
	echo "Usage: $0 [--dry-run] <user@host>" >&2
	exit 2
}

DRY=0
HOST=
for a in "$@"; do
	case "$a" in
	--dry-run) DRY=1 ;;
	-*) usage ;;
	*)
		[ -z "$HOST" ] || usage
		HOST=$a
		;;
	esac
done
[ -n "$HOST" ] || usage

ROOT=$(cd "$(dirname "$0")/.." && pwd)
REMOTE_DIR=/tmp/esim_autoswitch.install
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/esim_autoswitch.XXXXXX")
ARCHIVE=$STAGE.tar.gz
trap 'rm -rf "$STAGE" "$ARCHIVE"' EXIT
trap 'exit 1' INT TERM

# The staged tree: lua/ (the module tree), the launcher, the init script, the default config, the keep file and
# the script the router runs.
MODULES=$(cd "$ROOT/src/esim_autoswitch" && find . -type f -name '*.lua' | sed 's|^\./||' | LC_ALL=C sort)
for f in $MODULES; do
	mkdir -p "$STAGE/lua/$(dirname "$f")"
	cp "$ROOT/src/esim_autoswitch/$f" "$STAGE/lua/$f"
done
cp "$ROOT/bin/esim-autoswitchd" "$STAGE/esim-autoswitchd"
cp "$ROOT/files/esim_autoswitch.init" "$STAGE/esim_autoswitch.init"
cp "$ROOT/files/esim_autoswitch.config" "$STAGE/esim_autoswitch.config"
printf '%s\n' /etc/config/esim_autoswitch /etc/esim_autoswitch/ >"$STAGE/keep"
# The module list the router checks its staged copy against before the swap.
printf '%s\n' $MODULES >"$STAGE/modules"

cat >"$STAGE/remote.sh" <<'EOF'
#!/bin/sh
# Runs on the router from the unpacked archive. Touches only esim_autoswitch's own files.
# Stage: the new modules go to $LIB.new (checked against the module list), the launcher and init script to *.new,
# while the old installation still runs. Swap: the service stops, $LIB -> $LIB.old, $LIB.new -> $LIB, the *.new
# files are renamed into place, $LIB.old is removed. A failure before the swap leaves the old installation and
# the service as they were; a failure during it moves the old modules back and restarts a service that ran.
set -eu
SRC=$(cd "$(dirname "$0")" && pwd)
LIB=/usr/lib/lua/esim_autoswitch
NEW=$LIB.new
OLD=$LIB.old
BIN=/usr/sbin/esim-autoswitchd
INIT=/etc/init.d/esim_autoswitch
WAS_RUNNING=0
if [ -x "$INIT" ] && "$INIT" running >/dev/null 2>&1; then
	WAS_RUNNING=1
fi
PHASE=stage

on_exit() {
	rc=$?
	[ "$rc" -eq 0 ] && return 0
	if [ "$PHASE" = swap ] && [ -d "$OLD" ]; then
		rm -rf "$LIB"
		mv "$OLD" "$LIB"
	fi
	rm -rf "$NEW" "$BIN.new" "$INIT.new"
	if [ "$PHASE" != stage ] && [ "$WAS_RUNNING" -eq 1 ]; then
		"$INIT" start || true
	fi
	echo "Install failed (exit $rc) during $PHASE." >&2
}
trap on_exit EXIT

mkdir -p /usr/lib/lua /usr/sbin /etc/init.d /lib/upgrade/keep.d
rm -rf "$NEW" "$OLD"
cp -R "$SRC/lua" "$NEW"
find "$NEW" -type d -exec chmod 0755 {} \;
find "$NEW" -type f -exec chmod 0644 {} \;
while read -r f; do
	if [ ! -s "$NEW/$f" ]; then
		echo "Staged module missing or empty: $NEW/$f" >&2
		exit 1
	fi
done <"$SRC/modules"
cp "$SRC/esim-autoswitchd" "$BIN.new"
chmod 0755 "$BIN.new"
cp "$SRC/esim_autoswitch.init" "$INIT.new"
chmod 0755 "$INIT.new"

PHASE=swap
if [ -x "$INIT" ]; then
	"$INIT" stop || true # the old stop copies the live state to flash
fi
if [ -d "$LIB" ]; then
	mv "$LIB" "$OLD"
fi
mv "$NEW" "$LIB"
mv "$BIN.new" "$BIN"
mv "$INIT.new" "$INIT"

PHASE=finish
rm -rf "$OLD"
cp "$SRC/keep" /lib/upgrade/keep.d/esim_autoswitch
chmod 0644 /lib/upgrade/keep.d/esim_autoswitch
if [ -e /etc/config/esim_autoswitch ]; then
	echo "Kept the existing /etc/config/esim_autoswitch."
else
	cp "$SRC/esim_autoswitch.config" /etc/config/esim_autoswitch
	chmod 0644 /etc/config/esim_autoswitch
	echo "Installed the default /etc/config/esim_autoswitch (enabled '0': counting only)."
fi
"$INIT" enable
"$INIT" start
sleep 3
"$BIN" status
EOF
sh -n "$STAGE/remote.sh"

# COPYFILE_DISABLE keeps macOS tar from adding ._ metadata files.
(cd "$STAGE" && COPYFILE_DISABLE=1 tar -czf "$ARCHIVE" .)

REMOTE_CMD="rm -rf $REMOTE_DIR && mkdir -p $REMOTE_DIR && tar -xzf - -C $REMOTE_DIR && sh $REMOTE_DIR/remote.sh; rc=\$?; rm -rf $REMOTE_DIR; exit \$rc"

if [ "$DRY" -eq 1 ]; then
	echo "Would install on $HOST:"
	for f in $MODULES; do
		echo "  /usr/lib/lua/esim_autoswitch/$f (0644)"
	done
	echo "  /usr/sbin/esim-autoswitchd (0755)"
	echo "  /etc/init.d/esim_autoswitch (0755)"
	echo "  /lib/upgrade/keep.d/esim_autoswitch (0644)"
	echo "  /etc/config/esim_autoswitch (0644, only if it does not exist)"
	echo "Modules are staged in /usr/lib/lua/esim_autoswitch.new and checked before the service stops. Then the"
	echo "old directory moves to esim_autoswitch.old, the new one into place, and the old one is removed."
	echo
	echo "Archive contents:"
	tar -tzf "$ARCHIVE" | sed 's/^/  /'
	echo
	echo "Remote command (one ssh session, the archive on stdin):"
	echo "  ssh $HOST '$REMOTE_CMD'"
	echo
	echo "Remote script (remote.sh):"
	sed 's/^/  /' "$STAGE/remote.sh"
	exit 0
fi

ssh "$HOST" "$REMOTE_CMD" <"$ARCHIVE"
