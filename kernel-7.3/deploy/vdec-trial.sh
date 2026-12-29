#!/bin/bash
# The video decoder of the SoC (vdpu346: H.264 and H.265) on the board, by
# a device tree overlay. The kernel on the board stays the one it is: the
# patches of the decoder (patches/0007...0011) change nothing but the
# device tree and one module file, and the Image is the same file. While
# the system runs, the three device tree nodes come in as an overlay, and
# the decoder driver comes from the module of the patched build.
#
# On the build host, in the tree of the repository:
#   scripts/make-vdec-overlay.sh <tree of the board.dtb>   builds and checks
#   deploy/vdec-trial.sh --pack <tree of the board.dtb>     out/vdec-overlay/trial.tar.gz
# then, as root on the board, from the unpacked trial:
#   ./vdec-trial.sh --check      only looks
#   ./vdec-trial.sh --apply      the overlay, then the decoder module: until the next start
#   ./vdec-trial.sh --measure    v4l2slh265dec, and the rate of the h265 clips
#   ./vdec-trial.sh --stop       the decoder module out (the nodes stay until a start)
#   ./vdec-trial.sh --install    for good: a service that does it at every start.
#                                On the board since 2026-12-30 00:19; at the first start with
#                                it the service was done in one second (the journal of the
#                                board says so). That night the board could not be reached on
#                                port 22 for 13 minutes after the start, ping yes: not this
#                                service, the cause was not found (reports/vdec-overlay-20261229/).
#   ./vdec-trial.sh --remove     what --install did, back
#
# Nothing here writes to the boot partition or installs a kernel: the
# service puts a module in /lib/modules/<release>/extra/, the overlay in
# /lib/firmware/tyc4a/, the decoder module in place of the one there (the
# old one is kept), and a unit in /etc/systemd/system/.
#
# THE OVERLAY IS NOT TAKEN BACK ON A RUNNING SYSTEM, only by a start of
# the board. Trying it oopsed the kernel on 2026-12-30 (reports/
# vdec-overlay-20261229/), so dt-apply.ko cannot be unloaded any more.
#
# What can go wrong: the decoder driver was new on this board. It has run
# on it since 2026-12-29 (rates, checksums against the software decoder,
# 12000 frames in one go); the kernel log stayed clean. Should a probe
# ever hang the kernel, the board has to be switched off by hand, and it
# starts as it always did: whether the service fails or not, the boot
# goes on.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
NODES="sram@fdcc0000 video-codec@fdf80100 iommu@fdf80800"
DECODER=/proc/device-tree/video-codec@fdf80100
CLIPS=/home/z/Videos/tyc4a-test
UP=/usr/local/sbin/tyc4a-vdec-up
UNIT=/etc/systemd/system/tyc4a-vdec.service
OVERLAY=/lib/firmware/tyc4a/rk356x-vdec.dtbo

say() { echo "[vdec $(date +%T)] $*"; }
die() { echo "vdec-trial: $*" >&2; exit 1; }

used_sha() {	# sha256 of what the blob uses: the bytes after its strings block are free space and differ from boot to boot
	python3 -I - "$1" <<'EOF'
import hashlib, struct, sys
b = open(sys.argv[1], 'rb').read()
h = struct.unpack('>10I', b[:40])
assert h[0] == 0xd00dfeed, 'not a device tree blob'
print(hashlib.sha256(b[:h[3] + h[8]]).hexdigest())	# up to off_dt_strings + size_dt_strings
EOF
}

# Where the two symbols the overlay names have to point on this board
# (make-vdec-overlay.sh checks the overlay against the tree of the board).
want_symbol() {
	case $1 in
	cru) echo /clock-controller@fdd20000 ;;
	power) echo /power-management@fdd90000/power-controller ;;
	esac
}

for_module() {	# for_module <file.ko>: is it for the kernel that runs?
	local vm
	vm=$(modinfo -F vermagic "$1") || die "no modinfo for $1"
	case "$vm" in "$(uname -r) "*) ;; *) die "$1 is for '$vm': this board runs $(uname -r)" ;; esac
}

installed_decoder_module() {	# where the kernel package keeps its decoder module
	find "/lib/modules/$(uname -r)" -name rockchip-vdec.ko ! -path '*/extra/*' | head -n 1
}

