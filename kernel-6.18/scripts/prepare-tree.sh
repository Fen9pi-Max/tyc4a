#!/bin/bash
# Rebuild the kernel source tree linux/ of this directory from its layers:
#
#   1. the kernel.org tarball linux-6.18.65.tar.xz (sha256 checked)
#   2. baseline/0001-armbian-rockchip64-6.18.patch   what the Armbian patch set adds
#   3. patches/*.patch                               the commits of the TYC4A port
#
# Each layer ends in one commit, or one commit per patch, so the tree can be
# stepped through and reverted commit by commit like the tree the port was
# developed on. scripts/build.sh then builds from it.
#
#   scripts/prepare-tree.sh [path/to/linux-6.18.65.tar.xz]
#
# Without an argument the tarball is looked up in src/. Nothing is downloaded.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
VER=6.18.65
# from the kernel.org sha256sums.asc
SHA=c92606f956f09dc50b5a0e2af9e86763fce27ada1647de97f8d1ac8cfc95801d
TARBALL=${1:-$TOP/src/linux-$VER.tar.xz}
BASELINE=$TOP/baseline/0001-armbian-rockchip64-6.18.patch

[ -e "$SRC" ] && { echo "$SRC already exists, move it away to rebuild" >&2; exit 1; }
[ -s "$TARBALL" ] || { echo "kernel tarball not found: $TARBALL" >&2; exit 1; }
[ -s "$BASELINE" ] || { echo "baseline patch not found: $BASELINE" >&2; exit 1; }
git config user.name >/dev/null || { echo "git needs user.name and user.email to commit" >&2; exit 1; }

echo "$SHA  $TARBALL" | sha256sum -c - >/dev/null ||
	{ echo "sha256 of $TARBALL is not the kernel.org one" >&2; exit 1; }

WORK=$(mktemp -d "$TOP/.prepare-XXXXXX")
trap 'rm -rf "$WORK"' EXIT
TREE=$WORK/linux-$VER

echo "unpacking $TARBALL"
tar -xJf "$TARBALL" -C "$WORK"
git -C "$TREE" init -q

commit() { git -C "$TREE" add -A && git -C "$TREE" commit -q -m "$1"; }

echo "1/3 vanilla source"
commit "Linux $VER (vanilla, sha256 verified against kernel.org)"

echo "2/3 Armbian patch set"
git -C "$TREE" apply --index --whitespace=nowarn "$BASELINE" ||
	{ echo "the baseline patch does not apply to this source" >&2; exit 1; }
commit "Apply Armbian rockchip64-6.18 patchset (217 patches, extra board DTS and overlays)"

echo "3/3 TYC4A port"
git -C "$TREE" am -q "$TOP"/patches/*.patch ||
	{ echo "the port patches do not apply on top of the baseline" >&2; exit 1; }

mv "$TREE" "$SRC"
echo "done: $SRC"
git -C "$SRC" log --oneline | sed 's/^/  /'
