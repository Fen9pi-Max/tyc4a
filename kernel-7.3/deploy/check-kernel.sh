#!/bin/sh
# Report the state of every function of the board under the running
# kernel, so that one bring-up round can be compared with the next.
# Read only: nothing is probed, rebound or written.
#
#   ./check-kernel.sh            print the report
#   ./check-kernel.sh --list     what has no driver, and what the kernel
#                                log complains about
ok=0
bad=0
warn=0

ok_row()   { ok=$((ok + 1));   printf '  ok    %-26s %s\n' "$1" "$2"; }
bad_row()  { bad=$((bad + 1));  printf '  FAIL  %-26s %s\n' "$1" "$2"; }
warn_row() { warn=$((warn + 1)); printf '  ??    %-26s %s\n' "$1" "$2"; }
head_()    { printf '\n== %s\n' "$1"; }

# exists <what> <path> [<detail shown when it exists>]
exists() {
	if [ -e "$2" ] || [ -L "$2" ]; then ok_row "$1" "$3"; else bad_row "$1" "$2 missing"; fi
}
# bound <what> <device directory>: a driver is bound to the device
bound() {
	if [ -e "$2/driver" ]; then ok_row "$1" "$(basename "$(readlink "$2/driver")")"
	else bad_row "$1" "no driver for $(basename "$2")"; fi
}
# reads <what> <file> <pattern>: ok when the content matches, otherwise ??
reads() {
	v=$(cat "$2" 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')
	[ -n "$v" ] || { bad_row "$1" "cannot read $2"; return; }
	case "$v" in
	$3) ok_row "$1" "$v" ;;
	*)  warn_row "$1" "$v" ;;
	esac
}
# has <what> <file> <substring>
has() {
	if [ -e "$2" ] && grep -q -- "$3" "$2" 2>/dev/null; then
		ok_row "$1" "$(grep -m1 -o -- "$3.*" "$2" | cut -c1-76)"
	else
		bad_row "$1" "$3 not found in $2"
	fi
}
# named <what> <pattern for input device names>
named() {
	for f in /sys/class/input/input*/name; do
		if grep -q -i -- "$2" "$f" 2>/dev/null; then ok_row "$1" "$(cat "$f")"; return; fi
	done
	bad_row "$1" "no such input device"
}
# leds <what> <pattern for class device names>
leds() {
	found=$(ls /sys/class/leds 2>/dev/null | grep -E -- "$2" | tr '\n' ' ')
	[ -n "$found" ] && ok_row "$1" "$found" || bad_row "$1" "no LED matching $2"
}
first() {
	for f in "$@"; do [ -e "$f" ] && { echo "$f"; return 0; }; done
	return 1
}
debugfs_mounted() { mountpoint -q /sys/kernel/debug 2>/dev/null; }

