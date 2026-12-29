#!/bin/bash
# The video decoder of the SoC (vdpu346: H.264 and H.265) on the board, as
# a trial that writes nothing. The three device tree nodes of the decoder
# come in as an overlay while the system runs, and the decoder driver is
# loaded by hand from its module file. The kernel stays the one on the
# board: the patches of the decoder (patches/0007...0011) change nothing
# but the device tree and that one module, and the Image is the same file.
#
# On the build host, in the tree of the repository:
#   scripts/make-vdec-overlay.sh <tree of the board.dtb>   builds and checks
#   deploy/vdec-trial.sh --pack <tree of the board.dtb>     out/vdec-overlay/trial.tar.gz
# then, as root on the board:
#   mkdir /root/tyc4a-vdec-trial && tar -xzf trial.tar.gz -C /root/tyc4a-vdec-trial
#   /root/tyc4a-vdec-trial/vdec-trial.sh --check      only looks
#   /root/tyc4a-vdec-trial/vdec-trial.sh --apply      the overlay, then the decoder module
#   /root/tyc4a-vdec-trial/vdec-trial.sh --measure    v4l2slh265dec, and the rate of the h265 clips
#   /root/tyc4a-vdec-trial/vdec-trial.sh --takeback   module out, overlay out: as before
#
# How this gets back: --takeback, or a reboot (the overlay lives in
# memory). Nothing is written outside /root/tyc4a-vdec-trial, the boot
# partition is not touched, and no module is installed: both are loaded
# from their files.
#
# What can go wrong: the decoder driver is new on this board. If its probe
# hangs the kernel, the board has to be switched off by hand; after that
# it starts as it always did, nothing of this survives a boot. Reports:
# reports/vdec-overlay-20261229/.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
NODES="sram@fdcc0000 video-codec@fdf80100 iommu@fdf80800"
CLIPS=/home/z/Videos/tyc4a-test

say() { echo "[vdec $(date +%T)] $*"; }
die() { echo "vdec-trial: $*" >&2; exit 1; }

# Where the two symbols the overlay names have to point on this board
# (make-vdec-overlay.sh checks the overlay against the tree of the board).
want_symbol() {
	case $1 in
	cru) echo /clock-controller@fdd20000 ;;
	power) echo /power-management@fdd90000/power-controller ;;
	esac
}

check() {
	[ "$(id -u)" = 0 ] || die "run as root"
	local f vm s
	for f in dt-apply.ko rockchip-vdec.ko board.sha256 decrate.py; do
		[ -f "$HERE/$f" ] || die "$f is not next to this script (unpack the whole trial.tar.gz)"
	done
	for f in dt-apply.ko rockchip-vdec.ko; do
		vm=$(modinfo -F vermagic "$HERE/$f")
		case "$vm" in "$(uname -r) "*) ;; *) die "$f is for '$vm': this board runs $(uname -r)" ;; esac
	done
	for s in cru power; do
		[ "$(tr -d '\0' <"/proc/device-tree/__symbols__/$s" 2>/dev/null || true)" = "$(want_symbol $s)" ] ||
			die "the device tree of this board has no symbol $s where the overlay expects it"
	done
	local have want
	have=$(sha256sum /sys/firmware/fdt | cut -d" " -f1); want=$(cut -d" " -f1 "$HERE/board.sha256")
	if [ "$have" = "$want" ]; then
		say "the device tree is the one the overlay was checked against (${have:0:16}...)"
	else
		say "NOTE: the device tree is not byte for byte the one the overlay was checked against ($(stat -c %s /sys/firmware/fdt) bytes, ${have:0:16}...); the symbols it needs are in place"
	fi
	say "Linux $(uname -r), up $(cut -d. -f1 /proc/uptime) s"
}

show() {	# what is there now
	local n v
	for n in $NODES; do
		[ -e "/proc/device-tree/$n" ] && echo "  node $n: there" || echo "  node $n: not there"
	done
	for n in fdcc0000.sram fdf80100.video-codec fdf80800.iommu; do
		if [ -e "/sys/bus/platform/devices/$n" ]; then
			echo "  device $n: $(basename "$(readlink "/sys/bus/platform/devices/$n/driver" 2>/dev/null || echo unbound)")"
		fi
	done
	lsmod | awk '$1 ~ /^(rockchip_vdec|dt_apply|hantro)$/ { print "  module " $1 }'
	ls /dev/video* 2>/dev/null | while read -r v; do echo "  $v: $(cat "/sys/class/video4linux/$(basename "$v")/name" 2>/dev/null)"; done
	gst-inspect-1.0 v4l2slh265dec >/dev/null 2>&1 && echo "  v4l2slh265dec: there" || echo "  v4l2slh265dec: not there"
	grep -i rkvdec /sys/kernel/debug/clk/clk_summary 2>/dev/null | awk '{print "  clock " $1 " " $2}' || true
}

case "${1:-}" in
--check)
	check
	show
	;;
