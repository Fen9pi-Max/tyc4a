#!/bin/bash
# Collect what goes to the device in out/<kernel release>/:
# the kernel, the four board DTBs, the modules and the install scripts.
# The whole directory is also packed into one archive for the transfer.
#
#   scripts/stage.sh                    (re)install the modules and pack
#   SKIP_MODULES=1 scripts/stage.sh     only pack, keep the staged modules
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux
OUT=${OUT:-$TOP/build}
JOBS=${JOBS:-4}
SKIP_MODULES=${SKIP_MODULES:-0}
# Same release name as the build: without this "kernelrelease" reports a
# trailing "+" because the tree is not on an official "v6.x" tag.
export LOCALVERSION=
REL=${1:-$(make -s -C "$SRC" O="$OUT" ARCH=arm64 kernelrelease)}
DTB=$OUT/arch/arm64/boot/dts/rockchip
STAGE=$TOP/out/$REL
SCRIPTS="install-kernel.sh make-rescue-sd.sh check-kernel.sh kexec-boot.sh usbdisk-gadget.sh tyc4a-rtw88.conf 6x-trial-guard.sh tyc4a-6x-trial.service"

[ -f "$OUT/arch/arm64/boot/Image" ] || { echo "no Image in $OUT, run scripts/build.sh first" >&2; exit 1; }
[ "$(cat "$OUT/include/config/kernel.release")" = "$REL" ] || {
	echo "the build in $OUT is $(cat "$OUT/include/config/kernel.release"), not $REL" >&2; exit 1; }

mkdir -p "$STAGE/lib/modules" "$STAGE/dtb"

cp "$OUT/arch/arm64/boot/Image" "$STAGE/Image-$REL"
for variant in tyc4a tyc4a-ser tyc4a-kvm tyc4a-kvm-ser; do
	cp "$DTB/rk3566-$variant.dtb" "$STAGE/dtb/"
done

if [ "$SKIP_MODULES" != 1 ]; then
	# INSTALL_MOD_STRIP drops the debug info, the modules are not for
	# debugging. Stripping takes a moment each, so install in parallel.
	rm -rf "$STAGE/lib"
	make -s -C "$SRC" O="$OUT" ARCH=arm64 -j"$JOBS" modules_install \
		INSTALL_MOD_PATH="$STAGE" INSTALL_MOD_STRIP=1 \
		INSTALL_MOD_PROGNAME=depmod 2>/dev/null || true
	# modules_install leaves links to the build tree behind
	rm -f "$STAGE/lib/modules/$REL/build" "$STAGE/lib/modules/$REL/source"
fi
depmod -b "$STAGE" "$REL"

for script in $SCRIPTS; do
	cp "$TOP/deploy/$script" "$STAGE/"
	case "$script" in *.sh) chmod +x "$STAGE/$script" ;; esac
done
echo "$REL" > "$STAGE/VERSION"

# xz and not zstd: the Armbian image on the board has no zstd.
tar -C "$STAGE" -c --sort=name --owner=root:0 --group=root:0 \
	"Image-$REL" dtb lib VERSION $SCRIPTS |
	xz -T0 -6 -q > "$TOP/out/tyc4a-kernel-$REL.tar.xz"

echo "staged in $STAGE: $(du -sh "$STAGE" | cut -f1), $(find "$STAGE/lib/modules" -name '*.ko' | wc -l) modules"
ls -la "$TOP/out/tyc4a-kernel-$REL.tar.xz" | awk '{print $5, $9}'
