#!/bin/bash
# Rebuild the kernel source tree linux/ of this directory:
#
#   1. the public unifreq tree linux-5.10.y-rk35xx at commit 6c6e1238
#      (Linux 5.10.160; the archive's sha256 is checked)
#   2. patches/0001-tyc4a-board-port.patch    the whole TYC4A board port
#
# Each step ends in one git commit. scripts/build.sh then builds from it.
#
#   scripts/prepare-tree.sh [path/to/<archive>.tar.gz]
#
# Without an argument the archive is looked up in src/ under the name below.
# Nothing is downloaded; take the archive from the URL in the comment.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
SHA1=6c6e1238ebb1f17a0daebc5d4f16ba4cae7ef5e4
# https://github.com/unifreq/linux-5.10.y-rk35xx/archive/$SHA1.tar.gz
# sha256 of that archive as downloaded on 2026-12-19
SHA256=08a1bade346c89c85b8768d0af1365c3c6e38243b3c64aa77ac624ab2854510c
TARBALL=${1:-$TOP/src/unifreq-linux-5.10.y-rk35xx-$SHA1.tar.gz}
PATCH=$TOP/patches/0001-tyc4a-board-port.patch

[ -e "$SRC" ] && { echo "$SRC already exists, move it away to rebuild" >&2; exit 1; }
[ -s "$TARBALL" ] || { echo "baseline archive not found: $TARBALL" >&2
	echo "download it from https://github.com/unifreq/linux-5.10.y-rk35xx/archive/$SHA1.tar.gz" >&2; exit 1; }
[ -s "$PATCH" ] || { echo "patch not found: $PATCH" >&2; exit 1; }
git config user.name >/dev/null || { echo "git needs user.name and user.email to commit" >&2; exit 1; }

got=$(sha256sum "$TARBALL" | cut -d' ' -f1)
[ "$got" = "$SHA256" ] || [ "${SKIP_SHA:-0}" = 1 ] || {
	echo "sha256 of $TARBALL is not the one this port was made against" >&2
	echo "  expected $SHA256" >&2; echo "  got      $got" >&2
	echo "set SKIP_SHA=1 to go on anyway" >&2; exit 1; }

WORK=$(mktemp -d "$TOP/.prepare-XXXXXX")
trap 'rm -rf "$WORK"' EXIT
echo "unpacking $TARBALL"
tar -xzf "$TARBALL" -C "$WORK"
[ "$(ls "$WORK" | wc -l)" = 1 ] || { echo "the archive does not have exactly one top-level directory" >&2; exit 1; }
TREE=$WORK/$(ls "$WORK")
git -C "$TREE" init -q

commit() { git -C "$TREE" add -A && git -C "$TREE" commit -q -m "$1"; }

echo "1/2 unifreq linux-5.10.y-rk35xx 5.10.160"
commit "unifreq linux-5.10.y-rk35xx $SHA1 (Linux 5.10.160)"

echo "2/2 TYC4A board port"
git -C "$TREE" apply --index --whitespace=nowarn "$PATCH" ||
	{ echo "the board port patch does not apply to this source" >&2; exit 1; }
commit "TYC4A board port on Linux 5.10.160 (unifreq rk35xx)"

mv "$TREE" "$SRC"
echo "done: $SRC"
git -C "$SRC" log --oneline | sed 's/^/  /'
