#!/bin/sh
# Installs esim-autoswitch on a router over one SSH session.
# Usage: scripts/install.sh [--dry-run] [--no-ui] <user@host>
# --dry-run prints the files, the archive listing and the remote commands, and connects to nothing.
# --no-ui skips the admin page (RPC module, page bundle, menu entry, translation); installed ones stay as they are.
# The router side touches only this project's files; the two configs (/etc/config/esim_autoswitch and
# /etc/config/esim_autoswitch_mqtt) are installed only when missing.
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

# The staged tree: lua/ (the module tree), the launcher, the init scripts and default configs of the daemon and the
# MQTT publisher, the keep file and the script the router runs (scripts/install-remote.sh, which holds the swap and rollback rules).
MODULES=$(cd "$ROOT/src/esim_autoswitch" && find . -type f -name '*.lua' | sed 's|^\./||' | LC_ALL=C sort)
for f in $MODULES; do
	mkdir -p "$STAGE/lua/$(dirname "$f")"
	cp "$ROOT/src/esim_autoswitch/$f" "$STAGE/lua/$f"
done
cp "$ROOT/bin/esim-autoswitchd" "$STAGE/esim-autoswitchd"
cp "$ROOT/files/esim_autoswitch.init" "$STAGE/esim_autoswitch.init"
cp "$ROOT/files/esim_autoswitch.config" "$STAGE/esim_autoswitch.config"
cp "$ROOT/files/esim_autoswitch_mqtt.init" "$STAGE/esim_autoswitch_mqtt.init"
cp "$ROOT/files/esim_autoswitch_mqtt.config" "$STAGE/esim_autoswitch_mqtt.config"
# The firmware upgrade keep list (/lib/upgrade/keep.d): every installed path, the enable links and the list itself.
# sysupgrade passes these to find, which skips a missing one.
printf '%s\n' /etc/config/esim_autoswitch /etc/esim_autoswitch/ /usr/lib/lua/esim_autoswitch/ \
	/usr/sbin/esim-autoswitchd /etc/init.d/esim_autoswitch /etc/rc.d/S99esim_autoswitch \
	/etc/config/esim_autoswitch_mqtt /etc/init.d/esim_autoswitch_mqtt /etc/rc.d/S99esim_autoswitch_mqtt \
	/lib/upgrade/keep.d/esim_autoswitch >"$STAGE/keep"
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
fi
# The page paths stay in the keep list with --no-ui too: installed page files stay, and a missing path is skipped.
printf '%s\n' "$UI_ITEMS" | sed 's/^[^:]*://' >>"$STAGE/keep"
# The module list the router checks its staged copy against before the swap.
printf '%s\n' $MODULES >"$STAGE/modules"

cp "$ROOT/scripts/install-remote.sh" "$STAGE/remote.sh"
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
	echo "  /etc/init.d/esim_autoswitch_mqtt (0755)"
	echo "  /lib/upgrade/keep.d/esim_autoswitch (0644)"
	echo "  /etc/config/esim_autoswitch (0644, only if it does not exist)"
	echo "  /etc/config/esim_autoswitch_mqtt (0600, only if it does not exist)"
	if [ "$UI" -eq 1 ]; then
		printf '%s\n' "$UI_ITEMS" | sed 's/^[^:]*:/  /; s/$/ (0644)/'
	else
		echo "  (--no-ui: the admin page files are skipped)"
	fi
	echo "Modules are staged in /usr/lib/lua/esim_autoswitch.new and checked before the service stops. Then every old"
	echo "item (modules, launcher, init scripts, page files) moves to *.old and the new ones move into place. The new"
	echo "service must start, stay running for 3 checks in a row within 10 s and answer status; only then is it"
	echo "enabled and are the *.old copies removed."
	echo "If any step up to then fails, every old item is put back and the old services are restarted if they ran."
	echo "The MQTT publisher (esim_autoswitch_mqtt) stops before the swap. It is enabled and started last. It sends"
	echo "nothing until its config has enabled 1; then it must stay running too, or the script prints a warning. A"
	echo "publisher that fails never undoes the install."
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
