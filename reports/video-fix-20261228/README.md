# 视频修复上机：1080p60 本地播放从卡死到能放；Chromium 的硬解走不通

2026-12-28。用户定的顺序是 A（内核加 H.265 解码器）→ B（回移 GStreamer 的协商修复）→ D（Chromium 的 V4L2 开关）。
A 的产物和检查记在 [`kernel-7.3/README.md`](../../kernel-7.3/README.md) 的"2026-12-28"一节，**还没有上机**；
B 和 D 这一天在设备上做完了，结论在这里。证据：[`evidence-gst.txt`](evidence-gst.txt)、
[`chromium-summary.txt`](chromium-summary.txt)、[`chromium-off.txt`](chromium-off.txt)、[`chromium-on.txt`](chromium-on.txt)、
[`chromium-off.log`](chromium-off.log)、[`chromium-on.log`](chromium-on.log)、
[`chromium-vulkan-compositing.log`](chromium-vulkan-compositing.log)。

设备：主线内核 7.3.7-tyc4a（12-26 编的那份，没有 VDPU346），Debian 13，Mesa 25.0.7，Chromium 156.0.8078.129。
测量时桌面锁着、屏保盖着窗口，没人在屏幕前：**画面没有人看过**，这里的数字都是解码端、显示端的帧率和 CPU。
两组 A/B 都是在同一个屏幕状态下先后做的，对比可靠；屏幕亮着时的绝对帧率要等用户。

## B：GStreamer 的协商修复（等级：已上机）

**改了什么**：把 Debian 的 `gstreamer1.0-plugins-bad` 和 `libgstreamer-plugins-bad1.0-0` 从 `1.26.2-3+deb13u4`
换成同一个源码包加上游一个提交（`4360044a32f3`）重编的 `1.26.2-3+deb13u4+tyc4a1`。怎么编的在
[`desktop/gst-plugins-bad-tyc4a/`](../../desktop/gst-plugins-bad-tyc4a/README.md)。

| 量什么（工具在 `tools/video/`） | Debian 原版 | 带修复 |
| --- | --- | --- |
| 解码器出帧，关时钟，H.264 1080p60（`decrate.py`） | 32.8 帧/秒 | 87–91 帧/秒 |
| 同上，1920×1088，对照：编码高度和显示高度相同，本来就不拷贝 | 87.6 | 87.6–91.1 |
| 同上，H.264 1080p30 | 35.1 | 94（3 秒窗口；8 秒窗口里 600 帧的片子放完了，数字偏低） |
| playbin 放 1080p60（`playstats.py`，20 秒）：屏幕帧率、丢帧、播放进程 | **0.4 帧/秒，卡死**，20.7 秒解了 356 帧，0.82 核 | **36.9 帧/秒**，每秒丢 5 帧，20.2 秒解了 1144 帧，1.01 核 |
| playbin 放 1080p30 | 30 帧/秒，不丢，0.76 核 | 30 帧/秒，不丢，0.75 核 |

结论（已验证）：1080p 的解码速率和不用拷贝的 1088p 持平，那步软件整帧拷贝没有了；1080p60 从卡死变成能放。

**剩下的瓶颈在显示端**：解码器现在每秒能出 90 帧，屏幕上只有 37 帧，是 XvImageSink 用 CPU 把画面拷给 X 服务器的上限
（12-27 的报告里量过）。这要换显示路径（方案 C，Wayland 零拷贝），得人在设备前做。

**留的后路**：Debian 的原版两个包在设备的 `/root/tyc4a-before-tuning-20261228/gst-stock/`，`dpkg -i` 那两个文件就退回去；
带修复的两个包在 `/root/tyc4a-gst-ab/`。没有 `apt-mark hold`：Debian 下一次更新这个包时会把修复换掉，发现后重编重装即可
（4 分钟），取舍见那个目录的 README。

**知道的一个小毛病**：打了补丁后每个码流开头多一条 `GStreamer-Video-CRITICAL … format != GST_VIDEO_FORMAT_UNKNOWN`。
原因：1.26.2 里"要不要拷贝帧"的判断在 `new_sequence` 末尾，补丁把协商推迟到第一帧，这个判断就赶在协商前执行了。
只出现一次，不影响解码速率；上游的回移也是这样。

## D：Chromium 的 V4L2 开关（等级：已上机，结果是不行）

**原先的想法**（12-28 上午的调研）：Debian 的 Chromium 编了无状态 V4L2 解码器，默认先选 VA-API、没有驱动就软解；
加 `--enable-features=PreferV4L2VideoAcceleration` 后日志里看到解码器对 `/dev/video1` 初始化成功（S264，输出 NV12），
就认为能用。**那个结论只看了初始化成功，没有量播放，是错的。**

**实测**（`tools/video/chromium-decode-test.sh`，同一个 1080p30 的片子在循环播放的 `<video>` 里）：

| Chromium 的参数 | 解码器 | 视频 | 浏览器进程的 CPU |
| --- | --- | --- | --- |
| 不加（软解） | 只试 VA-API，没有驱动 | 在放 | 238%（后来一次 150%） |
| 加开关 | V4L2 解码器建起来、设成 NV12，然后失败，**回落软解** | 在放 | 237%（后来一次 145%） |
| 加开关 + `--use-angle=default` | 同上 | 在放 | 231% |
| 加开关 + `--use-angle=gl` | 不试 V4L2 | 在放 | 252% |

加不加开关，播放和 CPU 都一样：**开关没有带来硬解，只是每次多一次失败的尝试。**

**失败的经过**（`chromium-on.log`，按 Chromium 156.0.8078.129 的源码核对过）：

