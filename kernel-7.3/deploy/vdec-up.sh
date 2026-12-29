#!/bin/bash
# Bring the video decoder of the SoC (vdpu346: H.264 and H.265) up: the
# three device tree nodes by an overlay, then the driver. Run by
# tyc4a-vdec.service at every start of the board, because the overlay lives
# in memory: nothing of it is on the boot partition. Installed as
# /usr/local/sbin/tyc4a-vdec-up by vdec-trial.sh --install, which is where
# the trial this came from is described.
#
# A failure here is a board without the H.265 decoder, as it was before:
# the boot goes on. What it says goes to the journal.
set -u

REL=$(uname -r)
APPLY=/lib/modules/$REL/extra/dt-apply.ko
DECODER=/proc/device-tree/video-codec@fdf80100

if [ -e "$DECODER" ]; then
	echo "the device tree of this boot has the decoder already: nothing to do"
	exit 0
fi

vm=$(modinfo -F vermagic "$APPLY" 2>&1) || { echo "no dt-apply.ko for this kernel ($vm): $APPLY"; exit 1; }
case "$vm" in
"$REL "*) ;;
*) echo "$APPLY is for '$vm', this is Linux $REL: not applying"; exit 1 ;;
esac
[ -f "$OVERLAY" ] || { echo "no overlay at $OVERLAY"; exit 1; }   # OVERLAY is set by the unit
if lsmod | grep -q '^dt_apply '; then
	echo "dt-apply is loaded and the decoder is not in the tree: the overlay was not applied on this boot. Nothing to be done until the board is started again"
	exit 1
fi

insmod "$APPLY" dtbo="$OVERLAY" || {
	echo "the overlay was not applied: $(dmesg | grep -E 'dt-apply:|OF: overlay' | tail -n 2 | sed 's/^\[[^]]*\] //' | tr '\n' ' ')"
	exit 1
}
# The driver: the module in place has to know rockchip,rk3568-vdec, which
# the one of a kernel built without patches/0008 does not.
if modinfo rockchip-vdec 2>/dev/null | grep -q '^alias: *of:N\*T\*Crockchip,rk3568-vdec$'; then
	modprobe rockchip-vdec 2>&1 || echo "the decoder module did not load: $(dmesg | tail -n 2 | sed 's/^\[[^]]*\] //' | tr '\n' ' ')"
else
	echo "the rockchip-vdec.ko in place does not know rockchip,rk3568-vdec: the decoder gets no driver"
fi
if lsmod | grep -q '^rockchip_vdec '; then
	echo "decoder up: $(for v in /sys/class/video4linux/video*; do [ "$(cat "$v/name" 2>/dev/null)" = rkvdec ] && printf '%s ' "$(basename "$v")"; done)"
fi
