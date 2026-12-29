#!/bin/bash
# Build the decoder overlay and the module that applies it, and check the
# overlay against the tree of the board. All of this is on the build host;
# what goes to the board is deploy/vdec-trial.sh.
#
#   scripts/make-vdec-overlay.sh <tree of the board.dtb>
#
# <tree of the board.dtb> is a copy of /sys/firmware/fdt of the device,
# taken while it runs the kernel that is staged in out/<release> (the
# Image on the board and the staged one are the same file):
#   ssh root@<device> 'cat /sys/firmware/fdt' > board.dtb
#
# Out, in out/vdec-overlay/:
#   rk356x-vdec.dtbo   the three nodes of patches/0010 and 0011 as an overlay
#   dt-apply.ko        applies an overlay at run time (deploy/dt-apply/),
#                      built against build/ for the staged kernel
#
# The overlay is compiled the way the kernel compiles its device trees
# (the cpp flags of the kernel, dtc of build/ with -@ for the symbols),
# merged into a copy of the tree of the board with fdtoverlay (the libfdt
# the kernel has too), and checked by scripts/check-dtbo.py against the
# device tree of the kernel build. Always come through this script for
# anything that runs make in build/ (see dt-check.sh): the module has to
# carry the name of the kernel release, without a "+".
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
OUT=${OUT:-$TOP/build}
DTC=$OUT/scripts/dtc/dtc
DEST=$TOP/out/vdec-overlay
NODES="sram@fdcc0000 video-codec@fdf80100 iommu@fdf80800"
export LOCALVERSION=

BOARD=${1:?the tree of the board, as a device tree blob}
[ -f "$SRC/Makefile" ] || { echo "no kernel source in $SRC, run scripts/prepare-tree.sh first" >&2; exit 1; }
[ -x "$DTC" ] && [ -x "$OUT/scripts/dtc/fdtoverlay" ] || { echo "nothing built in $OUT, run scripts/build.sh first" >&2; exit 1; }
[ "$(head -c 4 "$BOARD" | od -An -tx1 | tr -d ' \n')" = "d00dfeed" ] || { echo "$BOARD is not a device tree blob" >&2; exit 1; }
# The tree to compare the nodes with: the variant the board runs.
BUILT=$OUT/arch/arm64/boot/dts/rockchip/rk3566-tyc4a-ser.dtb
[ -f "$BUILT" ] || { echo "no $BUILT: run scripts/build.sh first" >&2; exit 1; }

WORK=$(mktemp -d /tmp/tyc4a-dtbo-XXXXXX)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$DEST" "$WORK/dt-apply"

echo "== 1. the overlay: dts/rk356x-vdec-overlay.dts"
# The flags of the kernel for its device trees. On top of those, what dtc
# cannot know of an overlay: the cells and the interrupt parent are those
# of the tree it goes onto (checked below, on the merged tree, by dtc's
# own decompilation and by check-dtbo.py).
DTC_FLAGS=(-Wno-unit_address_vs_reg -Wno-avoid_unnecessary_addr_size -Wno-alias_paths -Wno-interrupt_map -Wno-simple_bus_reg
	-Wno-unique_unit_address -Wno-reg_format -Wno-pci_device_reg -Wno-pci_device_bus_num -Wno-i2c_bus_reg
	-Wno-spi_bus_reg -Wno-avoid_default_addr_size -Wno-interrupts_property)
cpp -nostdinc -I "$SRC/scripts/dtc/include-prefixes" -undef -D__DTS__ -x assembler-with-cpp \
	"$TOP/dts/rk356x-vdec-overlay.dts" -o "$WORK/rk356x-vdec-overlay.dts.pp"
# -@: the labels the overlay names and does not define go into __fixups__,
# and are resolved against __symbols__ of the tree of the board when it is
# applied (cru and power here).
"$DTC" -@ -O dtb -o "$DEST/rk356x-vdec.dtbo" "${DTC_FLAGS[@]}" "$WORK/rk356x-vdec-overlay.dts.pp"
echo "  $(basename "$DEST/rk356x-vdec.dtbo"): $(stat -c %s "$DEST/rk356x-vdec.dtbo") bytes, needs the symbols:" \
	"$("$DTC" -I dtb -O dts "$DEST/rk356x-vdec.dtbo" 2>/dev/null | awk '/__fixups__ {/ { f = 1; next } f && /};/ { exit } f { print $1 }' | tr '\n' ' ')"

echo "== 2. dt-apply.ko, against the kernel in build/"
# A copy, so that the files make leaves behind (Module.symvers, modules.order)
# do not land in the tree of the repository.
cp "$TOP/deploy/dt-apply/dt-apply.c" "$TOP/deploy/dt-apply/Kbuild" "$WORK/dt-apply/"
make -C "$SRC" O="$OUT" ARCH=arm64 M="$WORK/dt-apply" modules >/dev/null
MOD=$(find "$WORK/dt-apply" -name 'dt-apply.ko' | head -n 1)
[ -n "$MOD" ] || { echo "dt-apply.ko was not built" >&2; exit 1; }
RELEASE=$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelrelease)
[ "$RELEASE" = "$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelversion)-tyc4a" ] ||
	{ echo "kernel release is $RELEASE: something ran make in $OUT without LOCALVERSION=; run scripts/build.sh" >&2; exit 1; }