check() {
	[ "$(id -u)" = 0 ] || die "run as root"
	local f s
	for f in dt-apply.ko rockchip-vdec.ko board.sha256 decrate.py; do
		[ -f "$HERE/$f" ] || die "$f is not next to this script (unpack the whole trial.tar.gz)"
	done
	for_module "$HERE/dt-apply.ko"
	for_module "$HERE/rockchip-vdec.ko"
	modinfo "$HERE/rockchip-vdec.ko" | grep -q '^alias: *of:N\*T\*Crockchip,rk3568-vdec$' ||
		die "rockchip-vdec.ko next to this script does not know rockchip,rk3568-vdec"
	for s in cru power; do
		[ "$(tr -d '\0' <"/proc/device-tree/__symbols__/$s" 2>/dev/null || true)" = "$(want_symbol $s)" ] ||
			die "the device tree of this board has no symbol $s where the overlay expects it"
	done
	# The whole file is not the same from boot to boot (free space at its
	# end, see make-vdec-overlay.sh): compared is what the blob uses.
	local have want
	have=$(used_sha /sys/firmware/fdt); want=$(cat "$HERE/board.sha256")
	if [ "$have" = "$want" ]; then
		say "the device tree is the one the overlay was checked against (${have:0:16}...)"
	else
		say "NOTE: the device tree is not the one the overlay was checked against ($(stat -c %s /sys/firmware/fdt) bytes, ${have:0:16}...); the symbols it needs are in place"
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
	[ -f "$UNIT" ] && echo "  service tyc4a-vdec: $(systemctl is-enabled tyc4a-vdec.service 2>/dev/null || true), $(systemctl is-active tyc4a-vdec.service 2>/dev/null || true) on this boot"
	return 0
}

case "${1:-}" in
--check)
	check
	show
	;;
--apply)
	check
	if [ -e "$DECODER" ]; then die "the decoder is in the device tree already"; fi
	if lsmod | grep -q '^dt_apply '; then
		die "dt-apply is loaded and the decoder is not in the tree: the overlay is not applied on this boot. A start of the board clears this"
	fi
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
	dmesg | tail -n 12 | sed 's/^/  /'
	show
	;;
--measure)
	[ -e "$DECODER" ] || die "the decoder is not in the device tree (run --apply)"
	lsmod | grep -q '^rockchip_vdec ' || die "the decoder module is not loaded (run --apply)"
	say "v4l2slh265dec:"
	gst-inspect-1.0 v4l2slh265dec 2>&1 | sed -n '1,6p' | sed 's/^/  /'
	for clip in h265-1080p30 h265-1080p60 h264-1080p60; do
		[ -f "$CLIPS/$clip.mp4" ] || { say "no clip $CLIPS/$clip.mp4"; continue; }
		# The short clips run out in the settle time of decrate.py at 400
		# frames/s; what it prints for them is a burst, not a rate.
		say "$clip, clock off:"
		python3 "$HERE/decrate.py" "$CLIPS/$clip.mp4" "fakesink sync=false" 4 2>&1 | tail -n 4 | sed 's/^/  /'
	done
	say "the last lines of the kernel log:"
	dmesg | tail -n 8 | sed 's/^/  /'
	;;
--stop)
	[ "$(id -u)" = 0 ] || die "run as root"
	if lsmod | grep -q '^rockchip_vdec '; then
		rmmod rockchip_vdec || die "rockchip_vdec did not unload: something is using it"
		say "decoder module out"
	fi
	for n in $NODES; do [ -e "/proc/device-tree/$n" ] && say "$n stays until the board is started again"; done
	;;
--install)
	# For good, at every start of the board. What is replaced is kept.
	check
	for f in vdec-up.sh tyc4a-vdec.service; do
		[ -f "$HERE/$f" ] || die "$f is not next to this script (unpack the whole trial.tar.gz)"
	done
	rel=$(uname -r)
	old=$(installed_decoder_module)
	keep=/root/tyc4a-before-vdec-$(date +%Y%m%d-%H%M)
	mkdir -p "$keep"
	[ -z "$old" ] || cp -p "$old" "$keep/"
	[ -f "$UNIT" ] && cp -p "$UNIT" "$keep/"
	{
		echo "Kept before the decoder went in (vdec-trial.sh --install), $(date '+%Y-%m-%d %H:%M')."
		[ -n "$old" ] && echo "rockchip-vdec.ko was $old; back: install -m 644 $keep/rockchip-vdec.ko $old && depmod -a $rel"
		[ -f "$keep/tyc4a-vdec.service" ] && echo "tyc4a-vdec.service was there before"
	} >"$keep/README"
	install -D -m 644 "$HERE/dt-apply.ko" "/lib/modules/$rel/extra/dt-apply.ko"
	install -D -m 644 "$HERE/rk356x-vdec.dtbo" "$OVERLAY"
	install -m 644 "$HERE/rockchip-vdec.ko" "${old:-/lib/modules/$rel/extra/rockchip-vdec.ko}"
	depmod -a "$rel"
	install -D -m 755 "$HERE/vdec-up.sh" "$UP"
	install -m 644 "$HERE/tyc4a-vdec.service" "$UNIT"
	systemctl daemon-reload
	systemctl enable tyc4a-vdec.service >/dev/null 2>&1
	say "installed; kept: $keep"
	if [ -e "$DECODER" ]; then
		say "the decoder is up on this boot already: the service takes over at the next start"
	else
		say "starting the service now"
		systemctl start tyc4a-vdec.service || true
		journalctl -u tyc4a-vdec.service --no-pager -n 6 -o cat | sed 's/^/  /'
	fi
	show
	;;
