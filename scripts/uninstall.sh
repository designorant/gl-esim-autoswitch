#!/bin/sh
# Removes esim-autoswitch from a router over one SSH session.
# Usage: scripts/uninstall.sh <user@host> [--purge] [--dry-run]
# Keeps /etc/config/esim_autoswitch and /etc/esim_autoswitch (usage state, event log) unless --purge.
# --dry-run prints the remote script and connects to nothing.
set -eu

usage() {
	echo "Usage: $0 <user@host> [--purge] [--dry-run]" >&2
	exit 2
}

PURGE=0
DRY=0
HOST=
for a in "$@"; do
	case "$a" in
	--purge) PURGE=1 ;;
	--dry-run) DRY=1 ;;
	-*) usage ;;
	*)
		[ -z "$HOST" ] || usage
		HOST=$a
		;;
	esac
done
[ -n "$HOST" ] || usage

REMOTE='set -eu
if [ -x /etc/init.d/esim_autoswitch ]; then
	/etc/init.d/esim_autoswitch stop || true
	/etc/init.d/esim_autoswitch disable || true
fi
rm -f /etc/init.d/esim_autoswitch /usr/sbin/esim-autoswitchd /lib/upgrade/keep.d/esim_autoswitch
rm -f /etc/init.d/esim_autoswitch.new /usr/sbin/esim-autoswitchd.new /var/lock/esim_autoswitch.lock
rm -rf /usr/lib/lua/esim_autoswitch /usr/lib/lua/esim_autoswitch.new /usr/lib/lua/esim_autoswitch.old
rm -rf /tmp/esim_autoswitch
for f in /usr/lib/oui-httpd/rpc/esim_autoswitch /www/views/gl-sdk4-ui-esim_autoswitch.common.js.gz \
	/usr/share/oui/menu.d/esim_autoswitch.json /www/i18n/gl-sdk4-ui-esim_autoswitch.en.json; do
	rm -f "$f" "$f.new" "$f.old"
done'
if [ "$PURGE" -eq 1 ]; then
	REMOTE="$REMOTE
rm -f /etc/config/esim_autoswitch
rm -rf /etc/esim_autoswitch
echo 'Removed esim_autoswitch, its config and its state.'"
else
	REMOTE="$REMOTE
echo 'Removed esim_autoswitch. Kept /etc/config/esim_autoswitch and /etc/esim_autoswitch (use --purge to remove).'"
fi

if [ "$DRY" -eq 1 ]; then
	echo "Would run on $HOST (ssh $HOST sh -s):"
	printf '%s\n' "$REMOTE" | sed 's/^/  /'
	exit 0
fi

printf '%s\n' "$REMOTE" | ssh "$HOST" sh -s
