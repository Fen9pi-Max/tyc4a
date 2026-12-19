#!/bin/bash
# Boot the built kernel image in QEMU with a tiny initramfs and check that
# it reaches user space. This cannot exercise anything specific to the
# RK3566, but it catches an image that does not start at all before it
# goes to a board that has no serial console.
#
#   scripts/smoke-test.sh [path to the kernel image]
#   scripts/smoke-test.sh --kexec [path to the kernel image]
#
# --kexec also hands over from the running kernel to the same kernel by
# kexec, with the device tree built by make-kexec-dtb.py. That is how
# later test boots on the board are done, so it is checked here.
#
# Needs qemu-system-aarch64 and a statically linked busybox; with --kexec
# also kexec-tools, dtc, fdtoverlay and python3.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-$TOP/build}
IMAGE=$OUT/arch/arm64/boot/Image
KEXEC=no

while [ $# -gt 0 ]; do
	case "$1" in
	--kexec) KEXEC=yes; shift ;;
	*) IMAGE=$1; shift ;;
	esac
done

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

[ -f "$IMAGE" ] || { echo "no kernel image: $IMAGE" >&2; exit 1; }
TOOLS="qemu-system-aarch64 busybox cpio gzip"
[ "$KEXEC" = yes ] && TOOLS="$TOOLS kexec dtc fdtoverlay python3"
for tool in $TOOLS; do
	command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done
ldd "$(command -v busybox)" >/dev/null 2>&1 && {
	echo "the busybox on this host is dynamically linked, the initramfs needs a static one" >&2; exit 1; }

# KVM makes it a second instead of a minute; plain emulation works too.
ACCEL=tcg
CPU=max
if [ -w /dev/kvm ]; then ACCEL=kvm; CPU=host; fi

pack() {
	(cd "$1" && find . | cpio -o -H newc --quiet | gzip -6) > "$2"
}
boot() {
	# boot <initrd> <kernel arguments> <log>
	timeout 300 qemu-system-aarch64 -machine virt,gic-version=3 -accel "$ACCEL" \
		-cpu "$CPU" -m 1024 -smp 4 -nic none -nographic -no-reboot \
		-kernel "$IMAGE" -initrd "$1" -append "$2" > "$3" 2>&1 || true
}
new_root() {
	mkdir -p "$1/bin" "$1/dev" "$1/proc" "$1/sys"
	cp "$(command -v busybox)" "$1/bin/busybox"
}
COMMON='/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev'
give_up() {
	echo "FAILED: $1" >&2
	shift
	grep -E 'Kernel panic|BUG:|Oops|Attempted|not syncing|End of the image|error' "$@" >&2 || true
	tail -15 "${@: -1}" >&2
	exit 1
}

# --- plain boot -------------------------------------------------------------
new_root "$WORK/plain"
cat > "$WORK/plain/init" <<INIT
#!/bin/busybox sh
$COMMON
echo "SMOKE-OK \$(uname -r)"
echo "SMOKE-DONE"
poweroff -f
INIT
chmod +x "$WORK/plain/init"
pack "$WORK/plain" "$WORK/plain.cpio.gz"
boot "$WORK/plain.cpio.gz" "console=ttyAMA0 rdinit=/init panic=-1 loglevel=7" "$WORK/serial.log"

if ! grep -q '^SMOKE-DONE' "$WORK/serial.log"; then
	give_up "the kernel did not reach user space" "$WORK/serial.log"
fi
echo "ok: $(grep -m1 'Linux version' "$WORK/serial.log" | sed 's/^\[ *[^]]*\] //')"
[ "$KEXEC" = yes ] || exit 0

# --- hand over with kexec ---------------------------------------------------
# 1. the tree the kernel runs with here, for what a boot loader adds on
#    the board: memory size and reserved regions
new_root "$WORK/dump"
cat > "$WORK/dump/init" <<INIT
#!/bin/busybox sh
$COMMON
echo "LIVEFDT-BEGIN"
base64 /sys/firmware/fdt
echo "LIVEFDT-END"
poweroff -f
INIT
chmod +x "$WORK/dump/init"
pack "$WORK/dump" "$WORK/dump.cpio.gz"
boot "$WORK/dump.cpio.gz" "console=ttyAMA0 rdinit=/init panic=-1 loglevel=3" "$WORK/dump.log"
# The serial console ends lines with CR LF, drop the CR before matching.
tr -d '\r' < "$WORK/dump.log" |
	awk '/^LIVEFDT-BEGIN$/{ f = 1; next } /^LIVEFDT-END$/{ f = 0 } f' |
	tr -d '\n' | base64 -d > "$WORK/live.dtb"
[ -s "$WORK/live.dtb" ] || give_up "could not read the running device tree" "$WORK/dump.log"

# 2. a tree without the memory node, as a board tree is shipped, completed
#    from the running one
dtc -q -I dtb -O dts -o "$WORK/live.dts" "$WORK/live.dtb"
sed -E '/^\tmemory(@[0-9a-fx]+)? \{/,/^\t\};/d' "$WORK/live.dts" > "$WORK/board.dts"
grep -q 'device_type = "memory"' "$WORK/board.dts" && {
	echo "FAILED: could not drop the memory node of the running tree" >&2; exit 1; }
dtc -q -I dts -O dtb -o "$WORK/board.dtb" "$WORK/board.dts"
python3 "$TOP/scripts/make-kexec-dtb.py" "$WORK/board.dtb" "$WORK/live.dtb" "$WORK/boot.dtb" >&2

# 3. the kernel hands over to itself with that tree
ROOT=$WORK/kexec
new_root "$ROOT"
mkdir -p "$ROOT/boot"
cp "$IMAGE" "$ROOT/Image"
cp "$WORK/boot.dtb" "$ROOT/boot/boot.dtb"
# the libraries, and the dynamic loader ldd lists on an indented line
for lib in $(ldd "$(command -v kexec)" | awk '/=> \//{ print $3 } /^[[:space:]]*\/lib\/ld-/{ print $1 }'); do
	mkdir -p "$ROOT$(dirname "$lib")"
	cp "$lib" "$ROOT$lib"
done
cp "$(command -v kexec)" "$ROOT/kexec"
cat > "$ROOT/init" <<INIT
#!/bin/busybox sh
$COMMON
case "\$(cat /proc/cmdline)" in
*stage=2*)
	echo "SMOKE-OK stage2 \$(uname -r), \$(head -1 /proc/meminfo)"
	poweroff -f ;;
esac
echo "SMOKE-OK stage1"
/kexec -l /Image --dtb=/boot/boot.dtb --initrd=/boot/initrd.cpio.gz \\
	--command-line="\$(cat /proc/cmdline) stage=2"
echo "KEXEC-LOAD rc=\$?"
sync
/kexec -e
echo "KEXEC-EXEC-RETURNED"
poweroff -f
INIT
chmod +x "$ROOT/init"
pack "$ROOT" "$WORK/kexec.cpio.gz"
cp "$WORK/kexec.cpio.gz" "$ROOT/boot/initrd.cpio.gz"
pack "$ROOT" "$WORK/kexec.cpio.gz"
boot "$WORK/kexec.cpio.gz" "console=ttyAMA0 rdinit=/init panic=-1 loglevel=7" "$WORK/kexec.log"

if ! grep -q '^SMOKE-OK stage2' "$WORK/kexec.log"; then
	give_up "the kernel did not come up after the kexec hand-over" "$WORK/kexec.log"
fi
echo "ok: $(grep -m1 'SMOKE-OK stage2' "$WORK/kexec.log")"
