#!/bin/bash
# Build the KDE Plasma 6 desktop image for the TYC4A from source.
#
#   ./build-desktop.sh --loader <loader.bin> --fit <fit.itb> [options] [<out.img>]
#
# Gets by itself, each file only once, into cache/:
#   the public kernel baseline, the input method data and the font (GitHub)
# Builds:
#   the 5.10.160 kernel with the board port        kernel-5.10/
#   the root filesystem tarball from the Armbian image supplied with --image
#   the image                                     armbian/build/build-desktop-img.sh
#
# You have to supply the boot chain with --loader and --fit. It is the one the
# device ships with, and it is not built from source and not distributed here:
# see u-boot/BOOT-ASSETS.md for where it comes from.
#
# Options:
#   --image FILE|URL   official Armbian Rock 5B image, .img or .img.xz.
#                      Verified: Armbian 26.8.3 Trixie minimal,
#                      sha256 29d4ced236a979bb0f56ea40f3ae4e8723aedd4faa4ee29209c308fc3f909ce5 (the .img.xz)
#   --tarball FILE     use a root filesystem tarball that already exists
#   --assets DIR       directory holding rime-ice.tar.gz and maple-nf-cn.zip
#   --skip-kernel      reuse what kernel-5.10/out/ already holds
#   --dtb ser|base     ser (default): console on the SD card pads, as the device runs now;
#                      base: keeps the SD card slot
#   --size MIB         image size, default 8192
#   JOBS=N             parallel compiler processes for the kernel, default 3
set -euo pipefail

TOP=$(cd "$(dirname "$0")" && pwd)
CACHE=${CACHE:-$TOP/cache}
JOBS=${JOBS:-3}
SIZE=8192
DTB_VARIANT=ser
SKIP_KERNEL=0
IMAGE=; TARBALL=; ASSETS=; LOADER=; FIT=; OUT=

BASELINE_SHA=6c6e1238ebb1f17a0daebc5d4f16ba4cae7ef5e4
BASELINE_URL="https://github.com/unifreq/linux-5.10.y-rk35xx/archive/$BASELINE_SHA.tar.gz"
RIME_URL="https://github.com/iDvel/rime-ice/archive/refs/heads/main.tar.gz"
FONT_URL="https://github.com/subframe7536/maple-font/releases/download/v7.9/MapleMono-NF-CN.zip"

usage() { sed -n '/^# /p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
	case "$1" in
		--loader) LOADER=$2; shift 2;;
		--fit) FIT=$2; shift 2;;
		--image) IMAGE=$2; shift 2;;
		--tarball) TARBALL=$2; shift 2;;
		--assets) ASSETS=$2; shift 2;;
		--skip-kernel) SKIP_KERNEL=1; shift;;
		--dtb) DTB_VARIANT=$2; shift 2;;
		--size) SIZE=$2; shift 2;;
		-h|--help) usage 0;;
		-*) echo "unknown option: $1" >&2; usage 2;;
		*) OUT=$1; shift;;
	esac
done

# fetch <url> <file>: download once, into place only when complete
fetch() {
	local url=$1 file=$2
	[ -s "$file" ] && return 0
	mkdir -p "$(dirname "$file")"
	echo "downloading $url"
	curl -fL --retry 3 -o "$file.part" "$url" && mv "$file.part" "$file"
}

echo "== 0. inputs =="
[ "$(id -u)" = 0 ] || { echo "run as root: the image is assembled through loop devices and a chroot" >&2; exit 1; }
[ "$(uname -m)" = aarch64 ] || { echo "needs an arm64 host: the desktop packages are installed in a native chroot" >&2; exit 1; }
[ -n "$LOADER" ] && [ -n "$FIT" ] || { echo "--loader and --fit are required" >&2; usage 2; }
[ -s "$LOADER" ] || { echo "loader not found: $LOADER" >&2; exit 1; }
[ -s "$FIT" ] || { echo "FIT not found: $FIT" >&2; exit 1; }
case "$DTB_VARIANT" in ser) DTBNAME=rk3566-tyc4a-ser.dtb;; base) DTBNAME=rk3566-tyc4a.dtb;; *) echo "--dtb must be ser or base" >&2; exit 2;; esac
OUT=${OUT:-$TOP/out/tyc4a-desktop-$(date +%Y%m%d).img}
mkdir -p "$TOP/out" "$CACHE"
[ -e "$OUT" ] && { echo "$OUT already exists, move it away" >&2; exit 1; }

echo "== 1. kernel =="
K=$TOP/kernel-5.10
if [ "$SKIP_KERNEL" != 1 ]; then
	# the commits prepare-tree.sh makes are local only; give git an identity if it has none
	if ! git config user.name >/dev/null; then
		export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0=tyc4a-build \
			GIT_CONFIG_KEY_1=user.email GIT_CONFIG_VALUE_1=tyc4a-build@localhost
	fi
	fetch "$BASELINE_URL" "$K/src/unifreq-linux-5.10.y-rk35xx-$BASELINE_SHA.tar.gz"
	[ -d "$K/linux" ] || (cd "$K" && scripts/prepare-tree.sh)
	(cd "$K" && JOBS=$JOBS scripts/build.sh stage)
