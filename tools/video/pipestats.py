#!/usr/bin/env python3
"""Explicit pipeline: filesrc ! qtdemux ! h264parse ! v4l2slh264dec ! <converter> ! fpsdisplaysink.

    pipestats.py <file> <seconds> [converter element]     default converter: v4l2convert; "" = none;
                                                                  "sink=NAME" wraps NAME as the video sink

Prints, every two seconds and as the total: frames that left the decoder, the
frame rate at the sink and frames dropped per second (steady state), CPU of
this process in cores, and the video devices it holds.
"""
import os
import sys
import time

import gi
gi.require_version("Gst", "1.0")
from gi.repository import GLib, Gst  # noqa: E402

path, seconds = sys.argv[1], int(sys.argv[2])
conv = sys.argv[3] if len(sys.argv) > 3 else "v4l2convert"
Gst.init(None)
decoded = 0
intervals = []
t0 = time.monotonic()


def count(pad, info):
    global decoded
    decoded += 1
    return Gst.PadProbeReturn.OK


def measured(sink, fps_now, dropped_now, fps_average):
    intervals.append((time.monotonic() - t0, fps_now, dropped_now, fps_average))


def devices():
    found = []
    for fd in os.listdir("/proc/self/fd"):
        try:
            t = os.readlink("/proc/self/fd/%s" % fd)
        except OSError:
            continue
        if "/dev/video" in t and t not in found:
            found.append(t)
    return found


def steady(since=4.0):
    late = [i for i in intervals if i[0] >= since]
    if not late:
        return 0.0, 0.0
    return sum(i[1] for i in late) / len(late), sum(i[2] for i in late) / len(late)


def report(cpu0, label):
    cpu = os.times()
    wall = time.monotonic() - t0
    cores = (cpu.user - cpu0.user + cpu.system - cpu0.system) / max(wall, 0.001)
    fps, dropped = steady()
    print("%-6s %5.1f s  decoded %5d  sink %5.1f fps, %4.1f dropped/s   %.2f cores   devices: %s" % (
        label, wall, decoded, fps, dropped, cores, " ".join(devices())), flush=True)


def later(cpu0):
    report(cpu0, "every2")
    return True


pipeline = Gst.Pipeline.new("stats")
src = Gst.ElementFactory.make("filesrc"); src.set_property("location", path)
demux = Gst.ElementFactory.make("qtdemux")
parse = Gst.ElementFactory.make("h264parse")
dec = Gst.ElementFactory.make("v4l2slh264dec")
sink = Gst.ElementFactory.make("fpsdisplaysink"); sink.set_property("text-overlay", False); sink.set_property("signal-fps-measurements", True)
for e in (src, demux, parse, dec, sink):
    pipeline.add(e)
src.link(demux)
if conv.startswith("sink="):                                  # wrap another sink inside fpsdisplaysink
    sink.set_property("video-sink", Gst.ElementFactory.make(conv[5:]))
    conv = ""
parse.link(dec)
sink.connect("fps-measurements", measured)
chain = [dec]
if conv:
    c = Gst.ElementFactory.make(conv); pipeline.add(c); chain.append(c)
sink.connect("element-added", lambda b, c: print("video sink in use:", c.get_factory().get_name(), flush=True))
dec.get_static_pad("src").add_probe(Gst.PadProbeType.BUFFER, count)
demux.connect("pad-added", lambda d, p: p.link(parse.get_static_pad("sink")) if p.get_current_caps() and p.get_current_caps().get_structure(0).get_name().startswith("video/") else None)
for a, b in zip(chain, chain[1:] + [sink]):
    assert a.link(b), "cannot link %s -> %s" % (a.get_factory().get_name(), b.get_factory().get_name())

loop = GLib.MainLoop()
cpu0 = os.times()
pipeline.set_state(Gst.State.PLAYING)
GLib.timeout_add_seconds(2, later, cpu0)
GLib.timeout_add_seconds(seconds, lambda: (loop.quit(), False)[1])
loop.run()
report(cpu0, "total")
pipeline.set_state(Gst.State.NULL)
