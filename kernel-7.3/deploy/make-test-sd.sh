#!/bin/bash
# DOES NOT WORK ON THIS BOARD (measured 2026-12-29, see
# reports/sd-card-boot-20261229/): with the card this makes in the slot the
# board still boots from the eMMC. The U-Boot on the eMMC has no pin
# settings for the SD slot in its own device tree, so it cannot read the
# card. No card at all is started while the eMMC holds a boot loader: the
# boot ROM of the RK3566 tries the eMMC before the SD card (Pine64
# Quartz64 documentation, Boot Order). Kept for the day there is a U-Boot
# on the eMMC that can use the slot.
# On the board, on the system that runs now, with the rescue card in the
# SD slot: turn that card into the card the Linux 7.3 kernel is tried
# from. Run as root, from the unpacked staging directory.
#
#   ./make-test-sd.sh /dev/mmcblk1
#
# Everything on the card is replaced by one bootable FAT partition with
#   Image, rk3566.dtb, initrd.gz   the kernel the board runs now, copied
#                                  from the boot partition of the eMMC
#   extlinux/extlinux.conf         one entry, "rescue": that kernel from
#                                  the card, root on the eMMC
# which is what the rescue card holds too (make-rescue-sd.sh), only with
# room for more. The kernel to try goes onto the card after that, not
# onto the eMMC:
#
#   ./install-kernel.sh --boot /dev/mmcblk1p1 --set-default
#
# The loader of the board boots from the SD card before the eMMC. With the
# card in the slot the trial does not depend on the boot configuration of
# the eMMC, and both halves of the first-boot guard count on the card;
# with the card pulled the board starts as it did before. So a kernel that
# does not bring up the eMMC comes back by itself.
#
# Only a card whose first partition carries TYC4ARESC or TYC4ATEST, the
# labels of this project, is rewritten. Any other card needs --force.
set -euo pipefail

DEV=; FORCE=0
while [ $# -gt 0 ]; do
	case "$1" in
		--force) FORCE=1; shift ;;
		-*) echo "unknown argument: $1" >&2; exit 2 ;;
		*) DEV=$1; shift ;;
	esac
done
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
[ -n "$DEV" ] || { sed -n '/^# /p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
DEV=$(readlink -f "$DEV")
case "$DEV" in
	/dev/mmcblk[1-9]) ;;
	*) echo "$DEV is not an SD card here (mmcblk1, mmcblk2, ...); the eMMC is mmcblk0" >&2; exit 1 ;;
esac
[ -b "$DEV" ] || { echo "$DEV is not a block device" >&2; exit 1; }
for tool in sfdisk mkfs.vfat; do
	command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done
EMMC=/dev/mmcblk0p1
[ -b "$EMMC" ] && [ -b /dev/mmcblk0 ] || { echo "the eMMC is not /dev/mmcblk0 here" >&2; exit 1; }

# The desktop may have mounted the card. It must not be in use while it
# is rewritten, and it must not hold the system that is running.
for p in "$DEV"p*; do
	[ -b "$p" ] || continue
	for m in $(findmnt -rn -o TARGET -S "$p" 2>/dev/null || true); do
		case "$m" in /|/boot|/usr) echo "$p is mounted on $m: not touching it" >&2; exit 1 ;; esac
		echo "unmounting $p from $m"
		umount "$m"
	done
done

size=$(blockdev --getsize64 "$DEV")
[ "$size" -ge $((200 * 1024 * 1024)) ] || { echo "the card has ${size} bytes, less than 200 MB" >&2; exit 1; }
P1=${DEV}p1
label=$(blkid -s LABEL -o value "$P1" 2>/dev/null || true)
if [ "$FORCE" != 1 ]; then
	case "$label" in
		TYC4ARESC|TYC4ATEST) ;;
		*) echo "$P1 carries '${label}': not a card this project wrote (TYC4ARESC, TYC4ATEST)." >&2
		   echo "Pass --force to rewrite it anyway." >&2; exit 1 ;;
	esac
