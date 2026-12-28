# 视频方案：调研和实测（1080p60、H.265、网页视频）

2026-12-28。对应需求 KR-05、KR-06、AP-05、AP-06、AP-31 和任务 B-05、B-07。
依据是三路联网调研（结论都回到源码、补丁序列或发行说明上核对过）和设备上的实测。来源列在文末。

## 结论

1. **1080p30 的 H.264 现在就能硬解、满帧**（30.1 帧/秒不丢帧，播放进程 0.86 核）。**1080p60 放不了**，是两处瓶颈叠在一起：
   解码器元件在 1080p 上逐帧软件拷贝（GStreamer 1.26.2 的一个缺陷），以及 X11 桌面把画面用 CPU 拷给 X 服务器（上限约 35 帧/秒）。
2. **H.265 硬解**：给内核打一组 5 个补丁（VDPU346，v6，187 行）就有解码器了，GStreamer 1.26.2 已经带着对应的 `v4l2slh265dec`。
   没有打上之前这事在内核里缺的只是一组补丁，不是“要么移植厂商 MPP 驱动、要么等主线”——仓库里以前的说法不对。
3. **网页视频**：Debian 的 Chromium 编了无状态 V4L2 硬解后端，默认却先选 VA-API（这台机器没有），所以落到软解。
   加一个启动开关后，它的日志显示解码器对 `/dev/video1` 初始化成功。真正解码时的画面和 CPU 还没验证（见“Chromium”）。
4. **mpv 和 VLC 在主线内核上只能软解**：FFmpeg 上游没有无状态 V4L2 解码器，只有 LibreELEC、ROCKNIX 这类发行版自己打的补丁。

## 1080p60 的两处瓶颈

### 解码端：GStreamer 1.26.2 在“要裁剪”时逐帧拷贝（源码和日志都核实了）

解码器输出的缓冲按 16 行对齐，1920×1080 的片子解出来是 1920×1088，要裁掉 8 行。`v4l2codecs` 的 H.264 元件
（`sys/v4l2codecs/gstv4l2codech264dec.c`）在新序列时这样判断：

```c
/* Check if we can zero-copy buffers */
if (!self->has_videometa) {
  ... if (coded layout != display layout) {
    GST_WARNING_OBJECT (self, "GstVideoMeta support required, copying frames.");
    self->copy_frames = TRUE;
```

- `has_videometa` 表示下游在分配查询里声明支持视频元数据。支持就不拷贝，缓冲作为 dmabuf 直接往下传。
- 1.26.2 的毛病：码流带 `codec_data` 时，协商发生在解码器输出垫**还没链上**的时候，分配查询打到空垫上，
  `has_videometa` 保持假。所以**不管下游是谁**，裁剪的流都拷贝。设备上的日志对上了：1080p 的片子有那条警告，
  1088 行的没有；拷贝时解码上限 39–41 帧/秒，不拷贝时 115 帧/秒。
- 上游 2026-11 修了：MR 12917“negotiate with the first picture”，回合到 1.28 分支（MR 12940），**1.28.9 起才有**。
  1.26.x 全系没有；Debian 13 是 1.26.2，backports 里也没有更新的；Debian sid 是 1.28.10。
- 我试过绕开：不走 playbin，用显式管线（下游 `fakesink`、`videoconvert`、`fpsdisplaysink`），**警告都在，照样拷贝**。
  唯一不拷贝的下游是 `v4l2convert`（它走板上的 2D 加速器 RGA），但 RGA 这条路更慢：1080p30 只有 24.6 帧/秒。

### 显示端：X11 桌面走 CPU 拷贝，GPU 输出在这个桌面上不可用

| 路径（1080 行或 1088 行 60 帧的硬解流） | 屏幕帧率 | 丢帧/秒 | 说明 |
| --- | --- | --- | --- |
| `fpsdisplaysink` → XvImageSink（播放器的默认） | 23.8 | 11.3 | 解码器出了 52 帧/秒， sink 只接得住约 35 帧；CPU 拷贝 + 软件色彩转换 |
| `glimagesink`，1088 行（不触发解码器拷贝） | 0.8 | 20.0 | GL 是硬件的（GLX，`Mali-G52 r1`），照样慢 |
| `glimagesink`，1080p30 | 0.6 | 12.8 | 同上 |

