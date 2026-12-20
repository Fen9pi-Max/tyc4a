#!/bin/bash
# Make a rescue card image from the boot files of the device: the 5.10
# kernel the board runs now, started from the SD card slot.
#
#   ./make-rescue-sd.sh <boot-files-dir> [<out.img>]
#
# <boot-files-dir> is a copy of the boot partition of the device (Image,
# initrd.gz, the dtbs, extlinux/extlinux.conf). Take it from the board
# read-only, for example:
#   mount -o ro /dev/mmcblk0p1 /mnt && tar cf - -C /mnt . | ssh buildhost 'mkdir p1 && tar xf - -C p1'
#
# The boot loader of the board looks for extlinux.conf on the SD card
# before the eMMC (it is the order in its control device tree). So with
# this card inserted the board starts the 5.10 kernel from the card, with
# the root filesystem on the eMMC, whatever the eMMC's boot configuration
# says. That is the way back when a kernel on the eMMC does not start.
# Not tried on a board yet.
#
#   dd if=<out.img> of=/dev/<card> bs=4M conv=fsync
#   default out.img: out/tyc4a-rescue-sd.img
#
# Remove the card again afterwards: while it is inserted it always wins
# over the eMMC.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=${1:?boot files directory}
OUTPUT=${2:-$TOP/out/tyc4a-rescue-sd.img}
SIZE_MB=64

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
for tool in sfdisk mkfs.vfat losetup; do
	command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done
CONF=$SRC/extlinux/extlinux.conf
[ -f "$CONF" ] || { echo "no extlinux/extlinux.conf in $SRC" >&2; exit 1; }

# The entry that was the default before the 7.3 kernel (the installer
# records it), otherwise the one that is the default.
TARGET=$(grep -m1 '^# previous default: ' "$CONF" | sed 's/^# previous default: //' || true)
[ -n "$TARGET" ] || TARGET=$(awk '/^[[:space:]]*default[[:space:]]/ { print $2; exit }' "$CONF")
case "$TARGET" in linux-7.*) echo "the default before was the 7.3 kernel itself, nothing to rescue with" >&2; exit 1 ;; esac
# One line per field, so that an unused one stays empty instead of
# shifting the following ones.
ENTRY=$(awk -v target="$TARGET" '
	function flush() {
		if (label != "" && label == target) { print linux; print fdt; print initrd; print append; exit }
	}
	/^[[:space:]]*label[[:space:]]/ { flush(); label = $2; linux = ""; fdt = ""; initrd = ""; append = "" }
	label != "" && /^[[:space:]]*linux[[:space:]]/   { linux = $2 }
	label != "" && /^[[:space:]]*fdt[[:space:]]/     { fdt = $2 }
	label != "" && /^[[:space:]]*initrd[[:space:]]/  { initrd = $2 }
	label != "" && /^[[:space:]]*append[[:space:]]/  { sub(/^[[:space:]]*append[[:space:]]*/, ""); append = $0 }
	END { flush() }
' "$CONF")
LINUX=$(sed -n 1p <<<"$ENTRY"); FDT=$(sed -n 2p <<<"$ENTRY")
INITRD=$(sed -n 3p <<<"$ENTRY"); ARGS=$(sed -n 4p <<<"$ENTRY")
[ -n "$LINUX" ] && [ -n "$FDT" ] && [ -n "$ARGS" ] || { echo "cannot read entry $TARGET of extlinux.conf" >&2; exit 1; }
for f in "$LINUX" "$FDT" $INITRD; do
	[ -f "$SRC/$f" ] || { echo "$f is not in $SRC" >&2; exit 1; }
done
# The root= of the old entry can be stale: its initramfs finds the root
# by trying the partitions. The entry of the 7.3 kernel names the real
# one, because the installer looks it up; take it from there.
ROOT=$(awk '/^# BEGIN tyc4a 7.3 kernel/ { on = 1 } on && /^[[:space:]]*append/ { print; exit }' "$CONF" |
	tr ' ' '\n' | grep '^root=' || true)
[ -n "$ROOT" ] || ROOT=$(printf '%s\n' $ARGS | grep '^root=' | head -n 1 || true)
[ -n "$ROOT" ] || { echo "no root= argument in the boot entries" >&2; exit 1; }
# The raw sector logger of the 5.10 kernel would write to the rescue
# card itself: mmcblk1 is the card when it is inserted.
ARGS=$(printf '%s\n' $ARGS | grep -v -E '^(sdlog\.|root=)' | tr '\n' ' ' | sed 's/ *$//')
ARGS="$ROOT $ARGS"

rm -f "$OUTPUT"
dd if=/dev/zero of="$OUTPUT" bs=1M count="$SIZE_MB" status=none
# One bootable FAT partition is what the boot loader looks for.
echo ',,c,*' | sfdisk --quiet "$OUTPUT"
LOOP=$(losetup --find --show --partscan "$OUTPUT")
MNT=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null || true; rmdir "$MNT" 2>/dev/null || true; losetup -d "$LOOP" 2>/dev/null || true' EXIT
mkfs.vfat -n TYC4ARESC -F 32 "${LOOP}p1" >/dev/null
mount -t vfat "${LOOP}p1" "$MNT"
mkdir "$MNT/extlinux"
cp "$SRC/$LINUX" "$MNT/Image"
cp "$SRC/$FDT" "$MNT/rk3566.dtb"
[ -z "$INITRD" ] || cp "$SRC/$INITRD" "$MNT/initrd.gz"
{
	echo "menu title TYC4A rescue (5.10 kernel from the SD card, root on the eMMC)"
	echo "timeout 10"
	echo "default rescue"
	echo
	echo "label rescue"
	echo "	menu label TYC4A rescue"
	echo "	linux /Image"
	echo "	fdt /rk3566.dtb"
	[ -z "$INITRD" ] || echo "	initrd /initrd.gz"
	echo "	append $ARGS"
} >"$MNT/extlinux/extlinux.conf"
sync
umount "$MNT"; rmdir "$MNT"; losetup -d "$LOOP"; trap - EXIT

echo "rescue image: $OUTPUT ($(du -h "$OUTPUT" | cut -f1))"
echo "  kernel $LINUX, dtb $FDT${INITRD:+, initrd $INITRD}, entry $TARGET"
echo "  append $ARGS"
echo "write it to the card with: dd if=$OUTPUT of=/dev/<card> bs=4M conv=fsync"
