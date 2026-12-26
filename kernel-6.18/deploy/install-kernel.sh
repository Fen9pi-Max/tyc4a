#!/bin/bash
# Install the 6.18 kernel on a TYC4A next to the kernel that runs now.
#
# Nothing of the running system is replaced: the modules of the new kernel
# go to /lib/modules/<release>/ and a new entry is added to extlinux.conf.
# The old entry stays in the boot menu, so the board keeps booting as
# before until the new entry is made the default with --set-default.
#
#   ./install-kernel.sh                          add the boot entry only
#   ./install-kernel.sh --set-default            boot the new kernel by default
#   ./install-kernel.sh --set-default=previous   go back to the old default
#   ./install-kernel.sh --confirm                keep the new kernel after the
#                                                first boot (ends the trial)
#   ./install-kernel.sh --variant tyc4a-kvm      use the USB device only flavour
#   ./install-kernel.sh --root /mnt/rootfs       install the files into that
#                                                root filesystem instead of /
#
# Variants: tyc4a (everything), tyc4a-ser (console on UART2 over the SD
# card pads, SD slot off), tyc4a-kvm (USB port pinned to device role),
# tyc4a-kvm-ser (both, as the 5.10 system is deployed).
#
# --set-default starts a trial: the new kernel has to be confirmed on the
# board with --confirm, otherwise the board goes back to the previous
# kernel by itself. See 6x-trial-guard.sh.
set -euo pipefail

PKG=$(cd "$(dirname "$0")" && pwd)
REL=$(cat "$PKG/VERSION")
VARIANT=tyc4a
DEFAULT=keep
BOOT_DEV=${BOOT_DEV:-}
ROOT=/
BEGIN_MARK="# BEGIN tyc4a 6.x kernel"
END_MARK="# END tyc4a 6.x kernel"
GADGET=/usr/local/bin/usbdisk-gadget.sh
MODPROBE_DIR=/etc/modprobe.d
GUARD_DIR=/usr/local/lib/tyc4a-6x
GUARD=$GUARD_DIR/6x-trial-guard.sh
GUARD_SERVICE=tyc4a-6x-trial.service
GUARD_DROPIN=/etc/systemd/system.conf.d/tyc4a-6x-trial.conf
MARKER=6X-TRIAL

usage() {
	sed -n '/^# /p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
	case "$1" in
	--variant)       VARIANT=$2; VARIANT_GIVEN=yes; shift 2 ;;
	--variant=*)     VARIANT=${1#*=}; VARIANT_GIVEN=yes; shift ;;
	--set-default)   DEFAULT=new; shift ;;
	--set-default=*) DEFAULT=${1#*=}; shift ;;
	--confirm)       CONFIRM=yes; shift ;;
	--boot)          BOOT_DEV=$2; shift 2 ;;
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

case "${VARIANT_GIVEN:+$VARIANT}" in
""|tyc4a|tyc4a-ser|tyc4a-kvm|tyc4a-kvm-ser) ;;
*) echo "unknown variant: $VARIANT" >&2; exit 2 ;;
esac
case "$DEFAULT" in
keep|new|previous) ;;
*) echo "unknown --set-default value: $DEFAULT" >&2; exit 2 ;;
esac

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
for f in "$PKG/Image-$REL" "$PKG/lib/modules/$REL" "$PKG/tyc4a-rtw88.conf" \
		"$PKG/6x-trial-guard.sh" "$PKG/tyc4a-6x-trial.service"; do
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
ON_THE_RUNNING_SYSTEM=0
[ "$ROOT" = "" ] && [ "$(uname -r)" = "$REL" ] && ON_THE_RUNNING_SYSTEM=1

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

# One backup of the file as it was before the 6.x kernel ever touched it.
[ -f "$MNT/extlinux/extlinux.conf.before-6x" ] ||
	cp -p "$CONF" "$MNT/extlinux/extlinux.conf.before-6x"

# Without --variant an existing entry keeps the variant it was written
# with: re-running must not change the board behind the user's back.
if [ -z "${VARIANT_GIVEN:-}" ]; then
	SAVED_VARIANT=$(grep -m1 '^# variant: ' "$CONF" | sed 's/^# variant: //' || true)
	[ -n "$SAVED_VARIANT" ] && VARIANT=$SAVED_VARIANT
