#!/bin/bash
# Build the XFCE desktop image for the TYC4A on the mainline kernel from
# source, in one go: Linux 7.3, U-Boot 2026.07 with TF-A 2.14, the XFCE
# desktop and the desktop tuning package. This is the counterpart of the
# Sunniwell Z96A image, for the TYC4A.
#
#   ./build-mainline.sh --loader <loader.bin> [options] [<out.img>]
#
# Gets by itself, each file only once, into cache/ and the src/
# directories: the public kernel, U-Boot and TF-A sources, the input
# method data and the font.
# Builds:
#   the 7.3 kernel with the board port        kernel-7.3/
#   the FIT: U-Boot, bl31, device tree        u-boot-mainline/
#   the desktop tuning package                desktop/tyc4a-tuning/
#   the root filesystem tarball               armbian/build/extract-rootfs.sh
#   the image                                 armbian/build/build-mainline-img.sh
#
# You have to supply the first stage loader with --loader. It is the
# stock MiniLoader of the device (LBA 0x40 up to 0x4000), it is not built
# here and not distributed: see u-boot/BOOT-ASSETS.md.
#
# Options:
#   --image FILE|URL   official Armbian Rock 5B image, .img or .img.xz
#                      Verified: Armbian 26.8.3 Trixie minimal,
#                      sha256 29d4ced236a979bb0f56ea40f3ae4e8723aedd4faa4ee29209c308fc3f909ce5 (the .img.xz)
#   --tarball FILE     use a root filesystem tarball that already exists
#   --fit FILE         use this FIT instead of the one built here. The
#                      stock FIT of the device is the known-good one;
#                      the one built here has not been tried on a device
#   --assets DIR       directory holding rime-ice.tar.gz and maple-nf-cn.zip
#   --skip-kernel      reuse what kernel-7.3/out/ already holds
#   --skip-u-boot      reuse u-boot-mainline/out/u-boot.itb
#   --variant NAME     tyc4a (default), tyc4a-ser, tyc4a-kvm, tyc4a-kvm-ser,
#                      tyc4a-oc, tyc4a-ser-oc
#   --size MIB         image size, default 8192
#   JOBS=N             parallel compiler processes, default 8
set -euo pipefail

TOP=$(cd "$(dirname "$0")" && pwd)
CACHE=${CACHE:-$TOP/cache}
JOBS=${JOBS:-8}
SIZE=8192
VARIANT=tyc4a
SKIP_KERNEL=0
SKIP_UBOOT=0
IMAGE=; TARBALL=; ASSETS=; LOADER=; FIT=; OUT=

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
		--skip-u-boot) SKIP_UBOOT=1; shift;;
		--variant) VARIANT=$2; shift 2;;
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

# git in the source trees makes commits: give it an identity if it has none
if ! git config user.name >/dev/null; then
	export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0=tyc4a-build \
		GIT_CONFIG_KEY_1=user.email GIT_CONFIG_VALUE_1=tyc4a-build@localhost
fi

echo "== 0. inputs =="
[ "$(id -u)" = 0 ] || { echo "run as root: the image is assembled through loop devices and a chroot" >&2; exit 1; }
[ "$(uname -m)" = aarch64 ] || { echo "needs an arm64 host: the desktop packages are installed in a native chroot" >&2; exit 1; }
[ -n "$LOADER" ] || { echo "--loader is required" >&2; usage 2; }
[ -s "$LOADER" ] || { echo "loader not found: $LOADER" >&2; exit 1; }
[ "$(stat -c %s "$LOADER")" -le $(( (16384 - 64) * 512 )) ] || { echo "the loader is longer than the room from LBA 0x40 to 0x4000" >&2; exit 1; }
case " tyc4a tyc4a-ser tyc4a-kvm tyc4a-kvm-ser tyc4a-oc tyc4a-ser-oc " in
	*" $VARIANT "*) ;; *) echo "--variant must be a tyc4a device tree variant" >&2; exit 2 ;; esac
file -b "$(command -v busybox)" | grep -q 'statically linked' || {
	echo "needs a static busybox for the initramfs (the package busybox-static)" >&2; exit 1; }
OUT=${OUT:-$TOP/out/tyc4a-mainline-xfce-$(date +%Y%m%d).img}
mkdir -p "$TOP/out" "$CACHE"
[ -e "$OUT" ] && { echo "$OUT already exists, move it away" >&2; exit 1; }

echo "== 1. kernel (Linux 7.3) =="
K=$TOP/kernel-7.3
if [ "$SKIP_KERNEL" != 1 ]; then
	[ -d "$K/linux" ] || (cd "$K" && scripts/prepare-tree.sh)
	(cd "$K" && JOBS=$JOBS scripts/build.sh stage)
