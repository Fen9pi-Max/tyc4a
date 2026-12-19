#!/bin/sh
# First-boot guard of the 6.x kernel.
#
# install-kernel.sh --set-default puts the marker 6X-TRIAL on the boot
# partition and enables tyc4a-6x-trial.service. On every boot with the
# marker present that service runs this script with "arm": the new kernel
# then has TRIAL_MINUTES to be confirmed, and a third unconfirmed boot
# goes back at once. When the time is up "revert" makes the previous
# kernel the boot default again, removes the marker and reboots.
#
#   6x-trial-guard.sh arm      count the boot, schedule the revert
#   6x-trial-guard.sh revert   run by the timer
#   6x-trial-guard.sh confirm  keep the new kernel: cancel the revert
#   6x-trial-guard.sh status   what is pending
#
# The service runs before udev loads modules, so that a hang anywhere
# later in the boot is counted too. While the trial runs, systemd pets
# the hardware watchdog (see the systemd drop-in install-kernel.sh puts
# next to this script): a system that hangs after systemd has started is
# reset instead of staying down, and that reset counts as a boot.
set -eu

SERVICE=tyc4a-6x-trial
UNIT=tyc4a-6x-revert
TRIAL_MINUTES=${TRIAL_MINUTES:-15}
MARKER=6X-TRIAL
DROPIN=/etc/systemd/system.conf.d/$SERVICE.conf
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
		# /run is there this early, /tmp may not be. The default
		# character sets of the FAT driver are modules that may not be
		# loadable yet; ASCII is built in and is all the boot partition
		# needs.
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

end_trial() {
	# Called with the boot partition mounted: marker off, guard off.
	rm -f "$MNT/$MARKER"
	sync
	# systemctl does this too, but the marker is what counts.
	rm -f "/etc/systemd/system/sysinit.target.wants/$SERVICE.service" 2>/dev/null || true
	systemctl disable "$SERVICE.service" 2>/dev/null || true
	rm -f "$DROPIN" 2>/dev/null || true
}

arm() {
	mount_boot || { echo "$SERVICE: cannot mount the boot partition, nothing to guard" >&2; return 0; }
	[ -f "$MNT/$MARKER" ] || return 0

	local release count
	read -r release count _ < "$MNT/$MARKER" || true
	case "${count:-}" in ''|*[!0-9]*) count=0 ;; esac
	if [ "$(uname -r)" != "${release:-}" ]; then
		# Some other kernel is running: the board was brought back by
		# another way. The trial is over.
		set_default_previous || true
		end_trial
		echo "$SERVICE: the trial of ${release:-?} is over, this is $(uname -r) $(current_default)"
		return 0
	fi
	count=$((count + 1))
	if [ "$count" -ge 3 ]; then
		echo "$SERVICE: third boot of $release without confirmation, going back"
		revert
		return 0
	fi
	echo "$release $count" > "$MNT/$MARKER"
	sync
	unmount
	echo "$SERVICE: boot $count of $release, back to the previous kernel in $TRIAL_MINUTES minutes unless confirmed"
	# Without dependencies of its own: the revert must also happen when
	# the boot is stuck somewhere.
	systemd-run --quiet --unit="$UNIT" --property=DefaultDependencies=no \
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
		echo "$SERVICE: cancelled, $(current_default) stays the boot default"
	else
		systemctl disable "$SERVICE.service" 2>/dev/null || true
		rm -f "$DROPIN" 2>/dev/null || true
		echo "$SERVICE: cancelled (the boot partition could not be read)"
	fi
}

status() {
	if mount_boot && [ -f "$MNT/$MARKER" ]; then
		set -- $(cat "$MNT/$MARKER")
		echo "trial of $1 running, boot ${2:-?}; reverts to the previous kernel in $TRIAL_MINUTES minutes"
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
