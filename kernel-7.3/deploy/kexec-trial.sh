#!/bin/bash
# Boot the kernel that is installed, once, with another device tree, and
# go on running from the same root filesystem: kexec. For a trial where
# the kernel image on the boot partition is the right one already and only
# the device tree (and modules) differ. Run it on the device, as root.
#
#   ./kexec-trial.sh --setup <device tree.dtb> [<module.ko>] [TRIAL_MINUTES=20] [TRIAL_STAY=1]
#                                       once: install the session's files and unit
#   ./kexec-trial.sh <device tree.dtb>    load the kernel with that device tree and jump
#   ./kexec-trial.sh --rehearse           run the session script in the normal boot: no
#                                       timer, no module. To try it before a trial.
#   ./kexec-trial.sh --cleanup            afterwards: remove the unit and its files
#   WATCHDOG=1 ./kexec-trial.sh <dtb>     also arm the hardware watchdog for the jump
#
# The device tree must be one a kernel can boot as it is: the tree the
# board is running with, with the new nodes on it (scripts/graft-dtb.py).
# The one from the kernel build has no memory node, that is the boot
# loader's, and a kernel started with it panics at once.
#
# Nothing on the boot partition is written. The Image and the initrd that
# the boot partition holds for the running kernel are loaded with the
# device tree given, and with the command line of the running kernel plus
# the word tyc4a_kexec_trial. The root filesystem is the same. The module
# is loaded by hand in the session (kexec-trial-session.sh), not installed.
#
# THE SESSION DOES NOT END BY ITSELF. A reset from a kexec'd kernel left
# the board unbootable until it was switched off by hand (2026-12-28 and
# 12-29, why is not known), so the session is ended by switching the board
# off: somebody has to be at it. (With TRIAL_STAY=0 there is a timer of
# TRIAL_MINUTES that reboots the board; it is not the default for that
# reason.) The session's diagnostics and its test results go to the console
# (the serial line) and to /root/tyc4a-kexec-trial.log.
# Read reports/kexec-trial-20261228/ first.
#
# What gets you back:
#  - the timer, in every session that gets as far as starting its unit;
#  - the serial console: the kernel console of the -ser device trees is on
#    the SD card pads. Have it verified in the sending direction before the
#    jump (a carriage return brings the login prompt). Sending is only
#    good for short lines at 1500000 baud: tools/serialweb/README.md.
#  - the hardware watchdog, only with WATCHDOG=1, and only for the jump
#    itself: it covers a hang between the jump and the new kernel's
#    watchdog driver, nothing after that, because the kernel feeds a
#    running watchdog itself. The watchdog cannot be stopped by software,
#    and it was running on 2026-12-28 when the board stopped booting. That
#    it was the cause is not proven; it is the reason it is off by default.
#  - a session that does not start its unit at all has to be switched off
#    by hand: be at the board.
#
# Why not simply write the new device tree to the boot partition: the
# loader's console is not on the serial pins that can be reached, and a
# device tree that stops the kernel before the initramfs could not be
# recovered: a card with kernel files only is not read by this board
# (2026-12-29, reports/sd-card-boot-20261229/).
#
# For a trial where only the device tree differs there is a way without
# a second boot since: dt-apply.ko with an overlay (deploy/vdec-trial.sh).
# This here is kept as the record of three trials that did not work.
set -euo pipefail

REL=$(uname -r)
BOOT=${BOOT:-/dev/mmcblk0p1}
HERE=$(cd "$(dirname "$0")" && pwd)
DEST=/usr/local/lib/tyc4a-kexec-trial
UNIT=tyc4a-kexec-trial.service
WDT=/dev/watchdog0
MARK=tyc4a_kexec_trial
TRIAL_MINUTES=${TRIAL_MINUTES:-20}
# The watchdog core is built into the kernel (drivers/watchdog/watchdog_dev.c,
# module_param(handle_boot_enabled)): on the command line a built-in
# parameter has the module name in front, and on this kernel the core is
# the module "watchdog" (/sys/module/watchdog/parameters/handle_boot_enabled,
# read on the board on 2026-12-29). Not covered by a test: after a kernel
# change look there again.
WATCHDOG_PARAM=watchdog.handle_boot_enabled=0

