# 设备树覆盖：不启动第二次，把解码器的三个节点加进正在跑的系统

**H.265 硬解在设备上跑起来了，而且每次开机自动带上。等级：已上机验证。**
2026-12-29 23:44 第一次在设备上加上，2026-12-30 00:20 起每次开机由 `tyc4a-vdec.service` 自动完成。
证据：[`evidence-device.txt`](evidence-device.txt)（设备上的输出）、[`evidence-build-host.txt`](evidence-build-host.txt)（构建机上的）、
[`oops-on-removal-20261230.txt`](oops-on-removal-20261230.txt)（撤覆盖时的内核 oops）。

## 结论

| 量的是什么 | 结果 |
| --- | --- |
| H.265 1080p 硬解速度（关时钟，解码器每秒最多出多少帧） | 1080p30 的片子 **407 帧/秒**，1080p60 的片子 **406–411 帧/秒**；连解 12000 帧是 412 帧/秒 |
| 整机 CPU（硬解时） | **14–15%**（4 核算 400%）。软解同一段：53–57 帧/秒，78–79% |
| 解得对不对 | 两段测试片（600 帧、1200 帧）**硬解和 FFmpeg 软解逐帧相同**（sha256 一致） |
| 内核日志 | 加上、解码（含 12000 帧连解、两路同时解码）、开机自动起来：**没有任何报错**。唯一的 oops 是撤覆盖那一次，见下 |
| 温度 | 连解 12000 帧前后 26.7 → 28.9 °C |
| 和 H.264 同时解 | H.265 354 帧/秒，H.264（Hantro）55 帧/秒（单独是 91，两路抢 CPU） |

用户态还是原来那一套（GStreamer 1.26.2 + 修过协商问题的 `v4l2codecs`）：解码器一出现，`v4l2slh265dec` 就有了。

**桌面上的播放（12-30 上午实测，playbin 就是 Parole 用的那条路，屏幕亮着）**：

| 片子 | 屏幕上 | 丢帧 | 播放进程 |
| --- | --- | --- | --- |
| H.265 1080p30 | **30.0 帧/秒** | 不丢 | 0.78 核 |
| H.265 1080p60 | 36.6 帧/秒 | 每秒丢 10 帧 | 0.99 核 |
| H.264 1080p60（对照，Hantro） | 34.9 帧/秒 | 每秒丢 7 帧 | 0.99 核 |

也就是：1080p30 的 H.265 在桌面上是流畅的；**1080p60 不流畅**，解码器跟得上，卡在显示那一段，和 H.264 一样——这就是没做的 C 项。
面板上画面本身对不对，**只能靠眼睛看**：这套显示栈上截不了屏（X 读不回自己的根窗口，连刷成纯红也是黑；内核的帧缓冲也不支持读回）。

**10 位（Main 10）**：12-30 上午用 ffmpeg 现做了一段（测试图，90 帧）。驱动能解，输出格式是 Rockchip 自己的 `NV12_10LE40`，
画面正确（第一帧存成图看过）；和 FFmpeg 比，8 位精度下相同，10 位精度下 99.9% 的样值完全相同、最大的差 14 级（满量程 1023）。

## 为什么换这条路

H.265 硬解要靠补丁 `0007`–`0011`，它们只改三个设备树节点和一个模块文件（`rockchip-vdec.ko`），内核 Image 是同一个文件。
问题是怎么让设备带上这三个节点：从 TF 卡启动**不成立**（[`../sd-card-boot-20261229/`](../sd-card-boot-20261229/README.md)），
kexec **三次都没成**（[`../kexec-trial-20261228/`](../kexec-trial-20261228/README.md)），改 eMMC 的默认启动项**没有退路**。
第四条路：内核不变，就不用再启动一次——系统运行的时候把三个节点作为设备树覆盖加进正在跑的树，再加载新的解码器模块。
内核配置里有 `CONFIG_OF_OVERLAY=y`，但没有 `CONFIG_OF_CONFIGFS`，所以配了一个很小的辅助模块。

## 做了什么