调研里猜 `glimagesink` 慢是因为落到了软件渲染，实测**不是**：它拿的是硬件 GL。原因没有查清（怀疑 X 的窗口合成）。
零拷贝的正路是 Wayland 会话 + `waylandsink`（dmabuf 直接给合成器）；XFCE 4.20 的 Wayland 会话是实验性的，
Debian 13 里要用 labwc 做合成器。`kmssink` 能直接扫描输出，但会接管显示器，不能在桌面里用。

## H.265：VDPU346 补丁

- “media: rockchip: rkvdec: add support for the VDPU346 variant”系列：v1（2025-12-06，Christian Hewitt）到
  **v6（2026-11-21，Daniel Golle，5 个补丁）**：绑定文档、rkvdec 驱动的 VDPU346 变体（H.264 + H.265，最大 4096×2304）、
  vdpu381 的读缓存、RK356x 的设备树节点、解码器时钟 400 MHz。绑定有 Acked-by，驱动有 Nicolas Dufresne 的 Reviewed-by。
- **7.3 和 7.4-rc 都没有合入**，要自己打。`chewitt/linux` 的 `rockchip-7.3.y` 分支带着它（基于 7.3.4）；
  alkaid-ops 的 Z96A 构建里有拆好的三个补丁文件（给 7.2 用的）。
- 能力（NanoPi R5C，RK3568，GStreamer 1.28.7）：H.264 1080p 197 帧/秒，H.265 2160p 92 帧/秒、Main10 77 帧/秒。
- 已知问题（v6 的说明信里写的）：FFmpeg 的 v4l2-request 硬解加速不设 HEVC 的 ST/LT RPS 控制项，在这颗解码器上解出来是错的；
  一次解码错误可能以 IOMMU 页错误和 oops 收场（修复另在排队）。
- **我没有核实的一点**：这 5 个补丁能不能干净地打到我们的 7.3.7 树上（抓取那个分支超时了，没试成）。

## Chromium

- Debian 的 arm64 构建（`debian/rules`）：`use_v4l2_codec=true use_vaapi=true`，两套后端都编了。
  源码里 `media/base/decoder.cc` 的选择逻辑：两套都在时看 `PreferV4L2VideoAcceleration` 这个开关，**默认关 → 选 VA-API**。
  这台机器没有 VA 设备，于是软解。和 X11 还是 Wayland 无关。
- 设备上实测：加 `--enable-features=PreferV4L2VideoAcceleration` 之后，Chromium 的日志里有

  ```
  v4l2_device.cc:160 OpenFDForType(): Using device /dev/video1 for type: 0
  v4l2_video_decoder.cc:470 InitializeBackend(): Using a stateless API for profile: h264 high and fourcc: S264
  v4l2_video_decoder.cc:660 SetupOutputFormat(): Output (CAPTURE queue) candidate: NV12
  ```

  不加开关时日志里没有任何 V4L2 的行。GPU 进程要能读写 `/dev/video1` 和 `/dev/media0`，桌面用户在 `video` 组里，权限是够的。
- **没验证的**：真正解码下去时的画面、CPU 和帧率。原因在下面。
- **当天下午的更正：这个开关做不到硬解。** 量了播放才看到，上面那三行之后紧跟的是转换器失败
  （`Importing NV12 buffers is not supported`、`Failed to map input FrameResource`），管线报错后回落软解，
  CPU 和不加开关一样。本报告里凡是按“开关有效”推出来的话（方案 D 一行）都不成立。
  经过和数字在 [`reports/video-fix-20261228/`](../video-fix-20261228/README.md)。
- H.265：源码里 H.265 的无状态后端是编进去的（`enable_hevc_parser_and_hw_decoder`），等内核有了 H.265 解码器才能试。

### 我在测试里绕的弯（记下来，免得再犯）

带窗口的 Chromium 在设备上“视频一直停在加载中”，我一度怀疑是这个桌面上的 Chromium 有毛病。实际上当时
**屏保开着**（X 已经空闲 43 分钟，最上层是一个全屏的 `xfce4-screensaver` 窗口），测试窗口是真的被盖住了，
Chromium 的“被遮挡的窗口降速”在起作用。无头模式下同一个页面一路播到“正在播放”。这个结论已撤回。
屏保带密码锁，我没有去解；所以画面层面的验证要等桌面解锁。

