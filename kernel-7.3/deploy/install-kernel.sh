#!/bin/bash
# Install the Linux 7.3 kernel on a TYC4A next to the kernel that runs
# now. Run it on the device, as root, from the unpacked staging directory.
#
# Nothing of the running system is replaced: the modules of the new kernel
# go to /lib/modules/<release>/, a new initramfs and a new entry go to the
# boot partition. The old entry stays in extlinux.conf, so the board keeps
# booting as before until the new entry is made the default.
#
#   ./install-kernel.sh                          add the boot entry only
#   ./install-kernel.sh --set-default            boot the new kernel by default
#   ./install-kernel.sh --set-default=previous   go back to the old default
#   ./install-kernel.sh --confirm                keep the new kernel (ends the trial)
#   ./install-kernel.sh --variant tyc4a-kvm      pick another device tree
#   ./install-kernel.sh --boot /dev/mmcblk0p1    where extlinux.conf lives
#   ./install-kernel.sh --boot /dev/mmcblk1p1 --set-default
#                                                try the kernel from the SD card
#   ./install-kernel.sh --root /mnt/rootfs       install into that root filesystem
#
# With --boot the trial runs from that medium: the kernel argument bootdev=
# and BOOT_DEV= in the guard's unit send both halves of the guard to that
# partition, not to the one they would find on their own. That is the way to
# try a kernel that may not bring up the eMMC: the loader boots from the SD
# card before the eMMC, so with the card in the slot the boot configuration
# of the eMMC is not involved, and with the card pulled the board starts as
# it did before. See make-test-sd.sh.
#
# Variants: tyc4a (everything, SD slot usable), tyc4a-ser (console on
# UART2 over the SD card pads, SD slot off), tyc4a-kvm (USB port pinned to
# the device role), tyc4a-kvm-ser (both), and the -oc, -ser-oc pair with
# the overclock overlay applied.
#
# The trial: --set-default starts it. The initramfs of the new kernel
# counts its starts, and the third start that does not reach a root
# system goes back to the previous kernel (initramfs/init). In the root
# system a timer does the same after TRIAL_MINUTES unless the new kernel
# is confirmed (trial-guard.sh). While the trial runs, systemd pets the
# hardware watchdog. Confirm on the board with --confirm.
set -euo pipefail

PKG=$(cd "$(dirname "$0")" && pwd)
REL=$(cat "$PKG/VERSION")
VARIANT=tyc4a
DEFAULT=keep
BOOT_DEV=${BOOT_DEV:-}
ROOT=/
BEGIN_MARK="# BEGIN tyc4a 7.3 kernel"
END_MARK="# END tyc4a 7.3 kernel"
GADGET=/usr/local/bin/usbdisk-gadget.sh
MODPROBE_DIR=/etc/modprobe.d
GUARD_DIR=/usr/local/lib/tyc4a-7p3
GUARD=$GUARD_DIR/trial-guard.sh
GUARD_SERVICE=tyc4a-7p3-trial.service
GUARD_DROPIN=/etc/systemd/system.conf.d/tyc4a-7p3-trial.conf
MARKER=7P3-TRIAL
VARIANTS="tyc4a tyc4a-ser tyc4a-kvm tyc4a-kvm-ser tyc4a-oc tyc4a-ser-oc"

usage() { sed -n '/^# /p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
	case "$1" in
	--variant)       VARIANT=$2; VARIANT_GIVEN=yes; shift 2 ;;
	--variant=*)     VARIANT=${1#*=}; VARIANT_GIVEN=yes; shift ;;
	--set-default)   DEFAULT=new; shift ;;
	--set-default=*) DEFAULT=${1#*=}; shift ;;
	--confirm)       CONFIRM=yes; shift ;;
	--boot)          BOOT_DEV=$2; BOOT_GIVEN=yes; shift 2 ;;
	--root)          ROOT=$2; shift 2 ;;
	--root=*)        ROOT=${1#*=}; shift ;;
	-h|--help)       usage; exit 0 ;;
	*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done

[ -z "${CONFIRM:-}" ] || {
	# Only the guard is involved, the package contents are not needed.
	if [ -x "$GUARD" ]; then
		exec "$GUARD" confirm
	fi
	echo "the first-boot guard is not installed here, nothing to confirm" >&2
	exit 1
}

case " $VARIANTS " in *" $VARIANT "*) ;; *) echo "unknown variant: $VARIANT (one of: $VARIANTS)" >&2; exit 2 ;; esac
case "$DEFAULT" in keep|new|previous) ;; *) echo "unknown --set-default value: $DEFAULT" >&2; exit 2 ;; esac

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
for f in "$PKG/Image-$REL" "$PKG/init-addon-$REL.cpio.gz" "$PKG/lib/modules/$REL" \
		"$PKG/dtb/rockchip/rk3566-$VARIANT.dtb" "$PKG/tyc4a-rtw88.conf" "$PKG/usbdisk-gadget.sh" \
		"$PKG/trial-guard.sh" "$PKG/tyc4a-7p3-trial.service"; do
	[ -e "$f" ] || { echo "missing: $f" >&2; exit 1; }
