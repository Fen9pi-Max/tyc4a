#!/bin/sh
# Report the state of every function of the board under the running
# kernel, so that one bring-up round can be compared with the next.
# Read only: nothing is probed, rebound or written.
#
#   ./check-kernel.sh            print the report
#   ./check-kernel.sh --list     list what has no driver and what the
#                                kernel log complains about
ok=0
bad=0
warn=0

ok_row()   { ok=$((ok + 1));   printf '  ok    %-24s %s\n' "$1" "$2"; }
bad_row()  { bad=$((bad + 1));  printf '  FAIL  %-24s %s\n' "$1" "$2"; }
warn_row() { warn=$((warn + 1)); printf '  ??    %-24s %s\n' "$1" "$2"; }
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
		ok_row "$1" "$(grep -m1 -o -- "$3.*" "$2" | cut -c1-72)"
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
first() {
	for f in "$@"; do [ -e "$f" ] && { echo "$f"; return 0; }; done
	return 1
}

if [ "$1" = --list ]; then
	echo "== devices enabled in the device tree that have no driver"
	for d in /sys/bus/platform/devices/* /sys/bus/i2c/devices/* \
		 /sys/bus/sdio/devices/* /sys/bus/serdev/devices/*; do
		[ -e "$d" ] || continue
		[ -e "$d/driver" ] && continue
		[ -e "$d/of_node" ] || continue
		st=$(tr -d '\0' < "$d/of_node/status" 2>/dev/null)
		[ -z "$st" ] || [ "$st" = okay ] || continue
		echo "  $(basename "$d")  ($(basename "$(readlink -f "$d/of_node")"))"
	done
	echo
	echo "== probes that were deferred or failed"
	dmesg 2>/dev/null | grep -i -E 'deferred|failed to probe|probe.*failed' | cut -c1-160
	echo
	echo "== kernel log: errors and worse"
	dmesg --level=err,crit,alert,emerg 2>/dev/null | cut -c1-160
	exit 0
fi

echo "kernel: $(uname -r)"
echo "board:  $(cat /proc/device-tree/model 2>/dev/null | tr -d '\0')"
echo "date:   $(date '+%F %T'), up $(cut -d. -f1 /proc/uptime)s"

head_ "boot and storage"
reads "eMMC" /sys/class/block/mmcblk0/device/type "MMC"
if [ -e /sys/kernel/debug/mmc0/ios ]; then
	has "eMMC bus mode" /sys/kernel/debug/mmc0/ios "timing spec: 8"
else
	warn_row "eMMC bus mode" "debugfs is not mounted"
fi
root=$(awk '$2 == "/" { print $1, $3; exit }' /proc/mounts)
case "$root" in
/dev/mmcblk0p2\ ext4) ok_row "root filesystem" "$root" ;;
*) bad_row "root filesystem" "$root" ;;
esac
if [ -e /sys/class/block/mmcblk1 ]; then ok_row "TF card" "card present"; else warn_row "TF card" "no card (or the slot is off)"; fi
bound "PMIC RK809" /sys/bus/i2c/devices/0-0020
reads "RTC" /sys/class/rtc/rtc0/name "*"
reads "CPU frequency (kHz)" /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq "*"
reads "CPU maximum (kHz)" /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq "1800000"

head_ "display"
bound "VOP2" /sys/bus/platform/devices/fe040000.vop
bound "DRM" /sys/bus/platform/devices/display-subsystem
bound "eDP controller" /sys/bus/platform/devices/fe0c0000.edp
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
# The kernel switches off clocks that no driver asks for, so every clock
# of the eDP chain has to show a user here once the panel is lit.
if [ -e /sys/kernel/debug/clk/clk_summary ]; then
	t=""
	for k in clk_edp_200m xin_osc0_edpphy_g pclk_edpphy_grf; do
		n=$(grep -m1 -E "[[:space:]]$k[[:space:]]+[0-9]" /sys/kernel/debug/clk/clk_summary |
		    sed -E "s/^[[:space:]]*$k[[:space:]]+([0-9]+).*/\1/")
		t="$t $k=${n:-?}"
	done
	case "$t" in
	*"=?") bad_row "eDP clock users" "no such clock:$t" ;;
	*)    ok_row "eDP clock users (info)" "$t" ;;
	esac
else
	warn_row "eDP clock users" "debugfs is not mounted"
fi
edid=/sys/class/drm/card0-eDP-1/edid
if [ -s "$edid" ]; then
	name=""
	for off in 54 72 90 108; do
		case "$(od -An -tx1 -N4 -j$off "$edid" | tr -d ' \n')" in
		000000fc) name=$(dd if="$edid" bs=1 skip=$((off + 5)) count=13 2>/dev/null |
				tr -d '\n' | sed 's/ *$//') ;;
		esac
	done
	ok_row "eDP panel (EDID name)" "${name:-no name in EDID}"
else
	bad_row "eDP panel (EDID)" "no EDID, the AUX channel did not answer"
fi
p=$(first /sys/kernel/debug/dri/*/panel/*/detected_panel)
if [ -n "$p" ]; then reads "eDP panel (driver entry, info)" "$p" "*"; fi
has "eDP interrupt" /proc/interrupts analogix-dp
exists "backlight" /sys/class/backlight/backlight-edp/brightness "$(cat /sys/class/backlight/backlight-edp/brightness 2>/dev/null)/$(cat /sys/class/backlight/backlight-edp/max_brightness 2>/dev/null)"

