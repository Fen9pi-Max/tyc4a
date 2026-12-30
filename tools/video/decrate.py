#!/usr/bin/env python3
"""How fast the decoder outputs frames for a file, as fast as it can go (sync off).

    decrate.py <file> <downstream element chain> [seconds]

The parser and the decoder follow the name of the file: h264-... takes
h264parse and v4l2slh264dec, anything else starting with h265 takes
h265parse and v4l2slh265dec. The v4l2codecs plugin registers a decoder
only where the system has a stateless device for that format, so without
the H.265 driver the tool stops with "no element h265parse /
v4l2slh265dec". Prints the frames per second that left the decoder,
whether the file ran out inside the measurement window (then the rate is
counted up to the end of the file), and whether the decoder logged that
it is copying frames."""
import os, sys, time
path, chain, seconds = sys.argv[1], sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 8
codec = "h265" if os.path.basename(path).startswith("h265") else "h264"
parse_name, dec_name = codec + "parse", "v4l2sl" + codec + "dec"
import gi
gi.require_version("Gst", "1.0")
from gi.repository import GLib, Gst
Gst.init(None)

copying = [0]
# What is counted in the decoder's log; DECRATE_WATCH changes it, to try the counting itself.
watch = os.environ.get("DECRATE_WATCH", "copying frames").lower()
def on_log(*args):
    # (category, level, file, function, line, object, message, user_data). The
    # message is a Gst.DebugMessage on the GStreamer of the board (1.26), a
    # string on older bindings; where it was taken for a string, every line
    # raised and nothing was ever counted (found 2026-12-30).
    message = args[6] if len(args) > 6 else ""
    text = message.get() if hasattr(message, "get") else (message or "")
    if watch in text.lower():
        copying[0] += 1
try:
    Gst.debug_add_log_function(on_log)     # adds to the default: warnings still show on stderr
    Gst.debug_set_active(True)
    Gst.debug_set_default_threshold(Gst.DebugLevel.WARNING)
except Exception as e:                       # an older binding: say so, go on
    print("cannot watch the decoder's log: %s" % e)

count = [0]
def bump(pad, info):
    count[0] += 1
    return Gst.PadProbeReturn.OK
p = Gst.Pipeline.new("rate")
src = Gst.ElementFactory.make("filesrc"); src.set_property("location", path)
demux = Gst.ElementFactory.make("qtdemux")
parse = Gst.ElementFactory.make(parse_name); dec = Gst.ElementFactory.make(dec_name)
assert parse is not None and dec is not None, "no element " + parse_name + " / " + dec_name
for e in (src, demux, parse, dec): p.add(e)
src.link(demux); parse.link(dec)
last = dec
for item in chain.split("!"):
    words = item.split()                       # element name, then name=value properties
    e = Gst.ElementFactory.make(words[0])
    assert e is not None, "no element " + words[0]
    for word in words[1:]:
        key, value = word.split("=", 1)
        e.set_property(key, value == "true" if value in ("true", "false") else value)
    p.add(e); assert last.link(e), "link " + words[0]; last = e
dec.get_static_pad("src").add_probe(Gst.PadProbeType.BUFFER, bump)
def pads(d, pad):
    caps = pad.get_current_caps()
    if caps and caps.get_structure(0).get_name().startswith("video/"): pad.link(parse.get_static_pad("sink"))
demux.connect("pad-added", pads)

loop = GLib.MainLoop()
t = {}
def on_eos(bus, msg):
    t["eos"] = time.monotonic(); t["eos_frames"] = count[0]
    loop.quit()
    return True
def on_error(bus, msg):
    err, dbg = msg.parse_error()
    t["error"] = "%s (%s)" % (err.message, dbg)
    loop.quit()
    return True
bus = p.get_bus()
bus.add_signal_watch()
bus.connect("message::eos", on_eos)
bus.connect("message::error", on_error)
p.set_state(Gst.State.PLAYING)
time.sleep(2.5)                       # let it start and settle
c0 = count[0]; t0 = time.monotonic()
GLib.timeout_add_seconds(seconds, lambda: (loop.quit(), False)[1])
loop.run()
c1 = count[0]; t1 = time.monotonic()
p.set_state(Gst.State.NULL)

if "error" in t:
    print("error: " + t["error"])
elif c1 == c0:
    print("no frames left the decoder in %.1f s" % (t1 - t0))
ran_out = "eos" in t
if ran_out:
    c1, t1 = t["eos_frames"], t["eos"]
rate = (c1 - c0) / (t1 - t0)
print("%6.1f decoded frames/s with %s (%d frames in %.1f s%s)" % (
    rate, dec_name, c1 - c0, t1 - t0, ", to the end of the file" if ran_out else ""))
print("decoder log: " + ("'%s' %d time(s)" % (watch, copying[0]) if copying[0] else "no '%s'" % watch))
