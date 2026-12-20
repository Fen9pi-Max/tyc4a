#!/bin/bash
# Regenerate configs/config-7.3.7-tyc4a from its two layers:
#
#   configs/config-7.3.0-rc6-edge-z96a   the kernel config of the Sunniwell
#                                        Z96A image, Armbian edge for 7.3
#   configs/tyc4a-7.3.fragment           what the TYC4A needs on top of it
#
#   scripts/make-config.sh               needs the source tree in linux/
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
SRC=$TOP/linux

[ -f "$SRC/Makefile" ] || { echo "no kernel source in $SRC, run scripts/prepare-tree.sh first" >&2; exit 1; }

WORK=$(mktemp -d "$TOP/.prepare-XXXXXX")
trap 'rm -rf "$WORK"' EXIT

"$SRC/scripts/kconfig/merge_config.sh" -m -O "$WORK" \
	"$TOP/configs/config-7.3.0-rc6-edge-z96a" "$TOP/configs/tyc4a-7.3.fragment" >/dev/null
make -s -C "$SRC" O="$WORK" ARCH=arm64 olddefconfig
cp "$WORK/.config" "$TOP/configs/config-7.3.7-tyc4a"

echo "wrote configs/config-7.3.7-tyc4a"
for opt in MFD_BQ257XX CHARGER_BQ257XX REGULATOR_BQ257XX FUEL_GAUGE_BQ257XX BATTERY_CW2015 \
	   PHY_ROCKCHIP_NANENG_COMBO_PHY PHY_ROCKCHIP_NANENG_EDP PSTORE_RAM PSTORE_CONSOLE \
	   LOCALVERSION DEBUG_INFO; do
	line=$(grep -E "^(CONFIG_$opt=|# CONFIG_$opt is not set)" "$TOP/configs/config-7.3.7-tyc4a" | head -1 || true)
	printf '  %s\n' "$line"
done
