#!/bin/bash
# Collect what goes to the device in out/<kernel release>/:
# the kernel, the DTBs of the board and the overclock overlay, the
# modules, an initramfs add-on (deploy/initramfs/init) and the deploy
# scripts. The whole directory is also packed into one archive for the
# transfer.
#
#   scripts/stage.sh                    (re)install the modules and pack
#   SKIP_MODULES=1 scripts/stage.sh     only pack, keep the staged modules
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
OUT=${OUT:-$TOP/build}
JOBS=${JOBS:-8}
SKIP_MODULES=${SKIP_MODULES:-0}
export LOCALVERSION=
REL=${1:-$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelrelease)}
DTB=$OUT/arch/arm64/boot/dts/rockchip
STAGE=$TOP/out/$REL
VARIANTS="tyc4a tyc4a-ser tyc4a-kvm tyc4a-kvm-ser tyc4a-oc tyc4a-ser-oc"

[ -f "$OUT/arch/arm64/boot/Image" ] || { echo "no Image in $OUT, run scripts/build.sh first" >&2; exit 1; }
[ "$(cat "$OUT/include/config/kernel.release")" = "$REL" ] || {
	echo "the build in $OUT is $(cat "$OUT/include/config/kernel.release"), not $REL" >&2; exit 1; }

# The readable copies of the device trees in dts-7.3-linux/ have to be
# the ones that were built, or they are of no use to anyone.
for variant in tyc4a tyc4a-ser tyc4a-kvm tyc4a-kvm-ser; do
	cmp -s "$TOP/../dts-7.3-linux/rk3566-$variant.dts" "$SRC/arch/arm64/boot/dts/rockchip/rk3566-$variant.dts" ||
		{ echo "dts-7.3-linux/rk3566-$variant.dts differs from the one in linux/" >&2; exit 1; }
done
cmp -s "$TOP/../dts-7.3-linux/rk3566-tyc4a-overclock.dtso" "$SRC/arch/arm64/boot/dts/rockchip/rk3566-tyc4a-overclock.dtso" ||
	{ echo "dts-7.3-linux/rk3566-tyc4a-overclock.dtso differs from the one in linux/" >&2; exit 1; }

mkdir -p "$STAGE/dtb/rockchip/overlay" "$STAGE/lib/modules"

cp "$OUT/arch/arm64/boot/Image" "$STAGE/Image-$REL"
for variant in $VARIANTS; do
	cp "$DTB/rk3566-$variant.dtb" "$STAGE/dtb/rockchip/"
done
cp "$DTB/rk3566-tyc4a-overclock.dtbo" "$STAGE/dtb/rockchip/overlay/"
cp "$SRC"/arch/arm64/boot/dts/rockchip/rk3566-tyc4a*.dts \
   "$SRC/arch/arm64/boot/dts/rockchip/rk3566-tyc4a-overclock.dtso" "$STAGE/dtb/rockchip/"
cp "$OUT/.config" "$STAGE/config-$REL"

if [ "$SKIP_MODULES" != 1 ]; then
	# INSTALL_MOD_STRIP drops what little symbol information is left,
	# the modules are not for debugging.
	rm -rf "$STAGE/lib"
	make -s -C "$SRC" O="$OUT" ARCH=arm64 -j"$JOBS" modules_install \
		INSTALL_MOD_PATH="$STAGE" INSTALL_MOD_STRIP=1 \
		INSTALL_MOD_PROGNAME=depmod 2>/dev/null || true
	# modules_install leaves links to the build tree behind
	rm -f "$STAGE/lib/modules/$REL/build" "$STAGE/lib/modules/$REL/source"
fi
depmod -b "$STAGE" "$REL"

# The deploy scripts, and the init of the initramfs as an archive of its
# own: install-kernel.sh appends it to the initramfs the board has.
rm -rf "$STAGE/addon" "$STAGE/initrd"
cp -a "$TOP/deploy/." "$STAGE/"
mkdir -p "$STAGE/addon"
cp "$TOP/deploy/initramfs/init" "$STAGE/addon/init"
chmod 755 "$STAGE/addon/init"
(cd "$STAGE/addon" && echo init | cpio -o -H newc --owner=+0:+0 2>/dev/null | gzip -9) >"$STAGE/init-addon-$REL.cpio.gz"
rm -rf "$STAGE/addon" "$STAGE/initramfs"
echo "$REL" >"$STAGE/VERSION"

# xz and not zstd: the system on the board has no zstd.
tar -C "$STAGE" -c --sort=name --owner=root:0 --group=root:0 \
	"Image-$REL" "config-$REL" "init-addon-$REL.cpio.gz" dtb lib VERSION \
	$(cd "$TOP/deploy" && ls | grep -v '^initramfs$') |
	xz -T0 -6 -q >"$TOP/out/tyc4a-kernel-$REL.tar.xz"

echo "staged in $STAGE: $(du -sh "$STAGE" | cut -f1), $(find "$STAGE/lib/modules" -name '*.ko' | wc -l) modules"
ls -la "$TOP/out/tyc4a-kernel-$REL.tar.xz" | awk '{print $5, $9}'
