#!/bin/bash
# Build the 5.10.160 kernel for the TYC4A from this tree.
#
#   JOBS=4 scripts/build.sh           build Image, the board DTBs and modules
#   JOBS=4 scripts/build.sh stage     build, then collect the installable
#                                     files in out/<kernel release>/
#
# Native arm64 build, done the way the one the device runs now was built:
#  - inside the source tree. Some Makefiles in this tree name header
#    directories relative to the source tree, so a build with O=<other dir>
#    stops at drivers/net/wireless/broadcom with "brcmu_utils.h: No such file".
#  - with CC=gcc. Left alone the tree compiles through scripts/gcc-wrapper.py,
#    whose interpreter is "python" (many hosts only have python3) and which
#    swallows the compiler's output.
#  - with the release name fixed to "5.10.160": the module directory depends
#    on it, and the source tree is not on an official tag.
#
# Memory is the limit on small build hosts: the kernel is built with debug
# information, so every compiler process is large. JOBS=3 stays below 4 GB.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
JOBS=${JOBS:-4}
CONFIG=$TOP/config-5.10.160-bsp

# Keep the build inside a memory budget when systemd is available, so that
# an out of memory situation only kills the compiler and not other work.
run_in_scope() {
	if command -v systemd-run >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
		systemd-run --scope --quiet --unit="tyc4a-k510-build-$$" \
			-p MemoryHigh=3G -p MemoryMax=5G -- nice -n 5 "$@"
	else
		nice -n 5 "$@"
	fi
}

[ -f "$SRC/Makefile" ] || { echo "no kernel source in $SRC, run scripts/prepare-tree.sh first" >&2; exit 1; }

# Always start from the stored configuration, it is the source of truth.
cp "$CONFIG" "$SRC/.config"
export LOCALVERSION=

make -C "$SRC" ARCH=arm64 CC=gcc olddefconfig >/dev/null
run_in_scope make -C "$SRC" ARCH=arm64 CC=gcc -j"$JOBS" Image dtbs modules

[ "${1:-}" = stage ] || exit 0

REL=$(make -s -C "$SRC" ARCH=arm64 CC=gcc kernelrelease)
echo "kernel release: $REL"
STAGE=$TOP/out/$REL
DTB=$SRC/arch/arm64/boot/dts/rockchip

mkdir -p "$STAGE/dtb" "$STAGE/modules/lib/modules"
cp "$SRC/arch/arm64/boot/Image" "$STAGE/Image-$REL"
for variant in tyc4a tyc4a-ser; do
	cp "$DTB/rk3566-$variant.dtb" "$STAGE/dtb/"
done
# INSTALL_MOD_STRIP drops the debug information, the modules are not for
# debugging.
rm -rf "$STAGE/modules"
make -s -C "$SRC" ARCH=arm64 CC=gcc -j"$JOBS" modules_install \
	INSTALL_MOD_PATH="$STAGE/modules" INSTALL_MOD_STRIP=1 \
	INSTALL_MOD_PROGNAME=depmod 2>/dev/null || true
# modules_install leaves links to the build tree behind
rm -f "$STAGE/modules/lib/modules/$REL/build" "$STAGE/modules/lib/modules/$REL/source"
depmod -b "$STAGE/modules" "$REL"
echo "$REL" >"$STAGE/VERSION"

echo "staged in $STAGE: $(du -sh "$STAGE" | cut -f1), $(find "$STAGE/modules" -name '*.ko' | wc -l) modules"
echo "the device boots with dtb/rk3566-tyc4a-ser.dtb (console on the SD card pads); rk3566-tyc4a.dtb keeps the SD slot"
