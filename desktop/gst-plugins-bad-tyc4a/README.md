# gst-plugins-bad-tyc4a：Debian 13 的 GStreamer 1.26.2，带上 v4l2codecs 的一个上游修复

记录时间 2026-12-28；作者 ZCode（GLM），执行端 user。

**2026-12-28 装到了设备上**（版本 `1.26.2-3+deb13u4+tyc4a1`）。实测（等级：已上机，数字在
[`reports/video-fix-20261228/`](../../reports/video-fix-20261228/README.md)）：1080p 的 H.264 解码从 33 帧/秒到 90 帧/秒；
经 playbin 放 1080p60，屏幕上从 0.4 帧/秒（卡死）到 37 帧/秒。

## 为什么

Debian 13 带的是 GStreamer 1.26.2。它的 `v4l2codecs` 无状态解码器（H.264、H.265）在这台机器上有一个毛病：
码流的 `codec_data` 里带着序列参数时，元件在输出垫还没链上的时候就去做协商，分配查询没人应答，
于是认定下游不支持 `GstVideoMeta`。画面高度不是 16 的倍数时（1080p 的编码高度是 1088），
它就为每一帧做一次软件整帧拷贝来裁掉补的行。1080p 的解码因此被限制在 33–39 帧/秒，比软解还慢。

上游在 2026-11 修了：提交 `4360044a32f3`，"v4l2codecs: h264, h265: negotiate with the first picture"，
把协商推迟到第一帧开始的时候（那时输出垫已经链上）。1.28.9 起才有，Debian 13 没有。
这里做的是把这一个提交回移进 Debian 自己的源码包，重编二进制包。

## 里面是什么

| 文件 | 内容 |
| --- | --- |
| `fix-v4l2codecs-negotiate.patch` | 上游提交 `4360044a32f3`，从 GitHub 上原样取的（`https://github.com/GStreamer/gstreamer/commit/4360044a32f3.patch`），没有改动。路径带着上游仓库的前缀 `subprojects/gst-plugins-bad/`，Debian 源码包里插件在顶层，所以用 `-p3` 打 |
| `build.sh` | 在构建机上跑的入口：起一个 Debian 13 的容器（构建机是 arm64，所以是原生编译），调下面两个脚本 |
| `container/deps.sh` | 容器里装编译依赖（约 700 个包，一刻钟）。装完的容器存成镜像 `tyc4a/gst-plugins-bad-deps:trixie`，下次不用再装 |
| `container/build.sh` | 容器里：取 Debian 当前的源码包，打补丁，写 changelog 和 quilt 补丁，`dpkg-buildpackage` |

Debian 自己的那四十来个安全补丁都在。改动的记录留在包里，和别人看 Debian 包时一样：

```sh
apt changelog gstreamer1.0-plugins-bad          # 最上面一条是这里的
zcat /usr/share/doc/gstreamer1.0-plugins-bad/changelog.Debian.gz | head
```

补丁落在源码包里的位置是 `debian/patches/90-tyc4a-v4l2codecs-negotiate-with-first-picture.patch`。

## 构建

```sh
desktop/gst-plugins-bad-tyc4a/build.sh
```

第一次约 20 分钟（装依赖 13 分钟，编译 4–7 分钟），之后 4 分钟左右。产物在 `out/*.deb`（14 个，和 Debian 的一一对应），
编译日志在 `out/build.log`。要装到设备上的是其中两个：`gstreamer1.0-plugins-bad` 和 `libgstreamer-plugins-bad1.0-0`，
它们必须一起装（前者精确依赖后者的版本）。

只连 Debian 的软件源，不连别的。换源码包的版本时脚本会提示：脚本记着"在这台设备上量过的是 `1.26.2-3+deb13u4`"，
Debian 出了新的修订版（比如又有安全更新）照样能编，但那时的产物没有在这台设备上量过。

## 安装、退回、注意事项