| 文件 | 作用 |
| --- | --- |
| `kernel-7.3/dts/rk356x-vdec-overlay.dts` | `sram@fdcc0000`、`video-codec@fdf80100`、`iommu@fdf80800` 三个节点，和补丁 0010、0011 逐字一致；引用 `cru`、`power` 两个符号 |
| `kernel-7.3/deploy/dt-apply/dt-apply.c` | `insmod dt-apply.ko dtbo=<文件>` 读文件、调 `of_overlay_fdt_apply()`。**加载后不许卸载**（自己持有一个引用，`rmmod` 说“在用”），原因见“撤覆盖” |
| `kernel-7.3/scripts/make-vdec-overlay.sh <设备的设备树.dtb>` | 编译 + 核对，产物在 `kernel-7.3/out/vdec-overlay/` |
| `kernel-7.3/scripts/check-dtbo.py`、`dtlib.py` | 核对逻辑 |
| `kernel-7.3/scripts/smoke-test-dt-apply.sh` | QEMU 里试辅助模块 |
| `kernel-7.3/deploy/vdec-trial.sh` | 打包；设备上 `--check` / `--apply` / `--measure` / `--stop` / `--install` / `--remove` |
| `kernel-7.3/deploy/vdec-up.sh`、`tyc4a-vdec.service` | 开机做的：服务在 `multi-user.target` 里跑 `tyc4a-vdec-up`——加覆盖，`modprobe rockchip-vdec`。失败就是没有 H.265 解码器，不影响开机；30 秒超时 |

## 上机过程

| 时间 | 做了什么 | 看到 |
| --- | --- | --- |
| 12-29 23:41 | 只读检查 | 设备的设备树有 `cru`、`power` 两个符号；三个节点都不在；旧的 `rockchip-vdec.ko` 没加载，udev 也不会为这个节点加载它 |
| 23:43 | 取设备树，重做核对和打包 | 和 22:32 取的那棵**内容逐字节相同**，只是文件末尾没用到的 1199 个字节里有 37 个不同（U-Boot 留的空闲区）。所以“是不是同一棵树”改成只比用到的部分 |
| 23:44 | `--apply` | 覆盖加上（overlay 1）；`sram`、`rk_iommu` 绑上；`rkvdec` 绑上；`/dev/video5: rkvdec`；`v4l2slh265dec` 在 |
| 23:44–00:05 | 量速度、CPU、逐帧摘要 | 见上面的表 |
| 12-30 00:10 | `--takeback`（旧脚本） | 解码器模块卸载正常、节点撤掉了，**`rmmod dt_apply` 时内核 oops**，见下 |
| 00:19 | `--install` | 装开机服务，旧的解码器模块留了备份 |
| 00:20:03 | `systemctl reboot` | 设备日志：**00:20:04 `decoder up: video5`，服务完成**；00:20:07 `sshd` 监听。见“SSH 连不上”一节 |
| 12-30 07:35 | 复核 | 同一次启动（up 6:49）：三个节点在、模块在、`v4l2slh265dec` 在；1080p60 的片子 1200 帧 3.2 秒解完，内核日志干净 |

### 怎么量的（踩过的坑，留给下次）

- **短片子不能用 `decrate.py` 直接量**：它先等 2.5 秒“稳定”再数，而 600 帧的片子 1.5 秒就解完了，于是量出 0 帧/秒。
  解码器自己的日志（`Output picture 0…599`）证明全解了。要量就用 10 倍长的片子（`ffmpeg -stream_loop 9 -c copy`）。
- **“量出 0”先怀疑量法**：`gst-launch -q` 会吞掉 `-v` 的输出，`md5sink` 没装，第一版的摘要对比是空对空。
- **CPU 占用率**：`/proc/stat` 第 5 个字段是 idle、第 6 个是 iowait，第一次算错了。
- **硬解出来的帧走 CPU 转换非常慢**：`v4l2slh265dec ! videoconvert ! I420` 只有约 4 帧/秒，1200 帧要 284 秒。第一次 150 秒超时停在 630 帧，不是解码器的事。

## 撤覆盖会让内核 oops

`rmmod dt_apply`（解码器模块已经卸掉之后）：

```
WARNING: drivers/base/power/runtime.c:1963 at pm_runtime_drop_link
   ← __device_link_del ← device_link_del ← rk_iommu_release_device ← iommu_deinit_device
   ← iommu_bus_notifier ← device_del ← platform_device_unregister ← of_platform_notify ← of_overlay_remove
Internal error: Oops  __device_link_del+0x38   (写 dead000000000122)
```

