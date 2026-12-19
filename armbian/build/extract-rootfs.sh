#!/bin/bash
# Extract the base root filesystem tarball that build-sd.sh and
# build-desktop-img.sh take as <rootfs-tarball>.
#
#   extract-rootfs.sh <Armbian-rock-5b.img> [<out.tar.gz>]
#
# The tarball is the root partition of the official Armbian 26.8.3 Rock 5B
# image (Trixie minimal), packed as is. That image was chosen as the base of
# the TYC4A system because it is aarch64 on a Rockchip SoC. Feed it the
# uncompressed .img; the .img.xz from armbian.com has to be decompressed
# first.
#
# Read only on the image: the partition is mounted read-only.
set -euo pipefail

IMG=${1:-}
OUT=${2:-$(dirname "$1" | sed 's|/[^/]*$||')/armbian-rootfs.tar.gz}

[ -s "$IMG" ] || { echo "usage: $0 <Armbian-rock-5b.img> [<out.tar.gz>]" >&2; exit 2; }
# an .xz passed by mistake: xz files start with the bytes FD 37 7A 58 5A
[ "$(head -c 5 "$IMG" | od -An -tx1 | tr -d ' \n')" = "fd377a585a" ] && {
	echo "that file is still xz compressed, decompress it first: unxz -k $IMG" >&2; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
for tool in losetup mount tar; do
	command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done
[ -e "$OUT" ] && { echo "$OUT already exists, move it away" >&2; exit 1; }

LOOP=$(losetup --find --show --read-only --partscan "$IMG")
[ -b "${LOOP}p1" ] || { losetup -d "$LOOP"; echo "no partition 1 on $IMG" >&2; exit 1; }
M=$(mktemp -d)
trap 'umount "$M" 2>/dev/null; rmdir "$M" 2>/dev/null; losetup -d "$LOOP" 2>/dev/null' EXIT
mount -o ro,noload "${LOOP}p1" "$M"

echo "packing the root partition of $IMG"
tar -C "$M" --numeric-owner --xattrs -czf "$OUT" .
sync
echo "DONE: $OUT ($(du -h "$OUT" | cut -f1), $(tar tzf "$OUT" | wc -l) entries)"
