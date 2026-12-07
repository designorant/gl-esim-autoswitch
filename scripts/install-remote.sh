#!/bin/sh
# Runs on the router from the unpacked install archive (scripts/install.sh). Touches only esim_autoswitch's files.
# Stage: the new modules go to $LIB.new (checked against the module list), the launcher, init script and page
# files to *.new, while the old installation still runs. Swap: the service stops, every old item moves to *.old,
# the new ones move into place. Verify: the new service starts, `/etc/init.d/esim_autoswitch running` must hold
# for 3 checks in a row within 10 s, and `esim-autoswitchd status` must exit 0. Only then is it enabled and are the *.old copies removed. A failure at any step after
# staging stops the new service, puts every old item back (daemon and page files; a config this run created is
# removed), restarts the old service if it ran, and exits non-zero.
# ESIM_AUTOSWITCH_ROOT (default empty) prefixes every router path: tests run this script in a scratch directory.
set -eu
SRC=$(cd "$(dirname "$0")" && pwd)
R=${ESIM_AUTOSWITCH_ROOT:-}
LIB=$R/usr/lib/lua/esim_autoswitch
NEW=$LIB.new
OLD=$LIB.old
BIN=$R/usr/sbin/esim-autoswitchd
INIT=$R/etc/init.d/esim_autoswitch
CONF=$R/etc/config/esim_autoswitch
KEEP=$R/lib/upgrade/keep.d/esim_autoswitch
HEALTH_S=${ESIM_AUTOSWITCH_HEALTH_S:-10}
WAS_RUNNING=0
if [ -x "$INIT" ] && "$INIT" running >/dev/null 2>&1; then
	WAS_RUNNING=1
fi
PHASE=stage

# had: whether the item existed before the swap (1 or 0).
HAD_LIB=0
HAD_BIN=0
HAD_INIT=0
HAD_CONF=0
[ -d "$LIB" ] && HAD_LIB=1
[ -e "$BIN" ] && HAD_BIN=1
[ -e "$INIT" ] && HAD_INIT=1
[ -e "$CONF" ] && HAD_CONF=1
# The admin page's router paths, and those that existed before the swap.
UI_DESTS=
UI_HAD=
if [ -f "$SRC/ui/items" ]; then
	UI_DESTS=$(sed "s|^[^:]*:|$R|" "$SRC/ui/items")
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
	if [ "$PHASE" = swap ] || [ "$PHASE" = verify ]; then
		if [ "$PHASE" = verify ]; then
			"$INIT" stop >/dev/null 2>&1 || true # the new service, before its files go
		fi
		restore "$LIB" "$HAD_LIB"
		restore "$BIN" "$HAD_BIN"
		restore "$INIT" "$HAD_INIT"
		for d in $UI_DESTS; do
			restore "$d" "$(had_ui "$d")"
		done
		[ "$HAD_CONF" -eq 1 ] || rm -f "$CONF"
	fi
	rm -rf "$NEW" "$BIN.new" "$INIT.new"
	for d in $UI_DESTS; do
		rm -f "$d.new"
	done
	if [ "$PHASE" != stage ] && [ "$WAS_RUNNING" -eq 1 ]; then
		"$INIT" start || true
	fi
	case "$PHASE" in
	swap | verify) echo "Install failed (exit $rc) during $PHASE; the previous installation is back in place." >&2 ;;
	*) echo "Install failed (exit $rc) during $PHASE." >&2 ;;
	esac
}
trap on_exit EXIT

mkdir -p "$R/usr/lib/lua" "$R/usr/sbin" "$R/etc/init.d" "$R/etc/config" "$R/lib/upgrade/keep.d"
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
		dest=$R$dest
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
# Every old item moves aside first and stays until the new service is healthy.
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

PHASE=verify
if [ "$HAD_CONF" -eq 1 ]; then
	echo "Kept the existing /etc/config/esim_autoswitch."
else
	cp "$SRC/esim_autoswitch.config" "$CONF"
	chmod 0644 "$CONF"
	echo "Installed the default /etc/config/esim_autoswitch (enabled '0': counting only)."
fi
"$INIT" start
# Healthy: `running` holds for 3 checks in a row (a daemon that dies just after start fails) within HEALTH_S
# seconds, and the new launcher loads its modules (`status` exits 0).
n=0
held=0
while [ "$held" -lt 3 ]; do
	if "$INIT" running >/dev/null 2>&1; then held=$((held + 1)); else held=0; fi
	[ "$held" -lt 3 ] || break
	n=$((n + 1))
	if [ "$n" -gt "$HEALTH_S" ]; then
		echo "The new service did not stay running for 3 s within ${HEALTH_S} s of start." >&2
		exit 1
	fi
	sleep 1
done
if ! "$BIN" status >/dev/null 2>&1; then
	echo "The new esim-autoswitchd status failed." >&2
	exit 1
fi
"$INIT" enable

PHASE=finish
rm -rf "$OLD" "$BIN.old" "$INIT.old"
for d in $UI_DESTS; do
	rm -f "$d.old"
done
cp "$SRC/keep" "$KEEP"
chmod 0644 "$KEEP"
sleep 2
"$BIN" status || true