fi
[ -f "$PKG/dtb/rk3566-$VARIANT.dtb" ] || {
	echo "the boot entry is for variant $VARIANT, but $PKG/dtb/rk3566-$VARIANT.dtb is missing" >&2
	exit 1; }
OLD_FDT=$(awk -v begin="$BEGIN_MARK" -v end="$END_MARK" '
	$0 ~ begin { inside = 1 }
	inside && /^[[:space:]]*fdt[[:space:]]/ { print $2; exit }
	$0 ~ end { inside = 0 }
' "$CONF")

# Work on a copy without the entry of an earlier run, so that re-running
# is safe.
awk -v begin="$BEGIN_MARK" -v end="$END_MARK" '
	$0 ~ begin { skip = 1; next }
	$0 ~ end   { skip = 0; next }
	!skip      { print }
' "$CONF" > "$WORK/conf"

# The kernel arguments of the first entry are reused, minus the ones that
# only mean something to the 5.10 kernel (raw sector logger, fiq debugger
# console, debug logging) and the ones fixed below.
FIRST_APPEND=$(grep -m1 -E '^[[:space:]]*append' "$WORK/conf" |
	       sed 's/^[[:space:]]*append[[:space:]]*//')
[ -n "$FIRST_APPEND" ] || { echo "no append line in extlinux.conf" >&2; exit 1; }
list_args() { printf '%s\n' "$FIRST_APPEND" | tr ' ' '\n'; }
ROOTARG=$(list_args | grep '^root=' | head -1 || true)
[ -n "$ROOTARG" ] || { echo "cannot find the root= argument in extlinux.conf" >&2; exit 1; }
MOUNT_MODE=$(list_args | grep -x -e ro -e rw | tail -1 || true)
REST=$(list_args |
       grep -v -E '^(root=|sdlog\.|console=|earlycon=|loglevel=|ignore_loglevel|panic=)' |
       grep -v -x -e rootwait -e ro -e rw -e debug || true)
REST=$(printf '%s\n' "$REST" | tr '\n' ' ' | sed 's/^ *//;s/ *$//')

# The initramfs of the first entry, if it has one: on this board it is
# what finds and mounts the root filesystem.
INITRD=$(grep -m1 -E '^[[:space:]]*initrd' "$WORK/conf" |
	 sed 's/^[[:space:]]*initrd[[:space:]]*//' || true)
for file in $INITRD; do
	[ -f "$MNT/$file" ] || {
		echo "$file is not on the boot partition: the first entry could not boot either" >&2
		exit 1; }
done

# root= of the first entry may be stale. The initramfs finds the root by
# trying the partitions one by one, so a wrong root= is not noticed on
# the 5.10 kernel. When installing on the running system, name the
# partition the system runs from, so that the 6.18 kernel also mounts
# the root should the initramfs ever be dropped.
if [ "$ROOT" = "" ]; then
	ROOTDEV=${ROOTDEV:-$(findmnt -no SOURCE / 2>/dev/null || true)}
	REAL_ROOT=$(blkid -s PARTUUID -o value "$ROOTDEV" 2>/dev/null || true)
	if [ -n "$REAL_ROOT" ]; then
		[ "$ROOTARG" = "root=PARTUUID=$REAL_ROOT" ] ||
			echo "the first entry has $ROOTARG, but the system runs from $ROOTDEV: using root=PARTUUID=$REAL_ROOT"
		ROOTARG="root=PARTUUID=$REAL_ROOT"
	fi
fi

# The console of the 5.10 kernel is the fiq debugger's. The 6.18 kernel
# has a plain serial port on the serial variants and no console besides
# tty0 on the others.
CONSOLE=tty0
case "$VARIANT" in *-ser|*-ser-oc) CONSOLE="ttyS2,1500000 $CONSOLE" ;; esac
ARGS="$ROOTARG rootwait ${MOUNT_MODE:-rw} panic=15"
for console in $CONSOLE; do ARGS="$ARGS console=$console"; done
[ -n "$REST" ] && ARGS="$ARGS $REST"

