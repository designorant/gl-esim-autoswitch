#!/bin/sh
# Installs esim-autoswitch on a router over one SSH session.
# Usage: scripts/install.sh [--dry-run] [--no-ui] <user@host>
# --dry-run prints the files, the archive listing and the remote commands, and connects to nothing.
# --no-ui skips the admin page (RPC module, page bundle, menu entry, translation); installed ones stay as they are.
# The router side touches only this project's files; /etc/config/esim_autoswitch is installed only when missing.
set -eu

usage() {
	echo "Usage: $0 [--dry-run] [--no-ui] <user@host>" >&2
	exit 2
}

DRY=0
UI=1
HOST=
for a in "$@"; do
	case "$a" in
	--dry-run) DRY=1 ;;
	--no-ui) UI=0 ;;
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
# The admin page: ui/<name> -> <router path>, listed in ui/items. Stock UI packages only drop these files in place
# (no postinst, no service restart); the panel reads the menu directory on each request.
UI_ITEMS="esim_autoswitch.rpc:/usr/lib/oui-httpd/rpc/esim_autoswitch
gl-sdk4-ui-esim_autoswitch.common.js.gz:/www/views/gl-sdk4-ui-esim_autoswitch.common.js.gz
esim_autoswitch.json:/usr/share/oui/menu.d/esim_autoswitch.json
gl-sdk4-ui-esim_autoswitch.en.json:/www/i18n/gl-sdk4-ui-esim_autoswitch.en.json"
if [ "$UI" -eq 1 ]; then
	mkdir -p "$STAGE/ui"
	cp "$ROOT/rpc/esim_autoswitch.lua" "$STAGE/ui/esim_autoswitch.rpc"
	gzip -9 -n -c "$ROOT/ui/esim_autoswitch.js" >"$STAGE/ui/gl-sdk4-ui-esim_autoswitch.common.js.gz"
	cp "$ROOT/files/esim_autoswitch.menu.json" "$STAGE/ui/esim_autoswitch.json"
	cp "$ROOT/ui/esim_autoswitch.en.json" "$STAGE/ui/gl-sdk4-ui-esim_autoswitch.en.json"
	printf '%s\n' "$UI_ITEMS" >"$STAGE/ui/items"
	printf '%s\n' "$UI_ITEMS" | sed 's/^[^:]*://' >>"$STAGE/keep"
fi
# The module list the router checks its staged copy against before the swap.
printf '%s\n' $MODULES >"$STAGE/modules"

cat >"$STAGE/remote.sh" <<'EOF'
#!/bin/sh
# Runs on the router from the unpacked archive. Touches only esim_autoswitch's own files.
# Stage: the new modules go to $LIB.new (checked against the module list), the launcher and init script to *.new,
# while the old installation still runs. Swap: the service stops, the old modules, launcher and init script move
# to *.old, the three new ones move into place, the *.old copies are removed. The swap is all-or-nothing: a
# failure before it leaves the old installation and the service as they were; a failure during it puts all
# three old items back, restarts a service that ran and exits non-zero. The admin page's files (ui/items, when
# the archive has them) are staged as *.new and swapped with the same all-or-nothing rule.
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

# had: whether the item existed before the swap (1 or 0).
HAD_LIB=0
HAD_BIN=0
HAD_INIT=0
[ -d "$LIB" ] && HAD_LIB=1
[ -e "$BIN" ] && HAD_BIN=1
[ -e "$INIT" ] && HAD_INIT=1
# The admin page's router paths, and those that existed before the swap.
UI_DESTS=
UI_HAD=
if [ -f "$SRC/ui/items" ]; then
	UI_DESTS=$(sed 's/^[^:]*://' "$SRC/ui/items")
	for d in $UI_DESTS; do
		[ ! -e "$d" ] || UI_HAD="$UI_HAD $d"
	done
fi
had_ui() {
	case " $UI_HAD " in *" $1 "*) echo 1 ;; *) echo 0 ;; esac
}

# Puts $1.old back over $1. With no .old, an item that existed was never moved aside and stays; one that did not
# exist is removed. A restore that fails is reported and the others still run.
restore() {
	if [ -e "$1.old" ]; then
		rm -rf "$1" && mv "$1.old" "$1" || echo "Could not restore $1 from $1.old." >&2
	elif [ "$2" -eq 0 ]; then
		rm -rf "$1"
	fi
}

on_exit() {
	rc=$?
	[ "$rc" -eq 0 ] && return 0
	if [ "$PHASE" = swap ]; then
		restore "$LIB" "$HAD_LIB"
		restore "$BIN" "$HAD_BIN"
		restore "$INIT" "$HAD_INIT"
		for d in $UI_DESTS; do
			restore "$d" "$(had_ui "$d")"
		done
	fi
	rm -rf "$NEW" "$BIN.new" "$INIT.new"
	for d in $UI_DESTS; do
		rm -f "$d.new"
	done
	if [ "$PHASE" != stage ] && [ "$WAS_RUNNING" -eq 1 ]; then
		"$INIT" start || true
	fi
	echo "Install failed (exit $rc) during $PHASE." >&2
}
trap on_exit EXIT

mkdir -p /usr/lib/lua /usr/sbin /etc/init.d /lib/upgrade/keep.d
rm -rf "$NEW" "$OLD" "$BIN.old" "$INIT.old"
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
if [ -n "$UI_DESTS" ]; then
	while IFS=: read -r name dest; do
		mkdir -p "$(dirname "$dest")"
		rm -f "$dest.old"
		if [ ! -s "$SRC/ui/$name" ]; then
			echo "Staged UI file missing or empty: $name" >&2
			exit 1
		fi
		cp "$SRC/ui/$name" "$dest.new"
		chmod 0644 "$dest.new"
	done <"$SRC/ui/items"
fi

PHASE=swap
if [ -x "$INIT" ]; then
	"$INIT" stop || true # the old stop copies the live state to flash
fi
# All three old items move aside first and stay until all three new ones are in place.
[ "$HAD_LIB" -eq 0 ] || mv "$LIB" "$OLD"
[ "$HAD_BIN" -eq 0 ] || mv "$BIN" "$BIN.old"
[ "$HAD_INIT" -eq 0 ] || mv "$INIT" "$INIT.old"
mv "$NEW" "$LIB"
mv "$BIN.new" "$BIN"
mv "$INIT.new" "$INIT"
for d in $UI_DESTS; do
	[ ! -e "$d" ] || mv "$d" "$d.old"
	mv "$d.new" "$d"
done

PHASE=finish
rm -rf "$OLD" "$BIN.old" "$INIT.old"
for d in $UI_DESTS; do
	rm -f "$d.old"
done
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
	if [ "$UI" -eq 1 ]; then
		printf '%s\n' "$UI_ITEMS" | sed 's/^[^:]*:/  /; s/$/ (0644)/'
	else
		echo "  (--no-ui: the admin page files are skipped)"
	fi
	echo "Modules are staged in /usr/lib/lua/esim_autoswitch.new and checked before the service stops. Then the old"
	echo "modules, launcher and init script move to *.old, the new ones move into place, and the *.old copies are"
	echo "removed. If any move fails, all three old items are put back and the service is restarted if it ran."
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
