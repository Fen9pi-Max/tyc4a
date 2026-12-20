#!/bin/bash
# Build the boot loader FIT of the TYC4A: U-Boot 2026.07 with the board
# support of this directory, mainline TF-A 2.14 as bl31, and the kernel
# device tree of the board with the U-Boot additions on top.
#
#   JOBS=8 scripts/build.sh
#
# Needs the source trees of scripts/prepare-tree.sh and, for the device
# trees, the kernel source tree in ../kernel-7.3/linux.
#
# The result goes to out/:
#   u-boot.itb                 the FIT, for LBA 0x4000 of the eMMC
#   rk3566-tyc4a-u-boot.dtb    the control device tree inside it
#   bl31.elf                   TF-A for RK3568
#   SHA256SUMS
#
# The first stage loader of the board at LBA 0x40 is the stock one and
# is not built here: its DDR initialization code is a binary, and the
# BootROM of the board did not take a self made one. So the SPL and the
# DDR code binman puts into u-boot-rockchip.bin are of no use; the DDR
# code is a blank placeholder, only there because binman wants one.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/src
BUILD=${BUILD:-$TOP/build}
OUT=${OUT:-$TOP/out}
KERNEL=${KERNEL:-$TOP/../kernel-7.3/linux}
JOBS=${JOBS:-8}

# Timestamps of the two sources, so that two builds give the same files,
# and no suffix from the state of the git tree in the version string.
export SOURCE_DATE_EPOCH=1783381843
export LOCALVERSION=

[ -f "$SRC/u-boot/Makefile" ] || { echo "no U-Boot source in $SRC, run scripts/prepare-tree.sh first" >&2; exit 1; }
[ -f "$SRC/atf/Makefile" ] || { echo "no TF-A source in $SRC, run scripts/prepare-tree.sh first" >&2; exit 1; }
[ -d "$KERNEL/arch/arm64/boot/dts/rockchip" ] || { echo "no kernel source in $KERNEL" >&2; exit 1; }

# TF-A wants a toolchain prefix, even on an arm64 host.
if [ -z "${CROSS_COMPILE:-}" ] && command -v aarch64-linux-gnu-gcc >/dev/null; then
	export CROSS_COMPILE=aarch64-linux-gnu-
fi

echo "== 1. TF-A 2.14, bl31 for RK3568 =="
make -C "$SRC/atf" -j"$JOBS" BUILD_BASE="$BUILD/atf/" PLAT=rk3568 bl31 >/dev/null
BL31=$(echo "$BUILD"/atf/rk3568/*/bl31/bl31.elf | awk '{print $NF}')

echo "== 2. U-Boot 2026.07 =="
# The control device tree of U-Boot is the kernel one of the board. U-Boot
# keeps a copy of the kernel device trees in dts/upstream; bring in the
# ones of this kernel, so that the board and what it needs from the SoC
# files are there. The binding headers are copied with their links
# resolved: U-Boot has no uapi directory for the one link the kernel has.
U="$SRC/u-boot"
cp "$KERNEL"/arch/arm64/boot/dts/rockchip/*.dts "$KERNEL"/arch/arm64/boot/dts/rockchip/*.dtsi \
	"$U/dts/upstream/src/arm64/rockchip/"
cp -rL "$KERNEL"/include/dt-bindings/. "$U/dts/upstream/include/dt-bindings/"

mkdir -p "$BUILD" "$OUT"
head -c 4096 /dev/zero >"$BUILD/blank-ddr-code.bin"
UB="$BUILD/u-boot"
make -s -C "$U" O="$UB" tyc4a-rk3566_defconfig
# binman complains about the missing TEE on stderr; keep the output and
# show it only when the build fails.
if ! make -j"$JOBS" -C "$U" O="$UB" BL31="$BL31" ROCKCHIP_TPL="$BUILD/blank-ddr-code.bin" all >"$BUILD/u-boot.log" 2>&1; then
	tail -n 40 "$BUILD/u-boot.log"
	exit 1
fi

echo "== 3. what was built (read only) =="
cp "$UB/u-boot.itb" "$OUT/u-boot.itb"
cp "$UB/dts/dt.dtb" "$OUT/rk3566-tyc4a-u-boot.dtb"
cp "$BL31" "$OUT/bl31.elf"
strings -n 8 "$OUT/u-boot.itb" | grep -E '^U-Boot 20' | head -1 | sed 's/^/  /' || true
python3 -I "$TOP/scripts/fit-info.py" "$OUT/u-boot.itb" | sed 's/^/  /'
( cd "$OUT" && sha256sum u-boot.itb rk3566-tyc4a-u-boot.dtb bl31.elf > SHA256SUMS && cat SHA256SUMS | sed 's/^/  /' )
echo "DONE: $OUT/u-boot.itb"
