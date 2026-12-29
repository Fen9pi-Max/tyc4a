#!/bin/bash
# Boot the kernel that is installed, once, with another device tree, and
# go on running from the same root filesystem: kexec. For a trial where
# the kernel image on the boot partition is the right one already and only
# the device tree (and modules) differ. Run it on the device, as root.
#
#   ./kexec-trial.sh --setup               once: install the watchdog keeper and its unit
#   ./kexec-trial.sh <device tree.dtb>     load the kernel with that device tree and jump
#   ./kexec-trial.sh --cleanup             afterwards: remove the keeper and its unit
#
# Nothing on the boot partition is written. The Image and the initrd that
# the boot partition holds for the running kernel are loaded with the
# device tree given, and with the command line of the running kernel plus
# the word tyc4a_kexec_trial. The root filesystem is the same; modules
# that differ are not installed, they are loaded by hand (insmod) in the
# session that follows. The session lasts until the next reboot; a normal
# "reboot" is back on the installed configuration.
#
# THE SESSION ENDS BY ITSELF. The unit of the session starts a timer of
# TRIAL_MINUTES (15 by default): when it runs out the board reboots into
# its installed configuration. So a session nobody can reach is over
# after that time, whatever went wrong. Who is in the session and wants
# it to stay stops the timer:
#     systemctl stop tyc4a-kexec-trial-end.timer
# On 2026-12-28 the first trial had no such timer: the session came up
# without an IP address, could not be reached over the network, and the
# serial line could not send. It stayed that way until the board was
# switched off by hand a day later. See the report in
# reports/kexec-trial-20261228/.
#
# The way back, if the jump hangs or the session does not come up at all:
# the hardware watchdog. It is started right before the jump (44 seconds
# at most on this SoC) and fed by a process that dies with the old kernel.
# The new kernel is told not to feed a watchdog it finds running
# (handle_boot_enabled=0); a systemd unit that only runs with
# tyc4a_kexec_trial on the command line feeds it again as soon as the root
# filesystem is up. So if nothing comes up, the board resets itself into
# its normal boot within the timeout. A kernel panic restarts on its own:
# panic= is on the command line.
#
# End a session with "reboot", not with another kexec: the reset stops
# the hardware watchdog, a kexec does not. The watchdog cannot be stopped
# by software ("watchdog did not stop!"), so a session that is cut off
# by hand leaves it counting through the next start: the loader's menu
# takes 30 s of the 44 s.
#
# BEFORE JUMPING, have two ways into the session, and have checked that
# they work in this direction:
#  - network: the first trial came up with the WiFi associated and no
#    address, and why is not known (its logs were in RAM and lost with the
#    power cut). Do not count on the network alone.
#  - serial: the kernel console on UART2 (the -ser device tree) is on the
#    SD card pads. Receiving is worth nothing without sending: write a
#    carriage return to the port and look for the echo of the login prompt
#    before relying on it (tools/serialweb/README.md).
#
# The logs of the session: on Armbian /var/log is in RAM (armbian-ramlog)
# and goes to the disk once a day and at a clean shutdown. The unit of
# the session has the ram log written every minute, so that a session
# ended by a power cut still leaves its journal on the disk.
#
# Why not simply write the new device tree to the boot partition: the
# loader's console is not on the serial pins that can be reached (see
# tools/serialweb/README.md), so a device tree that stops the kernel
# before the initramfs could only be recovered from an SD card.
#
# The trial from an SD card (install-kernel.sh --boot, make-test-sd.sh)
# stays the way to try a kernel image that has not booted on the board
# yet. This here is for one that has.
set -euo pipefail

REL=$(uname -r)
BOOT=${BOOT:-/dev/mmcblk0p1}
HERE=$(cd "$(dirname "$0")" && pwd)
DEST=/usr/local/lib/tyc4a-kexec-trial
UNIT=tyc4a-kexec-trial-wdt.service
WDT=/dev/watchdog0
MARK=tyc4a_kexec_trial
TRIAL_MINUTES=${TRIAL_MINUTES:-15}

