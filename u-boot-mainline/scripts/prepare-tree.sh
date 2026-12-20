#!/bin/bash
# Rebuild the source trees src/u-boot and src/atf of this directory from
# public sources and the patches of this directory:
#
#   1. mainline U-Boot v2026.07, commit ece349ade297 (sha256 checked)
#   2. mainline TF-A v2.14, commit 1d5aa939bc8d (sha256 checked)
#   3. patches/*.patch   the TYC4A work on top of U-Boot
#
# Each source ends in a git tree with one commit per step, so it can be
# stepped through and reverted commit by commit. scripts/build.sh then
# builds from it.
#
#   scripts/prepare-tree.sh
#
# Nothing is downloaded. Put the two source archives in src/ first:
#
#   https://github.com/u-boot/u-boot/archive/ece349ade2973e220f524ce59e59711cc919263f.tar.gz
#     as src/u-boot-v2026.07.tar.gz
#   https://github.com/ARM-software/arm-trusted-firmware/archive/1d5aa939bc8d3d892e2ed9945fa50e36a1a924cc.tar.gz
#     as src/arm-trusted-firmware-v2.14.tar.gz
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/src

UBOOT_SHA=c51a3c160ee8a7f4304e52498ecfe327789c9464a3681b5c5bd3c72b1f18a079
UBOOT_DIR=u-boot-ece349ade2973e220f524ce59e59711cc919263f
ATF_SHA=b02fed86d856a98d6a3c431da6ead33893032b6a8968706ffc2e1e0c31861da6
ATF_DIR=arm-trusted-firmware-1d5aa939bc8d3d892e2ed9945fa50e36a1a924cc

[ -e "$SRC/u-boot" ] && { echo "$SRC/u-boot already exists, move it away to rebuild" >&2; exit 1; }
[ -e "$SRC/atf" ] && { echo "$SRC/atf already exists, move it away to rebuild" >&2; exit 1; }
[ -s "$SRC/u-boot-v2026.07.tar.gz" ] || { echo "source archive not found: $SRC/u-boot-v2026.07.tar.gz" >&2; exit 1; }
[ -s "$SRC/arm-trusted-firmware-v2.14.tar.gz" ] || { echo "source archive not found: $SRC/arm-trusted-firmware-v2.14.tar.gz" >&2; exit 1; }
git config user.name >/dev/null || { echo "git needs user.name and user.email to commit" >&2; exit 1; }

echo "$UBOOT_SHA  $SRC/u-boot-v2026.07.tar.gz" | sha256sum -c - >/dev/null ||
	{ echo "sha256 of u-boot-v2026.07.tar.gz is not the recorded one" >&2; exit 1; }
echo "$ATF_SHA  $SRC/arm-trusted-firmware-v2.14.tar.gz" | sha256sum -c - >/dev/null ||
	{ echo "sha256 of arm-trusted-firmware-v2.14.tar.gz is not the recorded one" >&2; exit 1; }

WORK=$(mktemp -d "$SRC/.prepare-XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# unpack <archive> <dir>: into $WORK, make a git tree with one commit
unpack() {
	tar -xzf "$SRC/$1" -C "$WORK"
	git -C "$WORK/$2" init -q
	git -C "$WORK/$2" config core.autocrlf false
	git -C "$WORK/$2" add -A -f
}

echo "unpacking U-Boot v2026.07"
unpack u-boot-v2026.07.tar.gz "$UBOOT_DIR"
GIT_AUTHOR_DATE="2026-07-06T17:50:43-0600" git -C "$WORK/$UBOOT_DIR" commit -q -m "U-Boot v2026.07

Source: https://github.com/u-boot/u-boot.git
Commit: ece349ade2973e220f524ce59e59711cc919263f (tag v2026.07)"
if ls "$TOP"/patches/*.patch >/dev/null 2>&1; then
	git -C "$WORK/$UBOOT_DIR" am -q "$TOP"/patches/*.patch ||
		{ echo "the patches do not apply on top of v2026.07" >&2; exit 1; }
fi

echo "unpacking TF-A v2.14"
unpack arm-trusted-firmware-v2.14.tar.gz "$ATF_DIR"
GIT_AUTHOR_DATE="2025-11-24T14:21:09+0000" git -C "$WORK/$ATF_DIR" commit -q -m "TF-A v2.14

Source: https://github.com/ARM-software/arm-trusted-firmware.git
Commit: 1d5aa939bc8d3d892e2ed9945fa50e36a1a924cc (tag v2.14)"

mv "$WORK/$UBOOT_DIR" "$SRC/u-boot"
mv "$WORK/$ATF_DIR" "$SRC/atf"
echo "done:"
git -C "$SRC/u-boot" log --oneline | sed 's/^/  u-boot: /'
git -C "$SRC/atf" log --oneline | sed 's/^/  atf:    /'
