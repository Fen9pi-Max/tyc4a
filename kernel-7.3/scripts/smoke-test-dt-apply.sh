#!/bin/bash
# On the build host, without the board: does dt-apply.ko do what it says
# on the kernel that is staged? An overlay is applied to the tree QEMU
# hands the kernel, its node turns up in the live tree and as a device,
# and rmmod is refused: the module keeps a reference to itself, the overlay
# stays until the machine is started again (taking one back that brought
# devices oopsed the board on 2026-12-30). An overlay that names a symbol
# the tree does not have is refused, with nothing applied, and so is the
# module without an overlay. QEMU's "virt" machine has none of the hardware
# of the board: this is about the module, not about the decoder.
#
#   scripts/smoke-test-dt-apply.sh
#
# Needs out/vdec-overlay/dt-apply.ko (scripts/make-vdec-overlay.sh),
# qemu-system-aarch64 and a static busybox (the package busybox-static).
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
# (a directory in out/ without a VERSION, out/vdec-overlay for one, ends the loop with a failure otherwise, and pipefail takes that)
REL=${REL:-$(for d in "$TOP"/out/*/; do if [ -f "$d/VERSION" ]; then basename "$d"; fi; done | sort -V | tail -1)}
STAGE=$TOP/out/$REL
MOD=$TOP/out/vdec-overlay/dt-apply.ko
DTC=$TOP/build/scripts/dtc/dtc
WORK=$(mktemp -d /tmp/tyc4a-dtapply-XXXXXX)
trap 'rm -rf "$WORK"' EXIT
keep() { echo "FAILED: $*; the log is kept in $WORK"; trap - EXIT; exit 1; }

[ -f "$STAGE/Image-$REL" ] || { echo "no staged kernel for $REL in $TOP/out, run scripts/build.sh stage first" >&2; exit 1; }
[ -f "$MOD" ] || { echo "no $MOD, run scripts/make-vdec-overlay.sh first" >&2; exit 1; }
command -v qemu-system-aarch64 >/dev/null || { echo "qemu-system-aarch64 not found" >&2; exit 1; }
BUSYBOX=$(command -v busybox || true)
file -b "$BUSYBOX" 2>/dev/null | grep -q 'statically linked' || {
	echo "needs a static busybox (the package busybox-static) for the initramfs" >&2; exit 1; }

echo "== 1. two overlays and an initramfs"
overlay() {	# overlay <name> <body of the node>
	{
		echo '/dts-v1/;'
		echo '/plugin/;'
		echo '/ { fragment@0 { target-path = "/"; __overlay__ {'
		cat
		echo '}; }; };'
	} >"$WORK/$1.dts"
	"$DTC" -@ -O dtb -o "$WORK/$1.dtbo" "$WORK/$1.dts" 2>/dev/null
}
overlay node <<'EOF'
			tyc4a-smoke {
				compatible = "tyc4a,smoke-test";
			};
EOF
overlay unknown <<'EOF'
			tyc4a-unknown {
				compatible = "tyc4a,smoke-test";
				clocks = <&cru 0>;
			};
EOF
mkdir -p "$WORK/root/bin" "$WORK/root/proc" "$WORK/root/sys" "$WORK/root/dev"
cp "$BUSYBOX" "$WORK/root/bin/busybox"
for applet in $("$BUSYBOX" --list); do
	[ "$applet" = busybox ] || ln -sf busybox "$WORK/root/bin/$applet"
done
cp "$MOD" "$WORK/node.dtbo" "$WORK/unknown.dtbo" "$WORK/root/"
cat >"$WORK/root/init" <<'EOF'
#!/bin/sh
export PATH=/bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs dev /dev
echo "[init] kernel $(uname -r)"
fail=0
no() { echo "[init] FAIL: $*"; fail=1; }

if insmod /dt-apply.ko dtbo=/unknown.dtbo; then no "the overlay that names a symbol the tree does not have was applied"; else echo "[init] refused: the overlay that names a symbol the tree does not have"; fi
if insmod /dt-apply.ko; then no "the module loaded without an overlay"; else echo "[init] refused: the module without an overlay"; fi
insmod /dt-apply.ko dtbo=/node.dtbo || no "the overlay was not applied"
[ -e /proc/device-tree/tyc4a-smoke/compatible ] && echo "[init] the node is in the live tree" || no "no node in the live tree"
[ "$(cat /proc/device-tree/tyc4a-smoke/compatible 2>/dev/null | tr -d '\0')" = "tyc4a,smoke-test" ] || no "the node has not the compatible"
ls /sys/bus/platform/devices/ | grep -q '^tyc4a-smoke$' && echo "[init] the platform device is there" || no "no platform device"
cat /sys/bus/platform/devices/tyc4a-smoke/modalias
if rmmod dt-apply; then no "the module could be unloaded: the overlay would be taken back"; else echo "[init] rmmod refused: the overlay stays until a reboot"; fi
grep -q '^dt_apply ' /proc/modules && echo "[init] the module is still loaded" || no "the module is gone"
[ -e /proc/device-tree/tyc4a-smoke ] && echo "[init] the node is still in the live tree" || no "the node is gone"
ls /sys/bus/platform/devices/ | grep -q '^tyc4a-smoke$' && echo "[init] the platform device is still there" || no "the platform device is gone"
dmesg | grep 'dt-apply'
echo "[init] result: $([ "$fail" = 0 ] && echo PASS || echo FAIL)"
poweroff -f
EOF
chmod 755 "$WORK/root/init"
(cd "$WORK/root" && find . | cpio -o -H newc --owner=+0:+0 2>/dev/null | gzip -1) >"$WORK/initrd.gz"

echo "== 2. the staged kernel in QEMU, once"
# It ends when init switches the machine off; a panic ends it too (-no-reboot), without the lines.
timeout 120 qemu-system-aarch64 -M virt -cpu cortex-a57 -smp 2 -m 512M -nographic -nic none \
	-no-reboot -kernel "$STAGE/Image-$REL" -initrd "$WORK/initrd.gz" \
	-append "console=ttyAMA0 rdinit=/init panic=-1" >"$WORK/boot.log" 2>&1 || true

echo "== 3. what the guest said"
grep -E '^\[init\]|dt-apply' "$WORK/boot.log" | sed 's/^/  /'
for text in "[init] kernel $REL" "[init] refused: the overlay that names a symbol the tree does not have" \
	"[init] refused: the module without an overlay" "[init] the node is in the live tree" \
	"of:Ntyc4a-smokeT(null)Ctyc4a,smoke-test" "[init] the platform device is there" \
	"dt-apply: /node.dtbo applied as overlay" "[init] rmmod refused: the overlay stays until a reboot" \
	"[init] the module is still loaded" "[init] the node is still in the live tree" \
	"[init] the platform device is still there" "[init] result: PASS"; do
	grep -qF -- "$text" "$WORK/boot.log" || { echo; tail -n 15 "$WORK/boot.log"; keep "the guest does not say: $text"; }
done
echo "PASSED: dt-apply.ko applies an overlay to the staged kernel, makes its node and its device, and cannot be unloaded"