if [ "$1" = --list ]; then
	echo "== devices enabled in the device tree that have no driver"
	for d in /sys/bus/platform/devices/* /sys/bus/i2c/devices/* \
		 /sys/bus/sdio/devices/* /sys/bus/sdio/devices/*/* \
		 /sys/bus/serdev/devices/* /sys/bus/usb/devices/*; do
		[ -e "$d" ] || continue
		[ -e "$d/driver" ] && continue
		[ -e "$d/of_node" ] || continue
		st=$(tr -d '\0' 2>/dev/null < "$d/of_node/status")
		[ -z "$st" ] || [ "$st" = okay ] || continue
		echo "  $(basename "$d")  ($(basename "$(readlink -f "$d/of_node")"))"
	done
	echo
	echo "== probes that were deferred or failed"
	dmesg 2>/dev/null | grep -i -E 'deferred|failed to probe|probe.*failed|unknown board' | cut -c1-170
	echo
	echo "== kernel log: errors and worse"
	dmesg --level=err,crit,alert,emerg 2>/dev/null | cut -c1-170
	echo
	echo "== modules that could not be loaded"
	systemctl status systemd-modules-load.service --no-pager 2>/dev/null | grep -i -E 'fail|error|not found' | cut -c1-170
	exit 0
fi

echo "kernel: $(uname -r)"
echo "board:  $(cat /proc/device-tree/model 2>/dev/null | tr -d '\0')"
echo "date:   $(date '+%F %T'), up $(cut -d. -f1 /proc/uptime)s"
if [ -x /usr/local/lib/tyc4a-7p3/trial-guard.sh ]; then
	echo "trial:  $(/usr/local/lib/tyc4a-7p3/trial-guard.sh status 2>/dev/null | head -n 1)"
fi

head_ "boot and storage"
reads "eMMC" /sys/class/block/mmcblk0/device/type "MMC"
if [ -e /sys/kernel/debug/mmc0/ios ]; then
	has "eMMC bus mode (info)" /sys/kernel/debug/mmc0/ios "timing spec:"
else
	warn_row "eMMC bus mode" "debugfs is not mounted"
fi
root=$(awk '$2 == "/" { print $1, $3; exit }' /proc/mounts)
case "$root" in
/dev/mmcblk0p2\ ext4) ok_row "root filesystem" "$root" ;;
*) bad_row "root filesystem" "$root" ;;
esac
reads "kernel console (info)" /sys/class/tty/console/active "*"
bound "PMIC RK809" /sys/bus/i2c/devices/0-0020
case "$(tr -d '\0' < /proc/device-tree/compatible 2>/dev/null)" in
*rockchip,rk3566*) ok_row "SoC in the device tree" "rk3566" ;;
*) bad_row "SoC in the device tree" "not rk3566" ;;
esac
reads "CPU frequency (kHz)" /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq "*"
reads "CPU maximum (kHz)" /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq "1992000"
reads "CPU governor" /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor "*"
if [ -e /sys/class/block/mmcblk1 ]; then ok_row "SD card" "card present"; else warn_row "SD card" "no card (or the -ser device tree is loaded)"; fi

head_ "display"
bound "VOP2" /sys/bus/platform/devices/fe040000.vop
bound "DRM" /sys/bus/platform/devices/display-subsystem
bound "eDP controller" /sys/bus/platform/devices/fe0c0000.edp
bound "eDP PHY" /sys/bus/platform/devices/fdcb0000.phy
for c in /sys/class/drm/card*-eDP-*; do
	[ -e "$c" ] || { bad_row "eDP connector" "no eDP connector"; break; }
	reads "eDP panel" "$c/status" "connected"
	reads "eDP mode" "$c/modes" "1920x1080*"
	reads "eDP output" "$c/enabled" "enabled"
done
for c in /sys/class/drm/card*-HDMI-*; do
	[ -e "$c" ] || { bad_row "HDMI connector" "no HDMI connector"; break; }
	reads "HDMI (info)" "$c/status" "connected"
done
if [ -e /sys/kernel/debug/clk/clk_summary ]; then
	t=""
	for k in xin_osc0_edpphy_g pclk_edp_ctrl pclk_edpphy_grf dclk_vop1 dclk_vop0; do
		n=$(grep -m1 -E "[[:space:]]$k[[:space:]]" /sys/kernel/debug/clk/clk_summary |
		    sed -E "s/^[[:space:]]*$k[[:space:]]+([0-9]+).*[[:space:]]([0-9]+)\$/\1 Hz, \2 users/")
		t="$t $k=${n:-?}"
	done
	ok_row "eDP and VOP clocks (info)" "$t"
else
	warn_row "eDP clocks" "debugfs is not mounted"
fi
edid=$(first /sys/class/drm/card*-eDP-*/edid)
if [ -n "$edid" ] && [ -s "$edid" ]; then
	name=""
	for off in 54 72 90 108; do
		case "$(od -An -tx1 -N4 -j$off "$edid" | tr -d ' \n')" in
		000000fc) name=$(dd if="$edid" bs=1 skip=$((off + 5)) count=13 2>/dev/null |
				tr -d '\n' | sed 's/ *$//') ;;
		esac
	done
	ok_row "eDP panel (EDID name)" "${name:-no name in EDID}"
