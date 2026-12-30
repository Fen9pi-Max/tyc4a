# tools/video：视频路径的测试片和测量脚本

- `make-test-clips.sh [目录]`：用 ffmpeg 生成五段合成测试片——H.264 和 H.265 的 1080p30、1080p60，
  外加一段 1920×1088。最后这段是为了分开“解码”和“拷贝”：Debian 13 自带的 GStreamer 1.26.2 里，`v4l2codecs` 元件
  在画面高度不是 16 的倍数时要为每一帧做软件整帧拷贝，1080 和 1088 行因此能看出一条路径是被解码还是被那步拷贝限制的。
  装了 [`desktop/gst-plugins-bad-tyc4a/`](../../desktop/gst-plugins-bad-tyc4a/README.md) 的包之后两者同速，这段对照就用不上了。
- `playstats.py <文件> [秒数] [视频输出]`：走 playbin（Parole 这些 GStreamer 播放器用的就是它）播放，
  报告解码器出了多少帧、屏幕上的帧率、每秒丢多少帧、播放进程占了几个核，以及用的是哪个解码器。
  声音接到假输出上，不会出声。
- `pipestats.py <文件> [秒数] [转换]`：显式管线 `filesrc ! qtdemux ! h264parse ! v4l2slh264dec ! <转换> ! fpsdisplaysink`，
  报同样的几项，外加用了哪些视频设备。第三个参数：不给是 `v4l2convert`（走板上的 RGA），空串是不加转换元件，
  `sink=glimagesink` 这样是换 fpsdisplaysink 里面的视频输出。
- `decrate.py <文件> <下游链> [秒数]`：关掉时钟，量解码器每秒最多能出多少帧。下游链里可以带属性，如 `"videoconvert ! fakesink sync=false"`。它先等 2.5 秒再数，片子太短会量出 0 帧/秒（H.265 硬解约 400 帧/秒，600 帧的片子 1.5 秒就解完了）——要量就用 `ffmpeg -stream_loop 9 -c copy` 做 10 倍长的片子。
  “decoder log” 那一行数的是解码器日志里含 “copying frames” 的行；`DECRATE_WATCH="别的词"` 可以换词，用来试这个计数本身。2026-12-30 修过：设备上 GStreamer 1.26 的绑定里日志消息不是字符串，原来每来一行就抛异常、永远数出“没有”。
  文件名以 `h265-` 开头就用 `h265parse` 和 `v4l2slh265dec`，其余用 H.264 的；H.265 的解码器元件只在系统里有对应驱动时才注册，
  没有就报“no element”。片子在窗口内放完了就按放到结尾算，并注明；另外报告解码器有没有打过“copying frames”。
- `chromium-decode-test.sh [片段] [给 Chromium 的其它参数]`：Chromium 放一个片段（网页里的 `<video>`，循环），
  报告视频是否在放、每秒过了多少帧（从窗口标题里读）、日志里走了哪个解码器、浏览器进程占的 CPU。经 `/usr/bin/chromium` 启动，
  所以 `/etc/chromium.d` 里桌面适配包放的东西是生效的；第二个参数给空串、后面的参数就是加给 Chromium 的。
  专为桌面锁着、窗口被屏保盖住的情况写的： mute 在输出端，页面里的视频不 mute（被盖住的静音视频 Chromium 不解码）。
  这个状态下画面没有被画出来，帧率只是下限。要在设备上以 root 跑，需要 `xdotool`。

```sh
tools/video/make-test-clips.sh                       # 默认写到 /usr/local/share/tyc4a-test
python3 tools/video/playstats.py /usr/local/share/tyc4a-test/h264-1080p30.mp4 20
GST_PLUGIN_FEATURE_RANK=v4l2slh264dec:0 python3 tools/video/playstats.py <文件> 20   # 对照：软解
python3 tools/video/decrate.py <文件> "fakesink sync=false" 8
sh chromium-decode-test.sh                                                           # 设备上，按现在装的参数
sh chromium-decode-test.sh "" --disable-accelerated-video-decode                     # 对照：强制软解
sh chromium-decode-test.sh "" --enable-features=PreferV4L2VideoAcceleration          # 试一个参数
```

GStreamer 的几个脚本要在桌面会话里跑（视频输出要 X）；`decrate.py` 的下游是 `fakesink` 时不用。
量帧率的脚本要等屏幕亮着、没有被屏保盖住的时候跑；要做 A/B 而屏幕必须盖着时，两组在同一状态下先后跑，只比差值。
结论和数字在 [`reports/player-20261227/`](../../reports/player-20261227/README.md)、
[`reports/video-plan-20261228/`](../../reports/video-plan-20261228/README.md) 和
[`reports/video-fix-20261228/`](../../reports/video-fix-20261228/README.md)。
