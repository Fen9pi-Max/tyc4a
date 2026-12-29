#!/bin/bash
# The trial session: what it finds goes to the console and to a file, so
# that it can be read from the build host even when the session has no
# network. The console is on the serial line (tools/serialweb), and that
# line has carried everything the board printed from the very first boot
# on. Do the work here, on the board: sending over the serial line is the
# weak direction (at 1500000 baud this adapter's characters get misread
# in longer lines), so nothing longer should have to be typed there.
#
#   session.sh                in the session (tyc4a-kexec-trial.service)
#   session.sh --rehearse     in a normal boot: the same, but no end timer
#                             and no module loaded. To try the script first.
#
# The session does not end by itself (the default, TRIAL_STAY=1 at the
# setup): a reset from a kexec'd kernel left this board unbootable until it
# was switched off by hand, so the board is switched off at the end, by
# somebody who is there. With TRIAL_STAY=0 there is a timer of TRIAL_MINUTES
# (20) that reboots the board instead.
set -u

LIB=/usr/local/lib/tyc4a-kexec-trial
LOG=/root/tyc4a-kexec-trial.log
CLIPS=/home/z/Videos/tyc4a-test
TOOLS=/usr/local/share/tyc4a-test
TRIAL_MINUTES=${TRIAL_MINUTES:-20}
REHEARSE=no
[ "${1:-}" = "--rehearse" ] && REHEARSE=yes

say() { echo "[trial $(date +%T), up $(cut -d. -f1 /proc/uptime)s] $*" | tee -a "$LOG"; }
run() {	# run <lines to show> <command...>: all of the output to the file, the last lines to the console
	local show=$1; shift
	say "\$ $*"
	"$@" 2>&1 | tee -a "$LOG" | tail -n "$show"
}

: >"$LOG"
say "session start$([ "$REHEARSE" = yes ] && echo ' (rehearsal: no end timer, no module)')"

# Only keep a watchdog that is running (the jump was made with WATCHDOG=1).
# When none is running the keeper goes at once.
[ -x "$LIB/wdt-keep.py" ] && python3 "$LIB/wdt-keep.py" /dev/watchdog0 5 &

if [ "$REHEARSE" = yes ]; then
	:
elif [ -e "$LIB/stay" ]; then
	say "no end timer: when the tests are done, the board has to be switched off by hand and started again"
	# /var/log is in RAM on Armbian (armbian-ramlog): have it written to
	# the disk every minute while the session runs, all the same.
	if ! systemctl list-timers --all 2>/dev/null | grep -q tyc4a-kexec-trial-journal; then
		systemd-run --quiet --unit=tyc4a-kexec-trial-journal --on-active=1min --on-unit-active=1min \
			/usr/bin/systemctl reload armbian-ramlog.service 2>/dev/null || true
	fi
else
	# The end timer, before anything else: a session that fails half way
	# must still end.
	if ! systemctl list-timers --all 2>/dev/null | grep -q tyc4a-kexec-trial-end; then
		systemd-run --quiet --unit=tyc4a-kexec-trial-end --on-active="${TRIAL_MINUTES}min" /usr/bin/systemctl reboot ||
			say "WARNING: the end timer could not be armed, this session will NOT end by itself"
	fi
	# /var/log is in RAM on Armbian (armbian-ramlog): have it written to
	# the disk every minute while the session runs.
	if ! systemctl list-timers --all 2>/dev/null | grep -q tyc4a-kexec-trial-journal; then
		systemd-run --quiet --unit=tyc4a-kexec-trial-journal --on-active=1min --on-unit-active=1min \
			/usr/bin/systemctl reload armbian-ramlog.service 2>/dev/null || true
	fi
	say "the board reboots by itself at about $(date -d "+$TRIAL_MINUTES minutes" +%T); to stay: systemctl stop tyc4a-kexec-trial-end.timer"
fi

# the network comes up at about this time in a normal boot
sleep 20

say "== system"
run 2 uname -r
run 2 bash -c "uptime; cat /proc/sys/kernel/random/boot_id"
run 1 cat /proc/cmdline
say "== network"
run 8 ip -br addr
run 6 ip route
run 8 nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device
run 30 bash -c "journalctl -b -u NetworkManager --no-pager -o cat 2>/dev/null | tail -n 45"
run 20 bash -c "journalctl -b -k --no-pager -o cat 2>/dev/null | grep -i -E 'rtw8|wlan0|mmc2' | tail -n 25"
run 10 bash -c "ping -c 2 -W 2 192.168.68.1 2>&1 | tail -n 3"
say "== devices of the new device tree"
run 8 bash -c "ls /sys/bus/platform/devices | grep -E 'fdf80100|fdf80800|fdcc0000'"
run 10 bash -c "grep -i -E 'rkvdec|hevc|cabac' /sys/kernel/debug/clk/clk_summary 2>&1"
if [ "$REHEARSE" = yes ]; then
	say "rehearsal: the module is not loaded here"
	run 8 ls -l "$LIB"
else
	say "== the decoder driver"
	run 14 bash -c "lsmod | grep -E 'rockchip_vdec|hantro'; modinfo $LIB/rockchip-vdec.ko 2>/dev/null | grep -E '^(filename|vermagic)|alias: of:N\*T\*Crockchip,rk3568'"
	run 20 bash -c "insmod $LIB/rockchip-vdec.ko; echo insmod exit \$?; dmesg | tail -n 15"
	run 12 bash -c "ls -l /dev/video*; for v in /sys/class/video4linux/video*; do echo \"\$v: \$(cat \$v/name)\"; done"
	say "== GStreamer"
	run 14 bash -c "gst-inspect-1.0 v4l2slh265dec 2>&1 | sed -n '1,14p'"
	say "== decode rates, clock off (tools/video/decrate.py)"
	for clip in h265-1080p30 h265-1080p60 h264-1080p60; do
		run 6 python3 "$TOOLS/decrate.py" "$CLIPS/$clip.mp4" "fakesink sync=false" 4
	done
	run 25 bash -c "dmesg | tail -n 25"
	# "ip -br addr" prints the address without "inet ": wlan0 UP 192.168.68.77/24
	if ip -4 -br addr show wlan0 2>/dev/null | grep -q -E '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/'; then
		say "network is up: wlan0 has $(ip -4 -br addr show wlan0 | awk '{print $3}')"
	else
		# The session of 2026-12-28 associated but never got an address (the
		# one of 2026-12-29 did, so that is not a property of kexec here). A
		# guess for the 12-28 case: the WiFi chip sits on SDIO and was not
		# reset by the jump. So: the driver once more, and look again. On
		# 12-29 this ran by mistake (the check above was wrong) and showed
		# that the driver can be taken out and put in again without harm.
		say "== network second chance: wlan0 has no address. The WiFi driver is taken out and put in again"
		run 10 bash -c "nmcli device set wlan0 managed no; ip link set wlan0 down; modprobe -r rtw88_8822cs; sleep 2; modprobe rtw88_8822cs; sleep 3; nmcli device set wlan0 managed yes; echo driver loaded again: \$(lsmod | grep -c rtw88)"
		sleep 25
		run 8 ip -br addr
		run 6 ip route
		run 8 nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device
		run 35 bash -c "journalctl -b -u NetworkManager --no-pager -o cat 2>/dev/null | tail -n 50"
		run 15 bash -c "journalctl -b -k --no-pager -o cat 2>/dev/null | tail -n 18"
	fi
fi
say "session done; all of it is also in $LOG"