fi

W=$(mktemp -d)
cleanup() { umount "$W/emmc" "$W/card" 2>/dev/null || true; rm -rf "$W"; }
trap cleanup EXIT
mkdir "$W/emmc" "$W/card"
mount -o ro "$EMMC" "$W/emmc"
CONF=$W/emmc/extlinux/extlinux.conf
[ -f "$CONF" ] || { echo "no extlinux/extlinux.conf on the eMMC" >&2; exit 1; }

# The entry that was the default before the 7.3 kernel (the installer
# records it), otherwise the one that is the default now. Never the 7.3
# kernel: the card is the way back from it.
TARGET=$(grep -m1 '^# previous default: ' "$CONF" | sed 's/^# previous default: //' || true)
[ -n "$TARGET" ] || TARGET=$(awk '/^[[:space:]]*default[[:space:]]/ { print $2; exit }' "$CONF")
case "$TARGET" in linux-7.*) TARGET=serial-v6 ;; esac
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
[ -n "$LINUX" ] && [ -n "$FDT" ] && [ -n "$ARGS" ] || { echo "cannot read entry $TARGET of extlinux.conf on the eMMC" >&2; exit 1; }
for f in "$LINUX" "$FDT" $INITRD; do
	[ -f "$W/emmc/$f" ] || { echo "$f is not on the boot partition of the eMMC" >&2; exit 1; }
done
# The root the system runs from now. The root= of the old entry may be
# stale: its initramfs finds the root by trying the partitions.
ROOTDEV=$(findmnt -no SOURCE / 2>/dev/null || true)
ROOT="root=PARTUUID=$(blkid -s PARTUUID -o value "$ROOTDEV" 2>/dev/null || true)"
[ "$ROOT" != "root=PARTUUID=" ] || { echo "cannot tell the PARTUUID of the root filesystem $ROOTDEV" >&2; exit 1; }
# The raw sector logger of the 5.10 kernel would write onto the card.
ARGS=$(printf '%s\n' $ARGS | grep -v -E '^(sdlog\.|root=)' | tr '\n' ' ' | sed 's/ *$//')
ARGS="$ROOT $ARGS"

echo "card:        $DEV ($(numfmt --to=iec "$size" 2>/dev/null || echo "$size bytes")), was '${label:-unlabelled}'"
echo "rescue kernel: $LINUX, $FDT${INITRD:+, $INITRD}, from entry $TARGET"
echo "append:      $ARGS"
echo "rewriting $DEV: one bootable FAT partition over the whole card"
echo ',,c,*' | sfdisk --wipe always "$DEV" >/dev/null
udevadm settle >/dev/null 2>&1 || true
for i in $(seq 1 40); do [ -b "$P1" ] && break; sleep 0.25; done
[ -b "$P1" ] || { echo "$P1 did not come back after partitioning" >&2; exit 1; }
mkfs.vfat -n TYC4ATEST -F 32 "$P1" >/dev/null
mount -t vfat "$P1" "$W/card"
cp "$W/emmc/$LINUX" "$W/card/Image"
cp "$W/emmc/$FDT" "$W/card/rk3566.dtb"
[ -z "$INITRD" ] || cp "$W/emmc/$INITRD" "$W/card/initrd.gz"
mkdir "$W/card/extlinux"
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
} >"$W/card/extlinux/extlinux.conf"
sync
umount "$W/card"; umount "$W/emmc"
trap - EXIT; rm -rf "$W"

echo
echo "the card is a rescue card again, with room. To try the 7.3 kernel from it:"
echo "    $PWD/install-kernel.sh --boot $P1 --set-default"
echo "Leave the card in the slot for the trial: it is what brings the board back."
echo "Read what a failed start wrote to it on the system that runs afterwards:"
echo "    mount $P1 /mnt && less /mnt/7P3-boot.log"
