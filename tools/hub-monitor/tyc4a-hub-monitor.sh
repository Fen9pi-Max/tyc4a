#!/bin/bash
# Log what goes on around a fault that comes and goes. Written for the USB hub
# of keyboard and touchpad dropping off the bus (2026-12-26 22:22 .. 22:51,
# four times); what it logged pointed at the screen waking up, and the cause
# was traced to the internal panel being powered on, every time, with or
# without HDMI; not fixed
# (reports/hub-drop-20261226/). Everything here only reads.
#
#   /root/tyc4a-hub-monitor.log
#
# - uevents of usb, input, hid, leds, power_supply, backlight and sound,
#   kernel ones and udev's, each with a timestamp
# - the lid switch and the keyboard LEDs, event by event
# - key, switch and pointer activity per device per second, as counts only:
#   what is typed stays private
# - every 10 s: temperature, charger and battery, backlight, load
#
# Start it with systemd-run so that it outlives the login (and stops at reboot):
#   systemd-run --unit=tyc4a-hub-monitor --property=RuntimeMaxSec=8h \
#       /root/tyc4a-hub-monitor.sh
set -u
LOG=${LOG:-/root/tyc4a-hub-monitor.log}
exec >> "$LOG" 2>&1
trap 'kill $(jobs -p) 2>/dev/null; exit 0' TERM INT
echo "=== $(date '+%F %T') monitor started, kernel $(uname -r), uptime $(cut -d' ' -f1 /proc/uptime) s"

udevadm monitor --kernel --udev --subsystem-match=usb --subsystem-match=input \
	--subsystem-match=hid --subsystem-match=leds --subsystem-match=power_supply \
	--subsystem-match=backlight --subsystem-match=sound &

python3 -u - <<'PY' &
import fcntl, glob, os, select, struct, time

EVENT_FMT = "llHHi"
EVENT_SIZE = struct.calcsize(EVENT_FMT)
EV_KEY, EV_SW, EV_LED = 0x01, 0x05, 0x11
IOC_NAME = 0x80000000 | (128 << 16) | (0x45 << 8) | 0x06
NAMES = {}


def now():
    t = time.time()
    return time.strftime("%T", time.localtime(t)) + ".%03d" % (t % 1 * 1000)


def name(node):
    if node not in NAMES:
        try:
            fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)
            buf = bytearray(128)
            fcntl.ioctl(fd, IOC_NAME, buf)
            NAMES[node] = buf.split(b"\0")[0].decode(errors="replace") or node
            os.close(fd)
        except OSError:
            NAMES[node] = node
    return NAMES[node]


watched = {}                  # fd -> node
counts = {}                   # node -> {kind: n}
last_line = time.monotonic()


def scan():
    live = set()
    for fd, node in list(watched.items()):
        try:
            if os.readlink(f"/proc/self/fd/{fd}") == node:
                live.add(node)
            else:
                del watched[fd]
                os.close(fd)
        except OSError:
            watched.pop(fd, None)
    for node in sorted(glob.glob("/dev/input/event*")):
        if node in live:
            continue
        try:
            fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)
        except OSError:
            continue
        watched[fd] = node


scan()
print(f"{now()} input: watching " + ", ".join(f"{name(n)}={n.rsplit('/', 1)[1]}" for n in sorted(watched.values())))
while True:
    ready, _, _ = select.select(list(watched), [], [], 5)
    if not ready:
        scan()
    for fd in ready:
        node = watched.get(fd)
        if node is None:
            continue
        try:
            data = os.read(fd, EVENT_SIZE * 64)
        except OSError:
            data = b""
        for off in range(0, len(data) - EVENT_SIZE + 1, EVENT_SIZE):
            _, _, kind, code, value = struct.unpack(EVENT_FMT, data[off:off + EVENT_SIZE])
            if kind == EV_KEY:
                counts.setdefault(node, {}).setdefault("keys", 0)
                counts[node]["keys"] += value == 1
            elif kind == EV_SW:
                print(f"{now()} switch {node.rsplit('/', 1)[1]} {name(node)}: code {code} -> {value}", flush=True)
            elif kind == EV_LED:
                print(f"{now()} led {node.rsplit('/', 1)[1]} {name(node)}: code {code} -> {value}", flush=True)
            elif kind in (0x02, 0x03):        # EV_REL, EV_ABS: the touchpad
                counts.setdefault(node, {}).setdefault("pointer", 0)
                counts[node]["pointer"] += 1
    if time.monotonic() - last_line >= 1:
        for node, c in sorted(counts.items()):
            print(f"{now()} input {node.rsplit('/', 1)[1]} {name(node)}: " + ", ".join(f"{k}={v}" for k, v in sorted(c.items())), flush=True)
        counts = {}
        last_line = time.monotonic()
PY

rd() { cat "$1" 2>&1 | head -1; }
while :; do
	ps=""
	for s in /sys/class/power_supply/*; do
		case "$(rd $s/type)" in
		Mains|USB*|USB_C*) ps="$ps $(basename $s)=$(rd $s/online)" ;;
		Battery) ps="$ps battery=$(rd $s/capacity)% $(rd $s/status) $(rd $s/voltage_now)" ;;
		esac
	done
	echo "$(date '+%T') temp=$(rd /sys/class/thermal/thermal_zone0/temp) pmic-temp=$(rd /sys/class/thermal/thermal_zone1/temp) backlight=$(rd /sys/class/backlight/backlight-edp/brightness)/$(rd /sys/class/backlight/backlight-edp/bl_power) load=$(cut -d' ' -f1-3 /proc/loadavg)$ps hub=$(for d in /sys/bus/usb/devices/*-*; do [ -f "$d/idVendor" ] && [ "$(rd $d/idVendor)" = 1a40 ] && [ "$(rd $d/idProduct)" = 0101 ] && basename "$d" && break; done)"
	sleep 10
done
