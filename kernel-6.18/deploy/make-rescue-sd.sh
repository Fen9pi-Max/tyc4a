#!/bin/bash
# Build a rescue card from the kernel that boots the board right now.
#
# U-Boot tries the card slot before the eMMC, so with this card inserted
# the board starts the kernel from the card even when the eMMC does not
# boot. The root filesystem is still the one on the eMMC.
#
#   ./make-rescue-sd.sh [image file]        default: /root/tyc4a-rescue.img
#   dd if=/root/tyc4a-rescue.img of=/dev/<card> bs=4M conv=fsync
#
# Remove the card again afterwards: while it is inserted it always wins
# over the eMMC.
set -euo pipefail

BOOT_DEV=${BOOT_DEV:-}
OUTPUT=${1:-/root/tyc4a-rescue.img}
SIZE_MB=64

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
for tool in sfdisk mkfs.vfat losetup; do
	command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done

if [ -z "$BOOT_DEV" ]; then
	for candidate in /dev/disk/by-partlabel/tyc4aboot /dev/disk/by-partlabel/TYC4ABOOT \
			/dev/disk/by-label/TYC4ABOOT; do
		[ -b "$candidate" ] && { BOOT_DEV=$candidate; break; }
	done
fi
[ -n "$BOOT_DEV" ] && [ -b "$BOOT_DEV" ] || {
	echo "boot partition not found, pass it with BOOT_DEV=<device>" >&2; exit 1; }

cleanup() {
	umount "$SRC_MNT" 2>/dev/null || true
	umount "$DST_MNT" 2>/dev/null || true
	[ -n "${LOOP:-}" ] && losetup -d "$LOOP" 2>/dev/null || true
	rmdir "$SRC_MNT" "$DST_MNT" 2>/dev/null || true
}
SRC_MNT=$(mktemp -d)
DST_MNT=$(mktemp -d)
LOOP=
trap cleanup EXIT

# --- what boots the board now ----------------------------------------------
mount -t vfat "$BOOT_DEV" "$SRC_MNT"
CONF=$SRC_MNT/extlinux/extlinux.conf
[ -f "$CONF" ] || { echo "no extlinux/extlinux.conf on $BOOT_DEV" >&2; exit 1; }

# One line per field, so that an unused one stays empty instead of
# shifting the following ones. The entry to take is the default, unless
# that is already the 6.x one: it is no rescue from itself, so then the
# kernel that booted before it is taken.
TARGET=$(awk '/^[[:space:]]*default[[:space:]]/ { print $2; exit }' "$CONF")
case "$TARGET" in
linux-*)
	PREVIOUS=$(grep -m1 '^# previous default: ' "$CONF" | sed 's/^# previous default: //' || true)
	[ -n "$PREVIOUS" ] && TARGET=$PREVIOUS
	;;
esac
ENTRY=$(awk -v target="$TARGET" '
	function flush() {
		if (label != "" && (target == "" || label == target)) {
			print linux; print fdt; print initrd; print append
			exit
		}
	}
	/^[[:space:]]*label[[:space:]]/ { flush(); label = $2; linux = ""; fdt = ""; initrd = ""; append = "" }
	label != "" && /^[[:space:]]*linux[[:space:]]/   { linux = $2 }
	label != "" && /^[[:space:]]*fdt[[:space:]]/     { fdt = $2 }
	label != "" && /^[[:space:]]*initrd[[:space:]]/  { initrd = $2 }
	label != "" && /^[[:space:]]*append[[:space:]]/  { sub(/^[[:space:]]*append[[:space:]]*/, ""); append = $0 }
	END { flush() }
' "$CONF")
LINUX=$(sed -n 1p <<<"$ENTRY")
FDT=$(sed -n 2p <<<"$ENTRY")
INITRD=$(sed -n 3p <<<"$ENTRY")
ARGS=$(sed -n 4p <<<"$ENTRY")

[ -n "$LINUX" ] && [ -n "$FDT" ] || { echo "cannot read the default entry of extlinux.conf" >&2; exit 1; }
[ -f "$SRC_MNT$LINUX" ] && [ -f "$SRC_MNT$FDT" ] || { echo "kernel or dtb missing on $BOOT_DEV" >&2; exit 1; }
[ -z "$INITRD" ] || [ -f "$SRC_MNT$INITRD" ] || { echo "initrd $INITRD missing" >&2; exit 1; }
ROOT=$(printf '%s' "$ARGS" | tr ' ' '\n' | grep '^root=' || true)
[ -n "$ROOT" ] || { echo "no root= argument in the boot entry" >&2; exit 1; }
# The raw sector logger of the 5.10 kernel writes to mmcblk1: that is the
# rescue card itself here. It would fail on a small card and overwrite
# part of a big one.
ARGS=$(printf '%s\n' "$ARGS" | tr ' ' '\n' | grep -v '^sdlog\.' | tr '\n' ' ' | sed 's/ *$//')

# --- the card image ---------------------------------------------------------
rm -f "$OUTPUT"
dd if=/dev/zero of="$OUTPUT" bs=1M count="$SIZE_MB" status=none
# One bootable FAT partition is what U-Boot looks for on the card.
echo ',,c,*' | sfdisk --quiet "$OUTPUT"
LOOP=$(losetup --find --show --partscan "$OUTPUT")
mkfs.vfat -n TYC4ARESC -F 32 "${LOOP}p1" >/dev/null
mount -t vfat "${LOOP}p1" "$DST_MNT"

mkdir "$DST_MNT/extlinux"
cp "$SRC_MNT$LINUX" "$DST_MNT/Image"
cp "$SRC_MNT$FDT" "$DST_MNT/rk3566.dtb"
[ -z "$INITRD" ] || cp "$SRC_MNT$INITRD" "$DST_MNT/initrd"

{
	echo "menu title TYC4A rescue"
	echo "timeout 10"
	echo "default rescue"
	echo
	echo "label rescue"
	echo "	menu label TYC4A rescue (kernel from the SD card)"
	echo "	linux /Image"
	echo "	fdt /rk3566.dtb"
	[ -z "$INITRD" ] || echo "	initrd /initrd"
	echo "	append $ARGS"
} > "$DST_MNT/extlinux/extlinux.conf"

sync
umount "$DST_MNT"
losetup -d "$LOOP"
LOOP=
umount "$SRC_MNT"

echo "rescue image: $OUTPUT"
echo "  kernel $LINUX, dtb $FDT${INITRD:+, initrd $INITRD}"
echo "  $ROOT"
echo
echo "write it to the card with: dd if=$OUTPUT of=/dev/<card> bs=4M conv=fsync"