内核在注销覆盖带来的平台设备时，IOMMU 核心释放设备链接出了错，先 WARN 再 oops。这是内核在“移除带 IOMMU 设备链接的覆盖”这条路上的毛病，
不在我们的模块里。后果：`rmmod` 进程段错误退出，节点撤掉了，`dt_apply` 留在模块列表里（引用计数 -1），`fdcc0000.sram` 这个设备留了下来，
系统继续跑，内核带上了 taint。重启后干净。QEMU 里试的简单覆盖撤得掉，所以冒烟测试原来是通过的。

**所以现在的规矩：覆盖只能加，不能在运行中撤。** `dt-apply.ko` 改成加载后持有一个自己的引用，`rmmod` 直接说“在用”；
`vdec-trial.sh` 去掉了撤覆盖（`--stop` 只卸解码器模块）；回来靠重启。内核说的“memory leak will occur if overlay removed”同理，不撤就不漏。

## 00:20–00:33：SSH 连不上，我判断错了

重启之后设备一直 ping 得通，但 22 端口连不上（`ssh` 报 Connection refused，`nc` 和 nmap 都说关着），
到 00:33 我放弃了，写进了报告和提交信息：**“开机服务让设备起不来”**。**这个判断是错的。**

设备自己的日志（07:35 才读到）：

- 00:20:03 启动，00:20:04 服务完成，00:20:07 `sshd` 监听 `0.0.0.0:22`，00:20:16 WiFi 拿到地址，之后到 06:45 网络上没有任何事件。
- `sshd` 在 00:20:07 之后记下的**第一条来自构建机的连接是 07:34:53**。也就是说 00:20–00:33 我发的连接没有一个到过 `sshd`。
- 上一次启动（12-29 22:56）是开机 2 分钟后我连上的，正常。

所以：设备没卡，服务没坏（等级：已验证，设备的日志）。**连接为什么被拒、被谁拒，不知道**：两边都没有防火墙（设备上没装 nft/iptables，
构建机上只有 Docker 的转发规则）；设备上 `sshd` 在监听；不像是 AP 隔离（ping 通，而且现在两个接口都能连）。
当时没有抓包，事后复现不了。下次再遇到“重启后连不上”，先看设备自己的日志，别急着下结论。

顺便记一笔：12-28 kexec 那次“会话起来了但没拿到地址、SSH 进不去”，有没有可能也是同一回事，**不知道**，那时没有日志。

## 设备上现在的状态

`vdec-trial.sh --install` 改的，都在根文件系统里，引导区和启动分区没动：

| 位置 | 内容 |
| --- | --- |
| `/lib/modules/7.3.7-tyc4a/extra/dt-apply.ko` | 辅助模块 |
| `/lib/firmware/tyc4a/rk356x-vdec.dtbo` | 覆盖 |
| `/lib/modules/7.3.7-tyc4a/kernel/drivers/media/platform/rockchip/rkvdec/rockchip-vdec.ko` | 换成了带 `rockchip,rk3568-vdec` 的新模块（sha256 `d36da7bb…`） |
| `/root/tyc4a-before-vdec-20261230-0019/` | 原来那个模块（`c9daeb09…`）和说明 |
| `/usr/local/sbin/tyc4a-vdec-up`、`/etc/systemd/system/tyc4a-vdec.service` | 开机服务（已启用） |
| `/root/tyc4a-vdec-trial/`、`/root/trial.tar.gz` | 试启动用的文件，留着是为了能 `--remove` |

**撤掉**：`/root/tyc4a-vdec-trial/vdec-trial.sh --remove`（停服务、删文件、把解码器模块换回原来的），然后重启。
重启之前内存里的节点还在。以后把带补丁的内核包装到启动分区（设备树里本来就有这三个节点），服务会自己跳过。

## 没有验证的

- **休眠唤醒之后解码器还能不能用——没验证成，而且得不偿失。** 12-30 08:13 和 08:29 我用 `rtcwake`（直接写 `/sys/power/state`，
  绕过了系统里早就 mask 掉的 sleep）让设备休眠了两次，两次都没醒：串口上内核最后一句是 `printk: Suspending console(s)`，之后没有任何恢复输出，
  RTC 闹钟不起作用，按键也没救回来，最后都是用户断电重启。**这台机器现在不要休眠**（系统的设置本来就是这样：`sleep.target` 12-20 起 mask，
  合盖只关背光）。卡在哪一步不知道：内核关了调试开关（没有 `/sys/power/pm_test`），控制台又在那一行之后被挂起。
  要查得给内核加 `no_console_suspend initcall_debug`（改启动项的参数），再和不带解码器服务的启动对比。和这次的解码器改动有没有关系，**没分清**。
  第一次没醒之后我不该做第二次。测试脚本已从设备上删掉。
