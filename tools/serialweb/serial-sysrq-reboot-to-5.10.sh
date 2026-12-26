#!/bin/bash
# Bring the board back from a Linux 7.3 it cannot be reached on, over the
# serial console alone. SysRq b restarts it; the initramfs counts the starts,
# and on the third one that was not confirmed it puts the previous kernel back
# as the boot default and restarts into it. So this needs neither the network,
# nor a keyboard, nor the screen: a start that does not get as far as systemd
# can still be brought back, as long as it gets as far as the initramfs.
#
# Only does something while a trial is pending (the marker on the boot
# partition). Without the marker every start is the same 7.3 again.
#
# Needs the serial adapter on the console (UART2 on the SD card pads of the
# board, 1500000 baud) and tyc4a-serialweb.service running: the service owns
# the port and writes the log this reads. SysRq is sent as a BREAK followed by
# a character; the port is opened for writing only, the service keeps reading.
#
# Seen on the board 2026-12-26 19:26: two SysRq b, 44 seconds, back on 5.10.
set -u
LOG=${LOG:-/root/tyc4a/.opensrc-tools/serial/serial.log}
PORT=${PORT:-/dev/ttyUSB0}

sysrq() { python3 - "$1" "$PORT" <<'PY'
import os, sys, termios, time
fd = os.open(sys.argv[2], os.O_WRONLY | os.O_NOCTTY | os.O_NONBLOCK)
termios.tcsendbreak(fd, 0)             # the line low for a quarter of a second
time.sleep(0.4)
os.write(fd, sys.argv[1].encode())     # 'b': restart at once
time.sleep(0.2)
os.close(fd)
PY
}
off=$(stat -c %s "$LOG")
seen() { tail -c +$((off+1)) "$LOG" | tr -d '\r' | grep -a -q -F -- "$1"; }
waitfor() { local pat=$1 to=$2 t0=$(date +%s); while :; do seen "$pat" && return 0; [ $(( $(date +%s) - t0 )) -ge $to ] && return 1; sleep 2; done; }

for attempt in 1 2 3; do
	counted=$(tail -c +$((off+1)) "$LOG" | tr -d '\r' | grep -a -c 'guard: boot [0-9]* of')
	if seen "guard: going back to"; then break; fi
	[ "$attempt" -gt 1 ] && [ "$counted" = 0 ] && { echo "$(date +%T) 重启过，但 initramfs 没有数启动：没有待回退的试启动？停。"; exit 1; }
	echo "$(date +%T) SysRq b（第 $attempt 次；到目前 initramfs 数到 $counted 次启动）"
	sysrq b
	sleep 5
	waitfor "Linux version" 240 || { echo "$(date +%T) 4 分钟内没有内核启动，停"; exit 1; }
	# The guard speaks half a second into the start; give it time to write
	# the marker before the next restart.
	waitfor "guard:" 20 && sleep 8 || sleep 15
done
if waitfor "guard: going back to" 30; then
	echo "$(date +%T) 守卫: $(tail -c +$((off+1)) "$LOG" | tr -d '\r' | grep -a -E 'guard: (third|going)' | tail -2 | cut -c1-120 | tr '\n' ';')"
fi
waitfor "Linux version 5.10" 300 && echo "$(date +%T) 5.10 启动了" || { echo "$(date +%T) 没等到 5.10 启动"; exit 1; }
