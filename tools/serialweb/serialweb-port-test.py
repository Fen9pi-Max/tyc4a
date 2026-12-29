#!/usr/bin/env python3
"""Without hardware and without the service running: does the serial layer
of serialweb.py set the port on every open, also when it reuses the device
it had? stty, os.open, glob and termios.tcflow are replaced by stubs that
record what was called and fail on demand.

    serialweb-port-test.py <serialweb.py>

The case of 2026-12-29: the adapter was unplugged and plugged in again, the
same device name came back with the kernel's defaults, and the service
reopened it without setting the port again."""
import glob
import os
import subprocess
import sys
import types

path = sys.argv[1]
src = open(path, encoding="utf-8").read()
start = src.index("# ---------------------------------------------------------------- 串口层")
end = src.index("def broadcast(")

DEVICES = ["/dev/ttyUSB0"]  # what the scan finds
fail_for = []               # device names on which stty fails
stty_calls, opens, flows, sleeps = [], [], [], []


class StopLoop(Exception):
    """Raised out of the stubbed sleep to end a retry loop."""


def run(cmd, check, capture_output, timeout):
    stty_calls.append(cmd[2])
    if cmd[2] in fail_for:
        # what subprocess.run(check=True) does when stty cannot set the port
        raise subprocess.CalledProcessError(1, cmd)
    return types.SimpleNamespace(returncode=0)


def sleep(seconds):
    sleeps.append(seconds)
    if len(sleeps) >= 3:
        raise StopLoop()


ns = {"os": types.SimpleNamespace(path=os.path, O_RDWR=os.O_RDWR, O_NOCTTY=os.O_NOCTTY,
                                  O_NONBLOCK=os.O_NONBLOCK, open=lambda dev, flags: (opens.append(dev), 99)[1]),
      "glob": types.SimpleNamespace(glob=lambda pattern: list(DEVICES)),
      "time": types.SimpleNamespace(sleep=sleep),
      "termios": types.SimpleNamespace(TCOON=1, tcflow=lambda fd, action: flows.append(action)),
      "subprocess": types.SimpleNamespace(run=run),
      "BAUD": "1500000", "current_dev": None, "serial_fd": None}
exec(src[start:end], ns)
find_dev, set_port, open_serial = ns["find_dev"], ns["set_port"], ns["open_serial"]


def check(name, got, want):
    print(("ok   " if got == want else "FAIL ") + name + ": " + repr(got))
    assert got == want, name


def fresh():
    for l in (stty_calls, opens, flows, sleeps):
        l.clear()


# an adapter seen for the first time: found by setting the port on it
check("first search sets the port and takes the device", (find_dev(), stty_calls),
      ("/dev/ttyUSB0", ["/dev/ttyUSB0"]))

# the adapter came back after being unplugged: the name still exists, and
# open_serial has to set the port again before opening it
fresh(); ns["current_dev"] = "/dev/ttyUSB0"
check("reopening the same device sets the port again, and resumes its output",
      (open_serial(), opens, stty_calls, flows), (99, ["/dev/ttyUSB0"], ["/dev/ttyUSB0"], [1]))

# stty fails on it (just gone at that moment): it is not opened, the loop tries again
fresh(); ns["current_dev"] = "/dev/ttyUSB0"; fail_for.append("/dev/ttyUSB0")
try:
    open_serial()
    outcome = "gave up"
except StopLoop:
    outcome = "keeps retrying"
check("stty failing: no open, keeps retrying", (outcome, opens), ("keeps retrying", []))
fail_for.clear()

# a second adapter is there and the first cannot be set: the scan skips it
fresh(); ns["current_dev"] = None; DEVICES[:] = ["/dev/ttyUSB0", "/dev/ttyUSB1"]; fail_for.append("/dev/ttyUSB0")
check("the scan skips an adapter it cannot set", (find_dev(), stty_calls), ("/dev/ttyUSB1", ["/dev/ttyUSB0", "/dev/ttyUSB1"]))
fail_for.clear()

# nothing to be found: None, no open
fresh(); DEVICES[:] = []
check("no adapter at all", (find_dev(), opens), (None, []))
print("passed")