case "${1:-}" in
--setup)
	command -v kexec >/dev/null || { echo "kexec is not installed: apt install kexec-tools" >&2; exit 1; }
	mkdir -p "$DEST"
	install -m 755 "$HERE/wdt-keep.py" "$HERE/kexec-trial.sh" "$DEST/"
	sed "s/^Environment=TRIAL_MINUTES=.*/Environment=TRIAL_MINUTES=$TRIAL_MINUTES/" "$HERE/$UNIT" >/etc/systemd/system/$UNIT
	chmod 644 /etc/systemd/system/$UNIT
	systemctl daemon-reload
	systemctl enable "$UNIT" >/dev/null 2>&1
	echo "installed: $DEST, /etc/systemd/system/$UNIT (enabled; it runs only with $MARK on the kernel command line)"
	echo "a session reboots by itself after $TRIAL_MINUTES minutes unless: systemctl stop tyc4a-kexec-trial-end.timer"
	exit 0
	;;
--cleanup)
	systemctl disable "$UNIT" >/dev/null 2>&1 || true
	systemctl stop tyc4a-kexec-trial-end.timer tyc4a-kexec-trial-journal.timer 2>/dev/null || true
	rm -f /etc/systemd/system/$UNIT "$DEST/$UNIT"
	systemctl daemon-reload
	rm -rf "$DEST"
	echo "removed: $UNIT and $DEST (files put into $DEST by hand go too)"
	exit 0
	;;
esac

DTB=${1:-}
[ -n "$DTB" ] && [ -f "$DTB" ] || { echo "usage: kexec-trial.sh <device tree.dtb>  (or --setup / --cleanup)" >&2; exit 1; }
[ "$(head -c 4 "$DTB" | od -An -tx1 | tr -d ' \n')" = "d00dfeed" ] || { echo "$DTB is not a device tree blob" >&2; exit 1; }
command -v kexec >/dev/null || { echo "kexec is not installed: apt install kexec-tools" >&2; exit 1; }
[ -x "$DEST/wdt-keep.py" ] && [ -f "/etc/systemd/system/$UNIT" ] ||
	{ echo "the watchdog keeper is not installed: run kexec-trial.sh --setup first" >&2; exit 1; }
systemctl is-enabled "$UNIT" >/dev/null 2>&1 || { echo "$UNIT is not enabled: run kexec-trial.sh --setup" >&2; exit 1; }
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

# From here on the watchdog may get started: anything that fails afterwards
# ends with the board resetting itself into its normal boot.
# handle_boot_enabled is the kernel parameter for the watchdog core
# (module_param(handle_boot_enabled) in drivers/watchdog/watchdog_dev.c).
CMDLINE="$(cat /proc/cmdline) $MARK handle_boot_enabled=0"
kexec -l "$IMAGE" --initrd="$INITRD" --dtb="$DTB" --command-line="$CMDLINE"
echo "loaded: $(basename "$IMAGE"), $(basename "$INITRD"), $(readlink -f "$DTB")"
echo "command line: $CMDLINE"

LONGEST=$(cat "/sys/class/watchdog/$(basename "$WDT")/max_timeout" 2>/dev/null || true)
setsid python3 "$DEST/wdt-keep.py" "$WDT" 5 </dev/null >/run/tyc4a-kexec-trial-wdt.log 2>&1 &
sleep 1
STATE=$(cat "/sys/class/watchdog/$(basename "$WDT")/state" 2>/dev/null || echo "?")
echo "watchdog: $STATE ($(cat /run/tyc4a-kexec-trial-wdt.log))"
if [ "$STATE" = inactive ]; then
	echo "the watchdog did not start: not jumping" >&2
	kill %1 2>/dev/null
	exit 1
fi	# "active", or unknown: on with the jump

sync
echo "jumping now; the board resets itself if nothing comes up within ${LONGEST:-44} s,"
echo "and the session reboots by itself after $(sed -n 's/^Environment=TRIAL_MINUTES=//p' "/etc/systemd/system/$UNIT") minutes"
kexec -e
echo "kexec did not jump: the board resets itself within ${LONGEST:-44} s" >&2
exit 1