case "${1:-}" in
--setup)
	DTB=${2:?--setup needs the device tree}
	MODULE=${3:-}
	[ -f "$DTB" ] || { echo "--setup: no such device tree: $DTB" >&2; exit 1; }
	[ -z "$MODULE" ] || [ -f "$MODULE" ] || { echo "--setup: no such module: $MODULE" >&2; exit 1; }
	mkdir -p "$DEST"
	# kexec-tools (and what it pulls in) is installed here and noted, so
	# that --cleanup takes back exactly that.
	if ! command -v kexec >/dev/null; then
		# only what is installed (ii): dpkg still knows packages removed earlier
		dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' | awk '$1 == "ii" { print $2 }' | sort >/tmp/kexec-trial-before
		DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends kexec-tools >/dev/null
		dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' | awk '$1 == "ii" { print $2 }' | sort >/tmp/kexec-trial-after
		comm -13 /tmp/kexec-trial-before /tmp/kexec-trial-after >"$DEST/packages"
		rm -f /tmp/kexec-trial-before /tmp/kexec-trial-after
		echo "installed for the trial: $(tr '\n' ' ' <"$DEST/packages")"
	fi
	for f in kexec-trial.sh kexec-trial-session.sh wdt-keep.py "$UNIT"; do
		[ -f "$HERE/$f" ] || { echo "$f is not next to this script" >&2; exit 1; }
	done
	install -m 755 "$HERE/kexec-trial.sh" "$HERE/kexec-trial-session.sh" "$HERE/wdt-keep.py" "$DEST/"
	install -m 644 "$DTB" "$DEST/trial.dtb"
	[ -z "$MODULE" ] || install -m 644 "$MODULE" "$DEST/rockchip-vdec.ko"
	sed "s/^Environment=TRIAL_MINUTES=.*/Environment=TRIAL_MINUTES=$TRIAL_MINUTES/" "$HERE/$UNIT" >/etc/systemd/system/$UNIT
	chmod 644 /etc/systemd/system/$UNIT
	systemctl daemon-reload
	systemctl enable "$UNIT" >/dev/null 2>&1
	echo "installed: $DEST, /etc/systemd/system/$UNIT"
	echo "  device tree $DTB$( [ -n "$MODULE" ] && echo ", module $MODULE" )"
	# The session gets no end timer unless TRIAL_STAY=0: a reset from a
	# kexec'd kernel left the board unbootable until it was switched off
	# (2026-12-28 and 12-29), so its own reboot is no way to end a session.
	# The board is switched off by hand at the end, so somebody has to be there.
	if [ "${TRIAL_STAY:-1}" = 1 ]; then
		touch "$DEST/stay"
		echo "  no end timer (the default): the board has to be switched off by hand at the end"
	else
		rm -f "$DEST/stay"
		echo "  WARNING: end timer of $TRIAL_MINUTES minutes (TRIAL_STAY=0): a reboot from a kexec'd kernel left this board unbootable"
	fi
	echo "  the unit runs only with $MARK on the kernel command line"
	exit 0
	;;
--rehearse)
	[ -x "$DEST/kexec-trial-session.sh" ] || { echo "the session script is not installed: run --setup first" >&2; exit 1; }
	exec "$DEST/kexec-trial-session.sh" --rehearse
	;;
--cleanup)
	systemctl disable "$UNIT" >/dev/null 2>&1 || true
	systemctl stop tyc4a-kexec-trial-end.timer tyc4a-kexec-trial-journal.timer 2>/dev/null || true
	rm -f "/etc/systemd/system/$UNIT"
	systemctl daemon-reload
	# what --setup installed for the trial, if nothing else needs it now
	if [ -s "$DEST/packages" ]; then
		DEBIAN_FRONTEND=noninteractive apt-get remove -y $(tr '\n' ' ' <"$DEST/packages") >/dev/null 2>&1 ||
			echo "some packages were kept (needed by something else): apt-get autoremove shows which" >&2
	fi
	rm -rf "$DEST"
	echo "removed: $UNIT and $DEST (/root/tyc4a-kexec-trial.log of the last session is left)"
	exit 0
	;;
esac

DTB=${1:-}
[ -n "$DTB" ] && [ -f "$DTB" ] || { echo "usage: kexec-trial.sh --setup <dtb> [<module.ko>] | <dtb> | --rehearse | --cleanup" >&2; exit 1; }
[ "$(head -c 4 "$DTB" | od -An -tx1 | tr -d ' \n')" = "d00dfeed" ] || { echo "$DTB is not a device tree blob" >&2; exit 1; }
command -v kexec >/dev/null || { echo "kexec is not installed: apt install kexec-tools" >&2; exit 1; }
for f in kexec-trial-session.sh wdt-keep.py trial.dtb; do
	[ -e "$DEST/$f" ] || { echo "the session is not installed ($DEST/$f is missing): run kexec-trial.sh --setup first" >&2; exit 1; }
