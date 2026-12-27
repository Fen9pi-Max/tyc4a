#!/usr/bin/env python3
"""Play a video file through playbin, the pipeline of Parole and the other
GStreamer players, and measure what comes out of it.

    playstats.py <file> [seconds] [video-sink]

decodebin picks the decoder (the V4L2 stateless one outranks the software
one); the video sink is fpsdisplaysink over autovideosink, audio is silent.
Printed every two seconds, and as the total at the end: frames that left the
decoder, the frame rate at the sink in the last interval and on average
since the start, the rate of frames the sink dropped, and the CPU time of
this process in cores.

A GPU sink for comparison: playstats.py <file> 20 glimagesink

Software decoding for comparison:
    GST_PLUGIN_FEATURE_RANK=v4l2slh264dec:0 playstats.py ...
"""
import os
import sys
import time

import gi
gi.require_version("Gst", "1.0")
from gi.repository import GLib, Gst  # noqa: E402

path, seconds = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 20
inner = sys.argv[3] if len(sys.argv) > 3 else ""      # another video sink than autovideosink, e.g. glimagesink
Gst.init(None)

decoded = 0
decoders = []
intervals = []          # (time, fps now, dropped frames per second now, average fps)
t0 = time.monotonic()


def count_decoded(pad, info):
    global decoded
    decoded += 1
    return Gst.PadProbeReturn.OK


def measured(sink, fps_now, dropped_now, fps_average):
    intervals.append((time.monotonic() - t0, fps_now, dropped_now, fps_average))


def watch_decoder(*args):
    element = args[-1]
    factory = element.get_factory()
    if factory is None:
        return
    name = factory.get_name()
    if name.endswith("dec") and name != "decodebin":
        if name not in decoders:
            decoders.append(name)
        pad = element.get_static_pad("src")
        if pad:
            pad.add_probe(Gst.PadProbeType.BUFFER, count_decoded)


def held_video_devices():
    found = []
    for fd in os.listdir("/proc/self/fd"):
        try:
            target = os.readlink("/proc/self/fd/%s" % fd)
        except OSError:
            continue
        if "/dev/video" in target and target not in found:
            found.append(target)
    return found


def steady(since=4.0):
    """Frame rate at the sink after the first seconds, and frames dropped per second."""
    late = [i for i in intervals if i[0] >= since]
    if not late:
        return 0.0, 0.0
    return sum(i[1] for i in late) / len(late), sum(i[2] for i in late) / len(late)


def report(cpu0, label):
    cpu = os.times()
    wall = time.monotonic() - t0
    cores = (cpu.user - cpu0.user + cpu.system - cpu0.system) / max(wall, 0.001)
    fps, dropped = steady()
    average = intervals[-1][3] if intervals else 0.0
    print("%-6s %5.1f s  decoded %5d  sink: %5.1f fps now, %5.1f dropped/s, %5.1f fps on average   %.2f cores   %s" % (
        label, wall, decoded, fps, dropped, average, cores, ", ".join(decoders) or "decoder not seen"), flush=True)


def later(cpu0):
    report(cpu0, "every2")
    return True


play = Gst.ElementFactory.make("playbin")
play.set_property("uri", Gst.filename_to_uri(path))
sink = Gst.ElementFactory.make("fpsdisplaysink")
sink.set_property("text-overlay", False)
sink.set_property("signal-fps-measurements", True)
if inner:
    sink.set_property("video-sink", Gst.ElementFactory.make(inner))
play.set_property("video-sink", sink)
play.set_property("audio-sink", Gst.ElementFactory.make("fakesink"))
sink.connect("fps-measurements", measured)
sink.connect("element-added", lambda b, c: print("video sink in use:", c.get_factory().get_name(), flush=True))
# The decoder sits in bins nested in playbin; deep-element-added sees them all.
play.connect("deep-element-added", watch_decoder)

loop = GLib.MainLoop()
cpu0 = os.times()
play.set_state(Gst.State.PLAYING)
GLib.timeout_add_seconds(2, later, cpu0)
GLib.timeout_add_seconds(seconds, lambda: (loop.quit(), False)[1])
loop.run()
devices = held_video_devices()
play.set_state(Gst.State.NULL)
report(cpu0, "total")
print("video devices held while playing: %s" % (", ".join(devices) or "none"), flush=True)
