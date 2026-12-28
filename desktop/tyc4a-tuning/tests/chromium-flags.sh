#!/bin/sh
# Without the board: does the Chromium snippet of the package add
# --enable-features=PreferV4L2VideoAcceleration exactly when a stateless
# decoder of the mainline kernel is there and the switch is on?
#
#   tests/chromium-flags.sh
#
# The snippet reads /sys/class/video4linux and /etc/default/tyc4a-tuning;
# both are redirected to scratch copies here. Everything else the snippet
# does (dev-shm, cache) is left as it is; the cache directory it creates
# goes under XDG_RUNTIME_DIR, which is set to the scratch directory.
set -eu
cd "$(dirname "$0")/.."
PKG=pkg
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

# the snippet, pointed at the scratch tree
sed -e "s#/sys/class/video4linux/#$W/video/#" \
	-e "s#/etc/default/tyc4a-tuning#$W/default#" \
	"$PKG/etc/chromium.d/zz-tyc4a-perf" >"$W/snippet"
mkdir -p "$W/video"

run() { # run <switch> -> prints the flags
	(
		cd "$W"
		CHROMIUM_FLAGS="--from-debian"
		export XDG_RUNTIME_DIR="$W"
		. "$W/snippet"
		case "$CHROMIUM_FLAGS" in
		*PreferV4L2VideoAcceleration*) echo hwdec ;;
		*) echo no-hwdec ;;
		esac
		case "$CHROMIUM_FLAGS" in
		*--from-debian*--use-angle=gles*--disk-cache-dir=*) echo "other flags kept" ;;
		*) echo "OTHER FLAGS LOST: $CHROMIUM_FLAGS" ;;
		esac
	)
}

check() { # check <what> <switch> <expected>
	printf '%s' "$2" >"$W/default"
	got=$(run | tr '\n' ' ')
	[ "$got" = "$3 " ] && echo "ok   $1: $2 -> $got" ||
		{ echo "FAIL $1: $2 -> got '$got', expected '$3'"; exit 1; }
}

# a USB webcam (uvcvideo), and nothing else
mkdir -p "$W/video/video3/device"
ln -s "$W/uvcvideo" "$W/video/video3/device/driver"
check "webcam only, switch on" "TYC4A_CHROMIUM_HWDEC=on" "no-hwdec other flags kept"

mkdir -p "$W/video/video1/device"
ln -s "$W/hantro-vpu" "$W/video/video1/device/driver"
check "Hantro decoder, switch on" "TYC4A_CHROMIUM_HWDEC=on" "hwdec other flags kept"
check "Hantro decoder, switch off" "TYC4A_CHROMIUM_HWDEC=off" "no-hwdec other flags kept"
check "Hantro decoder, empty file (default off)" "# nothing" "no-hwdec other flags kept"

rm "$W/video/video1/device/driver"
ln -s "$W/rockchip-vdec" "$W/video/video1/device/driver"
check "rkvdec decoder, switch on" "TYC4A_CHROMIUM_HWDEC=on" "hwdec other flags kept"

rm "$W/video/video1/device/driver"
ln -s "$W/rk_hantro" "$W/video/video1/device/driver"
check "a vendor driver of that name, switch on" "TYC4A_CHROMIUM_HWDEC=on" "no-hwdec other flags kept"

# no video device at all: the glob stays as it is
rm -rf "$W/video"/*
check "no video device, switch on" "TYC4A_CHROMIUM_HWDEC=on" "no-hwdec other flags kept"
echo "passed"