done
[ -f "/etc/systemd/system/$UNIT" ] && systemctl is-enabled "$UNIT" >/dev/null 2>&1 ||
	{ echo "$UNIT is not enabled: run kexec-trial.sh --setup" >&2; exit 1; }
grep -q "^Environment=TRIAL_MINUTES=" "/etc/systemd/system/$UNIT" ||
	{ echo "the unit has no TRIAL_MINUTES: the session would not end by itself. Run --setup again" >&2; exit 1; }
[ -e "$WDT" ] || { echo "no watchdog at $WDT" >&2; exit 1; }
case " $(cat /proc/cmdline) " in
*" $MARK "*) echo "already in a trial session ($MARK is on the command line): reboot first" >&2; exit 1 ;;
esac

# what the boot partition boots for this kernel
MNT=$(mktemp -d /mnt/kexec-trial-XXXXXX)
trap 'umount "$MNT" 2>/dev/null; rmdir "$MNT" 2>/dev/null' EXIT
mount -o ro "$BOOT" "$MNT"
[ -f "$MNT/extlinux/extlinux.conf" ] || { echo "no extlinux/extlinux.conf on $BOOT" >&2; exit 1; }
IMAGE=$MNT/Image-$REL
INITRD=$MNT/initrd-$REL.gz
for f in "$IMAGE" "$INITRD"; do [ -f "$f" ] || { echo "not on the boot partition: $f" >&2; exit 1; }; done
grep -q "^default linux-$REL\$" "$MNT/extlinux/extlinux.conf" ||
	echo "NOTE: the default entry on the boot partition is not linux-$REL" >&2

# WATCHDOG_PARAM: the new kernel is not to feed a watchdog it finds
# running; with WATCHDOG=1 the session's keeper does that. Set below, after
# the name of the kernel parameter has been read on this board.
CMDLINE="$(cat /proc/cmdline) $MARK $WATCHDOG_PARAM"
# -c: the kexec_load syscall, with the device tree given here. Without it
# kexec-tools (2.0.29: do_kexec_file_syscall = 1 by default) uses
# kexec_file_load, and that ignores --dtb: the kernel builds the tree of
# the new kernel from the running one. So the first two trials (12-28 and
# 12-29) ran with the old device tree; kexec accepted --dtb without a word
# (not even an error for a file that does not exist).
kexec -c -l "$IMAGE" --initrd="$INITRD" --dtb="$DTB" --command-line="$CMDLINE"
umount "$MNT"; rmdir "$MNT"; trap - EXIT	# the image is in memory now
echo "loaded: $(basename "$IMAGE"), $(basename "$INITRD"), $(readlink -f "$DTB")"
echo "command line: $CMDLINE"

if [ "${WATCHDOG:-0}" = 1 ]; then
	# The watchdog starts when it is opened and cannot be stopped again
	# (watchdog did not stop!). From here on, anything that fails ends with
	# the board resetting itself into its normal boot.
	setsid python3 "$DEST/wdt-keep.py" "$WDT" 5 </dev/null >/run/tyc4a-kexec-trial-wdt.log 2>&1 &
	sleep 1
	STATE=$(cat "/sys/class/watchdog/$(basename "$WDT")/state" 2>/dev/null || echo "?")
	echo "watchdog: $STATE ($(cat /run/tyc4a-kexec-trial-wdt.log))"
	if [ "$STATE" = inactive ]; then
		echo "the watchdog did not start: not jumping" >&2
		kill %1 2>/dev/null
		exit 1
	fi
else
	echo "watchdog: not armed (WATCHDOG=1 arms it)"
fi

sync
if [ -e "$DEST/stay" ]; then
	echo "jumping now. No end timer: when done, the board has to be switched off by hand and started again."
else
	echo "jumping now. The session reboots by itself after $(sed -n 's/^Environment=TRIAL_MINUTES=//p' "/etc/systemd/system/$UNIT") minutes"
	echo "unless: systemctl stop tyc4a-kexec-trial-end.timer"
fi
kexec -e
echo "kexec did not jump$([ "${WATCHDOG:-0}" = 1 ] && echo ': the board resets itself within 44 s')" >&2
exit 1
