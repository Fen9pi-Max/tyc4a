#!/bin/bash
# Rebuild the kernel source tree linux/ of this directory from its layers:
#
#   1. the source archive of yjun123/linux at commit f08fe8e48f83: upstream
#      Linux 7.3.7 plus the Sunniwell Z96A Type-C work (RK3568 eDP and its
#      PHY, ES7202 ADC, SC8886S charger and fuel gauge, Z96A device tree)
#   2. patches/*.patch               the commits of the TYC4A port
#
# Each layer ends in commits, so the tree can be stepped through and
# reverted commit by commit. scripts/build.sh then builds from it.
#
#   scripts/prepare-tree.sh [path/to/yjun123-linux-f08fe8e4….tar.gz]
#
# Without an argument the archive is looked up in src/. Nothing is
# downloaded. To get the archive:
#
#   https://github.com/yjun123/linux/archive/f08fe8e48f83797085d44bae4c80682e846181b4.tar.gz
#
# Its content is checked twice: by sha256, and by comparing the git tree
# object of the unpacked files with the one of that commit (8ce12107…),
# so a repacked archive that holds the same files is accepted too.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
COMMIT=f08fe8e48f83797085d44bae4c80682e846181b4
TREE_SHA=8ce1210760167b60b2219863aa54eecb4e932bf1
SHA=4fa1704f6d7242eb16da0ecb78aff94ef68d22fd5b8238f46de7d899f2459c63
TARBALL=${1:-$TOP/src/yjun123-linux-$COMMIT.tar.gz}

[ -e "$SRC" ] && { echo "$SRC already exists, move it away to rebuild" >&2; exit 1; }
[ -s "$TARBALL" ] || { echo "source archive not found: $TARBALL" >&2; exit 1; }
# The identity is read here, where the script is started from: the tree
# it makes is a repository of its own and would have none.
GIT_NAME=$(git config user.name) || { echo "git needs user.name and user.email to commit" >&2; exit 1; }
GIT_EMAIL=$(git config user.email) || { echo "git needs user.name and user.email to commit" >&2; exit 1; }

if echo "$SHA  $TARBALL" | sha256sum -c - >/dev/null 2>&1; then
	echo "sha256 of the archive matches"
else
	echo "sha256 of the archive differs from the recorded one; checking its content instead" >&2
fi

WORK=$(mktemp -d "$TOP/.prepare-XXXXXX")
trap 'rm -rf "$WORK"' EXIT
TREE=$WORK/linux-$COMMIT

echo "unpacking $TARBALL"
tar -xzf "$TARBALL" -C "$WORK"
[ -d "$TREE" ] || { echo "the archive does not contain linux-$COMMIT" >&2; exit 1; }
git -C "$TREE" init -q
git -C "$TREE" config user.name "$GIT_NAME"
git -C "$TREE" config user.email "$GIT_EMAIL"
git -C "$TREE" config core.autocrlf false
git -C "$TREE" config core.fileMode true

# -f: the kernel source ships .gitignore files, and a few tracked files
# match them. Without -f those would be left out of the index.
echo "checking the content against commit $COMMIT"
git -C "$TREE" add -A -f
GOT=$(git -C "$TREE" write-tree)
[ "$GOT" = "$TREE_SHA" ] ||
	{ echo "unpacked tree is $GOT, expected $TREE_SHA" >&2; exit 1; }
echo "tree object matches: $TREE_SHA"

# One commit that carries the upstream identity, so that "git log" in the
# tree says where the code comes from.
GIT_AUTHOR_NAME="Jun Yan" GIT_AUTHOR_EMAIL="jerrysteve1101@gmail.com" \
GIT_AUTHOR_DATE="2026-10-08T00:00:00+0000" \
	git -C "$TREE" commit -q -m "Linux 7.3.7 with the Sunniwell Z96A Type-C work

Source: https://github.com/yjun123/linux.git
Branch: add_sunniwell_z96a_typec_sc8886s_v7.3.y
Commit: $COMMIT (tree $TREE_SHA)
That is upstream v7.3.7 (c75c928bb4af) plus 30 files: RK3568 eDP and its
PHY, ES7202 ADC, SC8886S charger and fuel gauge, Z96A device tree and
bindings."

if ls "$TOP"/patches/*.patch >/dev/null 2>&1; then
	echo "applying the TYC4A port"
	git -C "$TREE" am -q "$TOP"/patches/*.patch ||
		{ echo "the port patches do not apply on top of the baseline" >&2; exit 1; }
fi

mv "$TREE" "$SRC"
echo "done: $SRC"
git -C "$SRC" log --oneline | sed 's/^/  /'
