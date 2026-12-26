#!/bin/sh
# First-boot guard of the Linux 7.3 kernel, second half.
#
# The first half is in the initramfs (initramfs/init): it counts every
# start of the new kernel, and the third start without a root system
# that confirmed it goes back to the previous kernel. This half runs in
# the real root, early in its boot, and adds a time limit:
# install-kernel.sh --set-default enables tyc4a-7p3-trial.service, and
# unless the new kernel is confirmed within TRIAL_MINUTES, "revert"
# makes the previous kernel the boot default again and reboots.
#
#   trial-guard.sh arm      start the timer (run by the service)
#   trial-guard.sh revert   run by the timer
#   trial-guard.sh confirm  keep the new kernel: end the trial
#   trial-guard.sh status   what is pending
#
# The service runs before udev loads modules. While the trial runs,
# systemd pets the hardware watchdog (drop-in install-kernel.sh puts
# next to this script): a system that hangs after systemd has started
# is reset instead of staying down, and the initramfs counts the
# following start.
set -eu

# ROOT is empty on the device; a path prefix lets this be tried out elsewhere.
ROOT=${ROOT:-}
SERVICE=tyc4a-7p3-trial
UNIT=tyc4a-7p3-revert
TRIAL_MINUTES=${TRIAL_MINUTES:-20}
MARKER=7P3-TRIAL
DROPIN=$ROOT/etc/systemd/system.conf.d/$SERVICE.conf
MNT=
CONF=

unmount() {
	[ -n "$MNT" ] || return 0
	umount "$MNT" 2>/dev/null || true
	rmdir "$MNT" 2>/dev/null || true
	MNT=
}
trap unmount EXIT

mount_boot() {
	local dev
	# BOOT_DEV is for trying this script out on another system.
	for dev in ${BOOT_DEV:-} /dev/disk/by-partlabel/tyc4aboot /dev/disk/by-partlabel/TYC4ABOOT \
			/dev/disk/by-label/TYC4ABOOT /dev/mmcblk0p1; do
		[ -b "$dev" ] || continue
		# /run is there this early, /tmp may not be. Keep to ASCII:
		# the character set modules of the FAT driver may not be
		# loadable yet, and the boot partition has ASCII names only.
		MNT=$(mktemp -d -p /run 2>/dev/null || mktemp -d)
		if mount -t vfat -o utf8=0,iocharset=ascii "$dev" "$MNT"; then
			CONF=$MNT/extlinux/extlinux.conf
			[ -f "$CONF" ] && return 0
			unmount
		else
			rmdir "$MNT"
			MNT=
		fi
	done
	return 1
}

current_default() {
	awk '/^[[:space:]]*default[[:space:]]/ { print $2; exit }' "$CONF"
}

set_default_previous() {
	local previous
	previous=$(grep -m1 '^# previous default: ' "$CONF" | sed 's/^# previous default: //' || true)
	[ -n "$previous" ] || { echo "$SERVICE: no previous default is recorded in extlinux.conf" >&2; return 1; }
	awk -v def="default $previous" '
		!done && /^[[:space:]]*default[[:space:]]/ { print def; done = 1; next }
		{ print }
		END { if (!done) print def }
	' "$CONF" > "$CONF.trial"
	mv "$CONF.trial" "$CONF"
}

# Called with the boot partition mounted: marker off, guard off.
end_trial() {
	rm -f "$MNT/$MARKER"
	sync
	rm -f "$ROOT/etc/systemd/system/sysinit.target.wants/$SERVICE.service" 2>/dev/null || true
	rm -f "$DROPIN" 2>/dev/null || true
}

arm() {
	mount_boot || { echo "$SERVICE: cannot mount the boot partition, nothing to guard" >&2; return 0; }
	[ -f "$MNT/$MARKER" ] || { unmount; return 0; }
	release=$(set -- $(cat "$MNT/$MARKER"); echo "$1")
	if [ "$(uname -r)" != "$release" ]; then
		# Some other kernel is running: the board came back another
		# way. The trial is over.
		set_default_previous || true
		end_trial
		echo "$SERVICE: the trial of $release is over, this is $(uname -r), default $(current_default)"
		return 0
	fi
	unmount
	echo "$SERVICE: back to the previous kernel in $TRIAL_MINUTES minutes unless confirmed"
	# No dependencies of its own, on the timer as well as on the service it
	# starts: the revert must also happen when the boot is stuck somewhere.
	# With the default dependencies the timer is ordered after sysinit.target,
	# whose start waits, through udev-trigger, on this very service:
	# systemd-run never returned and held the whole boot (seen on the board
	# on 2026-12-26, the first start of Linux 7.3 that reached its root).
	# And the boot must not hang on this call either way, hence the timeout.
	timeout 30 systemd-run --quiet --unit="$UNIT" \
		--timer-property=DefaultDependencies=no --property=DefaultDependencies=no \
		--on-active="${TRIAL_MINUTES}min" "$0" revert
}

revert() {
	systemctl stop "$UNIT.timer" 2>/dev/null || true
	mount_boot || { echo "$SERVICE: cannot mount the boot partition to revert" >&2; exit 1; }
	set_default_previous
	end_trial
	echo "$SERVICE: over, the boot default is $(current_default) again; rebooting"
	systemctl reboot
}

confirm() {
	systemctl stop "$UNIT.timer" 2>/dev/null || true
	if mount_boot; then
		end_trial
		echo "$SERVICE: trial ended, $(current_default) stays the boot default"
	else
		rm -f "$DROPIN" 2>/dev/null || true
		echo "$SERVICE: trial ended (the boot partition could not be read, the marker stays)"
	fi
}

status() {
	if mount_boot && [ -f "$MNT/$MARKER" ]; then
		echo "trial of $(cat "$MNT/$MARKER") running; back to the previous kernel in $TRIAL_MINUTES minutes unless confirmed"
	else
		echo "no trial pending"
	fi
	systemctl list-timers --all --no-pager 2>/dev/null | grep -F "$UNIT" || true
}

case "${1:-}" in
arm) arm ;;
revert) revert ;;
confirm) confirm ;;
status) status ;;
*) sed -n '/^# /p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
