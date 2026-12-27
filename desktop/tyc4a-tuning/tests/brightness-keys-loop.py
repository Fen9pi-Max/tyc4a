#!/usr/bin/env python3
"""Drive main() of tyc4a-brightness-keys with fake devices.

No board and no backlight needed: the event devices are pipes and the
brightness is a file in a temporary directory. What this is for is the loop
around the keys: a keyboard that is unplugged while the ADC keys report a
press, the same keyboard coming back under the same name, a key that is held,
and a time with no device at all. The first version of the service spun at
90% of a CPU after the keyboard was unplugged; this reproduces that.

    python3 tests/brightness-keys-loop.py [pkg/usr/local/bin/tyc4a-brightness-keys]

Exit status 0 when every check passes.
"""
import importlib.machinery
import importlib.util
import os
import select
import sys
import tempfile
import threading
import time

sys.dont_write_bytecode = True          # no __pycache__ next to the packaged scripts

SCRIPT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "pkg", "usr", "local", "bin", "tyc4a-brightness-keys")

spec = importlib.util.spec_from_loader("brightness_keys", importlib.machinery.SourceFileLoader("brightness_keys", SCRIPT))
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

real_read, real_select, real_sleep = os.read, select.select, time.sleep
DOWN, UP = 224, 225                      # KEY_BRIGHTNESSDOWN, KEY_BRIGHTNESSUP


def event(kind, code, value):
    import struct
    return struct.pack("llHHi", 0, 0, kind, code, value)


backlight = tempfile.mkdtemp()
with open(f"{backlight}/max_brightness", "w") as f:
    f.write("255\n")
with open(f"{backlight}/brightness", "w") as f:
    f.write("120\n")
m.backlight = lambda: backlight


class Device:
    """A fake event device: a pipe. gone = unplugged (every read fails, always "readable")."""

    def __init__(self, node):
        self.node, self.reads, self.gone = node, 0, False
        self.read_end, self.write_end = os.pipe()
        self.inode = os.fstat(self.read_end).st_ino
        os.set_blocking(self.read_end, False)

    def send(self, *triples):
        for triple in triples:
            os.write(self.write_end, event(*triple))
            real_sleep(0.02)


devices = {}          # node -> Device, what /dev/input holds
by_inode = {}
failed = []
stop = {"now": False}


def key_devices():
    return [(node, os.dup(d.read_end)) for node, d in sorted(devices.items())]


def fake_read(fd, count):
    d = by_inode[os.fstat(fd).st_ino]
    d.reads += 1
    if d.gone:
        devices.pop(d.node, None)        # on the board the node is gone with the device
        raise OSError(19, "No such device")      # ENODEV
    return real_read(fd, count)


def fake_select(rlist, wlist, xlist, timeout):
    if stop["now"]:
        raise SystemExit
    ready = []
    for fd in rlist:
        d = by_inode[os.fstat(fd).st_ino]
        if d.gone or real_select([fd], [], [], 0)[0]:
            ready.append(fd)
    real_sleep(0.005)
    return ready, [], []


m.os.read = fake_read
m.select.select = fake_select
m.time.sleep = lambda s: None            # only the service sleeps here
m.key_devices = key_devices


def brightness():
    with open(f"{backlight}/brightness") as f:
        return f.read().strip()


def check(name, got, want):
    ok = got == want
    print(("  ok    " if ok else "  FAIL  ") + name + ("" if ok else f": got {got!r}, want {want!r}"), flush=True)
    if not ok:
        failed.append(name)


def wait(scans):
    real_sleep(scans * m.SCAN_INTERVAL + 0.5)


def add(node):
    d = Device(node)
    devices[node] = d
    by_inode[d.inode] = d
    return d


thread = threading.Thread(target=m.main, daemon=True)
thread.start()

print("1 two devices, nothing pressed")
adc, keyboard = add("/dev/input/event6"), add("/dev/input/event5")
real_sleep(0.3)
check("brightness", brightness(), "120")

print("2 one press on the ADC keys")
adc.send((1, DOWN, 1), (1, DOWN, 0))
real_sleep(0.3)
check("brightness after one press down", brightness(), "105")

print("3 the keyboard is unplugged while the ADC keys report a press")
adc.send((1, UP, 1), (1, UP, 0))
keyboard.gone = True
wait(1)
check("brightness after one press up (same pass as the removal)", brightness(), "120")
check("the dead device was read", keyboard.reads, 1)

print("4 later scans do not read the dead device again")
wait(2)
check("the dead device was read", keyboard.reads, 1)

print("5 the keyboard is back, a new device under the same name")
add("/dev/input/event5").send((1, UP, 1), (1, UP, 0))
real_sleep(0.3)
check("brightness after a press on the keyboard that came back", brightness(), "135")
adc.send((1, DOWN, 1), (1, DOWN, 0))
real_sleep(0.3)
check("brightness after a press on the ADC keys", brightness(), "120")

print("6 a key held: the press, then 30 repeats 20 ms apart")
before = int(brightness())
keyboard = devices["/dev/input/event5"]
os.write(keyboard.write_end, event(1, UP, 1))
for _ in range(30):
    os.write(keyboard.write_end, event(1, UP, 2))
    real_sleep(0.02)
os.write(keyboard.write_end, event(1, UP, 0))
real_sleep(0.3)
steps = (int(brightness()) - before) // 15          # 15 = one step of 6% of 255
check("steps in 0.6 s (one per 100 ms at most)", 4 <= steps <= 9, True)
print(f"        ({steps} steps)")

print("7 a release alone, then a repeat alone")
check("brightness after a release alone", brightness(), str(before + steps * 15))
keyboard.send((1, UP, 2))
real_sleep(0.3)
check("a repeat alone is one step (a key held before a restart)", int(brightness()) - (before + steps * 15), 15)

print("8 every device gone")
devices.pop("/dev/input/event5")
devices.pop("/dev/input/event6")
wait(1)
real_sleep(1.5)
print("        watching: " + (", ".join(sorted(n for n, _ in key_devices())) or "nothing, as it should be"))

print("9 the ADC keys come back: one press down undoes the repeat of step 7")
add("/dev/input/event6").send((1, DOWN, 1), (1, DOWN, 0))
real_sleep(0.3)
check("brightness after a press", brightness(), str(before + steps * 15))

stop["now"] = True
thread.join(3)
print("RESULT: " + ("all checks passed" if not failed else f"FAILED: {failed}"))
sys.exit(1 if failed else 0)
