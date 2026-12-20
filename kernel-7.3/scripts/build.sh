#!/bin/bash
# Build the 7.3 kernel for the TYC4A from this tree.
#
# The tree in linux/ is Linux 7.3.7 with the Sunniwell Z96A Type-C work
# and the TYC4A port on top, each step kept as a git commit there. The
# configuration is configs/config-7.3.7-tyc4a, made by make-config.sh.
#
#   JOBS=8 scripts/build.sh          build Image, the DTBs and the modules
#   JOBS=8 scripts/build.sh stage    build, then collect the installable
#                                    files in out/<kernel release>/
#
# The build is out of tree, in build/, so linux/ stays as the patches
# leave it. JOBS=8 without debug information stays around 3 GB of memory.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
OUT=${OUT:-$TOP/build}
JOBS=${JOBS:-8}
CONFIG=$TOP/configs/config-7.3.7-tyc4a

# Keep the build inside a memory budget when systemd is available, so that
# an out of memory situation only kills the compiler and not other work.
run_in_scope() {
	if command -v systemd-run >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
		systemd-run --scope --quiet --unit="tyc4a-k73-build-$$" \
			-p MemoryHigh=3G -p MemoryMax=5G -- nice -n 5 "$@"
	else
		nice -n 5 "$@"
	fi
}

[ -f "$SRC/Makefile" ] || { echo "no kernel source in $SRC, run scripts/prepare-tree.sh first" >&2; exit 1; }
[ -s "$CONFIG" ] || { echo "no kernel configuration: $CONFIG, run scripts/make-config.sh" >&2; exit 1; }

mkdir -p "$OUT"

# Always start from the stored configuration, it is the source of truth.
# (Copied only when it differs: touching .config makes kbuild rebuild
# everything.)
cmp -s "$CONFIG" "$OUT/.config" || cp "$CONFIG" "$OUT/.config"
# The release name has to be exactly "<version>-tyc4a": the module
# directory depends on it.
export LOCALVERSION=

make -C "$SRC" O="$OUT" ARCH=arm64 olddefconfig >/dev/null
# A "+" in the release name means make ran in $OUT without LOCALVERSION=
# (see dt-check.sh); then the modules would not fit the name either.
want=$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelversion)-tyc4a
got=$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelrelease)
[ "$got" = "$want" ] || { echo "kernel release is $got, not $want: run make in $OUT only through the scripts here" >&2; exit 1; }
run_in_scope make -C "$SRC" O="$OUT" ARCH=arm64 -j"$JOBS" Image dtbs modules

[ "${1:-}" = stage ] || exit 0

REL=$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelrelease)
echo "kernel release: $REL"
exec "$TOP/scripts/stage.sh" "$REL"