done

if [ -z "$BOOT_DEV" ]; then
	for candidate in /dev/disk/by-partlabel/tyc4aboot /dev/disk/by-partlabel/TYC4ABOOT \
			/dev/disk/by-label/TYC4ABOOT; do
		[ -b "$candidate" ] && { BOOT_DEV=$candidate; break; }
	done
fi
[ -n "$BOOT_DEV" ] && [ -b "$BOOT_DEV" ] || {
	echo "boot partition not found, pass it with --boot <device>" >&2; exit 1; }
ROOT=${ROOT%/}
[ -d "${ROOT:-/}" ] || { echo "root filesystem $ROOT does not exist" >&2; exit 1; }
[ -z "$ROOT" ] || [ -d "$ROOT/lib/modules" ] || { echo "$ROOT does not look like a root filesystem" >&2; exit 1; }

cleanup() {
	umount "$MNT" 2>/dev/null || true
	rmdir "$MNT" 2>/dev/null || true
	rm -rf "$WORK"
}

# --- modules ---------------------------------------------------------------
mkdir -p "$ROOT/lib/modules"
rm -rf "$ROOT/lib/modules/$REL"
cp -a "$PKG/lib/modules/$REL" "$ROOT/lib/modules/"
depmod -b "${ROOT:-/}" "$REL"
echo "modules installed: $ROOT/lib/modules/$REL"

# --- boot partition --------------------------------------------------------
MNT=$(mktemp -d)
WORK=$(mktemp -d)
trap cleanup EXIT
mount -t vfat "$BOOT_DEV" "$MNT"
CONF=$MNT/extlinux/extlinux.conf
[ -f "$CONF" ] || { echo "no extlinux/extlinux.conf on $BOOT_DEV" >&2; exit 1; }
df -h "$MNT" | sed 's/^/  boot partition: /'

# One backup of the file as it was before the 7.3 kernel ever touched it.
[ -f "$MNT/extlinux/extlinux.conf.before-7p3" ] ||
	cp -p "$CONF" "$MNT/extlinux/extlinux.conf.before-7p3"

# Without --variant an existing entry keeps the variant it was written
# with: re-running must not change the board behind the user's back.
if [ -z "${VARIANT_GIVEN:-}" ]; then
	SAVED_VARIANT=$(grep -m1 '^# variant: ' "$CONF" | sed 's/^# variant: //' || true)
	[ -n "$SAVED_VARIANT" ] && VARIANT=$SAVED_VARIANT
fi

# Work on a copy without the entry of an earlier run, so that re-running
# is safe.
awk -v begin="$BEGIN_MARK" -v end="$END_MARK" '
	$0 ~ begin { skip = 1; next }
	$0 ~ end   { skip = 0; next }
	!skip      { print }
' "$CONF" > "$WORK/conf"

# The kernel arguments of the first entry are reused, minus the ones that
# only mean something to the 5.10 kernel (raw sector logger, fiq debugger
# console, its idle workaround) and the ones fixed below.
FIRST_APPEND=$(grep -m1 -E '^[[:space:]]*append' "$WORK/conf" |
	       sed 's/^[[:space:]]*append[[:space:]]*//')
[ -n "$FIRST_APPEND" ] || { echo "no append line in extlinux.conf" >&2; exit 1; }
list_args() { printf '%s\n' "$FIRST_APPEND" | tr ' ' '\n'; }
ROOTARG=$(list_args | grep '^root=' | head -1 || true)
[ -n "$ROOTARG" ] || { echo "cannot find the root= argument in extlinux.conf" >&2; exit 1; }
MOUNT_MODE=$(list_args | grep -x -e ro -e rw | tail -1 || true)
REST=$(list_args |
       grep -v -E '^(root=|sdlog\.|console=|earlycon=|loglevel=|ignore_loglevel|panic=|idle=)' |
       grep -v -x -e rootwait -e ro -e rw -e debug || true)
REST=$(printf '%s\n' "$REST" | tr '\n' ' ' | sed 's/^ *//;s/ *$//')

# The initramfs of the first entry is what the board has: a gzipped cpio
# with busybox. The new one is that archive with a second one appended
# that holds the init of this package; the kernel unpacks the archives in
# order and the later init wins. So the busybox comes from the board and
# nothing has to be built here.
OLD_INITRD=$(grep -m1 -E '^[[:space:]]*initrd' "$WORK/conf" |
	     sed 's/^[[:space:]]*initrd[[:space:]]*//' || true)