fi
REL=$(for d in "$K"/out/*/; do [ -f "$d/VERSION" ] && basename "$d"; done | sort -V | tail -1)
STAGE=$K/out/$REL
[ -f "$STAGE/Image-$REL" ] && [ -d "$STAGE/lib/modules/$REL" ] && [ -s "$STAGE/VERSION" ] || {
	echo "no staged kernel in $K/out, run without --skip-kernel" >&2; exit 1; }
[ -f "$STAGE/init-addon-$REL.cpio.gz" ] && [ -f "$STAGE/check-kernel.sh" ] || {
	echo "the staged kernel $REL lacks the deploy files, re-run: (cd kernel-7.3 && SKIP_MODULES=1 scripts/stage.sh)" >&2; exit 1; }
(cd "$K" && REL=$REL scripts/make-initrd.sh)
echo "kernel $REL: $(du -h "$STAGE/Image-$REL" | cut -f1), $(find "$STAGE/lib/modules" -name '*.ko' | wc -l) modules, variant $VARIANT"

echo "== 2. boot loader FIT (U-Boot 2026.07, TF-A 2.14) =="
U=$TOP/u-boot-mainline
if [ -z "$FIT" ]; then
	if [ "$SKIP_UBOOT" != 1 ] || [ ! -s "$U/out/u-boot.itb" ]; then
		[ -d "$U/src/u-boot" ] || (cd "$U" && scripts/prepare-tree.sh)
		(cd "$U" && JOBS=$JOBS scripts/build.sh)
	fi
	FIT=$U/out/u-boot.itb
fi
[ -s "$FIT" ] || { echo "FIT not found: $FIT" >&2; exit 1; }
python3 -I "$U/scripts/fit-info.py" "$FIT" | sed 's/^/  /'

echo "== 3. desktop tuning package =="
T=$TOP/desktop/tyc4a-tuning
TUNING_DEB=$T/out/tyc4a-tuning_$(sed -n 's/^Version: *//p' "$T/pkg/DEBIAN/control")_all.deb
(cd "$T" && ./build.sh "$TUNING_DEB" >/dev/null)

echo "== 4. root filesystem =="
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

echo "== 5. input method data and font =="
if [ -z "$ASSETS" ]; then
	ASSETS=$CACHE/assets
	fetch "$RIME_URL" "$ASSETS/rime-ice.tar.gz"
	fetch "$FONT_URL" "$ASSETS/maple-nf-cn.zip"
fi
for f in rime-ice.tar.gz maple-nf-cn.zip; do
	[ -s "$ASSETS/$f" ] || { echo "missing in the assets directory: $ASSETS/$f" >&2; exit 1; }
done

echo "== 6. image =="
"$TOP/armbian/build/build-mainline-img.sh" "$OUT" "$SIZE" "$LOADER" "$FIT" "$STAGE" "$VARIANT" \
	"$TARBALL" "$TUNING_DEB" "$ASSETS"

echo "== 7. what is in the image (read-only) =="
LOOP=$(losetup --find --show --read-only --partscan "$OUT")
M=$(mktemp -d)
trap 'umount "$M" 2>/dev/null; rmdir "$M" 2>/dev/null; losetup -d "$LOOP" 2>/dev/null' EXIT
mount -o ro "${LOOP}p1" "$M"
sfdisk -d "$OUT" | grep -E '^/|last-lba' | sed 's/^/  /'
echo "  boot partition:"
ls "$M" "$M/extlinux" | sed 's/^/    /'
grep -E '^(default|label|linux|initrd|fdt|append)' "$M/extlinux/extlinux.conf" | cut -c1-170 | sed 's/^/    /'
echo "  kernel in the image:  $(cmp -s "$M/Image-$REL" "$STAGE/Image-$REL" && echo "same file as the one built" || echo DIFFERENT)"
echo "  initramfs in the image: $(gzip -dc "$M/initrd-$REL.gz" | cpio -t 2>/dev/null | grep -c .) entries in its two archives"
umount "$M"
# The loader at LBA 64 and the FIT at LBA 0x4000, read back and compared
# whole with what went in.
echo "  loader at LBA 64:       $(cmp -s <(dd if="$OUT" bs=512 skip=64 count=$(( $(stat -c %s "$LOADER") / 512 )) status=none) "$LOADER" && echo "same as $LOADER" || echo DIFFERENT)"
echo "  FIT at LBA 0x4000:      $(cmp -s <(dd if="$OUT" bs=512 skip=16384 count=$(( $(stat -c %s "$FIT") / 512 )) status=none) "$FIT" && echo "same as $FIT" || echo DIFFERENT)"
mount -o ro "${LOOP}p1" "$M"
umount "$M"
mkdir -p "$M"
mount -o ro,noload "${LOOP}p2" "$M"
echo "  root partition: $(ls "$M/lib/modules" | tr '\n' ' ')modules; $(ls "$M/lib/modules/$REL" | wc -l) entries in $REL"
[ -L "$M/etc/systemd/system/display-manager.service" ] && echo "  display manager: $(readlink "$M/etc/systemd/system/display-manager.service")"
echo "  desktop packages: $(dpkg-query --admindir="$M/var/lib/dpkg" -W -f='${Package} ${Version}\n' xfce4 lightdm chromium tyc4a-tuning 2>/dev/null | tr '\n' ';')"
echo "  user: $(chroot "$M" getent passwd tyc4a 2>/dev/null | cut -d: -f1,3,7)"
echo "  default password for root and for that user is tyc4a123: change both on the first login"
umount "$M"; rmdir "$M"; losetup -d "$LOOP"; trap - EXIT
echo "DONE: $OUT ($(du -h "$OUT" | cut -f1))"
echo "flash: rkdeveloptool db <maskrom loader> && rkdeveloptool wl 0 $OUT && rkdeveloptool reset"
echo "this writes the whole eMMC, the FIT at LBA 0x4000 included. Nothing of it has been tried on a device."
