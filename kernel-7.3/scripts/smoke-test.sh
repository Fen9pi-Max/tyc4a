#!/bin/bash
# End to end on the build host, without the board: run install-kernel.sh
# against a fake boot partition (a vfat image with the extlinux.conf of
# the device and an initramfs holding busybox), then boot the kernel in
# QEMU from the result, three times, and check that the first-boot guard
# counts the starts and goes back on the third one.
#
#   scripts/smoke-test.sh
#
# Needs qemu-system-aarch64 and a static busybox (busybox-static). QEMU's
# "virt" machine has none of the hardware of the board, so this says
# nothing about the drivers. It says that the kernel starts, that the
# initramfs install-kernel.sh assembles gets the new init, and that the
# guard does, on a real kernel, what it is supposed to.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
# (a directory in out/ without a VERSION, out/vdec-overlay for one, ends the loop with a failure otherwise, and pipefail takes that)
REL=${REL:-$(for d in "$TOP"/out/*/; do if [ -f "$d/VERSION" ]; then basename "$d"; fi; done | sort -V | tail -1)}
STAGE=$TOP/out/$REL
WORK=$(mktemp -d /tmp/tyc4a-smoke-XXXXXX)
LOOP=
keep() { echo "FAILED: $*; logs are kept in $WORK"; trap - EXIT; exit 1; }
trap '[ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null; rm -rf "$WORK"' EXIT

[ -f "$STAGE/Image-$REL" ] && [ -f "$STAGE/install-kernel.sh" ] || {
	echo "no staged kernel for $REL in $TOP/out, run scripts/build.sh stage first" >&2; exit 1; }
command -v qemu-system-aarch64 >/dev/null || { echo "qemu-system-aarch64 not found" >&2; exit 1; }
BUSYBOX=$(command -v busybox || true)
file -b "$BUSYBOX" 2>/dev/null | grep -q 'statically linked' || {
	echo "needs a static busybox (the package busybox-static) for the base initramfs" >&2; exit 1; }

echo "== 1. a fake boot partition: vfat, the extlinux.conf of the device, an initramfs with busybox"
mkdir -p "$WORK/mnt" "$WORK/base/bin" "$WORK/base/proc" "$WORK/base/sys" "$WORK/base/dev" "$WORK/base/tmp" "$WORK/root/lib/modules"
cp "$BUSYBOX" "$WORK/base/bin/busybox"
for applet in $("$BUSYBOX" --list); do
	# "busybox" is in the list too: the binary itself must stay a file
	[ "$applet" = busybox ] || ln -sf busybox "$WORK/base/bin/$applet"
done
(cd "$WORK/base" && find . | cpio -o -H newc --owner=+0:+0 2>/dev/null | gzip -1) >"$WORK/initrd.gz"
dd if=/dev/zero of="$WORK/boot.img" bs=1M count=64 status=none
mkfs.vfat --invariant -n TYC4ABOOT "$WORK/boot.img" >/dev/null
LOOP=$(losetup --find --show "$WORK/boot.img")
mount "$LOOP" "$WORK/mnt"
mkdir -p "$WORK/mnt/extlinux"
cp "$TOP/../reports/device-snapshot-5.10-20261128/5.10-extlinux.conf" "$WORK/mnt/extlinux/extlinux.conf"
cp "$WORK/initrd.gz" "$WORK/mnt/initrd.gz"
sync; umount "$WORK/mnt"

echo "== 2. install-kernel.sh --set-default, into a scratch root filesystem"
# The scratch root gets the modules, the guard and its unit; nothing of
# the host is touched.
BOOT_DEV=$LOOP "$STAGE/install-kernel.sh" --set-default --boot "$LOOP" --root "$WORK/root" >"$WORK/install.log" 2>&1 ||
	{ cat "$WORK/install.log"; keep; }
grep -E 'boot entry|boot default|kernel arguments|initramfs' "$WORK/install.log" | sed 's/^/  /'
mount "$LOOP" "$WORK/mnt"
cp "$WORK/mnt/initrd-$REL.gz" "$WORK/mnt/extlinux/extlinux.conf" "$WORK/"
umount "$WORK/mnt"
# A trial from the medium given with --boot: both halves of the guard
# count there, and the kernel is told so.
grep -q '^Environment=BOOT_DEV=' "$WORK/root/etc/systemd/system/tyc4a-7p3-trial.service" ||
	keep "the unit of the guard does not name the boot partition given with --boot"
grep -q 'bootdev=' "$WORK/extlinux.conf" || keep "bootdev= is not in the kernel arguments"
echo "  the guard counts on the partition given with --boot (bootdev= in the kernel arguments, BOOT_DEV= in its unit)"

boot() {
	# One start of the kernel in QEMU, with the kernel arguments of the
	# entry the installer wrote; it ends when the guest reboots. The last
	# console is the one init writes to: here that of QEMU (on the board
	# it is the panel, tty1).
	local args
	args=$(sed -n "/^label linux-$REL\$/,/^label /p" "$WORK/extlinux.conf" |
	       awk '/^[[:space:]]*append/ { $1=""; sub(/^ /, ""); print; exit }')
	[ -n "$args" ] || args="root=PARTUUID=none rootwait rw panic=15 console=tty1"
	timeout 150 qemu-system-aarch64 -M virt -cpu cortex-a57 -smp 4 -m 1G -nographic -nic none \
		-no-reboot -kernel "$STAGE/Image-$REL" -initrd "$WORK/initrd-$REL.gz" \
		-append "$args rootwait_sec=15 bootdev=/dev/vda console=ttyAMA0" \
		-drive "file=$WORK/boot.img,format=raw,if=none,id=boot" \
		-device virtio-blk-device,drive=boot >"$WORK/boot$1.log" 2>&1
}
expect() { grep -qF -- "$2" "$WORK/boot$1.log" || { echo "boot $1:"; tail -n 15 "$WORK/boot$1.log"; keep "boot $1 does not say: $2"; }; echo "  boot $1: $2"; }
state() {
	local default marker
	mount "$LOOP" "$WORK/mnt"
	default=$(awk '/^[[:space:]]*default[[:space:]]/ { print $2; exit }' "$WORK/mnt/extlinux/extlinux.conf")
	marker=$(cat "$WORK/mnt/7P3-TRIAL" 2>/dev/null || echo none)
	umount "$WORK/mnt"
	echo "  -> default: $default, marker: $marker"
}

echo "== 3. three starts without a root system"
boot 1; expect 1 "[init] tyc4a initramfs for Linux 7.3"
expect 1 "Linux version $REL"; expect 1 "guard: boot 1 of $REL"
expect 1 "s, rebooting (the guard counts it)"; state
boot 2; expect 2 "guard: boot 2 of $REL"; expect 2 "s, rebooting (the guard counts it)"; state
boot 3; expect 3 "guard: third boot of $REL"; expect 3 "guard: going back to serial-v6"; state

mount "$LOOP" "$WORK/mnt"
default=$(awk '/^[[:space:]]*default[[:space:]]/ { print $2; exit }' "$WORK/mnt/extlinux/extlinux.conf")
[ "$default" = serial-v6 ] || keep "default is '$default', not serial-v6"
[ ! -e "$WORK/mnt/7P3-TRIAL" ] || keep "the marker is still there"
# What the starts wrote to the boot partition, for the case that the
# board has neither a console nor a network to report on.
[ -s "$WORK/mnt/7P3-boot.log" ] || keep "the initramfs wrote no 7P3-boot.log to the boot partition"
for text in "===== start 1 of $REL" "===== start 2 of $REL" "===== third start of $REL"; do
	grep -qF -- "$text" "$WORK/mnt/7P3-boot.log" || keep "7P3-boot.log does not have: $text"
done
grep -q 'Linux version' "$WORK/mnt/7P3-boot.log" || keep "7P3-boot.log holds no kernel log"
echo "  7P3-boot.log on the boot partition: $(wc -l <"$WORK/mnt/7P3-boot.log") lines, the three starts with their kernel log"
umount "$WORK/mnt"
echo "PASSED: the installer's entry brought the kernel up to its init three times, and the guard took it back"

echo "== 4. the serial variants all get the serial console"
# 2026-12-26: "tyc4a-ser-oc" ends in -oc, and a check for *-ser left it
# without console=ttyS2, in the one trial that most needs the console.
for variant in tyc4a-ser tyc4a-ser-oc tyc4a; do
	"$STAGE/install-kernel.sh" --boot "$LOOP" --root "$WORK/root" --variant "$variant" >"$WORK/variant.log" 2>&1 ||
		{ cat "$WORK/variant.log"; keep "install-kernel.sh --variant $variant failed"; }
	line=$(mount "$LOOP" "$WORK/mnt" && sed -n "/^label linux-$REL\$/,/^label /p" "$WORK/mnt/extlinux/extlinux.conf" |
		awk '/^[[:space:]]*append/ { $1=""; sub(/^ /, ""); print; exit }'; umount "$WORK/mnt")
	case " $line " in *" console=ttyS2,1500000 "*) got=yes ;; *) got=no ;; esac
	case "$variant:$got" in
		tyc4a:no|*-ser:yes|*-ser-oc:yes) echo "  $variant: serial console $got, as it should be" ;;
		*) keep "$variant: serial console is $got, append: $line" ;;
	esac
done
umount "$WORK/mnt" 2>/dev/null || true
rm -rf "$WORK"; trap - EXIT