--apply)
	check
	for n in $NODES; do [ -e "/proc/device-tree/$n" ] && die "/proc/device-tree/$n is there already"; done
	if lsmod | grep -q '^rockchip_vdec '; then
		die "a rockchip_vdec module is loaded already (the installed one): modprobe -r rockchip-vdec first"
	fi
	say "applying the overlay"
	insmod "$HERE/dt-apply.ko" dtbo="$HERE/rk356x-vdec.dtbo" || { dmesg | tail -n 8 >&2; die "the overlay was not applied"; }
	for n in $NODES; do [ -e "/proc/device-tree/$n" ] || die "/proc/device-tree/$n is not there after the overlay"; done
	say "$(dmesg | grep 'dt-apply:' | tail -n 1 | sed 's/^.*dt-apply: //')"
	sleep 2		# udev may load something for the new devices
	if lsmod | grep -q '^rockchip_vdec '; then die "the installed rockchip_vdec was loaded for the new device: not loading the new one on top"; fi
	say "loading the decoder module"
	insmod "$HERE/rockchip-vdec.ko" || { dmesg | tail -n 20 >&2; die "the decoder module was not loaded"; }
	dmesg | tail -n 14 | sed 's/^/  /'
	show
	;;
--measure)
	[ -e /proc/device-tree/video-codec@fdf80100 ] || die "the overlay is not applied (run --apply)"
	lsmod | grep -q '^rockchip_vdec ' || die "the decoder module is not loaded (run --apply)"
	say "v4l2slh265dec:"
	gst-inspect-1.0 v4l2slh265dec 2>&1 | sed -n '1,8p; /Element Architecture/,+2p' | sed 's/^/  /'
	for clip in h265-1080p30 h265-1080p60 h264-1080p60; do
		[ -f "$CLIPS/$clip.mp4" ] || { say "no clip $CLIPS/$clip.mp4"; continue; }
		say "$clip, clock off:"
		python3 "$HERE/decrate.py" "$CLIPS/$clip.mp4" "fakesink sync=false" 4 2>&1 | tail -n 6 | sed 's/^/  /'
	done
	say "the last lines of the kernel log:"
	dmesg | tail -n 15 | sed 's/^/  /'
	;;
--takeback)
	[ "$(id -u)" = 0 ] || die "run as root"
	if lsmod | grep -q '^rockchip_vdec '; then
		rmmod rockchip_vdec || die "rockchip_vdec did not unload: something is using it"
		say "decoder module out"
	fi
	if lsmod | grep -q '^dt_apply '; then
		rmmod dt_apply
		say "$(dmesg | grep 'dt-apply:' | tail -n 1 | sed 's/^.*dt-apply: //')"
	fi
	for n in $NODES; do
		[ -e "/proc/device-tree/$n" ] && say "NOTE: $n is still there: a driver is bound to it. A reboot takes the overlay back"
	done
	show
	;;
--pack)
	# The build host. The staged kernel (out/<release>) supplies the
	# decoder module of the patched tree; out/vdec-overlay the rest.
	BOARD=${2:?--pack needs the tree of the board, the file make-vdec-overlay.sh was given}
	TOP=$(cd "$HERE/.." && pwd)
	OVERLAY=$TOP/out/vdec-overlay
	[ -f "$BOARD" ] || die "no $BOARD"
	for f in rk356x-vdec.dtbo dt-apply.ko; do [ -f "$OVERLAY/$f" ] || die "no $OVERLAY/$f: run scripts/make-vdec-overlay.sh first"; done
	[ -s "$TOP/out/vdec-overlay/board.sha256" ] || die "no $TOP/out/vdec-overlay/board.sha256: run scripts/make-vdec-overlay.sh first"
	STAGE=$(for d in "$TOP"/out/*/; do if [ -f "$d/VERSION" ]; then echo "$d"; fi; done | sort -V | tail -1)
	DECMOD=$(find "$STAGE/lib/modules" -name rockchip-vdec.ko | head -n 1)
	[ -n "$DECMOD" ] || die "no rockchip-vdec.ko in $STAGE: run scripts/build.sh stage first"
	modinfo "$DECMOD" | grep -q '^alias: *of:N\*T\*Crockchip,rk3568-vdec$' ||
		die "$DECMOD does not know rockchip,rk3568-vdec: the staged kernel was built without patches/0008"
	[ "$(modinfo -F vermagic "$DECMOD")" = "$(modinfo -F vermagic "$OVERLAY/dt-apply.ko")" ] ||
		die "the decoder module and dt-apply.ko are not for the same kernel"
	WORK=$(mktemp -d /tmp/tyc4a-vdec-pack-XXXXXX)
	trap 'rm -rf "$WORK"' EXIT
	cp "$HERE/vdec-trial.sh" "$TOP/../tools/video/decrate.py" "$OVERLAY/rk356x-vdec.dtbo" "$OVERLAY/dt-apply.ko" "$DECMOD" "$WORK/"
	cp "$TOP/out/vdec-overlay/board.sha256" "$WORK/"
	tar -czf "$OVERLAY/trial.tar.gz" -C "$WORK" vdec-trial.sh decrate.py rk356x-vdec.dtbo dt-apply.ko rockchip-vdec.ko board.sha256
	echo "trial.tar.gz: $OVERLAY/trial.tar.gz ($(stat -c %s "$OVERLAY/trial.tar.gz") bytes)"
	echo "  for Linux $(modinfo -F vermagic "$DECMOD"), device tree ${BOARD}"
	echo "  sha256 $(sha256sum "$OVERLAY/trial.tar.gz" | cut -d" " -f1)"
	echo "to the board: scp $OVERLAY/trial.tar.gz root@<board>:/root/"
	echo "on the board: mkdir /root/tyc4a-vdec-trial && tar -xzf /root/trial.tar.gz -C /root/tyc4a-vdec-trial"
	;;
*)
	sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2
	exit 1
	;;
esac