cp "$PKG/Image-$REL" "$MNT/Image-$REL"
cp "$PKG/dtb/rk3566-$VARIANT.dtb" "$MNT/rk3566-$VARIANT-$REL.dtb"
[ -n "$OLD_FDT" ] && [ "$OLD_FDT" != "/rk3566-$VARIANT-$REL.dtb" ] && rm -f "$MNT/$OLD_FDT"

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
	[ -n "$INITRD" ] && echo "	initrd $INITRD"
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
# As the default, the new kernel has to be given up by the board itself
# when it does not work out: see 6x-trial-guard.sh. Before the boot
# configuration is switched, so that the switch never comes without it.
# The guard counts the boot before udev loads modules, see its unit.
GUARD_WANTS=$ROOT/etc/systemd/system/sysinit.target.wants
case "$DEFAULT" in
new)
	install -D -m 755 "$PKG/6x-trial-guard.sh" "$ROOT$GUARD"
	install -D -m 644 "$PKG/tyc4a-6x-trial.service" "$ROOT/etc/systemd/system/$GUARD_SERVICE"
	mkdir -p "$GUARD_WANTS" "$ROOT$(dirname "$GUARD_DROPIN")"
	ln -sfn "/etc/systemd/system/$GUARD_SERVICE" "$GUARD_WANTS/$GUARD_SERVICE"
	# While the trial runs, systemd pets the hardware watchdog: a system
	# that hangs after systemd has started is reset instead of staying
	# down, and the guard counts that as a boot.
	printf '[Manager]\n# TYC4A first-boot guard of the 6.x kernel, removed when the trial ends\nRuntimeWatchdogSec=60s\n' \
		> "$ROOT$GUARD_DROPIN"
	TRIAL_MINUTES=$(sed -n 's/^Environment=TRIAL_MINUTES=//p' "$PKG/tyc4a-6x-trial.service")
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
# The name of the USB device controller differs between the 5.10 and the
# 6.18 device tree, so the disk gadget script discovers it at run time.
if [ -f "$ROOT$GADGET" ] && ! cmp -s "$ROOT$GADGET" "$PKG/usbdisk-gadget.sh"; then
	[ -f "$ROOT$GADGET.before-6x" ] || cp -p "$ROOT$GADGET" "$ROOT$GADGET.before-6x"
	cp "$PKG/usbdisk-gadget.sh" "$ROOT$GADGET"
fi

# Power save quirk of the WiFi module, see the file itself.
if [ -d "$ROOT$MODPROBE_DIR" ] && ! cmp -s "$ROOT$MODPROBE_DIR/tyc4a-rtw88.conf" "$PKG/tyc4a-rtw88.conf"; then
	cp "$PKG/tyc4a-rtw88.conf" "$ROOT$MODPROBE_DIR/tyc4a-rtw88.conf"
fi

# The 5.10 system gets its serial login from the initramfs, for the fiq
# debugger's ttyFIQ0. The serial variants of the 6.18 kernel have ttyS2.
case "$VARIANT" in
*-ser|*-ser-oc)
	[ -d "$ROOT/etc/systemd/system" ] && {
		mkdir -p "$ROOT/etc/systemd/system/getty.target.wants"
		ln -sfn /usr/lib/systemd/system/serial-getty@.service \
			"$ROOT/etc/systemd/system/getty.target.wants/serial-getty@ttyS2.service"
	}
	;;
esac

if [ "$ON_THE_RUNNING_SYSTEM" = 1 ]; then
	# Workarounds for the old 5.10 device tree: the VBUS regulator and
	# the Type-C role are described correctly in the 6.18 one.
	systemctl disable --now typec-rebind.service usb-vbus-fix.service 2>/dev/null || true
fi

echo
echo "boot entry: linux-$REL ($VARIANT)"
echo "kernel arguments: $ARGS"
case "$DEFAULT" in
keep)
	echo "the boot default is unchanged, re-run with --set-default to boot the new kernel" ;;
new)
	echo "boot default: linux-$REL (was ${PREVIOUS:-unknown})"
	echo "the first boot is a trial: once the board is up on the new kernel, run"
	echo "    $0 --confirm"
	echo "within $TRIAL_MINUTES minutes, otherwise the board goes back to ${PREVIOUS:-the old kernel} by itself"
	;;
*)
	echo "boot default: $NEW_DEFAULT" ;;
esac