set -- $OLD_INITRD
OLD_INITRD=${1:-}
[ -n "$OLD_INITRD" ] && [ -f "$MNT/$OLD_INITRD" ] || {
	echo "the first entry has no initramfs on the boot partition, nothing to build on" >&2; exit 1; }

# root= of the first entry may be stale. The initramfs finds the root by
# trying the partitions one by one, so a wrong root= is not noticed on
# the 5.10 kernel. When installing on the running system, name the
# partition the system runs from.
if [ "$ROOT" = "" ]; then
	ROOTDEV=${ROOTDEV:-$(findmnt -no SOURCE / 2>/dev/null || true)}
	REAL_ROOT=$(blkid -s PARTUUID -o value "$ROOTDEV" 2>/dev/null || true)
	if [ -n "$REAL_ROOT" ]; then
		[ "$ROOTARG" = "root=PARTUUID=$REAL_ROOT" ] ||
			echo "the first entry has $ROOTARG, but the system runs from $ROOTDEV: using root=PARTUUID=$REAL_ROOT"
		ROOTARG="root=PARTUUID=$REAL_ROOT"
	fi
fi

# The console of the 5.10 kernel is the fiq debugger's. This kernel has a
# plain serial port on the serial variants and no console besides tty1.
CONSOLE=tty1
case "$VARIANT" in *-ser|*-ser-oc) CONSOLE="ttyS2,1500000 $CONSOLE" ;; esac
ARGS="$ROOTARG rootwait ${MOUNT_MODE:-rw} panic=15"
for console in $CONSOLE; do ARGS="$ARGS console=$console"; done
[ -n "$REST" ] && ARGS="$ARGS $REST"
# A trial from another medium: the initramfs counts on that partition.
if [ -n "${BOOT_GIVEN:-}" ]; then ARGS="$ARGS bootdev=$BOOT_DEV"; fi

cp "$PKG/Image-$REL" "$MNT/Image-$REL"
cp "$PKG/dtb/rockchip/rk3566-$VARIANT.dtb" "$MNT/rk3566-$VARIANT-$REL.dtb"
cat "$MNT/$OLD_INITRD" > "$MNT/initrd-$REL.gz"
# the next archive starts on a four byte boundary
pad=$(( (4 - $(stat -c %s "$MNT/initrd-$REL.gz") % 4) % 4 ))
[ "$pad" -gt 0 ] && head -c "$pad" /dev/zero >> "$MNT/initrd-$REL.gz"
cat "$PKG/init-addon-$REL.cpio.gz" >> "$MNT/initrd-$REL.gz"

# Remember which entry was the default before the first switch, so that
# "--set-default=previous" and the first-boot guard can find it.
PREVIOUS=$(grep -m1 -E '^# previous default: ' "$CONF" | sed 's/^# previous default: //' || true)
if [ -z "$PREVIOUS" ]; then
	PREVIOUS=$(grep -m1 -E '^[[:space:]]*default[[:space:]]' "$WORK/conf" | awk '{print $2}')
fi

{
	echo "$BEGIN_MARK"
	echo "# previous default: ${PREVIOUS:-unknown}"
	echo "# variant: $VARIANT"
	echo "label linux-$REL"
	echo "	menu label Linux $REL ($VARIANT)"
	echo "	linux /Image-$REL"
	echo "	initrd /initrd-$REL.gz"
	echo "	fdt /rk3566-$VARIANT-$REL.dtb"
	echo "	append $ARGS"
	echo "$END_MARK"
} >> "$WORK/conf"

NEW_DEFAULT=${PREVIOUS:-}
[ "$DEFAULT" = new ] && NEW_DEFAULT="linux-$REL"
if [ "$DEFAULT" != keep ]; then
	[ -n "$NEW_DEFAULT" ] || { echo "cannot tell which entry to make the default" >&2; exit 1; }
	awk -v def="default $NEW_DEFAULT" '
		!done && /^[[:space:]]*default[[:space:]]/ { print def; done = 1; next }
		{ print }
		END { if (!done) print def }
	' "$WORK/conf" > "$WORK/conf.new"
	mv "$WORK/conf.new" "$WORK/conf"
fi