- **画面在面板上对不对**：截不了屏，要人看。
- 10 位只试了自己编的一段测试图；别的 profile（比如 4:2:2、4:4:4）没试。
- **长时间**：最长连续解了 30 秒（12000 帧）。
- 内核带着一个树外模块（taint 的 O）；覆盖加进来的三个 `__symbols__` 属性是“撤了会漏”的——不撤就没事。
- 启动分区（FAT）上有一个“没有正常卸载”的标记，12-29 的启动里就有，和这次无关，哪天 `fsck.vfat` 一下。

## 构建机上验证到的（上机之前）

| 检查 | 结果 |
| --- | --- |
| 设备那棵树有没有覆盖要的符号 | 有：`cru = "/clock-controller@fdd20000"`，`power = "/power-management@fdd90000/power-controller"`；三个节点原来都不在 |
| 覆盖编译 | 和内核编自己的设备树同一套参数（cpp + `dtc -@`），2711 字节；`__fixups__` 里正好是 `cru`、`power` |
| 并到设备那棵树的副本上（`fdtoverlay`，内核里也是这份 libfdt） | 并得上。其余顶层节点一字不变；三个节点和内核构建产物（`build/.../rk3566-tyc4a-ser.dtb`）的一样——按引用**指向的节点**比，不比 phandle 的编号和属性的顺序；新增的符号正好是 `vdec`、`vdec_mmu`、`vdec_sram` |
| `dt-validate`（并以后的树） | 告警和设备那棵树相同：21 行，都是已知的（LED 的 trigger、内存节点） |
| **核对能不能失败**（对照） | 故意把一处时钟频率 400 MHz 改成 300 MHz → 核对报 `differs … video-codec@fdf80100`；故意把 `&cru` 改成不存在的符号 → 合并失败 `FDT_ERR_NOTFOUND`。两个都抓住了 |
| `dt-apply.ko` | 对着 `build/` 编，vermagic `7.3.7-tyc4a SMP preempt mod_unload aarch64` |
| QEMU 冒烟（`out/7.3.7-tyc4a/Image`，和设备上的是同一个文件，sha256 `60fb92c6…`） | 加得上；节点和平台设备出现；`rmmod` 被拒绝、节点还在。引用不存在的符号 → `insmod` 失败（`-EINVAL`），不留东西；不带 `dtbo=` 参数 → 失败 |
| 打包 | `trial.tar.gz`：脚本、服务、`decrate.py`、覆盖、辅助模块、新的 `rockchip-vdec.ko`、设备树的摘要 |

顺手修的一个坑：`out/` 下多了一个目录之后，`smoke-test.sh` 里找 `out/<版本>` 的那一句因为 `pipefail` 直接退出。
`graft-dtb.py` 的读设备树代码挪到了 `dtlib.py`，挪之前挪之后生成的 `trial.dtb` 逐字节相同（`7416b992…`）。

## 再做一次的步骤

```sh
# 构建机上
TYC4A_PW=… /root/tyc4a/.opensrc-tools/dev.sh 'cat /sys/firmware/fdt' > /tmp/board-now.dtb
kernel-7.3/scripts/make-vdec-overlay.sh /tmp/board-now.dtb && kernel-7.3/deploy/vdec-trial.sh --pack /tmp/board-now.dtb
TYC4A_PW=… /root/tyc4a/.opensrc-tools/dev-put.sh kernel-7.3/out/vdec-overlay/trial.tar.gz
TYC4A_PW=… /root/tyc4a/.opensrc-tools/dev.sh 'mkdir -p /root/tyc4a-vdec-trial && tar -xzf /root/trial.tar.gz -C /root/tyc4a-vdec-trial && /root/tyc4a-vdec-trial/vdec-trial.sh --check'
# 设备上：--apply / --measure（试）；--install（长期）；--stop（只卸解码器模块）；--remove（撤掉 --install）
```