fi
REL=$(cat "$K/out/$(ls "$K/out" | sort -V | tail -1)/VERSION" 2>/dev/null) || {
	echo "no staged kernel in $K/out, run without --skip-kernel" >&2; exit 1; }
STAGE=$K/out/$REL
KIMAGE=$STAGE/Image-$REL
KDTB=$STAGE/dtb/$DTBNAME
KMODS=$STAGE/modules/lib/modules
echo "kernel $REL: $(du -h "$KIMAGE" | cut -f1), $(find "$KMODS" -name '*.ko' | wc -l) modules, dtb $DTBNAME"

echo "== 2. root filesystem =="
if [ -z "$TARBALL" ]; then
	[ -n "$IMAGE" ] || { echo "give --image <Armbian Rock 5B image> or --tarball <rootfs.tar.gz>" >&2; exit 2; }
	case "$IMAGE" in
	http://*|https://*) IMGFILE=$CACHE/$(basename "${IMAGE%%\?*}"); fetch "$IMAGE" "$IMGFILE";;
	*) IMGFILE=$(readlink -f "$IMAGE");;
	esac
	[ -s "$IMGFILE" ] || { echo "image not found: $IMGFILE" >&2; exit 1; }
	case "$IMGFILE" in
	*.xz) IMG=${IMGFILE%.xz}; [ -s "$IMG" ] || xz -dc "$IMGFILE" >"$IMG";;
	*) IMG=$IMGFILE;;
	esac
	TARBALL=$CACHE/$(basename "$IMG" .img)-rootfs.tar.gz
	[ -s "$TARBALL" ] || "$TOP/armbian/build/extract-rootfs.sh" "$IMG" "$TARBALL"
fi
[ -s "$TARBALL" ] || { echo "root filesystem tarball not found: $TARBALL" >&2; exit 1; }

echo "== 3. input method and font =="
if [ -z "$ASSETS" ]; then
	ASSETS=$CACHE/assets
	fetch "$RIME_URL" "$ASSETS/rime-ice.tar.gz"
	fetch "$FONT_URL" "$ASSETS/maple-nf-cn.zip"
fi
for f in rime-ice.tar.gz maple-nf-cn.zip; do
	[ -s "$ASSETS/$f" ] || { echo "missing in the assets directory: $ASSETS/$f" >&2; exit 1; }
done

echo "== 4. image =="
"$TOP/armbian/build/build-desktop-img.sh" "$OUT" "$SIZE" "$LOADER" "$FIT" \
	"$KIMAGE" "$KDTB" "$TARBALL" "$KMODS" "$ASSETS"

echo "== 5. what is in the image (read-only) =="
LOOP=$(losetup --find --show --read-only --partscan "$OUT")
M=$(mktemp -d)
trap 'umount "$M" 2>/dev/null; rmdir "$M" 2>/dev/null; losetup -d "$LOOP" 2>/dev/null' EXIT
mount -o ro "${LOOP}p1" "$M"
sfdisk -d "$OUT" | grep -E '^/|last-lba' | sed 's/^/  /'
echo "  boot partition:"
ls "$M" "$M/extlinux" | sed 's/^/    /'
grep -E '^(default|label|linux|fdt|append)' "$M/extlinux/extlinux.conf" | cut -c1-160 | sed 's/^/    /'
echo "  kernel in the image: $(cmp -s "$M/Image" "$KIMAGE" && echo "same file as the one just built" || echo DIFFERENT)"
echo "  dtb in the image:    $(cmp -s "$M/rk3566-tyc4a.dtb" "$KDTB" && echo "same file as $DTBNAME" || echo DIFFERENT)"
umount "$M"
mkdir -p "$M"
mount -o ro,noload "${LOOP}p2" "$M"
echo "  root partition: $(ls "$M/lib/modules" | tr '\n' ' ')modules; $(ls "$M/lib/modules/$REL" | wc -l) entries in $REL"
[ -L "$M/etc/systemd/system/display-manager.service" ] && echo "  display manager: $(readlink "$M/etc/systemd/system/display-manager.service")"
echo "  desktop packages: $(dpkg-query --admindir="$M/var/lib/dpkg" -W -f='${Package} ${Version}\n' kde-plasma-desktop sddm plasma-pa chromium fcitx5-rime 2>/dev/null | tr '\n' ';')"
echo "  user: $(chroot "$M" getent passwd tyc4a 2>/dev/null | cut -d: -f1,3,7)"
echo "  default password for root and for that user is tyc4a123: change both on the first login"
umount "$M"; rmdir "$M"; losetup -d "$LOOP"; trap - EXIT
echo "DONE: $OUT ($(du -h "$OUT" | cut -f1))"
echo "flash: rkdeveloptool db <maskrom loader> && rkdeveloptool wl 0 $OUT && rkdeveloptool reset"
