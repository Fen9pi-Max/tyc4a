#!/usr/bin/env python3
"""Feed the hardware watchdog until killed.

    wdt-keep.py [device] [seconds between pings]
    wdt-keep.py --ioctl-numbers      prints the two ioctl numbers (for the test)

Started twice when a trial runs with WATCHDOG=1 (kexec-trial.sh): once
before the jump, in the kernel that is left behind, where opening the
device starts the watchdog; and once by the trial session
(kexec-trial-session.sh), where it only keeps a watchdog that is already
running. Pings it every few seconds, with the timeout the driver set
(44 s on this board).

What it does and does not protect against: on this SoC the watchdog cannot
be stopped once it is running ("watchdog did not stop!"), so if the jump
hangs or the new kernel stops before its watchdog driver is up, the board
resets itself into its normal boot after the timeout. After that the
kernel itself feeds a running watchdog as long as nobody has it open, so
a keeper that dies does NOT reset the board: on 2026-12-28 it died on
every start and the session went on for an hour. A session that comes up
but cannot be reached is ended by the timer of the unit (TRIAL_MINUTES),
not by the watchdog."""
import fcntl
import os
import sys
import time

device = sys.argv[1] if len(sys.argv) > 1 else "/dev/watchdog0"
interval = float(sys.argv[2]) if len(sys.argv) > 2 else 5


def ioc(direction, number, size=4):
    """A watchdog ioctl number: _IOC(dir, type, nr, size) with type 'W'.

    _IOC(dir,type,nr,size) = dir << 30 | size << 16 | type << 8 | nr.
    The first version of this file did not shift the direction: the request
    was wrong, the kernel answered "Inappropriate ioctl for device", and
    the keeper died on every start (2026-12-28). tests/wdt-keep-ioctl.py
    checks these numbers against the kernel headers."""
    return direction << 30 | size << 16 | 0x57 << 8 | number


IOC_READ, IOC_WRITE = 2, 1
WDIOC_SETTIMEOUT = ioc(IOC_READ | IOC_WRITE, 6)   # 0xC0045706
WDIOC_KEEPALIVE = ioc(IOC_READ, 5)                # 0x80045705

if "--ioctl-numbers" in sys.argv:		# for the test: print and go
	print("WDIOC_SETTIMEOUT 0x%08X" % WDIOC_SETTIMEOUT)
	print("WDIOC_KEEPALIVE 0x%08X" % WDIOC_KEEPALIVE)
	sys.exit(0)

# Only a watchdog that is running already is kept: opening the device would
# start one that is not, and it cannot be stopped again. kexec-trial.sh
# arms it (with --watchdog) before the jump; here it is only kept alive.
sysfs = "/sys/class/watchdog/%s" % os.path.basename(device)
try:
    with open(sysfs + "/state") as f:
        state = f.read().strip()
except OSError as e:
    sys.exit("wdt-keep: cannot read %s/state: %s" % (sysfs, e.strerror))
if state != "active":
    print("wdt-keep: %s is %s, nothing to keep (pid %d)" % (device, state, os.getpid()), flush=True)
    sys.exit(0)

try:
    fd = os.open(device, os.O_WRONLY | os.O_CLOEXEC)   # opening starts the watchdog
except OSError as e:
    sys.exit("wdt-keep: cannot open %s: %s" % (device, e.strerror))

def read_int(name):
    try:
        with open(sysfs + "/" + name) as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        return 0

# The timeout the driver set at open is the longest this watchdog has on
# this board (44 s); leave it. Only read it, for the log.
timeout = read_int("timeout")
print("wdt-keep: %s running, timeout %d s, pinged every %g s (pid %d)" % (
    device, timeout, interval, os.getpid()), flush=True)

while True:
    try:
        fcntl.ioctl(fd, WDIOC_KEEPALIVE)
    except OSError as e:
        sys.exit("wdt-keep: WDIOC_KEEPALIVE: %s" % e.strerror)
    time.sleep(interval)
