#!/bin/bash
# End to end on the build host, without the board, for a trial of the
# kernel from the SD card: the card that make-test-sd.sh makes of a
# rescue card, with the kernel installed onto it by
# "install-kernel.sh --boot <card partition> --set-default", booted in
# QEMU twice from a partitioned disk.
#
#   scripts/smoke-test-card.sh
#
# Checked: a card that is not ours is refused; the card is rewritten
# with the kernel of the eMMC and room for more; both halves of the
# guard name the card partition; the initramfs counts there and writes
# its log there; --set-default=previous takes the card back.
#
# Needs qemu-system-aarch64 and a static busybox (busybox-static), like
# smoke-test.sh. The "eMMC" and the "card" are loop devices; the copy of
# make-test-sd.sh that runs differs in three lines so that those pass.
# QEMU's "virt" machine has none of the hardware of the board: this says
# nothing about the drivers.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
REL=${REL:-$(for d in "$TOP"/out/*/; do [ -f "$d/VERSION" ] && basename "$d"; done | sort -V | tail -1)}
STAGE=$TOP/out/$REL
SNAPSHOT=$TOP/../reports/device-snapshot-5.10-20261128/5.10-extlinux.conf
WORK=$(mktemp -d /tmp/tyc4a-smokecard-XXXXXX)
L_EMMC=; L_CARD=
keep() { echo "FAILED: $*; logs are kept in $WORK"; trap - EXIT; exit 1; }
cleanup() {
	umount "$WORK/mnt" 2>/dev/null || true
	[ -n "$L_CARD" ] && losetup -d "$L_CARD" 2>/dev/null || true
	[ -n "$L_EMMC" ] && losetup -d "$L_EMMC" 2>/dev/null || true
}
trap 'cleanup; rm -rf "$WORK"' EXIT

[ -f "$STAGE/Image-$REL" ] && [ -f "$STAGE/install-kernel.sh" ] && [ -f "$STAGE/make-test-sd.sh" ] || {
	echo "no staged kernel for $REL in $TOP/out, run scripts/build.sh stage first" >&2; exit 1; }
[ -f "$SNAPSHOT" ] || { echo "the extlinux.conf of the device is missing: $SNAPSHOT" >&2; exit 1; }
command -v qemu-system-aarch64 >/dev/null || { echo "qemu-system-aarch64 not found" >&2; exit 1; }
BUSYBOX=$(command -v busybox || true)
file -b "$BUSYBOX" 2>/dev/null | grep -q 'statically linked' || {
	echo "needs a static busybox (the package busybox-static) for the initramfs" >&2; exit 1; }
mountdir() { mkdir -p "$1"; mount "$2" "$1"; }
card_default() { awk '/^[[:space:]]*default[[:space:]]/ { print $2; exit }' "$WORK/mnt/extlinux/extlinux.conf"; }

echo "== 1. an eMMC boot partition (the kernel files in it are dummies) and a rescue card"
mkdir -p "$WORK/base/bin" "$WORK/base/proc" "$WORK/base/sys" "$WORK/base/dev" "$WORK/base/tmp" "$WORK/root/lib/modules"
cp "$BUSYBOX" "$WORK/base/bin/busybox"
for applet in $("$BUSYBOX" --list); do [ "$applet" = busybox ] || ln -sf busybox "$WORK/base/bin/$applet"; done
(cd "$WORK/base" && find . | cpio -o -H newc --owner=+0:+0 2>/dev/null | gzip -1) >"$WORK/initrd.gz"
dd if=/dev/zero of="$WORK/emmc.img" bs=1M count=64 status=none
mkfs.vfat -n TYC4ABOOT "$WORK/emmc.img" >/dev/null
L_EMMC=$(losetup --find --show "$WORK/emmc.img")
mountdir "$WORK/mnt" "$L_EMMC"
for f in Image rk3566-tyc4a-ser.dtb; do echo "dummy $f" >"$WORK/mnt/$f"; done
cp "$WORK/initrd.gz" "$WORK/mnt/initrd.gz"
mkdir "$WORK/mnt/extlinux"; cp "$SNAPSHOT" "$WORK/mnt/extlinux/extlinux.conf"
# What the eMMC looks like when the board has been brought back: the 7.3
# kernel is the default, the 5.10 entry is recorded as the previous one.
sed -i 's/^[[:space:]]*default[[:space:]].*/default linux-7.3.7-tyc4a/' "$WORK/mnt/extlinux/extlinux.conf"
echo "# previous default: serial-v6" >>"$WORK/mnt/extlinux/extlinux.conf"
sha256sum "$WORK/mnt/Image" "$WORK/mnt/rk3566-tyc4a-ser.dtb" "$WORK/mnt/initrd.gz" | awk '{print $1}' >"$WORK/emmc.hashes"
sync; umount "$WORK/mnt"

# A card as make-rescue-sd.sh leaves it: 64 MB image, one bootable FAT
# partition with the label of the rescue card, in a card of 256 MB.
dd if=/dev/zero of="$WORK/card.img" bs=1M count=64 status=none
echo ',,c,*' | sfdisk --quiet "$WORK/card.img"
LOOP=$(losetup --find --show --partscan "$WORK/card.img")
mkfs.vfat -n TYC4ARESC -F 32 "${LOOP}p1" >/dev/null
losetup -d "$LOOP"
truncate -s 256M "$WORK/card.img"
L_CARD=$(losetup --find --show --partscan "$WORK/card.img")
CARD=${L_CARD}p1
[ "$(blkid -s LABEL -o value "$CARD")" = TYC4ARESC ] || keep "the card is not a rescue card"

# The copy of make-test-sd.sh for loop devices: the name of the card, the
# eMMC, and the check that the eMMC is mmcblk0.
sed -e 's|/dev/mmcblk\[1-9\])|/dev/loop[0-9]*)|' -e "s|EMMC=/dev/mmcblk0p1|EMMC=$L_EMMC|" \
	-e 's| && \[ -b /dev/mmcblk0 \]||' "$STAGE/make-test-sd.sh" >"$WORK/make-test-sd.sh"
[ "$(diff "$STAGE/make-test-sd.sh" "$WORK/make-test-sd.sh" | grep -c '^<')" = 3 ] || keep "the copy of make-test-sd.sh differs in more than three lines"

echo "== 2. a card that is not ours is refused"
mkfs.vfat -n SOMETHING "$CARD" >/dev/null
if bash "$WORK/make-test-sd.sh" "$L_CARD" >"$WORK/refuse.log" 2>&1; then keep "make-test-sd.sh did not refuse a card labelled SOMETHING"; fi
[ "$(blkid -s LABEL -o value "$CARD")" = SOMETHING ] || keep "the refused card was changed"
grep -q 'not a card this project wrote' "$WORK/refuse.log" || keep "make-test-sd.sh refused for another reason"; cat "$WORK/refuse.log"

echo "== 3. make-test-sd.sh on the rescue card"
mkfs.vfat -n TYC4ARESC "$CARD" >/dev/null
bash "$WORK/make-test-sd.sh" "$L_CARD" >"$WORK/make.log" 2>&1 || { cat "$WORK/make.log"; keep "make-test-sd.sh failed"; }
grep -E '^(card|rescue kernel|append):' "$WORK/make.log" | sed 's/^/  /'
[ "$(blkid -s LABEL -o value "$CARD")" = TYC4ATEST ] || keep "the card is not labelled TYC4ATEST"
[ "$(blockdev --getsize64 "$CARD")" -gt $((250 * 1024 * 1024)) ] || keep "the partition does not cover the card"
[ "$(sfdisk -d "$L_CARD" | grep -c bootable)" = 1 ] || keep "the partition is not bootable"
mountdir "$WORK/mnt" "$CARD"
sha256sum "$WORK/mnt/Image" "$WORK/mnt/rk3566.dtb" "$WORK/mnt/initrd.gz" | awk '{print $1}' >"$WORK/card.hashes"
[ "$(card_default)" = rescue ] || keep "the default of the card is not the rescue entry"
grep '^[[:space:]]*append' "$WORK/mnt/extlinux/extlinux.conf" >"$WORK/rescue.append"
umount "$WORK/mnt"
cmp -s "$WORK/emmc.hashes" "$WORK/card.hashes" || keep "the files on the card are not those of the eMMC"
grep -q 'root=PARTUUID=' "$WORK/rescue.append" || keep "the rescue entry has no root=PARTUUID"
! grep -q 'sdlog\.' "$WORK/rescue.append" || keep "the rescue entry still has the arguments of the raw sector logger"
echo "  the card carries the kernel of the eMMC, one rescue entry, $(numfmt --to=iec "$(blockdev --getsize64 "$CARD")")"

echo "== 4. install-kernel.sh --boot <card partition> --set-default"
"$STAGE/install-kernel.sh" --boot "$CARD" --set-default --root "$WORK/root" >"$WORK/install.log" 2>&1 ||
	{ cat "$WORK/install.log"; keep "install-kernel.sh failed"; }
grep -E 'boot entry|boot default|kernel arguments' "$WORK/install.log" | sed 's/^/  /'
mountdir "$WORK/mnt" "$CARD"
[ "$(card_default)" = "linux-$REL" ] || keep "the default of the card is not the kernel to try"
[ "$(cat "$WORK/mnt/7P3-TRIAL")" = "$REL 0" ] || keep "the marker on the card is not '$REL 0'"
[ "$(sha256sum <"$WORK/mnt/Image-$REL")" = "$(sha256sum <"$STAGE/Image-$REL")" ] || keep "the kernel on the card is not the staged one"
args=$(sed -n "/^label linux-$REL\$/,/^label /p" "$WORK/mnt/extlinux/extlinux.conf" |
	awk '/^[[:space:]]*append/ { $1=""; sub(/^ /, ""); print; exit }')
cp "$WORK/mnt/initrd-$REL.gz" "$WORK/"
umount "$WORK/mnt"
case " $args " in *" bootdev=$CARD "*) ;; *) keep "bootdev=$CARD is not in the kernel arguments: $args" ;; esac
grep -q "^Environment=BOOT_DEV=$CARD\$" "$WORK/root/etc/systemd/system/tyc4a-7p3-trial.service" ||
	keep "the unit of the guard does not name the card partition"