head_ "graphics and video"
bound "Panfrost GPU" /sys/bus/platform/devices/fde60000.gpu
reads "GPU frequencies (Hz)" /sys/class/devfreq/fde60000.gpu/available_frequencies "*800000000*"
exists "render node" "$(first /dev/dri/renderD*)" ""
bound "Hantro VPU" /sys/bus/platform/devices/fdea0400.video-codec
bound "video decoder" /sys/bus/platform/devices/fdf80200.video-codec
exists "V4L2 capture device" "$(first /dev/video*)" "$(ls /dev/video* 2>/dev/null | tr '\n' ' ')"

head_ "USB and Type-C"
bound "USB3 xHCI (A ports)" /sys/bus/platform/devices/fd000000.usb
bound "USB2 EHCI (A ports)" /sys/bus/platform/devices/fd880000.usb
bound "USB-C controller" /sys/bus/platform/devices/fcc00000.usb
bound "Type-C PD controller" /sys/bus/i2c/devices/5-004e
# the interrupt is named after the I2C device
has "Type-C interrupt" /proc/interrupts " 5-004e"
reads "Type-C power role (info)" /sys/class/typec/port0/power_role "*"
reads "Type-C data role (info)" /sys/class/typec/port0/data_role "*"
reads "Type-C power mode (info)" /sys/class/typec/port0/power_operation_mode "*"
udc=$(first /sys/class/udc/*)
if [ -n "$udc" ]; then reads "USB device controller" "$udc/state" "*"
else warn_row "USB device controller" "not in device role right now"; fi

head_ "network and Bluetooth"
sdio=$(first /sys/bus/sdio/devices/*)
if [ -n "$sdio" ]; then bound "WiFi module" "$sdio"
else bad_row "WiFi module" "no SDIO function device"; fi
exists "WiFi interface" "$(first /sys/class/net/wlan*)" "$(first /sys/class/net/wlan* | xargs -r basename)"
exists "Bluetooth hci0" /sys/class/bluetooth/hci0 ""
if [ -e /sys/module/r8152 ]; then ok_row "USB Ethernet driver" r8152
else warn_row "USB Ethernet driver" "no USB LAN adapter plugged in"; fi

head_ "power"
bound "SC8886 charger" /sys/bus/i2c/devices/5-006b
has "charger interrupt" /proc/interrupts bq25700_irq
reads "charger status" /sys/class/power_supply/bq25700-charger/status "*"
reads "charger online" /sys/class/power_supply/bq25700-charger/online "*"
reads "charge current (µA)" /sys/class/power_supply/bq25700-charger/constant_charge_current_max "*"
bound "CW2015 gauge" /sys/bus/i2c/devices/5-0062
reads "battery (%)" /sys/class/power_supply/cw2015-battery/capacity "*"
reads "battery status" /sys/class/power_supply/cw2015-battery/status "*"
pd=$(first /sys/class/power_supply/tcpm-source-psy-*)
if [ -n "$pd" ]; then reads "PD voltage (µV)" "$pd/voltage_now" "*"
else warn_row "PD contract" "no USB PD adapter"; fi
for r in /sys/class/regulator/*; do
	[ "$(cat "$r/name" 2>/dev/null)" = vbus5v0_typec ] && reads "VBUS output (OTG)" "$r/state" "*"
done

head_ "sound, input, LEDs, temperature"
has "analog sound card" /proc/asound/cards "rockchip,rk809-codec"
if [ -e /sys/kernel/debug/gpio ]; then
	t=$(grep -E 'hp_en|hp_mic_det|sc8886-int|husb311-int' /sys/kernel/debug/gpio |
		sed -E 's/^[[:space:]]+//' | tr -s ' ' | tr '\n' ';')
	[ -n "$t" ] && ok_row "audio and interrupt pins (info)" "$t" || bad_row "audio and interrupt pins" "hogs missing"
fi
has "HDMI sound card" /proc/asound/cards "[Hh][Dd][Mm][Ii]"
card=$(awk '/rk809/ { print $1; exit }' /proc/asound/cards)
if command -v amixer >/dev/null 2>&1 && [ -n "$card" ]; then
	if amixer -c "$card" scontrols 2>/dev/null | grep -q "Headphone Jack"; then
		ok_row "headphone jack control" "reported by the codec"
	else
		bad_row "headphone jack control" "not offered by the codec"
	fi
else
	warn_row "headphone jack control" "amixer not available"
fi
named "keyboard/touchpad" "keyboard\|mouse\|touchpad"
named "lid switch" "lid"
named "ADC keys" "adc"
for l in charge-led-l charge-led-g charge-led-w work; do
	exists "LED $l" /sys/class/leds/$l/brightness
done
t=""
for z in /sys/class/thermal/thermal_zone*; do
	t="$t $(cat "$z/type" 2>/dev/null)=$(($(cat "$z/temp" 2>/dev/null || echo 0) / 1000))C"
done
[ -n "$t" ] && ok_row "temperatures" "$t" || bad_row "temperatures" "no thermal zones"

head_ "debug facilities"
if mountpoint -q /sys/fs/pstore 2>/dev/null; then ok_row "ramoops" "$(ls /sys/fs/pstore | wc -l) record(s)"
else warn_row "ramoops" "pstore is not mounted"; fi
reads "console" /sys/class/tty/console/active "*"

printf '\n%d ok, %d failed, %d need attention\n' "$ok" "$bad" "$warn"
echo "devices without driver and kernel complaints: ./check-kernel.sh --list"