## 方案（按建议的顺序）

| | 做什么 | 解决什么 | 代价和风险 | 验证方法 |
| --- | --- | --- | --- | --- |
| **A. 内核打 VDPU346**（任务 B-04） | 给 7.3.7 打那 5 个补丁，作为补丁 `0007` | H.265 硬解（需求里是“必须”）；H.264 也可以改走 rkvdec | 重编内核约 25 分钟；从 TF 卡试启动需要人在设备前插卡；解码出错时的 oops 是已知问题 | `gst-inspect-1.0 v4l2slh265dec`；用 `h265-1080p30/60` 两段测试片量帧率和 CPU |
| **B. 回移 GStreamer 的协商修复** | 把 MR 12940（约 40 行）打到 Debian 的 1.26.2 源码包上重建 `gstreamer1.0-plugins-bad` | 去掉解码端的逐帧拷贝；1080p 省一个核的 CPU；60 帧的解码上限从 40 提到 100 以上 | 在构建机上编一个 Debian 包；之后 Debian 更新这个包时要跟着重打 | 日志里不再有“copying frames”；`1080p60` 用 `decrate.py` 量解码上限 |
| **C. Wayland 会话做零拷贝显示**（任务 B-07） | 装 labwc，登录 XFCE 的 Wayland 会话，播放器用 `waylandsink` | 显示端的 CPU 拷贝，60 帧能满帧 | XFCE 的 Wayland 会话是实验性的，有些功能不工作；要人在设备前看 | 60 帧片子的帧率和 CPU |
| **D. Chromium 开硬解**（下午实测：**不行**，回落软解；开关留在调包里，默认关。见 [`video-fix-20261228/`](../video-fix-20261228/README.md)） | 启动参数加 `--enable-features=PreferV4L2VideoAcceleration`（放进调包的 `/etc/chromium.d/`） | 网页视频 H.264 硬解 | 很小 | 桌面解锁后看画面、`chrome://gpu`、播放时占不占 `/dev/video1` |

A 和 B、D 互不依赖。**只做 B 不做 C，1080p60 仍然到不了满帧**（显示端上限约 35 帧）。
A 做完之后 H.264 可以选走 rkvdec，那时 B 的问题对 H.264 就绕开了——两边都做最稳。

不建议走的：mpv 配 v4l2-request 补丁版的 FFmpeg（补丁没合入上游，工作量中等，API 还在变）；`glimagesink`（这个桌面上不可用）；
`v4l2convert`（RGA 更慢）。

## 来源

- GStreamer：`gstv4l2codech264dec.c`（1.26.2）；MR 12917 <https://gitlab.freedesktop.org/gstreamer/gstreamer/-/merge_requests/12917>；
  1.28 发行说明 <https://gstreamer.freedesktop.org/releases/1.28/>；MR 9315。
- VDPU346：v6 <https://lkml.indiana.edu/2611.2/19792.html>；<https://github.com/chewitt/linux>（`rockchip-7.3.y`）；
  <https://github.com/alkaid-ops/armbian-build-sunniwell-Z96a>；ROCKNIX 的 `rockchip-0176`、`0177` 补丁。
- Chromium：<https://sources.debian.org/data/main/c/chromium/156.0.8078.159-1/debian/rules>；
  `media/base/decoder.cc`、`media/gpu/v4l2/v4l2_video_decoder.cc`、`media/mojo/services/gpu_mojo_media_client_linux.cc`；
  Chromium issue 372630272。
- FFmpeg：<https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/20847>（未合入）；LibreELEC 和 ROCKNIX 的 ffmpeg `package.mk`。
- 显示：GStreamer 1.24 发行说明（DRM modifier 协商）；`kmssink` 文档；Xfce 4.20 介绍（Wayland 会话用 labwc）；
  Collabora 关于 v4l2codecs 和 Panfrost YUV 的文章。

实测用的工具在 [`tools/video/`](../../tools/video/README.md)。