echo "  the kernel to try is on the card and is its default; the guard names the card partition"

echo "== 5. two starts in QEMU from the partitioned card"
# The card is the first virtio disk in the guest, so bootdev= names its
# first partition there.
qargs=$(printf '%s\n' $args | sed "s|^bootdev=.*|bootdev=/dev/vda1|" | tr '\n' ' ')
for n in 1 2; do
	timeout 120 qemu-system-aarch64 -M virt -cpu cortex-a57 -smp 4 -m 1G -nographic -nic none -no-reboot \
		-kernel "$STAGE/Image-$REL" -initrd "$WORK/initrd-$REL.gz" \
		-append "$qargs rootwait_sec=10 console=ttyAMA0" \
		-drive "file=$WORK/card.img,format=raw,if=none,id=card" -device virtio-blk-device,drive=card \
		>"$WORK/boot$n.log" 2>&1 || true
	grep -q "guard: boot $n of $REL" "$WORK/boot$n.log" || { tail -n 15 "$WORK/boot$n.log"; keep "boot $n does not count $n"; }
	echo "  boot $n: guard: boot $n of $REL"
done
sync
# QEMU wrote the card image behind the back of the loop device: read it anew.
losetup -d "$L_CARD"; L_CARD=
L_CARD=$(losetup --find --show --partscan "$WORK/card.img"); CARD=${L_CARD}p1
mountdir "$WORK/mnt" "$CARD"
[ "$(cat "$WORK/mnt/7P3-TRIAL")" = "$REL 2" ] || keep "the marker on the card is not '$REL 2'"
[ -s "$WORK/mnt/7P3-boot.log" ] || keep "the initramfs wrote no 7P3-boot.log to the card"
for text in "===== start 1 of $REL" "===== start 2 of $REL"; do
	grep -qF -- "$text" "$WORK/mnt/7P3-boot.log" || keep "7P3-boot.log does not have: $text"
done
lines=$(grep -c . "$WORK/mnt/7P3-boot.log" || true)
umount "$WORK/mnt"
echo "  the guard counted on the card, and its log is there: $lines lines"

echo "== 6. --set-default=previous takes the card back"
"$STAGE/install-kernel.sh" --boot "$CARD" --set-default=previous --root "$WORK/root" >"$WORK/back.log" 2>&1 ||
	{ cat "$WORK/back.log"; keep "going back failed"; }
mountdir "$WORK/mnt" "$CARD"
[ "$(card_default)" = rescue ] || keep "the default of the card is not the rescue entry again"
[ ! -e "$WORK/mnt/7P3-TRIAL" ] || keep "the marker is still on the card"
umount "$WORK/mnt"
[ ! -e "$WORK/root/etc/systemd/system/tyc4a-7p3-trial.service" ] || keep "the unit of the guard is still installed"
echo "  default: rescue, marker and guard gone"

rm -rf "$WORK"; trap - EXIT; cleanup
echo "PASSED: the trial from the card, from the rescue card to the start that counts and back"
