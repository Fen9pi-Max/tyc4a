#!/bin/bash
# Build the rescue + diagnostics card for the TYC4A.
#
# The boot loader starts from the SD card before the eMMC, so with this
# card in the slot the board starts what is on the card, whatever the
# eMMC holds. Three entries:
#
#   rescue-sd  the 5.10 kernel that runs now, with the SD slot usable: the
#              card can be read and rewritten from the running system
#   rescue     the same kernel as the stock system has it, console on the
#              SD pads, SD slot off
#   diag       the 6.18 kernel with the diagnostic initramfs
#              (deploy/diag/init): tells the build host what it sees and
#              leaves a root shell on the network
#
# scripts/make-diag-sd.sh [image file]      default: out/tyc4a-rescue-diag.img
# dd if=<image> of=/dev/<card> bs=4M conv=fsync
#
# The diag entry switches the card back to rescue-sd when it starts, so
# the next start never depends on the 6.18 kernel. To try again, edit
# extlinux/extlinux.conf on the card and make diag the default.
#
# OLD_KERNEL is the tree of the 5.10 kernel; the device tree with the
# console on the SD pads and the initramfs are the copies taken from the
# board in ondevice/.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
OLD_KERNEL=${OLD_KERNEL:-/root/tyc4a/tyc4a-kernel}
OUTPUT=${1:-$TOP/out/tyc4a-rescue-diag.img}
SIZE_MB=${SIZE_MB:-192}
HOST=${HOST:-192.168.68.57}
HOSTMAC=${HOSTMAC:-c0:74:2b:f1:39:ce}
ADDR=${ADDR:-192.168.68.160}
ROOTARG="root=PARTUUID=aadfed43-83a7-49b5-9f96-e667753181f0"
# the staged package of the newest kernel release
STAGE=$(ls -d "$TOP"/out/*-tyc4a 2>/dev/null | sort -V | tail -1)
REL=$(cat "$STAGE/VERSION")

for tool in sfdisk mkfs.vfat losetup; do
	command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }

# --- what goes on the card ---------------------------------------------------
OLD_IMAGE=$OLD_KERNEL/arch/arm64/boot/Image
OLD_BASE=$OLD_KERNEL/arch/arm64/boot/dts/rockchip/rk3566-tyc4a.dtb
OLD_SER=$TOP/ondevice/5.10-ser.dtb
OLD_INITRD=$TOP/ondevice/5.10-initrd.gz
NEW_IMAGE=$STAGE/Image-$REL
NEW_DTB=$STAGE/dtb/rk3566-tyc4a-kvm.dtb
DIAG=$TOP/out/diag/diag.cpio.gz
for f in "$OLD_IMAGE" "$OLD_BASE" "$OLD_SER" "$OLD_INITRD" "$NEW_IMAGE" "$NEW_DTB" "$DIAG"; do
	[ -s "$f" ] || { echo "missing: $f" >&2; exit 1; }
done

# The rescue has to be the kernel that is known to boot the board: these
# are the files as they are on the board's boot partition.
check() {
	local file=$1 sum=$2 name=$3 got
	got=$(md5sum "$file" | cut -c1-8)
	[ "$got" = "$sum" ] || { echo "$name is not the file from the board: $file has md5 $got, expected $sum..." >&2; exit 1; }
}
check "$OLD_IMAGE" 45026aaf "the 5.10 kernel"
check "$OLD_SER" f0eef223 "the 5.10 device tree with the console on the SD pads"
check "$OLD_INITRD" 08246928 "the 5.10 initramfs"

# --- the image ---------------------------------------------------------------
MNT=$(mktemp -d)
LOOP=
cleanup() {
	umount "$MNT" 2>/dev/null || true
	[ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null || true
	rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

rm -f "$OUTPUT"
dd if=/dev/zero of="$OUTPUT" bs=1M count="$SIZE_MB" status=none
# One bootable FAT partition is what the boot loader looks for on the card.
echo ',,c,*' | sfdisk --quiet "$OUTPUT"
LOOP=$(losetup --find --show --partscan "$OUTPUT")
mkfs.vfat -n TYC4ARESC -F 32 "${LOOP}p1" >/dev/null
mount -t vfat "${LOOP}p1" "$MNT"

mkdir "$MNT/extlinux" "$MNT/rescue" "$MNT/diag"
cp "$OLD_IMAGE" "$MNT/rescue/Image"
cp "$OLD_BASE" "$MNT/rescue/rk3566-tyc4a-base.dtb"
cp "$OLD_SER" "$MNT/rescue/rk3566-tyc4a-ser.dtb"
cp "$OLD_INITRD" "$MNT/rescue/initrd.gz"
cp "$NEW_IMAGE" "$MNT/diag/Image"
cp "$NEW_DTB" "$MNT/diag/rk3566-tyc4a-kvm.dtb"
cp "$DIAG" "$MNT/diag/diag.cpio.gz"

{
	echo "menu title TYC4A: rescue and 6.x diagnostics"
	echo "timeout 10"
	echo "default rescue-sd"
	echo
	echo "label rescue-sd"
	echo "	menu label 5.10 rescue (SD slot usable)"
	echo "	linux /rescue/Image"
	echo "	initrd /rescue/initrd.gz"
	echo "	fdt /rescue/rk3566-tyc4a-base.dtb"
	echo "	append $ROOTARG rootwait rw idle=poll panic=15 console=ttyFIQ0,1500000 console=tty0"
	echo
	echo "label rescue"
	echo "	menu label 5.10 rescue (console on the SD pads)"
	echo "	linux /rescue/Image"
	echo "	initrd /rescue/initrd.gz"
	echo "	fdt /rescue/rk3566-tyc4a-ser.dtb"
	echo "	append $ROOTARG rootwait rw idle=poll panic=15 console=ttyFIQ0,1500000 console=tty0"
	echo
	echo "label diag"
	echo "	menu label Linux $REL diagnostics"
	echo "	linux /diag/Image"
	echo "	initrd /diag/diag.cpio.gz"
	echo "	fdt /diag/rk3566-tyc4a-kvm.dtb"
	echo "	append console=tty0 panic=-1"
} > "$MNT/extlinux/extlinux.conf"

cat > "$MNT/README.txt" <<README
TYC4A rescue and diagnostics card

With this card in the slot the board starts from the card, whatever the
eMMC holds. extlinux/extlinux.conf decides which entry:

  rescue-sd  the 5.10 kernel of the board with the SD slot usable, so that
             this card can be changed from the running system (default)
  rescue     the 5.10 kernel as the board runs it otherwise
  diag       Linux $REL with a diagnostic start-up: no system is started,
             the board takes $ADDR and reports to $HOST; a root shell is on
             telnet $ADDR 2323. The entry makes rescue-sd the default again
             as soon as it starts.

To try the 6.x kernel again, set "default diag" in extlinux/extlinux.conf.
README

sync
umount "$MNT"
losetup -d "$LOOP"
LOOP=

echo "card image: $OUTPUT"
echo "  rescue: 5.10 kernel $(md5sum "$OLD_IMAGE" | cut -c1-8), initramfs $(md5sum "$OLD_INITRD" | cut -c1-8)"
echo "  diag:   Linux $REL, kernel $(md5sum "$NEW_IMAGE" | cut -c1-8), diagnostics to $HOST, shell on $ADDR:2323"
echo
echo "write it to the card with: dd if=$OUTPUT of=/dev/<card> bs=4M conv=fsync"
