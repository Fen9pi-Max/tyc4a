# tools/video：视频路径的测试片和测量脚本

- `make-test-clips.sh [目录]`：用 ffmpeg 生成五段合成测试片——H.264 和 H.265 的 1080p30、1080p60，
  外加一段 1920×1088。最后这段是为了分开“解码”和“拷贝”：GStreamer 的 `v4l2codecs` 元件在画面高度不是 16 的倍数时
  要为每一帧做软件整帧拷贝，1080 和 1088 行因此能看出一条路径是被解码还是被那步拷贝限制的。
- `playstats.py <文件> [秒数] [视频输出]`：走 playbin（Parole 这些 GStreamer 播放器用的就是它）播放，
  报告解码器出了多少帧、屏幕上的帧率、每秒丢多少帧、播放进程占了几个核，以及用的是哪个解码器。
  声音接到假输出上，不会出声。

```sh
tools/video/make-test-clips.sh                       # 默认写到 /usr/local/share/tyc4a-test
python3 tools/video/playstats.py /usr/local/share/tyc4a-test/h264-1080p30.mp4 20
GST_PLUGIN_FEATURE_RANK=v4l2slh264dec:0 python3 tools/video/playstats.py <文件> 20   # 对照：软解
python3 tools/video/playstats.py <文件> 20 glimagesink                              # 换一个视频输出
```

- `pipestats.py <文件> [秒数] [转换元件]`：显式管线 `filesrc ! qtdemux ! h264parse ! v4l2slh264dec ! <转换> ! fpsdisplaysink`，报同样的几项，外加用了哪些视频设备。第三个参数给 `v4l2convert` 是走板上的 RGA，给空串是不加转换元件。

要在桌面会话里跑（视频输出要 X）。结果记在 [`reports/player-20261227/`](../../reports/player-20261227/README.md)。
