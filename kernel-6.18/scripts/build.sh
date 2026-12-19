#!/bin/bash
# Build the 6.18 kernel for the TYC4A from this tree.
#
# The tree in linux/ is kernel.org 6.18.65 with the Armbian rockchip64-6.18
# patch set and the TYC4A port on top, each step kept as a git commit there.
#
#   JOBS=4 scripts/build.sh          build Image, all DTBs and modules
#   JOBS=4 scripts/build.sh stage    build, then collect the installable
#                                    files in out/<kernel release>/
#
# Memory is the limit on small build hosts: JOBS=4 peaks around 1.6 GB.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
OUT=${OUT:-$TOP/build}
JOBS=${JOBS:-4}
CONFIG=$TOP/configs/config-6.18.65-tyc4a

# Keep the build inside a memory budget when systemd is available, so that
# an out of memory situation only kills the compiler and not other work.
run_in_scope() {
	if command -v systemd-run >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
		systemd-run --scope --quiet --unit="tyc4a-kbuild-$$" \
			-p MemoryHigh=3G -p MemoryMax=4G -- nice -n 5 "$@"
	else
		nice -n 5 "$@"
	fi
}

mkdir -p "$OUT"

# Always start from the stored configuration, it is the source of truth.
cp "$CONFIG" "$OUT/.config"

# The release name has to be exactly "<version>-tyc4a": the module
# directory depends on it. Without this the build appends a "+" because
# the tree is not on an official "v6.x" tag.
export LOCALVERSION=

make -C "$SRC" O="$OUT" ARCH=arm64 olddefconfig >/dev/null
run_in_scope make -C "$SRC" O="$OUT" ARCH=arm64 -j"$JOBS" Image dtbs modules

[ "${1:-}" = stage ] || exit 0

REL=$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelrelease)
echo "kernel release: $REL"
exec "$TOP/scripts/stage.sh" "$REL"