--remove)
	[ "$(id -u)" = 0 ] || die "run as root"
	rel=$(uname -r)
	systemctl disable tyc4a-vdec.service >/dev/null 2>&1 || true
	rm -f "$UNIT" "$UP" "$OVERLAY" "/lib/modules/$rel/extra/dt-apply.ko" "/lib/modules/$rel/extra/rockchip-vdec.ko"
	old=$(installed_decoder_module)
	for d in $(ls -d /root/tyc4a-before-vdec-* 2>/dev/null | sort | tail -r 1); do
		if [ -n "$old" ] && [ -f "$d/rockchip-vdec.ko" ] && ! cmp -s "$d/rockchip-vdec.ko" "$old"; then
			install -m 644 "$d/rockchip-vdec.ko" "$old"
			say "decoder module back to what it was before ($d)"
			break
		fi
	done
	depmod -a "$rel"
	systemctl daemon-reload
	say "removed: the service, the overlay, dt-apply.ko; the decoder module is the one that was there"
	say "what is up on this boot stays until the board is started again"
	;;
--pack)
	# The build host. The staged kernel (out/<release>) supplies the
	# decoder module of the patched tree; out/vdec-overlay the rest.
	BOARD=${2:?--pack needs the tree of the board, the file make-vdec-overlay.sh was given}
	TOP=$(cd "$HERE/.." && pwd)
	OVERLAY_DIR=$TOP/out/vdec-overlay
	[ -f "$BOARD" ] || die "no $BOARD"
	for f in rk356x-vdec.dtbo dt-apply.ko board.sha256; do [ -f "$OVERLAY_DIR/$f" ] || die "no $OVERLAY_DIR/$f: run scripts/make-vdec-overlay.sh first"; done
	STAGE=$(for d in "$TOP"/out/*/; do if [ -f "$d/VERSION" ]; then echo "$d"; fi; done | sort -V | tail -1)
	DECMOD=$(find "$STAGE/lib/modules" -name rockchip-vdec.ko | head -n 1)
	[ -n "$DECMOD" ] || die "no rockchip-vdec.ko in $STAGE: run scripts/build.sh stage first"
	modinfo "$DECMOD" | grep -q '^alias: *of:N\*T\*Crockchip,rk3568-vdec$' ||
		die "$DECMOD does not know rockchip,rk3568-vdec: the staged kernel was built without patches/0008"
	[ "$(modinfo -F vermagic "$DECMOD")" = "$(modinfo -F vermagic "$OVERLAY_DIR/dt-apply.ko")" ] ||
		die "the decoder module and dt-apply.ko are not for the same kernel"
	WORK=$(mktemp -d /tmp/tyc4a-vdec-pack-XXXXXX)
	trap 'rm -rf "$WORK"' EXIT
	cp "$HERE/vdec-trial.sh" "$HERE/vdec-up.sh" "$HERE/tyc4a-vdec.service" "$TOP/../tools/video/decrate.py" \
		"$OVERLAY_DIR/rk356x-vdec.dtbo" "$OVERLAY_DIR/dt-apply.ko" "$DECMOD" "$WORK/"
	cp "$OVERLAY_DIR/board.sha256" "$WORK/"
	tar -czf "$OVERLAY_DIR/trial.tar.gz" -C "$WORK" vdec-trial.sh vdec-up.sh tyc4a-vdec.service decrate.py \
		rk356x-vdec.dtbo dt-apply.ko rockchip-vdec.ko board.sha256
	echo "trial.tar.gz: $OVERLAY_DIR/trial.tar.gz ($(stat -c %s "$OVERLAY_DIR/trial.tar.gz") bytes)"
	echo "  for Linux $(modinfo -F vermagic "$DECMOD"), device tree $BOARD"
	echo "  sha256 $(sha256sum "$OVERLAY_DIR/trial.tar.gz" | cut -d" " -f1)"
	echo "to the board: scp $OVERLAY_DIR/trial.tar.gz root@<board>:/root/"
	echo "on the board: mkdir /root/tyc4a-vdec-trial && tar -xzf /root/trial.tar.gz -C /root/tyc4a-vdec-trial"
	;;
*)
	sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2
	exit 1
	;;
esac
