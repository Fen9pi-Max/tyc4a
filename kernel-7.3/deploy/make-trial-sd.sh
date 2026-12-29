#!/bin/bash
# DOES NOT WORK ON THIS BOARD (measured 2026-12-29, see
# reports/sd-card-boot-20261229/): with this card in the slot the board still
# boots from the eMMC. The U-Boot on the eMMC has no pin settings for the SD
# slot in its own device tree, so it cannot read the card. No card at all is
# started while the eMMC holds a boot loader: the boot ROM of the RK3566
# tries the eMMC before the SD card (Pine64 Quartz64 documentation, Boot
# Order). Kept for the day there is a U-Boot on the eMMC that can use the slot.
# Make a trial card image: the kernel that is installed on the eMMC, once
# with a new device tree, started from the SD card slot. For when only the
# device tree differs (and modules that are loaded by hand).
#
#   ./make-trial-sd.sh <boot-files-dir> <new device tree.dtb> [<out.img>]
#
# <boot-files-dir> is a copy of the boot partition of the device: the
# files of the kernel that runs now (Image-<release>, initrd-<release>.gz,
# its dtb) and extlinux/extlinux.conf with their entry. If the 5.10 entry
# the device had before is there too (the installer records it as the
# previous default), it comes on the card as the rescue entry.
#
# The card's menu, ten seconds, then the first:
#   trial     the installed kernel, with the device tree given
#   installed the installed kernel, as on the eMMC (its own device tree)
#   rescue    Linux 5.10, if the boot files have it
# The root filesystem is the eMMC in all three.
#
# How this gets back: pull the card. The boot loader of the board looks
# for extlinux.conf on the SD card before the eMMC, so with the card in
# the slot the eMMC's boot configuration is not involved at all, and
# without the card the board starts as it did. Nothing on the eMMC is
# written. (The SD-before-eMMC order has not been tried on a board yet:
# the first trial of it is the trial of this card.)
#
# The console of the -ser device trees is on the SD card pads: the wires
# of the serial adapter have to come off for the card to work, and there
# is no serial console during the trial. SSH, or nothing.
#
#   dd if=<out.img> of=/dev/<card> bs=4M conv=fsync
#   default out.img: out/tyc4a-trial-sd.img
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=${1:?boot files directory}
NEWDTB=${2:?the new device tree}
OUTPUT=${3:-$TOP/out/tyc4a-trial-sd.img}
SIZE_MB=128

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
for tool in sfdisk mkfs.vfat losetup; do
	command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done
CONF=$SRC/extlinux/extlinux.conf
[ -f "$CONF" ] || { echo "no extlinux/extlinux.conf in $SRC" >&2; exit 1; }
[ -f "$NEWDTB" ] && [ "$(head -c 4 "$NEWDTB" | od -An -tx1 | tr -d ' \n')" = "d00dfeed" ] ||
	{ echo "$NEWDTB is not a device tree blob" >&2; exit 1; }

# The fields of one entry of extlinux.conf, one per line, in this order:
# linux, fdt, initrd, append. An unused one stays empty instead of
# shifting the following ones.
entry_of() {
	awk -v target="$1" '
		function flush() {
			if (label != "" && label == target) { print linux; print fdt; print initrd; print append; exit }
		}
		/^[[:space:]]*label[[:space:]]/ { flush(); label = $2; linux = ""; fdt = ""; initrd = ""; append = "" }
		label != "" && /^[[:space:]]*linux[[:space:]]/   { linux = $2 }
		label != "" && /^[[:space:]]*fdt[[:space:]]/     { fdt = $2 }
		label != "" && /^[[:space:]]*initrd[[:space:]]/  { initrd = $2 }
		label != "" && /^[[:space:]]*append[[:space:]]/  { sub(/^[[:space:]]*append[[:space:]]*/, ""); append = $0 }
		END { flush() }
	' "$CONF"
}