else
	warn_row "eDP panel (EDID)" "no EDID: the panel runs on the timing from the device tree"
fi
bl=$(first /sys/class/backlight/*)
if [ -n "$bl" ]; then exists "backlight" "$bl/brightness" "$(basename "$bl"): $(cat "$bl/brightness" 2>/dev/null)/$(cat "$bl/max_brightness" 2>/dev/null)"
else bad_row "backlight" "no backlight device"; fi

head_ "graphics and video"
bound "Panfrost GPU" /sys/bus/platform/devices/fde60000.gpu
reads "GPU frequencies (Hz)" /sys/class/devfreq/fde60000.gpu/available_frequencies "*800000000*"
reads "GPU minimum (Hz)" /sys/class/devfreq/fde60000.gpu/min_freq "*"
exists "render node" "$(first /dev/dri/renderD*)" ""
# Mainline names: the Hantro decoder is fdea0000, the encoder fdee0000
# (the names of the 5.10 device tree, fdea0400 and the RKVDEC2 at
# fdf80200, do not exist here; mainline has no RKVDEC2 on RK3566).
bound "Hantro VPU decoder" /sys/bus/platform/devices/fdea0000.video-codec
bound "Hantro VPU encoder" /sys/bus/platform/devices/fdee0000.video-codec
bound "2D engine (RGA)" /sys/bus/platform/devices/fdeb0000.rga
exists "V4L2 device" "$(first /dev/video*)" "$(ls /dev/video* 2>/dev/null | tr '\n' ' ')"

head_ "USB and Type-C"
bound "USB3 xHCI (A ports)" /sys/bus/platform/devices/fd000000.usb
bound "USB2 EHCI (A ports)" /sys/bus/platform/devices/fd880000.usb
bound "USB device controller" /sys/bus/platform/devices/fcc00000.usb
lsusb 2>/dev/null | sed 's/^/  usb:  /'
for s in /sys/bus/usb/devices/*/speed; do [ -e "$s" ] || continue; echo "  usb:  $(cat "$s") Mbit/s: $(cat "${s%/speed}/product" 2>/dev/null || cat "${s%/speed}/idVendor" 2>/dev/null)"; done
bound "Type-C PD controller" /sys/bus/i2c/devices/5-004e
has "Type-C interrupt" /proc/interrupts "5-004e"
reads "Type-C power role (info)" /sys/class/typec/port0/power_role "*"
reads "Type-C data role (info)" /sys/class/typec/port0/data_role "*"
reads "Type-C power mode (info)" /sys/class/typec/port0/power_operation_mode "*"
udc=$(first /sys/class/udc/*)
if [ -n "$udc" ]; then reads "USB device controller (info)" "$udc/state" "*"
else warn_row "USB device controller" "not in device role right now"; fi

head_ "network and Bluetooth"
sdio=$(first /sys/bus/sdio/devices/*)
if [ -n "$sdio" ]; then bound "WiFi module" "$sdio"
else bad_row "WiFi module" "no SDIO function device"; fi
wlan=$(first /sys/class/net/wlan*)
exists "WiFi interface" "$wlan" "$(cat /sys/class/net/wlan*/speed 2>/dev/null | head -n 1) bit/s link"
exists "Bluetooth hci0" /sys/class/bluetooth/hci0 ""
# RFCOMM shows as its own directory under the controller; the file
# "protocols" of the 5.10 kernel does not exist here.
if [ -d /sys/kernel/debug/bluetooth/hci0/rfcomm ]; then ok_row "Bluetooth RFCOMM (info)" "present"
else warn_row "Bluetooth RFCOMM (info)" "not there: bluetoothd not running, or debugfs is not mounted"; fi

head_ "power"
bound "SC8886 charger" /sys/bus/i2c/devices/5-006b
has "charger interrupt" /proc/interrupts "5-006b"
reads "charger status" /sys/class/power_supply/bq257xx-charger/status "*"
reads "charger online" /sys/class/power_supply/bq257xx-charger/online "*"
reads "charge current (µA)" /sys/class/power_supply/bq257xx-charger/constant_charge_current_max "*"
reads "charger type (info)" /sys/class/power_supply/bq257xx-charger/usb_type "*"
bound "CW2015 gauge" /sys/bus/i2c/devices/5-0062
reads "battery (%)" /sys/class/power_supply/cw2015-battery/capacity "*"
reads "battery status" /sys/class/power_supply/cw2015-battery/status "*"
reads "battery voltage (µV)" /sys/class/power_supply/cw2015-battery/voltage_now "*"
pd=$(first /sys/class/power_supply/tcpm-source-psy-*)
if [ -n "$pd" ]; then reads "PD contract (µV, info)" "$pd/voltage_now" "*"
else warn_row "PD contract" "no USB PD adapter"; fi
bound "CPU supply SYR827" /sys/bus/i2c/devices/0-0040
for r in /sys/class/regulator/*; do
	[ "$(cat "$r/name" 2>/dev/null)" = vbus5v0_typec ] && reads "VBUS output (OTG, info)" "$r/state" "*"
done

head_ "sound, input, LEDs, temperature"
has "analog sound card" /proc/asound/cards "rk809"
has "HDMI sound card" /proc/asound/cards "[Hh][Dd][Mm][Ii]"
card=$(awk '/rk809/ { print $1; exit }' /proc/asound/cards)
if command -v amixer >/dev/null 2>&1 && [ -n "$card" ]; then
	amixer -c "$card" scontrols 2>/dev/null | sed "s/^/  mixer (info): /"
	if amixer -c "$card" sget 'Playback Mux' 2>/dev/null | grep -q 'Item0:'; then
		ok_row "Playback Mux (info)" "$(amixer -c "$card" sget 'Playback Mux' 2>/dev/null | grep -m1 'Item0:' | sed 's/^ *//')"
	else
		bad_row "Playback Mux" "the codec does not offer it"
	fi
else
	warn_row "mixer" "amixer not available"
fi
if debugfs_mounted && [ -e /sys/kernel/debug/gpio ]; then
	t=$(grep -E 'hp_en|hp_mic_det|sc8886-int|husb311-int' /sys/kernel/debug/gpio |
		sed -E 's/^[[:space:]]+//' | tr -s ' ' | tr '\n' ';')
	[ -n "$t" ] && ok_row "audio and interrupt pins (info)" "$t" || bad_row "audio and interrupt pins" "hogs missing"
else
	warn_row "audio and interrupt pins" "debugfs is not mounted"
fi
named "keyboard/touchpad" "keyboard\|mouse\|touchpad"
named "lid switch" "lid"
named "ADC keys" "adc-keys\|adc"
leds "charge LED white"  "^(white:power|charge-led-w)$"
leds "charge LED red"    "^(red:charging|charge-led-l)$"
leds "charge LED green"  "^(green:charging|charge-led-g)$"
leds "work LED"          "^work$"
t=""
for z in /sys/class/thermal/thermal_zone*; do
	t="$t $(cat "$z/type" 2>/dev/null)=$(($(cat "$z/temp" 2>/dev/null || echo 0) / 1000))C"
done
[ -n "$t" ] && ok_row "temperatures" "$t" || bad_row "temperatures" "no thermal zones"

head_ "debug facilities"
if mountpoint -q /sys/fs/pstore 2>/dev/null; then ok_row "ramoops" "$(ls /sys/fs/pstore | wc -l) record(s) from earlier starts"
else warn_row "ramoops" "pstore is not mounted"; fi
reads "hardware watchdog" /sys/class/watchdog/watchdog0/state "active" 2>/dev/null || warn_row "hardware watchdog" "not active"

printf '\n%d ok, %d failed, %d need attention\n' "$ok" "$bad" "$warn"
echo "devices without driver and kernel complaints: ./check-kernel.sh --list"
