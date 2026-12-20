#!/bin/bash
# Check the device trees of the board against the bindings of this
# kernel (the "dtbs_check" of the kernel build).
#
#   scripts/dt-check.sh [variant ...]
#
# The dtschema tools go to build/dtschema, installed there with pip;
# nothing is installed system wide.
#
# Always come through this script for anything that runs make in
# build/: it sets what build.sh sets. A bare "make" there leaves a "+"
# in the kernel release name, and the build no longer matches the
# staged modules.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
OUT=${OUT:-$TOP/build}
LIB=$OUT/dtschema
BIN=$OUT/dtschema-bin
export LOCALVERSION=

[ -f "$SRC/Makefile" ] || { echo "no kernel source in $SRC, run scripts/prepare-tree.sh first" >&2; exit 1; }
[ -f "$OUT/.config" ] || { echo "nothing configured in $OUT, run scripts/build.sh first" >&2; exit 1; }

if [ ! -x "$LIB/bin/dt-validate" ]; then
	echo "installing dtschema into $LIB"
	python3 -m pip install -q --target "$LIB" dtschema
fi
mkdir -p "$BIN"
for tool in "$LIB"/bin/*; do
	[ -x "$tool" ] || continue
	printf '#!/bin/sh\nPYTHONPATH=%s exec python3 %s "$@"\n' "$LIB" "$tool" >"$BIN/$(basename "$tool")"
	chmod +x "$BIN/$(basename "$tool")"
done

status=0
for variant in ${@:-tyc4a tyc4a-ser tyc4a-kvm tyc4a-kvm-ser}; do
	echo "== rk3566-$variant"
	# The warnings of the board that are known: see README.md. The exit
	# status of make is not a verdict here, the schema does not know the
	# LED triggers of the power supply class.
	PATH="$BIN:$PATH" make -C "$SRC" O="$OUT" ARCH=arm64 -j"$(nproc)" CHECK_DTBS=y W=1 \
		"rockchip/rk3566-$variant.dtb" 2>&1 |
		grep -E "rk3566-$variant\.dtb:|^  '" | cut -c1-200 || true
done
release=$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelrelease)
[ "$release" = "$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelversion)-tyc4a" ] ||
	{ echo "kernel release is $release: something ran make here without LOCALVERSION=; run scripts/build.sh" >&2; exit 1; }