VERMAGIC=$(modinfo -F vermagic "$MOD")
case "$VERMAGIC" in
"$RELEASE "*) ;;
*) echo "dt-apply.ko is for '$VERMAGIC', not for $RELEASE: not staged" >&2; exit 1 ;;
esac
cp "$MOD" "$DEST/dt-apply.ko"
echo "  dt-apply.ko: vermagic $VERMAGIC, for the kernel of out/$RELEASE"

echo "== 3. the overlay on a copy of the tree of the board"
"$OUT/scripts/dtc/fdtoverlay" -i "$BOARD" -o "$WORK/merged.dtb" "$DEST/rk356x-vdec.dtbo"
python3 -I "$TOP/scripts/check-dtbo.py" "$BOARD" "$WORK/merged.dtb" "$BUILT" $NODES | sed 's/^/  /'
# dt-validate on the merged tree: the bindings of this kernel. The exit
# status is no verdict (the schema does not know the LED triggers of the
# board, see README.md): the point is that nothing new is complained about.
BIN=$OUT/dtschema-bin
if [ -x "$BIN/dt-validate" ]; then
	SCHEMA=$OUT/Documentation/devicetree/bindings/processed-schema.json
	"$BIN/dt-validate" -p "$SCHEMA" "$BOARD" >"$WORK/board.warnings" 2>&1 || true
	"$BIN/dt-validate" -p "$SCHEMA" "$WORK/merged.dtb" >"$WORK/merged.warnings" 2>&1 || true
	# the two files have different names: without them, the lines are the same
	filter() { sed -E 's#^[^:]+(:[0-9]+/[0-9]+)?: ##' "$1" | sort -u; }
	if diff <(filter "$WORK/board.warnings") <(filter "$WORK/merged.warnings") >"$WORK/warnings.diff"; then
		echo "  dt-validate: the merged tree gets the same warnings as the tree of the board ($(filter "$WORK/merged.warnings" | wc -l) known lines)"
	else
		echo "  dt-validate: differences between the tree of the board and the merged tree:" >&2
		cat "$WORK/warnings.diff" >&2
		exit 1
	fi
else
	echo "  dt-validate is not installed in build/ (scripts/dt-check.sh installs it): the schema check was skipped" >&2
fi

echo "== 4. that the check can fail"
# A check that nothing ever failed is no check. Two overlays that are
# wrong, each in one way, and both have to be caught.
sed '0,/<400000000>/s//<300000000>/' "$WORK/rk356x-vdec-overlay.dts.pp" >"$WORK/other-rate.dts"
"$DTC" -@ -O dtb -o "$WORK/other-rate.dtbo" "${DTC_FLAGS[@]}" "$WORK/other-rate.dts"
"$OUT/scripts/dtc/fdtoverlay" -i "$BOARD" -o "$WORK/other-rate-merged.dtb" "$WORK/other-rate.dtbo"
python3 -I "$TOP/scripts/check-dtbo.py" "$BOARD" "$WORK/other-rate-merged.dtb" "$BUILT" $NODES >"$WORK/other-rate.out" 2>&1 &&
	{ echo "one clock rate changed, and the check did not see it" >&2; exit 1; }
echo "  a changed clock rate: $(tail -n 1 "$WORK/other-rate.out" | cut -c1-100)"
sed 's/&cru/&cru_not_on_this_board/g' "$WORK/rk356x-vdec-overlay.dts.pp" >"$WORK/other-symbol.dts"
"$DTC" -@ -O dtb -o "$WORK/other-symbol.dtbo" "${DTC_FLAGS[@]}" "$WORK/other-symbol.dts"
"$OUT/scripts/dtc/fdtoverlay" -i "$BOARD" -o "$WORK/other-symbol-merged.dtb" "$WORK/other-symbol.dtbo" >"$WORK/other-symbol.out" 2>&1 &&
	{ echo "a symbol the tree of the board does not have, and the merge did not fail" >&2; exit 1; }
echo "  a symbol the tree does not have: the merge fails ($(tail -n 1 "$WORK/other-symbol.out" | cut -c1-100))"

echo "== 5. the tree of the board, for the record"
# deploy/vdec-trial.sh --pack takes both: on the board the trial says
# whether the tree it finds is this one. Of the whole file the sha256
# differs from boot to boot: U-Boot leaves free space at the end of the
# blob and what is in it is not always the same (measured 2026-12-29: the
# same tree twice, 37 bytes different, all of them past the strings block).
used_sha() {	# sha256 of what the blob uses: the bytes after its strings block are free space and differ from boot to boot
	python3 -I - "$1" <<'EOF'
import hashlib, struct, sys
b = open(sys.argv[1], 'rb').read()
h = struct.unpack('>10I', b[:40])
assert h[0] == 0xd00dfeed, 'not a device tree blob'
print(hashlib.sha256(b[:h[3] + h[8]]).hexdigest())	# up to off_dt_strings + size_dt_strings
EOF
}
[ "$BOARD" -ef "$DEST/board.dtb" ] || cp "$BOARD" "$DEST/board.dtb"	# it may be that copy already
used_sha "$BOARD" >"$DEST/board.sha256"
echo "  board.dtb: $(stat -c %s "$DEST/board.dtb") bytes, sha256 of its content $(cut -c1-16 "$DEST/board.sha256")..."
echo "out: $DEST (rk356x-vdec.dtbo, dt-apply.ko, board.dtb, board.sha256)"