# --- first-boot guard -------------------------------------------------------
# Before the boot configuration is switched, so that the switch never
# comes without it.
GUARD_WANTS=$ROOT/etc/systemd/system/sysinit.target.wants
case "$DEFAULT" in
new)
	install -D -m 755 "$PKG/trial-guard.sh" "$ROOT$GUARD"
	install -D -m 644 "$PKG/tyc4a-7p3-trial.service" "$ROOT/etc/systemd/system/$GUARD_SERVICE"
	if [ -n "${BOOT_GIVEN:-}" ]; then
		# The other half of the guard counts on the partition that was
		# given, too.
		sed -i "s|^ExecStart=|Environment=BOOT_DEV=$BOOT_DEV\nExecStart=|" \
			"$ROOT/etc/systemd/system/$GUARD_SERVICE"
	fi
	mkdir -p "$GUARD_WANTS" "$ROOT$(dirname "$GUARD_DROPIN")"
	ln -sfn "/etc/systemd/system/$GUARD_SERVICE" "$GUARD_WANTS/$GUARD_SERVICE"
	# While the trial runs, systemd pets the hardware watchdog: a system
	# that hangs after systemd has started is reset instead of staying
	# down, and the initramfs counts that as a start.
	printf '[Manager]\n# TYC4A first-boot guard of the Linux 7.3 kernel, removed when the trial ends\nRuntimeWatchdogSec=60s\n' \
		> "$ROOT$GUARD_DROPIN"
	TRIAL_MINUTES=$(sed -n 's/^Environment=TRIAL_MINUTES=//p' "$PKG/tyc4a-7p3-trial.service")
	;;
previous)
	rm -f "$ROOT$GUARD" "$ROOT/etc/systemd/system/$GUARD_SERVICE" \
		"$GUARD_WANTS/$GUARD_SERVICE" "$ROOT$GUARD_DROPIN"
	rmdir "$ROOT$GUARD_DIR" "$ROOT$(dirname "$GUARD_DROPIN")" 2>/dev/null || true
	;;
esac
case "$DEFAULT" in
new)      echo "$REL 0" > "$MNT/$MARKER" ;;
previous) rm -f "$MNT/$MARKER" ;;
esac

cp "$WORK/conf" "$CONF"
sync

# --- user space ------------------------------------------------------------
# The name of the USB device controller differs between the 5.10 kernel
# and this one, so the disk gadget script discovers it at run time.
if [ -f "$ROOT$GADGET" ] && ! cmp -s "$ROOT$GADGET" "$PKG/usbdisk-gadget.sh"; then
	[ -f "$ROOT$GADGET.before-7p3" ] || cp -p "$ROOT$GADGET" "$ROOT$GADGET.before-7p3"
	cp "$PKG/usbdisk-gadget.sh" "$ROOT$GADGET"
fi

# Services of the 5.10 system that fix things of the vendor kernel: the
# codec paths of its driver, the LEDs of its fuel gauge, Type-C and VBUS
# quirks, suspend on lid close. On this kernel they find nothing to do or
# get in the way, so they get a condition that lets them run on the 5.10
# kernel only. Nothing of them is changed: they are back with the old
# kernel.
LEGACY_UNITS="audio-fix-boot audio-guard-resume lid-suspend charge-led \
typec-rebind usb-vbus-fix wifi-guard"
for unit in $LEGACY_UNITS; do
	f=$ROOT/etc/systemd/system/$unit.service
	[ -f "$f" ] || continue
	mkdir -p "$ROOT/etc/systemd/system/$unit.service.d"
	printf '[Unit]\n# Added with the Linux 7.3 kernel: this one is for the 5.10 kernel only.\nConditionKernelVersion=<7\n' \
		>"$ROOT/etc/systemd/system/$unit.service.d/tyc4a-7p3.conf"
done

# Power save quirk of the WiFi module, see the file itself.
if [ -d "$ROOT$MODPROBE_DIR" ] && ! cmp -s "$ROOT$MODPROBE_DIR/tyc4a-rtw88.conf" "$PKG/tyc4a-rtw88.conf"; then
	cp "$PKG/tyc4a-rtw88.conf" "$ROOT$MODPROBE_DIR/tyc4a-rtw88.conf"
fi

# A login on the serial console of the serial variants.
case "$VARIANT" in
*-ser|*-ser-oc)
	[ -d "$ROOT/etc/systemd/system" ] && {
		mkdir -p "$ROOT/etc/systemd/system/getty.target.wants"
		ln -sfn /usr/lib/systemd/system/serial-getty@.service \
			"$ROOT/etc/systemd/system/getty.target.wants/serial-getty@ttyS2.service"
	}
	;;
esac

echo
echo "boot entry: linux-$REL ($VARIANT)"
echo "kernel arguments: $ARGS"
echo "initramfs: $OLD_INITRD + init of this package, $(du -h "$MNT/initrd-$REL.gz" | cut -f1)"
case "$DEFAULT" in
keep)
	echo "the boot default is unchanged, re-run with --set-default to boot the new kernel" ;;
new)
	echo "boot default: linux-$REL (was ${PREVIOUS:-unknown})"
	echo "the first boot is a trial. Once the board is up on the new kernel, run"
	echo "    $0 --confirm"
	echo "within $TRIAL_MINUTES minutes, otherwise the board goes back to ${PREVIOUS:-the old kernel} by itself."
	echo "A start that does not reach the root system is counted; the third one goes back too."
	;;
*)
	echo "boot default: $NEW_DEFAULT" ;;
esac
