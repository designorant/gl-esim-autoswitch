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

cat >"$STAGE/remote.sh" <<'EOF'
#!/bin/sh
# Runs on the router from the unpacked archive. Touches only esim_autoswitch's own files.
set -eu
SRC=$(cd "$(dirname "$0")" && pwd)
LIB=/usr/lib/lua/esim_autoswitch
if [ -x /etc/init.d/esim_autoswitch ]; then
	/etc/init.d/esim_autoswitch stop || true
fi
mkdir -p /usr/lib/lua /usr/sbin /etc/init.d /lib/upgrade/keep.d
rm -rf "$LIB"
cp -R "$SRC/lua" "$LIB"
find "$LIB" -type d -exec chmod 0755 {} \;
find "$LIB" -type f -exec chmod 0644 {} \;
cp "$SRC/esim-autoswitchd" /usr/sbin/esim-autoswitchd
chmod 0755 /usr/sbin/esim-autoswitchd
cp "$SRC/esim_autoswitch.init" /etc/init.d/esim_autoswitch
chmod 0755 /etc/init.d/esim_autoswitch
cp "$SRC/keep" /lib/upgrade/keep.d/esim_autoswitch
chmod 0644 /lib/upgrade/keep.d/esim_autoswitch
if [ -e /etc/config/esim_autoswitch ]; then
	echo "Kept the existing /etc/config/esim_autoswitch."
else
	cp "$SRC/esim_autoswitch.config" /etc/config/esim_autoswitch
	chmod 0644 /etc/config/esim_autoswitch
	echo "Installed the default /etc/config/esim_autoswitch (enabled '0': counting only)."
fi
/etc/init.d/esim_autoswitch enable
/etc/init.d/esim_autoswitch start
sleep 3
/usr/sbin/esim-autoswitchd status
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
