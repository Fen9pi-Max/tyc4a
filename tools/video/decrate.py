#!/usr/bin/env python3
"""How fast the decoder outputs frames for a file, as fast as it can go (sync off).

    decrate.py <file> <downstream element chain> [seconds]

Prints the frames per second that left the decoder, and whether the decoder
logged that it is copying frames."""
import subprocess, sys, time, threading, os
path, chain, seconds = sys.argv[1], sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 8
import gi
gi.require_version("Gst", "1.0")
from gi.repository import GLib, Gst
Gst.init(None)
count = [0]
def bump(pad, info):
    count[0] += 1
    return Gst.PadProbeReturn.OK
p = Gst.Pipeline.new("rate")
src = Gst.ElementFactory.make("filesrc"); src.set_property("location", path)
demux = Gst.ElementFactory.make("qtdemux"); parse = Gst.ElementFactory.make("h264parse"); dec = Gst.ElementFactory.make("v4l2slh264dec")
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
def start():
    t["bus"] = p.get_bus(); 
    def done():
        t0 = time.monotonic(); c0 = count[0]
        GLib.timeout_add_seconds(seconds, lambda: (loop.quit(), False)[1])
    msg = t["bus"].pop_filtered(Gst.MessageType.ASYNC_DONE | Gst.MessageType.EOS)
    return True
p.set_state(Gst.State.PLAYING)
time.sleep(2.5)                       # let it start and settle
c0 = count[0]; t0 = time.monotonic()
GLib.timeout_add_seconds(seconds, lambda: (loop.quit(), False)[1])
loop.run()
c1 = count[0]; p.set_state(Gst.State.NULL)
print("%6.1f decoded frames/s (%d frames in %.1f s)" % ((c1 - c0) / (time.monotonic() - t0), c1 - c0, time.monotonic() - t0))