1. 渲染端告诉解码管线"我能直接渲染的格式"里没有 NV12。这由 `gpu_mojo_media_client_linux.cc` 的 `GetPreferredRenderableFourccs` 决定：
   Vulkan 下有 NV12；用 GL 时要有 `supports_nv12_gl_native_pixmap` 才有，这台机器上是假（Mesa 的 EGL 明明有
   `EGL_EXT_image_dma_buf_import`，`eglinfo` 查到的；Chromium 的那一层为什么不算，没有查到底）。于是只剩 AR24 和 BGR4。
2. 解码器输出的是 NV12（`Output (CAPTURE queue) candidate: NV12`），对不上，`video_decoder_pipeline.cc` 就去挂一个"图像处理器"做转换。
3. 两个转换器都失败：
   - GL 的：`gl_image_processor_backend.cc:313 Importing NV12 buffers is not supported`。
   - CPU 的（LibYUV）建起来了，但映射解码帧时 `generic_dmabuf_video_frame_mapper.cc:177 Plane 0 (offset=0 size=3655712) extends past group mapping size 3133440`
     ——Chromium 给这帧算出的平面大小比 V4L2 缓冲区大。3133440 正好是 NV12 1920×1088。这是 Chromium 在 V4L2 MMAP 这条路上的毛病
     （`video_decoder_pipeline.cc` 里那条 Linux 分支还留着 `TODO(wenst@) Test with full Chromium Browser`）。
4. 管线报 5 次 `ImageProcessor error`，回落软解。

Vulkan 路线当天下午也试了（`chromium-summary.txt` 第 4 节）。按 Chromium 的逻辑，Vulkan 下 NV12 算可直接渲染，第 1 步就不会要转换器。
为实验装了 `mesa-vulkan-drivers` 25.0.7（里面有 G52 的 PanVK；Mesa 文档 <https://docs.mesa3d.org/drivers/panfrost.html> 把 G52 列为 Bifrost v7，
并注明实验性的 GPU 上默认拒绝加载，要设 `PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1`），两种组合都不行，试完已卸掉：

| 组合 | 结果 |
| --- | --- |
| ANGLE 走 Vulkan（`--use-angle=vulkan`） | ANGLE 要求 Vulkan ≥ 1.1，PanVK 在 G52 上报的版本更低（`Internal Vulkan error (-9)`），GPU 进程初始化失败后退回软件 GL；没有硬解 |
| 合成走 Vulkan、GL 不变（`--use-vulkan=native`） | NV12 确实被当作可渲染，转换器不再挂出，解码器直接建起 NV12；接着 GPU 进程给这帧建共享图像时找不到能处理 `Y_UV 420` 的 GL 后端（`Could not find SharedImageBackingFactory`），上下文丢失、GPU 进程崩溃，视频停在 0.8 秒报 `PIPELINE_ERROR_DECODE` |

**结论**：在这套图形栈（X11、Mesa 25.0.7 的 Panfrost、Chromium 的 ANGLE）上，Chromium 的硬解不是参数能解决的：
GL 这边导入不了 NV12，Vulkan 这边驱动版本不够。要等 Chromium 或 Mesa/ANGLE 的代码有变化。

**调包怎么处理**：`tyc4a-tuning` 1.9 保留了开关 `TYC4A_CHROMIUM_HWDEC`，**默认 `off`**，原因写在 `/etc/chromium.d/zz-tyc4a-perf` 里。
它只在存在主线内核的无状态解码器时才加参数（`tests/chromium-flags.sh` 在构建机上验过 7 种情况）。
以后 Chromium 或 Mesa/ANGLE 把这两处修好，把开关改成 `on` 就行。

## 这一天我自己的错（按时间）

1. **"加了开关 Chromium 反而放不了视频、CPU 0%"——撤回。** 那是第一版测试工具的错：读 `/proc/<pid>/stat` 时把 `$12` 当成了第 12 个字段
   （bash 里那是 `${1}2`），CPU 时间全是 0；页面的 `<video>` 又带着 `muted`，窗口被盖住时 Chromium 根本不解码。
   两处都改掉之后才有上面这张表。这和纪律第 6 条一样：测量工具先验证——连软解基线都是 0% 的时候就该停下来。
2. 上午调研里"开关有效"的结论只看了初始化的日志，没量播放。
3. GStreamer 包第一次编的时候补丁路径没处理（上游的前缀 `subprojects/gst-plugins-bad/`），13 分钟的依赖白等；第二次 `dch` 调了两次，
   版本号成了 `+tyc4a2`。两次都在装到设备之前发现。
4. 设备上重装调包时被我手工改过的配置文件挡住，包在"已解开未配置"停了约一分钟，带 `--force-confnew` 重装后正常。
5. 报告初稿里写"PanVK 在 2024 年去掉了对 G52 这一代（v6）的支持"，是凭记忆写的。查证后是两处都错：G52 是 Bifrost v7，PanVK 的支持表里有它。
   已改正。所以 Vulkan 路线其实值得试——于是有了上面那两行。

## 下一步

1. A 上机：从 TF 卡试启动带 VDPU346 的内核，需要人插卡；上机后用 `h265-1080p30/60` 两段片子量 `v4l2slh265dec`。
   （12-29 实测：卡这条路不通；改走设备树覆盖，见 [`../vdec-overlay-20261229/`](../vdec-overlay-20261229/README.md)。）
2. C：Wayland 下的零拷贝显示，要人在设备前。
3. 等用户：屏幕亮着时看 1080p60（`~/Videos/tyc4a-test/h264-1080p60.mp4`，用 Parole 放）是不是流畅；画面对不对。
4. Chromium 的硬解：等上游（Chromium 的 V4L2 帧布局、NV12 的导入；或 PanVK 的版本），这里不再追。