# The kernel that runs now is the one whose files the boot files hold:
# the release is in the file name (Image-<release>), and the entry is the
# one that uses it. (The build host does not run the device's kernel.)
RELEASE=$(cd "$SRC" && ls Image-* 2>/dev/null | sed -n 's/^Image-//p' | grep -v -E '^5\.10' | head -1)
[ -n "$RELEASE" ] || { echo "no Image-<release> in $SRC" >&2; exit 1; }
LABEL=$(awk -v image="/Image-$RELEASE" '
	/^[[:space:]]*label[[:space:]]/ { label = $2; linux = "" }
	/^[[:space:]]*linux[[:space:]]/ { linux = $2 }
	linux == image { print label; exit }
' "$CONF")
[ -n "$LABEL" ] || { echo "no entry of extlinux.conf boots /Image-$RELEASE" >&2; exit 1; }
ENTRY=$(entry_of "$LABEL")
LINUX=$(sed -n 1p <<<"$ENTRY"); FDT=$(sed -n 2p <<<"$ENTRY")
INITRD=$(sed -n 3p <<<"$ENTRY"); ARGS=$(sed -n 4p <<<"$ENTRY")
[ -n "$LINUX" ] && [ -n "$FDT" ] && [ -n "$ARGS" ] || { echo "cannot read entry $LABEL of extlinux.conf" >&2; exit 1; }
for f in "$LINUX" "$FDT" $INITRD; do
	[ -f "$SRC/$f" ] || { echo "$f is not in $SRC" >&2; exit 1; }
done

# The 5.10 entry that was the default before (the installer records it).
# Its raw sector logger would write to this card: mmcblk1 is the card.
RESCUE_LABEL=$(grep -m1 '^# previous default: ' "$CONF" | sed 's/^# previous default: //' || true)
RESCUE=
# The root= of the old entry can be stale: its initramfs finds the root
# by trying the partitions. The entry of the running kernel names the real
# one, because the installer looks it up.
ROOT=$(printf '%s\n' $ARGS | grep '^root=' | head -n 1 || true)
if [ -n "$RESCUE_LABEL" ]; then
	RENTRY=$(entry_of "$RESCUE_LABEL")
	RLINUX=$(sed -n 1p <<<"$RENTRY"); RFDT=$(sed -n 2p <<<"$RENTRY")
	RINITRD=$(sed -n 3p <<<"$RENTRY"); RARGS=$(sed -n 4p <<<"$RENTRY")
	if [ -n "$RLINUX" ] && [ -n "$RFDT" ] && [ -f "$SRC/$RLINUX" ] && [ -f "$SRC/$RFDT" ]; then
		RARGS=$(printf '%s\n' $RARGS | grep -v -E '^(sdlog\.|root=)' | tr '\n' ' ' | sed 's/ *$//')
		[ -n "$ROOT" ] && RESCUE=yes && RARGS="$ROOT $RARGS"
	fi
fi

rm -f "$OUTPUT"
dd if=/dev/zero of="$OUTPUT" bs=1M count="$SIZE_MB" status=none
# One bootable FAT partition is what the boot loader looks for.
echo ',,c,*' | sfdisk --quiet "$OUTPUT"
LOOP=$(losetup --find --show --partscan "$OUTPUT")
MNT=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null || true; rmdir "$MNT" 2>/dev/null || true; losetup -d "$LOOP" 2>/dev/null || true' EXIT
mkfs.vfat -n TYC4ATRIAL -F 32 "${LOOP}p1" >/dev/null
mount -t vfat "${LOOP}p1" "$MNT"
mkdir "$MNT/extlinux"
# the kernel and its initrd under the names they have on the eMMC
cp "$SRC/$LINUX" "$MNT/$(basename "$LINUX")"
[ -z "$INITRD" ] || cp "$SRC/$INITRD" "$MNT/$(basename "$INITRD")"
cp "$SRC/$FDT" "$MNT/installed.dtb"
cp "$NEWDTB" "$MNT/trial.dtb"
if [ -n "$RESCUE" ]; then
	cp "$SRC/$RLINUX" "$MNT/Image"
	cp "$SRC/$RFDT" "$MNT/rk3566.dtb"
	[ -z "$RINITRD" ] || cp "$SRC/$RINITRD" "$MNT/initrd.gz"
fi
{
	echo "menu title TYC4A trial (kernels from the SD card, root on the eMMC)"
	echo "timeout 10"
	echo "default trial"
	echo
	echo "label trial"
	echo "	menu label Linux $RELEASE with the trial device tree"
	echo "	linux $LINUX"
	[ -z "$INITRD" ] || echo "	initrd $INITRD"
	echo "	fdt /trial.dtb"
	echo "	append $ARGS"
	echo
	echo "label installed"
	echo "	menu label Linux $RELEASE as on the eMMC"
	echo "	linux $LINUX"
	[ -z "$INITRD" ] || echo "	initrd $INITRD"
	echo "	fdt /installed.dtb"
	echo "	append $ARGS"
	[ -z "$RESCUE" ] || {
		echo
		echo "label rescue"
		echo "	menu label TYC4A rescue: Linux 5.10, from this card"
		echo "	linux /Image"
		echo "	fdt /rk3566.dtb"
		[ -z "$RINITRD" ] || echo "	initrd /initrd.gz"
		echo "	append $RARGS"
	}
} >"$MNT/extlinux/extlinux.conf"
sync
umount "$MNT"; rmdir "$MNT"; losetup -d "$LOOP"; trap - EXIT

echo "trial image: $OUTPUT ($(du -h "$OUTPUT" | cut -f1))"
echo "  kernel $LINUX, initrd ${INITRD:-none}, entry $LABEL"
echo "  trial device tree: $(readlink -f "$NEWDTB")"
echo "  installed device tree: $FDT${RESCUE:+, rescue entry $RESCUE_LABEL}"
echo "  append $ARGS"
echo "write it to the card with: dd if=$OUTPUT of=/dev/<card> bs=4M conv=fsync"