设备上装的时候先把 Debian 的原版包留了一份，在 `/root/tyc4a-before-tuning-20261228/gst-stock/`。
带修复的两个包也留了一份，在 `/root/tyc4a-gst-ab/`。

```sh
# 设备上
dpkg -i gstreamer1.0-plugins-bad_1.26.2-3+deb13u4+tyc4a1_arm64.deb \
       libgstreamer-plugins-bad1.0-0_1.26.2-3+deb13u4+tyc4a1_arm64.deb

# 退回 Debian 的原版
dpkg -i /root/tyc4a-before-tuning-20261228/gst-stock/*.deb
```

**这个包没有 `apt-mark hold`。** 版本号里的 `+tyc4a1` 比 Debian 当前的高，日常升级不会动它；
但 Debian 下一次更新这个源码包时（它带着一批 CVE 修复，trixie-security 上很活跃），`apt upgrade` 会把它换掉，
修复就悄悄没了，1080p60 又会卡。发现时重跑 `build.sh` 再装一次即可（几分钟）。
想让它不被换掉就 `apt-mark hold gstreamer1.0-plugins-bad libgstreamer-plugins-bad1.0-0`，代价是收不到这个包的安全更新——
这个取舍留给你定。

## 上机结果（2026-12-28）

内核 7.3.7-tyc4a，Hantro 的 H.264 解码器。工具和条件见 [`tools/video/`](../../tools/video/README.md)。

| 量什么 | Debian 原版 | 带修复 |
| --- | --- | --- |
| 解码器出帧，关时钟，H.264 1080p60 | 32.8 帧/秒 | 87–91 帧/秒 |
| 同上，1920×1088（编码高度和显示高度相同，本来就不拷贝，作对照） | 87.6 | 88–91 |
| 同上，H.264 1080p30 | 35.1 | 94（3 秒窗口） |
| playbin 放 1080p60：屏幕帧率、每秒丢帧、播放进程 | **0.4 帧/秒**（卡死），0.82 核 | **36.9 帧/秒**，每秒丢 5 帧，1.01 核 |
| playbin 放 1080p30 | 30 帧/秒，不丢，0.76 核 | 30 帧/秒，不丢，0.75 核 |

1080p 的解码速率和不用拷贝的 1088p 持平了：那步整帧拷贝没有了。

**1080p60 还不是满帧**：解码器现在够快了，瓶颈换到了显示端——XvImageSink 把画面用 CPU 拷给 X 服务器，上限约 37 帧/秒。
这要换显示路径才能解决（Wayland 下零拷贝，方案 C），见 [`reports/video-plan-20261228/`](../../reports/video-plan-20261228/README.md)。
测量的时候桌面锁着、屏保盖着窗口，A/B 是在同一状态下做的，对比可靠；屏幕亮着时的绝对帧率要人在设备前再看。

## 知道的一个小毛病

打了补丁之后，每个码流开头日志里会多一条：

```
GStreamer-Video-CRITICAL **: gst_video_info_set_format_common: assertion 'format != GST_VIDEO_FORMAT_UNKNOWN' failed
```

原因在 1.26.2 的代码里："要不要拷贝帧"的判断写在 `new_sequence` 末尾，而补丁把协商推迟到了第一帧，
这个判断便赶在协商之前执行，拿到的格式还没填。它只在开头出现一次，实测解码不再拷贝（1080p 和 1088p 同速）。
同一个判断在协商之后再执行时（播放中途分辨率变化）是对的。上游的回移也是这样，这里没有另外改。

## 没验证的

- 屏幕亮着时 1080p60 的画面和流畅度（等用户）。
- H.265：解码器的内核驱动（`kernel-7.3/patches/0007`–`0011`）还没有上机，上机之后 `v4l2slh265dec` 走的是同一段协商代码，预期同样受益。
- 下游不支持 `GstVideoMeta` 时的画面：按上面的原因，开头那一次"要不要拷贝"的判断实际上没有做。常见的显示元件都支持这个元数据，没有逐个试。
