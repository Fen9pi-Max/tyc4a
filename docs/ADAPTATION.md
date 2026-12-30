# 全面对标 Z96A：内核、U-Boot、桌面

记录时间 2026-12-20，2026-12-21 更新；作者 ZCode（GLM），执行端 user。

目标：以 Z96A 镜像的发布说明为标准，把 TYC4A 的内核、U-Boot、桌面系统做到同一水平。
设备地址 192.168.68.77。每完成一个小任务就推送代码并更新本文末尾的进度。

证据等级和 [`STATUS.md`](STATUS.md) 一样分三档：**实测**（有设备上的记录）、**产物**（只有代码或
构建出的文件）、**未知**。本文里凡是写"Z96A 的做法"的，都是直接从 Z96A 镜像文件里读出来的，
不是转述发布说明。

**2026-12-26 晚的状态一句话：主线 7.3 内核在设备上启动、联网，内屏点亮、桌面带 GPU 加速跑起来，是当前的默认启动项**；
`check-kernel.sh` 63 项正常、0 项失败。还没做的：HDMI 接显示器验证、声音试听、休眠、不带串口的日常变体、超频、桌面适配包。
白天两次试启动失败的原因靠串口定位了：I2C0 中断风暴（主线 I2C 驱动清不掉热重启留下的一个挂起位），补丁 `0004` 修掉；
另外修了守卫自己的一个死锁。经过和每一轮的证据见 [`kernel-7.3/README.md`](../kernel-7.3/README.md) 的"上机结果"。
要回 5.10：设备上 `/root/tyc4a-7.3/install-kernel.sh --set-default=previous` 再重启；设备联系不上时用串口 SysRq，
见 [`tools/serialweb/`](../tools/serialweb/README.md)。

## 一、依据：发布说明逐条

| 组 | 条目 |
| --- | --- |
| 基线 | Armbian 主线 26.11.0-edge；U-Boot 主线 2026.07；内核 主线 7.3.0-rc6；开源 ATF 主线 2.14 |
| 1005 | 1 U-Boot 增加屏幕显示、键盘驱动、加载 U 盘文件系统启动；2 CPU 最高频率 1.992G → 2.208G；3 GPU 最高频率 800M → 1G；4 U-Boot 阶段频率 816M → 1.4G；5 修好 Chromium 网络视频硬解；6 砍掉根文件系统里的 snap |
| 1007 | 1 优化电池电量计算；2 修复 HDMI 显示；3 修复"设置-声音-测试"；4 修复 USB 3.0 接口速度；5 加入 CPU/GPU 温度控制服务；6 修复桌面自动时区 |
| 1008 | 1 内核升级到 7.3.0-rc6；2 U-Boot 增加 loader 命令 |
| 1011 | 1 修复 loader/maskrom 命令，无损进入/退出刷机模式；2 修复蓝牙；3 流畅度：启动服务顺序、多 app 缓存改到 DDR、加快网页视频加载；4 CPU 默认性能模式，GPU 最低频率 400M；5 修复摄像头；6 开机默认开启 adb |
| 1013 | 增加 XFCE 镜像 |
| 用法 | 用 eMMC 上的 U-Boot 从 U 盘根文件系统启动（`setenv boot_targets; boot`）；不超频的配置文件 |

## 二、调研结论：Z96A 各项是怎么做的

### 2.1 内核

| 项 | 结论 | 证据 |
| --- | --- | --- |
| 镜像里的内核 | `7.3.0-rc6-edge-z96a`，设备树是 DC 供电版的 `rk3568-z96a.dtb`（RK817），不是 Type-C 版 | 实测：读镜像 `/boot` |
| 超频频点 | 设备树里 CPU 加了 2088 MHz@1.225 V、2208 MHz@1.3 V；GPU 加了 900 MHz@1.05 V、1000 MHz@1.1 V。默认可用，靠 `/etc/default/cpufrequtils` 的 `MAX_SPEED` 限频来"不超频" | 实测：反编译镜像的 dtb |
| 公开的源码 | `yjun123/linux` 的分支 `add_sunniwell_z96a_typec_sc8886s_v7.3.y`，提交 `f08fe8e48f83797085d44bae4c80682e846181b4`。内容是上游 v7.3.7（`c75c928bb4af`）加 30 个文件的补丁 | 实测：逐文件比对 |
| 那 30 个文件是什么 | RK3568 的 eDP 支持和 naneng eDP PHY（上游预计 7.5 合入）、ES7202 音频 ADC、SC8886S 充电芯片和电量计（在主线 bq257xx 驱动上扩展）、Z96A Type-C 设备树、设备树绑定 | 实测 |
| 镜像那一版内核的源码 | 没有公开。镜像记录的构建仓库 `Evaneee/armbian-rp2` 的 `main`、`rp3576-work` 分支里都没有 Z96A 的板级文件，提交号带着 `-dirty` | 实测 |
| 镜像内核里的厂商驱动 | 模块目录里有 `drivers/video/rockchip/mpp`：所谓"主线 7.3"之外，另编了 Rockchip 厂商的 MPP 视频解码驱动 | 实测：列镜像的 `/lib/modules` |

### 2.2 U-Boot 和 ATF

| 项 | 结论 | 证据 |
| --- | --- | --- |
| 来源 | 主线 v2026.07（`ece349ade2`）加一个**没有公开**的板级补丁目录 `v2026.07/board_z96a-rk3568-laptop` | 实测：镜像里的 `u-boot-metadata.sh` |
| ATF | 主线 2.14，版本串 `v2.14.0(release):armbian` | 实测：拆开 FIT 读 `bl31` |
| DDR 初始化 | rkbin 的 `rk3568_ddr_1560MHz_v1.13_maskrom.bin`，SPL 是主线的 | 实测：`u-boot-rockchip.bin` 里的字符串 |
| 配置要点 | 环境变量不保存（`ENV_IS_NOWHERE`）；`bootcmd=bootflow scan -lb`，先 `usb start`；启动顺序 `mmc0 usb`，**不含 SD 卡**；开了 USB 键盘、显示（`DRM_ROCKCHIP`、eDP PHY、HDMI）；内置 `bootflow` 菜单 | 实测：`u-boot-config-target-1` |
| 屏幕显示 | 用的是 Rockchip **厂商 U-Boot 的 `drivers/video/drm/` 驱动栈**（二进制里有 `rockchip_display_helper.c`、`analogix_dp`、`rockchip_edp_phy`），主线 2026.07 里没有。控制设备树由内核设备树加 U-Boot 覆盖层编出 | 实测：二进制字符串、反编译 FIT 里的 dtb |
| loader / maskrom 命令 | 自定义命令：往启动模式寄存器写 `BOOT_LOADER` / `BOOT_BROM_DOWNLOAD`，再走 PSCI 复位。下一次启动由 Boot1 接管进入刷机模式。补丁没有公开 | 实测：二进制里的帮助文本 |
| U-Boot 阶段 1.4G | 主线的时钟驱动在 U-Boot 本体里把主频设成 `APLL_HZ`（816 MHz）；补丁应该改的是这个值，没有公开 | 推测 |
| TYC4A 原厂 FIT 的样子 | binman 默认布局（头部 0xe00，载荷紧跟其后），U-Boot 载荷地址 0x800000，厂商 bl31 共 6 段，config 的 compatible 是 `sunniwell,z96a-rk3568-laptop-v2` | 实测：拆开 `production-fit-0x4000.itb`（2026-10-20 从设备 eMMC 转储的） |

### 2.3 桌面

都在镜像的根文件系统里，逐个读过了：

| 功能 | 文件 |
| --- | --- |
| CPU 性能模式、不超频 | `/etc/default/cpufrequtils`（`GOVERNOR=performance`，`MIN_SPEED=408000`，`MAX_SPEED=2208000`）。镜像里没有装 `cpufrequtils` 包，是 Armbian 的 `armbian-hardware-optimization` 读它 |
| 温度控制 | `/usr/local/bin/z96a-thermal-guard`、`z96a-thermal-guard.service`、`/etc/default/z96a-thermal-guard`（86.5 °C 降频，88 °C 硬限，82 °C 以下恢复） |
| GPU 最低频率 400M | `/etc/udev/rules.d/90-z96a-gpu-minfreq.rules` |
| 合盖息屏 | `z96a-lid-blank` 及其服务、`/etc/systemd/logind.conf.d/10-z96a-lid.conf` |
| 默认 adb | `z96a-adb`、`z96a-adb.service`，adbd 是自带的二进制 `/usr/local/bin/adbd` |
| 自动时区 | `z96a-geoip-timezone`，挂在 GNOME 的定位开关上 |
| 声音测试 | `z96a-ensound`、`z96a-set-pipewire-sink`、`speaker-route.service`、wireplumber 的 lua 脚本 |
| 蓝牙 | `z96a-bt-fw-link`、`/etc/z96a/z96a-bt`（RTL8821CS 关掉 Secure Connections 的绕法）、`z96a-bt-ready.service` |
| Chromium 硬解 | 一条链：厂商 MPP 内核驱动 + `librockchip-mpp`、`libv4l-rkmpp`（Ubuntu PPA 的 noble 包）+ 打了 `+rkmpp` 补丁的 Chromium 132 |
| app 缓存放内存 | `/usr/lib/systemd/user-environment-generators/90-z96a-xdg-cache` |

### 2.5 设备上读到的事实（2026-12-21）

设备凌晨回到局域网，下面的都是只读取证，等级实测。

| 项 | 结果 |
| --- | --- |
| 引导链 | LBA 64–32767（loader 加 FIT）转储后和 10 月的转储逐字节一致：loader 就是 `production-loader-0x40.bin`，FIT 就是原厂那份。loader 镜像到 LBA 456 结束，之后到 LBA 16384 全是零，U-Boot 没往 eMMC 上存环境变量 |
| 启动分区 | 512 MB，用了 33 MB；`extlinux.conf` 的默认项是 `serial-v6`，旧条目里的 `root=PARTUUID` 是过期的（它的 initramfs 靠逐个挂载找根），eMMC 根分区的真实 PARTUUID 是 `aadfed43-83a7-49b5-9f96-e667753181f0` |
| 充电芯片 | SC8886 的寄存器表和主线驱动的 "BQ25703A" 一致（最高充电电压在 0x04），和 Z96A 的 SC8886S 不同。细节在 [`kernel-7.3/README.md`](../kernel-7.3/README.md) |
| 固件 | WiFi 要的 `rtw88/rtw8822c_fw.bin`、蓝牙要的 `rtl_bt/rtl8822cs_*` 设备上都有 |
| 现有系统 | Armbian 26.8.3 trixie，XFCE 4.20 + lightdm，NetworkManager，PipeWire 1.4，chromium 156。没有 `adbd`、`cpufrequtils`、`firmware-realtek` 这三个包；`/etc/default/cpufrequtils` 在，`ENABLE=false` |
| 5.10 专用服务 | `audio-fix-boot`、`audio-guard-resume`、`lid-suspend`、`charge-led`、`typec-rebind`、`usb-vbus-fix`、`wifi-guard` 七个，都是给厂商内核擦屁股的，7.3 上不该跑 |
| initramfs | 设备现有的是静态 busybox 1.37（Ubuntu 的包），awk、mktemp、findfs、sed、grep 都有 |
| 看门狗 | DW 看门狗注册了但没人喂（systemd 的 `RuntimeWatchdogSec` 没开） |

### 2.6 TYC4A 和 Z96A 的关系

Z96A 的公开文档（`yjun123/e-waste`，`sunniwell-z96a`）写明 TYC4A 是它的后续产品。两块板子很像，
所以 Z96A 的主线移植是 TYC4A 最合适的起点，差别只在下面这些地方：

| | Z96A Type-C 版 | TYC4A |
| --- | --- | --- |
| SoC | RK3568 | RK3566 |
| 内存 | LPDDR4X | DDR3L |
| PMIC | RK809-5 | RK809 |
| CPU 供电 | TCS4525（`tcs,tcs4525`） | SYR827（`silergy,syr827`） |
| 充电芯片 | SC8886S | SC8886（地址同为 0x6b，在 I2C5 上） |
| 电量计 | 没有，靠充电芯片 | CW2015（I2C5 0x62） |
| Type-C | HUSB311，I2C0，带 USB 3 数据 | HUSB311，I2C5，只有 USB 2 |
| 无线 | RTL8822CS | RTL8822CS |
| 键盘 | SH61F83Q，USB 6080:8060 | 同款 |
| 显示 | eDP 14"、HDMI | eDP 1920x1080、HDMI |
| 语音 | ES7202 ×3 | RK809 自带 codec |
| 调试串口 | UART2，板上留了座 | UART2 引到 SD 卡焊盘，没有座 |
| 引导链 | 自己编的 `u-boot-rockchip.bin` | 原厂 MiniLoader（LBA 0x40）+ FIT（LBA 0x4000） |

### 2.7 性能实测：哪些硬件没在干活（2026-12-26）

想弄清 TYC4A 的硬件性能有多少没用上，在设备上量了一遍。设备上跑的还是 5.10（`5.10.160+`，10 月 20 日编的排障内核）
加 Armbian trixie 桌面。数都是在这台设备上量的。"原因"一栏写**实测**的有内核日志或对照实验撑着，
写**猜测**的还没做判别实验。

| 单元 | 现状 | 原因 | 等级 |
| --- | --- | --- | --- |
| CPU 4×A55 | 408 MHz–1.992 GHz，调度策略 ondemand；sha256 单核 752–797 MB/s，四核同时各约 770 MB/s | 在用。内核没开 KASAN、lockdep 这类拖速度的选项 | 实测 |
| GPU Mali-G52 | **在 5.10 上没用上**。X 服务器日志 `Refusing to try glamor on llvmpipe`，Chromium 的 GPU 进程没打开任何渲染节点 | 设备上跑的这个内核没编 `CONFIG_DRM_PANFROST`，只编了原厂的 `MALI_BIFROST`；设备树是按 panfrost 写的（中断名小写），原厂驱动探测时 `IRQ JOB not found`、`Register map failed error = -5`，GPU 整个掉线。仓库的配置里有 `CONFIG_DRM_PANFROST=y`，和设备在跑的配置 GPU 相关只差这一条。**当晚换到 7.3 之后 GPU 用上了**，见 4.6 | 实测（内核日志、两份配置对照） |
| 视频引擎（解码、编码） | **没用上**。`/dev/mpp_service`、`/dev/rga` 都在，系统里没有 gstreamer、ffmpeg、mpv、vlc 任何一个 | 10 月装的 `librockchip-mpp` 和 GStreamer 插件是装在后来被重装的系统里的，现在的桌面里没有 | 实测 |
| 内存 3.83 GB | 用 1.1 GB，没有交换分区，zram0 的节点在但没配；DDR 时钟 592 MHz，即 1184 MT/s；memset 2.2 GB/s，写 tmpfs 482 MB/s | 内存频率定在 1184 MT/s。能不能提上去没有证据：要改 loader 里闭源的 DDR 初始化程序，转储里也没找到可改的参数块 | 频率和带宽实测；能否提速未知 |
| eMMC | HS200，直读 178 MB/s；根分区 `relatime`、`commit=120` | 在用，是这个接口的正常水平 | 实测 |
| WiFi | 5 GHz，−50 dBm，发 585 / 收 173 Mbit/s | 到硬件上限了：SDIO 走不了 1.8 V（原厂设计如此，见 [`dts-5.10-bsp/FIXES.md`](../dts-5.10-bsp/FIXES.md)），高速模式 4 位 × 50 MHz 理论上 200 Mbit/s | 实测 |
| NPU | 设备树里 `status=disabled` | RK3566 没有这颗硅片，10 月开着它启动就 panic | 实测（10 月的隔离实验） |
| 启动 | 登录界面 16.4 s 出来。`graphical.target` 记在 1 分 31 秒，是 `typec-rebind.service`（98 秒起跑、跑 48 秒）这类后台单元拖的尾巴 | 开机不慢，不用动 | 实测 |
| 温度 | 空闲 soc 20–25 °C，GPU 23 °C；降频阈值 75 / 85 °C | 余量很大 | 实测 |

调度策略做了对照实验（只改这一个变量，测完恢复成 ondemand，两种策略交替各测两轮）：
连续负载下没有差别，起 python 82 对 79 ms；**空闲之后的第一次启动** performance 快 11–12%
（起终端 115 对 129 ms，起 python 79 对 90 ms），空闲温度高 1 °C。这台的 ondemand 采样间隔是 200 ms，
几十毫秒的短任务在第一次采样之前一直跑在低频上。

和 10 月的记录对不上的地方：[`STATUS.md`](STATUS.md) 里"GPU OpenGL 3.1 可用""RKVDEC 硬解"是 10 月带 panfrost 的内核
加当时装的 GStreamer 插件测的。现在设备上跑的内核和装的桌面都不是那一套。

## 三、差距矩阵

"Z96A 的做法"都是实测。"TYC4A 这边"一栏是 2026-12-21 的状态：写**产物**的，代码已构建、未上机；写**未开始**的还没有。

| # | 条目 | Z96A 的做法 | TYC4A 这边 | 位置 |
| --- | --- | --- | --- | --- |
| 1 | 主线内核 | 7.3 + eDP/ES7202/SC8886S 补丁 | **已上机**：7.3.7 在设备上启动、联网，冷启动和热重启都通过（12-26 晚） | [`kernel-7.3/`](../kernel-7.3/README.md) |
| 2 | CPU 2.208G | 设备树加 2088/2208 频点 | **上机无效**（12-26 晚）：覆盖层 `rk3566-tyc4a-overclock` 加上后内核接受了频点，但 CPU 的真实时钟停在 1.992 GHz、电压不升；GPU 负载时反而从 800 MHz 掉到 594 MHz。CPU 和 GPU 的时钟由原厂 ATF 经 SCMI 控制，不放行表外频率。换引导固件之前超不了。[`reports/overclock-7.3-20261226/`](../reports/overclock-7.3-20261226/README.md) | 同上 |
| 3 | GPU 1G / 最低 400M | 设备树加 900/1000 频点 + udev 规则 | **最低 400M 已上机**（udev 规则命中，负载下真实时钟 800 MHz、1.00 V）。**1G 上机无效**，原因同上一行 | `kernel-7.3/`、`desktop/tyc4a-tuning/` |
| 4 | 温度控制服务 | `z96a-thermal-guard` | **已上机**：`tyc4a-thermal-guard` 在跑，阈值照抄，没有触发过 | [`desktop/tyc4a-tuning/`](../desktop/tyc4a-tuning/README.md) |
| 5 | 电池电量 | 充电芯片电量计 + 电量曲线 | **已上机**：电量计 97%、Charging、4.05 V；充电芯片 `bq257xx` 在线、PD。电池温度读不到 | `dts-7.3-linux/` |
| 6 | HDMI | 主线 VOP2 + DW HDMI，`vop` 节点里设时钟父节点 | **已上机**（12-26 晚）：接了显示器后 X 里是 `HDMI-1 connected 1920x1080+1920+0`，和内屏并排输出；**画面本身等用户确认**。查出一个**没有解决的问题**（和 HDMI 无关）：内屏面板每次上电（开机第 8 秒、每次亮屏）键盘和触摸板的 USB Hub 都掉线 1.5 秒，试过的绕法让内屏不出图，已撤回（见 [`reports/hub-drop-20261226/`](../reports/hub-drop-20261226/README.md)） | `dts-7.3-linux/` |
| 7 | 内屏 eDP | 主线 eDP + 面板 | **已上机**：1920x1080 输出，X 带 Panfrost 加速。12-26 19:31 因设备树里的 `panel-timing` 崩过一次，补丁 `0005` 修掉。亮度键也是已上机：设备树补丁 `0006` + `tyc4a-brightness-keys`，注入按键验证通过，见 [`reports/brightness-7.3-20261226/`](../reports/brightness-7.3-20261226/README.md)。面板每次上电键盘的 USB Hub 都掉线的问题没有解决；让面板保持供电的内屏不出图 | 同上 |
| 8 | 声音 | RK809 耳机输出 + `simple-audio-amplifier`；wireplumber 强制立体声 | **部分上机**：声卡和控件在，HDMI 声卡在（补丁 `0005` 开了 I2S0）；12-26 晚放了扬声器、耳机两段测试音并录了一段回放，**听到什么等用户说**。扬声器走 SPK 输出，codec 补丁管功放和耳机切换；wireplumber 规则照搬机制 | `kernel-7.3/patches/0001`、`desktop/tyc4a-tuning/` |
| 9 | USB 3.0 速度 | combphy + dwc3 | **部分上机**：三个控制器都绑上了（5000 Mbit/s 的 xHCI 在）；**没量实际速度** | `dts-7.3-linux/` |
| 10 | 摄像头 | UVC | **已上机**：USB 摄像头枚举，声卡列表里有它的音频 | — |
| 11 | 蓝牙 | `rtl8821cs-bt` + 一组绕固件毛病的脚本 | **部分上机**：`hci0` UP RUNNING，`bluetoothctl scan on` 能下发；29 秒时一条 `command 0x0c52 tx timeout`（这份固件不认那条命令）。没配对、没传数据 | `dts-7.3-linux/` |
| 12 | Chromium 硬解 | 厂商 MPP 驱动 + rkmpp 包 + 特制 Chromium | **试过，不行**（12-28 已上机）：Debian 的 Chromium（156）带着无状态 V4L2 后端，加 `--enable-features=PreferV4L2VideoAcceleration` 后解码器（`/dev/video1`，Hantro）建得起来、设成 NV12，但 Chromium 在这个 GL 栈上不把 NV12 当可直接渲染的格式，两个转换器都失败，回落软解：视频照常放，CPU 和不加一样（约 240% 对 237%）。换 ANGLE 后端不行；Vulkan 路线也试了两种（ANGLE 走 Vulkan：PanVK 在 G52 上的版本低于 ANGLE 的要求；合成走 Vulkan：NV12 可渲染了，但 GL 这边建不出这帧的共享图像，GPU 进程崩溃）。`tyc4a-tuning` 1.9 留了开关 `TYC4A_CHROMIUM_HWDEC`，默认关。要等 Chromium 或 Mesa/ANGLE 的代码有变化。见 [`reports/video-fix-20261228/`](../reports/video-fix-20261228/README.md)；上午的调研 [`reports/video-plan-20261228/`](../reports/video-plan-20261228/README.md) 里“开关有效”的结论已作废 | [`desktop/tyc4a-tuning/`](../desktop/tyc4a-tuning/README.md) |
| 13 | 去掉 snap | 镜像里没有 snapd | 设备上没有 snapd；镜像构建时显式排除 | — |
| 14 | 自动时区 | GNOME 定位开关 | **已上机**：开机联网后设一次，执行过；时区对不对没看 | `desktop/tyc4a-tuning/` |
| 15 | U-Boot 屏幕、键盘、U 盘启动 | 主线 2026.07 + USB 键盘 + 厂商 DRM 驱动栈 | **部分**：FIT 已能编（2026.07 + ATF 2.14，开机先起 USB，SD/eMMC/USB 的启动顺序）。屏幕显示**未开始**（厂商驱动栈要移植），没有屏幕键盘暂时用不上 | [`u-boot-mainline/`](../u-boot-mainline/README.md) |
| 16 | U-Boot 1.4G | 改 `APLL_HZ` | **产物**：选项 `ROCKCHIP_RK3568_CPU_BOOST`，先升压再升频，默认关 | `u-boot-mainline/patches/0002` |
| 17 | loader / maskrom 命令 | 自定义命令 | **产物**：主线里本来就有启动模式框架，补了两个命令 | `u-boot-mainline/patches/0001` |
| 18 | ATF 2.14 | 主线 | **产物**：主线 v2.14，`PLAT=rk3568`，编进 FIT | `u-boot-mainline/` |
| 19 | 默认 adb | USB gadget + 自带的 adbd | **默认关闭**（`tyc4a-tuning` 1.7，12-27 已上机）：单元不自启，`/etc/default/tyc4a-tuning` 里 `TYC4A_ADB=off` 时脚本什么都不做；之前它开机自启又一直失败（设备上没有 `adbd`）。打开它的路没有上机试过 | `desktop/tyc4a-tuning/` |
| 20 | 流畅度 | 服务顺序、缓存放内存、Chromium 参数 | **部分上机**：`tyc4a-tuning` 1.4 装到设备，performance 策略和 GPU 最低频生效（策略的对照实验：空闲后第一次启动快 10–12%）；Chromium 参数已上机（1.2 加 `--use-angle=gles`）；缓存放内存装了没验证。启动服务顺序没有对应的改动（XFCE 下没发现问题） | [`desktop/tyc4a-tuning/`](../desktop/tyc4a-tuning/README.md) |
| 21 | XFCE 镜像 | 两种镜像 | **产物**：`build-mainline.sh` 一条命令出 XFCE 镜像（7.3 内核、新 FIT、桌面适配包） | [`build-mainline.sh`](../build-mainline.sh) |
| 22 | 不超频开关 | `MAX_SPEED=1992000` | **产物**：同一个文件（现在写的是 2208000，这台的设备树不超频，最高本来就是 1992000） | `desktop/tyc4a-tuning/` |
| 23 | 系统服务：网络、软件源、Rock 5B 的包 | 系统基础 | **设备上已做**（12-27，手工做的，不在包里）：只留 NetworkManager 管 WiFi，`systemd-networkd` 和空等 20 秒的 `networkd-wait-online` 已停用（12-27 23:47 重启实测：登录界面 14.1 秒出来、网络 14.3 秒在线，之前要空等 20 秒；开机总时间仍是 1 分 36 秒，原因另查出一个：`serial-getty@ttyFIQ0`——原厂 FIQ 调试串口的登录服务——等一个主线内核里没有的设备，90 秒才超时，期间排在 `multi-user.target` 之后的温度守卫起不来（95.9 秒才启动）。停用后重启实测：开机 **28.0 秒**（内核 4.2 + 用户态 23.8），登录界面 14.0 秒、网络 14.3 秒在线，温度守卫 27.8 秒启动。注意这不含 U-Boot 开机菜单的 30 秒超时：从重启命令到 SSH 恢复是 44–48 秒，需求“上电到登录界面不超过 40 秒”要把菜单超时改小才够。启动过一次 5.10 之后这个 getty 又会被启用（见进度表 12-28），所以最终是**屏蔽**（mask）。停用 networkd 有一个副作用，12-28 才看到：Armbian 给 `apt-daily-upgrade.service` 加的预步骤是 `systemd-networkd-wait-online`，定时器触发时它超时失败（在预步骤就停了，没有执行任何升级）；加了 `zz-tyc4a-wait-online.conf` 改用 `nm-online`、失败不算错；apt 的代理挪走、软件源从中科大换到阿里云（中科大对这个网络的地址一律 403）；四个 Rock 5B 专用的包已 hold。镜像构建脚本里 hold 那一步是这次加的，没有重编镜像验证 | `armbian/build/build-mainline-img.sh`、[`docs/USAGE.md`](USAGE.md) |

## 四、方案

### 4.1 内核：`kernel-7.3/`

基线取 `yjun123/linux` 的 `add_sunniwell_z96a_typec_sc8886s_v7.3.y`（7.3.7 + Z96A 的 30 个文件），
做法和 `kernel-5.10/` 一样：公开基线加本仓库的补丁。选它而不是继续 6.18 线的理由：

- Z96A 发布说明用的就是 7.3，基底一致，对标才有意义。
- RK3568 的 eDP、ES7202、SC8886 系充电芯片这些"纯主线没有"的东西，这个分支已经有，而且是和
  TYC4A 同一家的板子上验证过的；6.18 线是把这些驱动移植过去的第二手代码。
- RK809 + RTL8822CS + HUSB311 + 同款键盘，和 TYC4A 的组合一致，设备树大部分可以对照着写。

TYC4A 的设备树以 Z96A Type-C 的设备树为骨架，换成本板的引脚和外设；硬件事实来自 5.10 的设备树
（[`dts-5.10-bsp/`](../dts-5.10-bsp/FIXES.md)）和 6.18 那份已经对过引脚的
[`dts-6.18-linux/`](../dts-6.18-linux/)。6.18 线保留不动，作为记录。

### 4.2 U-Boot：`u-boot-mainline/`

设备上现在的引导链是 BootROM → 原厂 MiniLoader（LBA 0x40）→ FIT（LBA 0x4000）→ GPT。
BootROM 只认原厂 MiniLoader，这是之前在这台设备上试出来的；所以 MiniLoader 不动，**只替换 LBA 0x4000 的 FIT**。

同一份记录里还有"要紧密打包"和"U-Boot 必须落在 0xa00000"两条。这次把原厂 FIT 的转储拆开对了一遍：它自己就是
binman 的布局、载荷地址 0x800000，所以这两条以原厂 FIT 为准，不做特殊处理。只有 config 的 compatible 用原厂指纹
这一条照办。新 FIT 的结构已经和原厂 FIT 逐项对齐（见 [`u-boot-mainline/README.md`](../u-boot-mainline/README.md)），
差别只在 ATF 段：原厂是厂商 bl31，这里是主线 2.14。

屏幕显示需要把 Rockchip 厂商 U-Boot 的 DRM 驱动栈（68 个文件、四万多行）搬到主线上，Z96A 那份补丁没有公开。
排在内核和桌面在设备上跑通之后。

### 4.3 桌面：`desktop/tyc4a-tuning/`

把 2.3 节的文件按同样的机制重写成 `tyc4a-*`，打成一个 deb。Chromium 硬解不在这里：它要厂商 MPP 内核驱动、
Ubuntu 专有的 rkmpp 包、特制的 Chromium 三样，TYC4A 的主线内核和 Debian trixie 上一样都没有。

Z96A 没有的一样：亮度键。TYC4A 的两个亮度键是 ADC 按键，设备树里一直写成 F10/F11（内核补丁 `0006`），改对之后
xfce4-power-manager 在这台机器上也调不了背光（只有 X 输出的 `BACKLIGHT` 属性一条路，modesetting 不提供），
所以包里有一个系统级的 `tyc4a-brightness-keys`。12-26 晚上机时顺带查出这个包从 12-21 起的两处错（ioctl 编码写反、
合盖服务因此从未生效），都在 1.4 修掉，见 [`reports/brightness-7.3-20261226/`](../reports/brightness-7.3-20261226/README.md)。
1.5 试过接着 HDMI 时熄屏不断内屏面板的电（为了让键盘的 USB Hub 不在亮屏时掉线），结果内屏亮屏时不出图，1.6 撤回；
Hub 掉线仍是没解决的问题，见 [`reports/hub-drop-20261226/`](../reports/hub-drop-20261226/README.md)。

### 4.4 镜像

新增 `build-mainline.sh`，和 `build-desktop.sh` 并列：

```sh
./build-mainline.sh --loader <原厂 loader@0x40.bin> [--fit <u-boot.itb>] [--tarball <rootfs.tar.gz>] [--image <Armbian Rock 5B 镜像>]
```

7.3 内核 + FIT（默认用 `u-boot-mainline/` 编的那份，`--fit` 可以指原厂的）+ XFCE 桌面 + `tyc4a-tuning` 包，
网络交给 NetworkManager，新建用户 `tyc4a` 并自动登录，根文件系统还是 Armbian 26.8.3 trixie 的底子。
分区是两个：启动分区（`TYC4ABOOT`，extlinux）和根分区；没有 5.10 的 sdlog 分区。5.10 的 KDE 路线（`build-desktop.sh`）保留。
镜像**没有在设备上启动过**，刷进去会连 LBA 0x4000 的 FIT 一起覆盖。

### 4.5 上机顺序和回退

设备只有 WiFi，没有串口，U-Boot 不保存环境变量，所以每一步都要先想好失败之后怎么回来：

| 步骤 | 做法 | 失败时怎么回来 |
| --- | --- | --- |
| 试启动新内核 | **只从 TF 卡启动试**：卡上放新内核的条目和标记，eMMC 的默认项保持 5.10。initramfs 的 init 先数启动次数，第三次没被确认就改回卡上的旧条目并重启；真实根里 20 分钟计时器；期间 systemd 喂硬件看门狗 | 卡插着轮不到 eMMC，卡拔了 eMMC 就是 5.10。12-26 之前是把 eMMC 的默认项切过去试的，**那样做有两种情况回不来**：内核在 initramfs 之前就挂；或者新内核下 eMMC 不工作（标记和根都在 eMMC 上，守卫数不了）。后一种就是 12-26 和 12-01（6.18）两次失败的样子。不拆机的退路是救援卡——**2026-12-29 实测这条退路不成立**：插着只放内核文件的卡，设备仍从 eMMC 启动，eMMC 上的 U-Boot 没给 SD 卡槽配引脚，读不到卡（[`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)）。原设计里是让原厂 U-Boot 先看 TF 卡 |
| 写入 FIT | `install-fit.sh`：先把 LBA 0x4000 起 8 MiB 转储存好，写入后逐字节回读比对 | 用转储写回；写不回去就进 Maskrom，需要拆机 |
| 全盘刷镜像 | 用之前 Z96A 那套自刷流程（只动分区，不动引导区） | 同上 |

"试启动新内核"的守卫在 [`kernel-7.3/deploy/`](../kernel-7.3/README.md)：initramfs 数启动次数（第三次没被确认就回退，在挂载根之前就跑），
真实根里再计 20 分钟。安装脚本、拼出来的 initramfs 和守卫先在构建机上用 QEMU 启动真内核走过三遍；
**12-26 晚两半都在设备上验证通过**：initramfs 那一半靠串口 SysRq 数到第三次，44 秒回到 5.10；20 分钟计时器在超频试启动时准时回退。

2026-12-21 在设备上做到的：引导区转储（和 10 月的一致）；7.3 内核的条目装好了，当时**默认项没改**；
救援卡镜像做好了（`kernel-7.3/out/tyc4a-rescue-sd.img`，64 MB，用设备自己的 5.10 内核，没在设备上试过）。

2026-12-26 用户确认后把 eMMC 的默认项切到了 7.3 并重启：**失败**，设备 31 分钟内没有回到网络，要人用救援卡救回来。
经过、证据和嫌疑见 [`kernel-7.3/README.md`](../kernel-7.3/README.md) 的"上机结果"。教训：新内核没有确认之前，不要动 eMMC 的默认项，
试启动原打算一律从 TF 卡走，**2026-12-29 实测这条路不通**（只放内核文件的卡，eMMC 上的 U-Boot 读不到，见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)）：
在有一条验证过的退路之前，不要动 eMMC 的默认启动项。下面这段切换命令是给**确认新内核能启动之后**用的：

```sh
# 设备上，/root/tyc4a-7.3 里
./install-kernel.sh --set-default && reboot
# 起来之后（SSH 能进，20 分钟内）
./install-kernel.sh --confirm
./check-kernel.sh
```

### 4.6 把没用上的硬件用起来（2026-12-26 晚更新）

设备现在跑在 7.3 上，是默认启动项。下午在 5.10 上量到的问题，到晚上在 7.3 上的状态：

| 项 | 5.10（12-26 下午实测） | 7.3（12-26 晚实测） | 靠什么 |
| --- | --- | --- | --- |
| GPU | **没用上**，X 和 Chromium 都在软件绘制 | **用上了**：Panfrost 起来，X `glamor X acceleration enabled on Mali-G52 r1`，合成器开着，`glxgears` 79.5 FPS；Chromium 的 GPU 进程打开 `card1`/`renderD128`、加载 Mesa | 7.3 内核 + 补丁 `0005`；`tyc4a-tuning` 1.2 的 `--use-angle=gles` |
| 内存带宽 | memset 2.2 GB/s | **4.3 GB/s** | 7.3 内核（5.10 那份的拷贝路径慢一倍） |
| CPU 策略 | ondemand | **performance**；空闲后第一次启动快 10–12%（4 轮对照），空闲 21 °C | `tyc4a-tuning` 1.1，`/etc/default/cpufrequtils` |
| GPU 最低频 | 没有 devfreq 节点 | **400 MHz** | `tyc4a-tuning` 的 udev 规则（`udevadm test` 命中） |
| zram | 无 | **1.96 GB 交换**（系统自带的 `armbian-zram-config`） | 系统自带 |
| 视频解码 | **没用上**，没有用户态 | **H.264 / MPEG2 / VP8 的硬解可用**（GStreamer `v4l2codecs`）：对齐 16 行的分辨率 1088p 约 90–115 帧/秒、CPU 几乎不占。**1080p 那步软件整帧拷贝 12-28 修掉了**（已上机）：换成带回移修复的 GStreamer 包之后 1080p 的解码从 33 帧/秒到 90 帧/秒，和 1088p 持平。**H.265 硬解 12-29 夜上机**（VDPU346，补丁 `0007`–`0011`；三个设备树节点用覆盖在运行中加上、解码器模块换新，开机服务）：1080p 406–411 帧/秒、CPU 约 15%，两段测试片和软解逐帧相同。VP9 / AV1 没有驱动 | Debian 的 `gstreamer1.0-plugins-bad` 换成 [`desktop/gst-plugins-bad-tyc4a/`](../desktop/gst-plugins-bad-tyc4a/README.md) 的包；数字在 [`reports/video-fix-20261228/`](../reports/video-fix-20261228/README.md)；VDPU346 见 [`kernel-7.3/README.md`](../kernel-7.3/README.md) 的"2026-12-28"一节 |
| 本地播放器（Parole） | 没装播放器 | **1080p30 H.264 硬解满帧不丢**，播放进程 0.75 核；**1080p60 从卡死变成能放**（12-28 已上机）：屏幕上 37 帧/秒、每秒丢 5 帧。解码端已经不是瓶颈，剩下的是显示端 XvImageSink 的 CPU 拷贝（约 37 帧/秒的上限），要换 Wayland 才能满帧。画面没有人看过（测量时桌面锁着） | Debian 的 parole + 回移修复的 GStreamer 包；[`reports/player-20261227/`](../reports/player-20261227/README.md)（修复前）、[`reports/video-fix-20261228/`](../reports/video-fix-20261228/README.md)（修复后） |
| Chromium 网页视频 | 软解 | 软解（GPU 合成和光栅化在硬件上）。经 V4L2 硬解 12-28 试过：解码器建得起来、帧交不出去、回落软解，等于没加；换 ANGLE 后端也一样。开关默认关（`tyc4a-tuning` 1.9）。Chromium 自己的两处毛病，见差距矩阵第 12 行 | [`desktop/tyc4a-tuning/`](../desktop/tyc4a-tuning/README.md)、[`reports/video-fix-20261228/`](../reports/video-fix-20261228/README.md) |
| eMMC | 178 MB/s | 173 MB/s | — |
| 超频 | — | **上机无效**：覆层加上后能启动、稳定，但真实时钟被原厂 ATF 的 SCMI 接口挡在 1.992 GHz / 594 MHz，吞吐不变。要换引导固件才可能超 | [`reports/overclock-7.3-20261226/`](../reports/overclock-7.3-20261226/README.md) |
| 桌面适配包 | — | `tyc4a-tuning` 1.4 装到设备：温度守卫、合盖息屏、声音默认设备、亮度键在跑（合盖和亮度键 12-26 晚才第一次真正生效，之前 ioctl 编码写反）；`tyc4a-adb` 失败（没有 `adbd`） | [`desktop/tyc4a-tuning/`](../desktop/tyc4a-tuning/README.md) |
| 亮度键、合盖 | 没反应（键码是 F10/F11，也没人处理） | **注入验证通过**：亮度键每按一下 15/255，下限 6%、上限 100%；合盖关背光、开盖恢复，10 毫秒内。真实按键和真实合盖等用户试 | 内核补丁 `0006`；`tyc4a-tuning` 1.4 |

还没做的，按值不值得排（12-28 用户定了顺序：A 内核打 VDPU346 → B 回移 GStreamer 修复 → D Chromium 开关；C Wayland 显示等人在设备前再做）：

1. **视频里的 H.265**：最常见的高清片源，12-28 之前只能软解。走的是第一条路，**12-29 夜已上机**：
   - 给主线的 rkvdec 驱动打 VDPU346 补丁：**12-28 已做**（Daniel Golle 的系列第 6 版，5 个补丁，作为 `kernel-7.3/patches/0007`–`0011`，
     编译、设备树校验、QEMU 冒烟都过；**12-29 夜用设备树覆盖上了机**，1080p 硬解 406–411 帧/秒，见 [`reports/vdec-overlay-20261229/`](../reports/vdec-overlay-20261229/README.md)）。只有 H.264 和 H.265 的硬解，最大 4096×2304。
   - 把厂商的 MPP 驱动移植到 7.3（Z96A 的做法）：还有硬编和 VP9。和上一条互斥，两套驱动抢同一块硬件。没做。
   - 等主线有 RK3566 的 RKVDEC2：就是等上面那个系列合入。
2. ~~**1080p 硬解的那步软件拷贝**~~：**12-28 已上机**。上游的修复（提交 `4360044a32f3`）回移进 Debian 的源码包重编，
   设备上换过之后 1080p 的解码从 33 帧/秒到 90 帧/秒，playbin 放 1080p60 从卡死到 37 帧/秒。
   构建、安装和退回去的办法在 [`desktop/gst-plugins-bad-tyc4a/`](../desktop/gst-plugins-bad-tyc4a/README.md)。
   注意：Debian 以后更新这个包时 apt 会把修复换掉，要重编重装。
3. **Chromium 网页视频硬解**：12-28 试过 V4L2 开关，不行（回落软解，CPU 不变），原因在 Chromium 自己：这个 GL 栈上 NV12 不算可直接渲染，
   转换器又都失败。Vulkan 路线当天也试了两种，都不行（ANGLE 要 Vulkan 1.1 以上，PanVK 在 G52 上不到；合成走 Vulkan 时 GL 这边建不出 NV12 的共享图像，
   GPU 进程崩溃）。这里不再追，等上游。H.265 的网页视频同理。
   转换器又都失败。可能走得通的是 Vulkan 路线（Vulkan 下 NV12 可直接渲染；Mesa 的 PanVK 支持 G52，但是实验性的），
   要把 Chromium 的 GPU 栈整个换掉，得人在设备前看画面和稳定性。H.265 的网页视频：解码器已上机，但 Chromium 自己的转换器问题没变，仍是软解。
4. ~~超频~~：12-26 晚上机试过，在原厂 ATF 下不生效（时钟走 SCMI，固件不放行表外频率）。要超频先得动引导固件——这是给 U-Boot/ATF 那条线的新理由。
5. 5.10 那一列的计划（给仓库 12-20 编的 5.10 内核换上 Panfrost 等）留作回到 5.10 时的参考，设备不再以 5.10 为主，没有做。

**不建议动的：DDR 提频**（1184 → 1560 或 1866 MT/s，带宽最多提三到五成）。它要改 loader 里闭源的 DDR 初始化程序，
失败后设备连 U-Boot 都进不去，进 Maskrom 要拆机；没有证据说明这批颗粒能上。

## 五、进度

| 日期 | 任务 | 结果 |
| --- | --- | --- |
| 2026-12-20 | 调研 | 读完 Z96A 镜像的内核配置、设备树、U-Boot 配置和固件包、桌面文件，找到公开的内核分支；定下 4.1–4.5 的方案。设备当天 22:50 起不在线 |
| 2026-12-20 | S1 本文档 | 建立差距矩阵 |
| 2026-12-21 | S2 主线内核 | `kernel-7.3/`：基线钉到提交 `f08fe8e4`（源码包解出来的树对象和提交一致），TYC4A 设备树四个变体加超频覆盖层，RK817 codec 补丁，配置两层合成，构建脚本。**编译通过**，等级产物 |
| 2026-12-21 | S3 U-Boot | `u-boot-mainline/`：主线 v2026.07 上的三个补丁（`loader`/`maskrom` 命令、可选的 1.416 GHz、TYC4A 板级文件），主线 ATF 2.14，构建脚本，FIT 的检查和写入脚本。**FIT 编译通过**，结构和原厂 FIT 对齐，等级产物。屏幕显示未做 |
| 2026-12-21 | S4 桌面 | `desktop/tyc4a-tuning/`：温度守卫、性能策略、GPU 最低频、合盖息屏、adb、时区、声音、Chromium 参数，打成 deb。**构建通过**，等级产物。Chromium 硬解未做 |
| 2026-12-21 | S2 验证 | 设备树绑定校验（四个变体各 4 条已知告警）；引脚和 GPIO 对照 5.10；QEMU 冒烟测试：真实的安装脚本装到假启动分区，真内核启动三次，守卫数到第三次回退。源码包加补丁重建的树和开发用的树一致 |
| 2026-12-21 | S5 镜像 | `build-mainline.sh` 和 `armbian/build/build-mainline-img.sh`：7.3 内核 + FIT + XFCE + 桌面适配包。**构建通过**，等级产物 |
| 2026-12-21 | 上机准备 | 设备回到局域网。引导区转储备份（和 10 月一致）；只读取证（充电芯片寄存器、固件、现有服务）；7.3 内核的条目装到设备，默认项没改；救援卡镜像 `tyc4a-rescue-sd.img` |
| 2026-12-21 | 停在这里 | 切换默认启动项要人确认：initramfs 之前就挂的话，不拆机的退路是救援卡 |
| 2026-12-26 | 从零重编验证 | 构建机重启后把三样从头编了一遍：U-Boot 和 ATF 清掉构建目录 49 秒，三个产物和 12-21 的逐字节相同；内核删掉构建目录全量编 23 分 47 秒（12 路并行），模块数、Image 大小、dtb 校验值都一样，Image 因编译时间不同而不同；新内核的 QEMU 冒烟测试通过；XFCE 镜像重装 6 分钟（`out/tyc4a-mainline-xfce-20261226.img`）。重编揪出一个 bug：`build-mainline.sh` 等三个脚本用 `grep -v tar` 找内核暂存目录，`out/` 里有了救援卡镜像之后就找错了，改成找含 `VERSION` 的目录 |
| 2026-12-26 | 性能体检 | 在设备上量了各项硬件的利用情况（2.7）：**GPU 和视频引擎完全没用上**，都是软件原因。GPU 是在跑的内核没编 panfrost，原厂驱动匹配不上设备树；仓库 12-20 编的 5.10 内核有 panfrost，可以拿来做第一步。CPU 调度策略做了对照实验：连续负载无差别，空闲后第一次启动快 11–12%。内存 1184 MT/s、WiFi、没有 NPU 是硬件这边的限制。释放路线写在 4.6。顺带更正了 [`kernel-5.10/README.md`](../kernel-5.10/README.md) 和 [`STATUS.md`](STATUS.md) 里和现状对不上的记录 |
| 2026-12-26 | 试启动 7.3（**失败**） | 用户确认"直接试 7.3"。试启动前逐项核对通过后 `install-kernel.sh --set-default`：默认项切到 `linux-7.3.7-tyc4a`，标记 `7.3.7-tyc4a 0`，守卫装好。13:26 重启，**31 分钟内设备没有回到网络**（ping 不通、SSH 不通、网段里找不到它的 MAC），两道保护都没有执行到。现象和 12-01 试 6.18 时一样。原因未定位：5.10 上 eMMC 能工作的写法同 7.3 有两处不同（`vqmmc` 指向固定的 1.8 V、低速时的 DLL 操作），是嫌疑；也可能是内核卡在更早的地方。**设备上的默认项停在 7.3，要人用救援卡救回来。**以后试启动只从 TF 卡走，不动 eMMC 的默认项 |
| 2026-12-26 | 试启动失败的后续 | 查到嫌疑：5.10 上 eMMC 能工作的写法同 7.3 有两处不同（设备树把 IO 电源声明成固定的 1.8 V，主线驱动因此改用低压初始化；低速时的 DLL 操作）。补丁 `0003` 按 5.10 改掉这两处。试启动改成只从 TF 卡走：`make-test-sd.sh` 把救援卡改成试启动卡，`install-kernel.sh --boot` 让守卫的两半都到卡上数次数，initramfs 把内核日志写到卡上的 `7P3-boot.log`。全量重编 23 分钟，QEMU 冒烟测试通过（新加三项断言）。**都是产物，没有上机验证**；设备还离线，等救援卡。没带修复的内核包留作对照（`tyc4a-kernel-7.3.7-tyc4a-nofix-20261226.tar.xz`） |
| 2026-12-26 | 串口接通，**根因定位** | 用户在设备前接好串口（UART2 在 SD 卡槽焊盘上），并要求做成网页服务：`tools/serialweb/`（改自 `/data/ruili/tools/serialweb`，端口 8091，启动不开"拦截"）。用户要求临时把引导配置切到 7.3 试，随时能退。带 `earlycon` 的 `tyc4a-ser` 变体启动，串口抓到完整日志：内核到 0.005 秒就陷在 `rk3x-i2c fdd40000.i2c: irq in STATE_IDLE, ipd = 0x40000` 的无限重入里，头 60 秒 160 万次，CPU0 被占死，其余驱动的探测一条没走到。**原因（有证据）**：主线 I2C 驱动申请中断前不清挂起位、不关中断使能，中断处理空闲时只清低 7 位；I2C0 被交到内核手上时第 18 位挂起。补丁 `0004`：探测时先关、先清，并打印读到的值。证据 `reports/i2c-irq-storm-20261226/`。之前怀疑的 eMMC（`0003`）没有走到，没有被证实 |
| 2026-12-26 | 7.3 冷启动走到用户空间，被守卫卡住 | 设备强制断电后冷启动：没有风暴，内核第一次走到用户空间（eMMC、initramfs 挂根、systemd 起来）。然后停住：守卫 `arm()` 里 `systemd-run` 建的计时器带默认依赖 `After=sysinit.target`，而 `sysinit.target` 正在等守卫服务，循环等待。修：计时器也 `DefaultDependencies=no`，加 `timeout`；在设备上对照实测两种写法。设备不联网也没有登录提示符，靠串口 SysRq `b` 两次让 initramfs 的守卫数到 3，44 秒自动回 5.10（**initramfs 那一半守卫在真机上验证通过**）。证据 `reports/first-boot-7.3-20261226/` |
| 2026-12-26 | **7.3 启动成功，联网** | 从 5.10 热重启进带 `0003`–`0005` 中前三样的内核：I2C 补丁日志 `interrupts left by the firmware, IPD 0x60 IEN 0x20: cleared`，没有风暴；eMMC HS200；守卫计时器 6.23 秒挂上；WiFi 17.7 秒关联。`check-kernel.sh`：55 ok，8 项失败，3 项留意。`--confirm`，7.3 成为默认项。失败项的原因和修复：内屏面板 `panel-timing` 在这版驱动里不被允许（空指针 Oops，连带显示子系统没组装起来）→ 补丁 `0005` 去掉；HDMI 声卡的 I2S0 没开 → `0005` 打开；体检脚本的设备名是 5.10 的 → 改对；守卫服务重复启动 → `RemainAfterExit=yes` |
| 2026-12-26 | **内屏、HDMI、声卡点亮** | 补丁 `0005`：去掉 eDP 面板的 `panel-timing`（这版驱动只拿它在已知面板的时序里挑，通用 `edp-panel` 带着它就空指针 Oops，连带显示子系统没组装起来）；开 I2S0（HDMI 声卡的音频总线，Z96A 开了，这里漏了）。19:57 冷启动：`card1-eDP-1` 1920x1080 已输出，HDMI 连接器和声卡注册，Xorg `glamor X acceleration enabled on Mali-G52 r1 (Panfrost)`，lightdm 在跑。`check-kernel.sh` **63 ok，0 项失败**（体检脚本的三处旧路径也改了）。串口登录可用。从串口命令行 `reboot` 两次（看门狗上弦、不上弦）都 15 秒起来。19:46 从"内屏驱动崩过的那次启动"重启卡死过一回，原因排查见 `reports/display-7.3-20261226/`，剩下的解释没有单独验证 |
| 2026-12-26 | **桌面适配包上机** | `tyc4a-tuning` 1.1 装到设备（7.3 下）：五个服务加 `ConditionKernelVersion=>=7`，和 5.10 的服务两边各管各的；装之前备份了唯一会被改的现有文件 `/etc/default/cpufrequtils`。CPU 策略 performance、GPU 最低频 400 MHz 生效；温度守卫、合盖息屏、声音默认设备在跑；`tyc4a-adb` 失败（没有 `adbd`）。7.3 上的策略对照实验（4 轮）：空闲后第一次启动快 10–12%。7.3 的基本数字：内存 memset 4.3 GB/s（5.10 是 2.2），eMMC 173 MB/s，桌面合成在 GPU 上 |
| 2026-12-26 | 7.3 上的性能 | 量了 7.3 下的同一组数字（4.6）：内存 memset 4.3 GB/s（5.10 是 2.2）；桌面在 GPU 上（`glxgears` 79.5 FPS）；Chromium 的 GPU 进程走硬件，默认要先在 ANGLE 桌面 GL 后端上失败一次再退到 GLES，`tyc4a-tuning` 1.2 加 `--use-angle=gles`。**视频硬解第一次跑通**（GStreamer `v4l2codecs` + Hantro）：对齐 16 行的分辨率 1088p 115 帧/秒、CPU 几乎不占；1080p 被 GStreamer 元件为裁掉补行而做的软件整帧拷贝拖慢（39 帧/秒、占一个核，比软解还慢），用 gdb 抓栈和分辨率对照实验定位；H.265 主线没有驱动。设备上装了 GStreamer 和 mesa-utils，卸掉了 gdb/strace。报告 `reports/vpu-7.3-20261226/` |
| 2026-12-26 | **超频试启动（无效）** | 用户要求测超频。原厂频率下先量基准（stress-ng 365.9 bogo ops/s、sha256 单核 784 MB/s、glmark2-es2），再以 `tyc4a-ser-oc` 做带守卫的试启动（另加原厂频率的 7.3 条目当退路）。能启动、稳定，但吞吐不变（350.3 / 785）。逐档钉频率测同一个循环：到 1.992 GHz 为止用时和电压都按表走，2.088/2.208 GHz 时 APLL 停在 1992 MHz、电压不升；GPU 负载时真实时钟 594 MHz（原厂频率下是 800）。**结论（已验证）：CPU/GPU 时钟由原厂 ATF 经 SCMI 控制，不放行表外频率，超频设备树加不上**。22:08 守卫的 20 分钟计时器准时回退到原厂频率的 7.3——**计时器这一半也在真机上验证通过**。启动配置已收干净。顺带修了安装脚本一个 bug（`-ser-oc` 变体没有串口控制台）。报告 `reports/overclock-7.3-20261226/` |
| 2026-12-26 | **亮度键、合盖息屏：原因和修复** | 用户反馈亮度调节异常。两层原因（都有证据）：设备树把两个 ADC 亮度键写成 F10/F11（补丁 `0006` 改成亮度键）；用户态没人处理（xfce4-power-manager 在 modesetting 下只有 X 输出的 `BACKLIGHT` 属性一条路，这里不提供）。`tyc4a-tuning` 1.3 加系统级的 `tyc4a-brightness-keys`。上机时查出**这个包自己的三个错**：ioctl 请求号编码写反（`tyc4a-lid-blank` 因此从 12-21 起从未找到过盖子，找设备还用错了 ioctl）、键盘拔掉后亮度服务空转、占一个核的 87%（键盘的 USB Hub 自己断开时暴露）、背光的 `uaccess` 规则对 sysfs 属性无效。都在 1.4 修掉并验证：注入按键每下 ±15（255 级）、下限停在 15、上限 255；用 USB `authorized` 做断开重连，服务 CPU 时间不涨、键盘 5 秒内重新盯上；合盖/开盖 10 毫秒内关背光、恢复。**真实按键和真实合盖等用户试**。顺带：键盘的 USB Hub 30 分钟里自己断开四次，原因未明（调亮度、USB 自动挂起已排除），设备上挂了只读记录器 `tools/hub-monitor/`。声音放了扬声器、耳机两段测试音和录音回放，等用户说听到什么；HDMI 接了显示器，X 里 `HDMI-1` 在输出。报告 `reports/brightness-7.3-20261226/` |
| 2026-12-26 | 键盘的 USB Hub 掉线：当晚的结论（触发条件和“修复”都被 12-27 的更正取代，看下一行） | 修亮度键时键盘和触摸板的 USB Hub 自己断开，30 分钟里四次。只读记录器（`tools/hub-monitor/`）记到的一次：屏幕唤醒后 0.3 秒。只变一个变量的实验（**已验证**）：HDMI 输出工作时使能内屏输出，Hub 必掉——关屏亮屏 3/3、手动开内屏 6/6，和 HDMI 分辨率无关；只开内屏、只开 HDMI、先内屏后 HDMI 都不掉。ftrace：面板使能脚 GPIO0_C4 拉高后约 100 微秒 EHCI 报端口变化；过流计数 0，那次提交没碰 HDMI，内核里没有和 USB 共用的时钟、复位、寄存器。判别（**已验证**）：面板保持供电 0/4 掉线，正常 3/3。**修复**：`tyc4a-tuning` 1.5，接 HDMI 时熄屏不断面板电（udev 规则加一个小脚本，可以关）；上机验收同样的动作 0/8。报告 `reports/hub-drop-20261226/`。还不知道的：板子上哪一处受影响、为什么和 HDMI 有关、开机第 8 秒那一次、原厂 5.10 内核上是否同样 |
| 2026-12-27 | **更正：Hub 掉线的绕法撤回** | 用户报告“主屏幕不显示，HDMI 显示”：1.5 让面板熄屏时保持供电，内屏亮屏后不出图，而软件读数（X 已输出、视频端口 ACTIVE、背光 PWM 47%、使能脚为高、无链路错误）全部正常——**1.5 的验收只核对了读数，没有人看屏幕**。改回按需断电并完整上电一次后用户确认内屏有画面。随后在 HDMI 已拔掉的情况下测：只亮内屏 2/2 掉线，屏幕关着单独让面板上电 1/1 掉线，**所以触发点是面板上电本身，不需要 HDMI**，与 12-26 的“只开内屏不掉线”矛盾、后者至今解释不了；19:31–22:23 那几次启动里面板同样上电却没掉过，怀疑和“开机时接着 HDMI 显示器”有关（猜测，没验证）。1.5 的 udev 规则在真实热插拔时也不触发。`tyc4a-tuning` 1.6 撤回绕法并装到设备；**每次亮屏键盘和触摸板仍会断 1.5 秒，问题没解决**。报告已重写：`reports/hub-drop-20261226/` |
| 2026-12-27 | Hub 掉线：重启验证（**结论已作废**，计数脚本写死了旧设备名，看下面 12-27 晚的更正） | 用户同意后不接 HDMI 重启（15:09）。这次启动里开机探测面板、桌面起来都不掉，关屏再亮屏 3 次（面板每次都真的断电再上电）也 **0 掉线**。**已验证：不接 HDMI 开机，面板上电不掉线**；掉线和“这次启动过程中接过 HDMI”有关。还没分清的是：开机时就接着才算还是开机后插上也算，以及 HDMI 留下的是什么状态。要用户插上 HDMI 再测 |
| 2026-12-27 | Hub 掉线：HDMI 发送器单独工作不掉线（**结论已作废**，同上） | 用户确认不接 HDMI 的启动里内屏有画面、键盘能用。同一个启动里用调试接口强制 HDMI 连接器“已连接”、用 xrandr 加自定义 1080p 模式，让 HDMI 发送器对着空气发信号（视频端口 0 ACTIVE），关屏亮屏 2 次 **0 掉线**；关掉输出后 2 次 0；恢复后 2 次 0。四组合起来（**已验证**）：掉线要“真实的显示器接着，并且 HDMI 在向它发信号”，发送器单独工作不留状态；那个状态在拔掉显示器后留到重启。下一步要用户把显示器插上再测 |
| 2026-12-27 | **B-03 设备侧：网络、软件源、hold、ADB** | 动手前先在回复里说清改什么、怎么回来。`networkctl` 显示 wlan0 由 NetworkManager 管、networkd 里只剩一个过期的有线配置，`networkd-wait-online` 每次开机空等 20.3 秒后失败。挂了 150 秒自动恢复的任务再停用 networkd、它的 socket 和 wait-online：地址没变、DNS 正常、新 SSH 会话能连，取消任务；查过没有单元会在开机时把它拉回来。apt 的代理 `192.168.2.78:7890` 连不上，备份后挪走；之后发现中科大镜像对设备的所有请求都 403（构建机走另一条出口，是 200），把 Debian 和 Armbian 的源换到阿里云（备份在同目录），`apt-get update` 9 秒拉完 15.5 MB。四个 Rock 5B 包 `apt-mark hold`。ADB：`tyc4a-tuning` 1.7 把它改成默认关闭（`TYC4A_ADB` 开关，postinst 不再启用单元），装到设备后看到单元不自启、udev 式拉起只是空转。镜像构建脚本加了 hold 那一步，**没有重编镜像验证**。备份都在设备的 `/root/tyc4a-before-tuning-20261227/` |
| 2026-12-27 晚 | **更正：Hub 掉线和 HDMI 无关，面板每次上电都掉** | 发现 12-27 下午两条“0 掉线”是量错了：计数命令里写死了 `usb 4-1`，重启后 Hub 枚举成 `usb 3-1`。按正确的设备名和按启动分别数（`journalctl -k -b`）：12-27 15:09 那次启动（没接过 HDMI）Hub 掉线 74 次——开机第 8.4 秒 1 次，15:20 做关屏亮屏测试 4 个周期 4 次，18:19–18:28 做 HDMI 强制实验 31 次；12-26 的 20:04、20:06、21:47、22:08 四次启动各 3、8、4、4 次（前一天晚上查“以前有没有”时 `journalctl` 没带启动范围，只看了当前启动，误以为一次都没掉）。**结论：内屏面板每一次上电（开机探测、每次亮屏）键盘和触摸板的 USB Hub 都掉线，接不接 HDMI 都一样，问题没解决**；12-26“接着显示器但输出关着时 0/5 次不掉”解释不了。设备上只留着 12-26 晚起的日志，原厂 5.10 内核上有没有同样现象查不到。`tools/hub-monitor/` 改成按 `1a40:0101` 找 Hub。报告重写：`reports/hub-drop-20261226/` |
| 2026-12-27 晚 | **本地播放器走硬解（AP-22、B-06）** | apt 直连后装了 ffmpeg、mpv、python3-venv、python3-pip、Parole（21 个新包，没升级没卸载别的）。Parole/playbin 默认选硬解 `v4l2slh264dec`；mpv 指定有状态解码器报“找不到可用设备”，只能软解（实测）。playbin 实测 20 秒：**1080p30 H.264 硬解 30.1 帧/秒、不丢帧、播放进程 0.86 核**（软解 21.1 帧、1.33 核）；**1080p60 硬解和软解都卡死**（解码端被 1080p 的整帧拷贝限制在 39–41 帧，帧迟到后 QoS 让无状态解码器丢到下一个关键帧）；1088 行 60 帧那段解码器出 52 帧/秒、屏幕上只有 24 帧——显示端 XvImageSink 的 CPU 拷贝也到不了 60 帧。`glimagesink` 更慢（1080p30 掉到 1 帧/秒），插件已卸。KR-05（1080p60）达不到；画面是否流畅没人看，要用户说。工具 `tools/video/`，报告 `reports/player-20261227/` |
| 2026-12-27 夜 | **重启量开机时间** | 用户同意后重启（23:47，44 秒后 SSH 恢复）。networkd 和 `wait-online` 没被拉回来，没有失败的服务；登录界面 14.1 秒出来、网络 14.3 秒在线（之前 `networkd-wait-online` 空等 20.3 秒后失败）。开机总时间没变（内核 4.2 秒 + 用户态 1 分 31.8 秒），查出第二个原因：`serial-getty@ttyFIQ0.service` 被启用着，`getty.target` 等它，它等 `/dev/ttyFIQ0`（原厂 5.10 的 FIQ 调试串口，主线内核没有），9.4 秒开始等、95.9 秒超时；`multi-user.target` 排在 `getty.target` 之后，所以**温度守卫 95.9 秒才启动**。已 `systemctl disable serial-getty@ttyFIQ0.service`（SD 焊盘那路串口的登录不受影响），预计下次启动总时间降到 30 秒上下，**要重启才量得到**。`tyc4a-geoip-timezone` 联网查时区占 13 秒，也拖后 `multi-user.target`。开机第 8 秒键盘的 USB Hub 照例掉了 1 次 |
| 2026-12-28 | **开机 28 秒；5.10 上验证 Hub 掉线** | 再重启一次（7.3）：systemd 计时 **28.0 秒**（内核 4.2 + 用户态 23.8），登录界面 14.0 秒、网络 14.3 秒、温度守卫 27.8 秒启动（前一天是 95.9 秒），没有待处理的作业。U-Boot 菜单超时 30 秒不在其内，重启命令到 SSH 恢复是 44–48 秒。然后切到 5.10 看 Hub：读写挂载启动分区，只把 `default` 那一行改成 `serial-v6`，回读核对后重启；48 秒联网（networkd 停用后 5.10 靠 NetworkManager 也能上网）。**5.10 上：开机第 12.1 秒键盘 Hub 掉线 1 次，3 次亮屏 3 次都掉**——和 7.3 一模一样，是板子自带的。看完把备份原样写回，回读 md5 和逐字节比对一致，重启回 7.3。回到 7.3 后发现 `serial-getty@ttyFIQ0` 又被启用（5.10 的命令行带 `console=ttyFIQ0`，systemd 的 getty 生成器会把它持久化地启用），那一次启动温度守卫又是 96 秒才起（手动先拉起来了）。`disable` 挡不住生成器，改成 `systemctl mask serial-getty@ttyFIQ0.service`：代价是 5.10 下那个 FIQ 调试串口没有登录服务（它不在能接到的引脚上）。屏蔽后的开机时间要下次启动才量 |
| 2026-12-28 | **开机 28 秒确认；两处更正** | 屏蔽 getty 后再重启：systemd **28.1 秒**，登录界面 13.9 秒、网络 14.1 秒、温度守卫 27.9 秒启动。其中 13 秒是 `tyc4a-geoip-timezone` 联网查时区占的，它排在 `multi-user.target` 之前；`tyc4a-tuning` 1.8 把它改到目标之后（效果要在下次启动时量）。U-Boot 开机菜单的 30 秒超时用户决定先不改。**更正一**：之前写的“没有失败的服务”是打印命令把单元名截掉了，实际 `dnsmasq.service` 一直失败（53 端口被占，需求文档里记过的旧问题，不属本规格）。**更正二**：停用 networkd 让 `apt-daily-upgrade.service` 在定时器触发时失败（Armbian 的覆盖片段用 `systemd-networkd-wait-online` 做预步骤）；它停在预步骤、没有执行升级；已加覆盖片段改用 `nm-online`，设备上验证预步骤通过。镜像构建脚本加了同一份片段，没有重编验证。顺带修了调包的构建：回归测试留下的字节码缓存会让 `build.sh` 失败 |
| 2026-12-28 | B-14 清理（部分） | 设备上 `/lib/modules` 里没有任何启动项使用的三个目录（`5.10.160-g13dab87d7491`、`5.10.160-g2532afe3ad9f`、`6.18.45-current-rockchip64`，4508 个文件）先打包成 `/root/tyc4a-before-tuning-20261227/old-modules-20261228.tar.xz`（52 MB，文件数逐个核对）再删；留着 `5.10.160+`（回退条目的内核）和 `7.3.7-tyc4a`（3495 个模块完整）。`/root` 下四个旧的 7.3 解包目录（各 213 MB）和旧版本的调包删掉。构建机上 11 月的 `tyc4a-diag-listen.service` 停用并删除。**没做**：`/boot` 里无关的内核文件（等决定 D14）、默认项去掉 `earlycon`（要改启动配置，用户说先不动引导这头） |
| 2026-12-28 | **视频方案调研和实测** | 用户说看不出流畅度，让联网找方案。三路调研（解码端、显示端、H.265 与 Chromium）加设备实测，报告 `reports/video-plan-20261228/`。**1080p60 放不了是两处瓶颈**：(1) GStreamer 1.26.2 的 `v4l2codecs` 在码流带 `codec_data` 时、输出垫链上之前就协商，`has_videometa` 为假，裁剪的流逐帧软件拷贝（源码和设备日志都对上）；上游 2026-11 修了（MR 12917/12940），1.28.9 起才有，Debian 13 没有，回移约 40 行。显式管线绕不开，只有 `v4l2convert` 不拷贝但 RGA 更慢（24.6 对 29.6 帧/秒）。(2) X11 的显示走 CPU 拷贝，上限约 35 帧/秒；`glimagesink` 拿到的是硬件 GL 但只有 0.6–8 帧/秒，这个桌面上不可用。**H.265**：VDPU346 v6（5 个补丁）没进 7.3，打上即可，GStreamer 1.26.2 自带 `v4l2slh265dec`（以前文档说只能移植 MPP，不对）。**Chromium**：加 `PreferV4L2VideoAcceleration` 后日志显示无状态解码器对 `/dev/video1` 初始化成功。测试时屏保开着、窗口被盖住，一度以为这个桌面上 Chromium 不播视频，已撤回。方案 A（内核打 VDPU346）、B（回移 GStreamer 补丁）、C（Wayland 零拷贝显示）、D（Chromium 开关）**等用户定** |
| 2026-12-28 | **A：内核加上 VDPU346（H.265 解码器），产物** | 用户定顺序 A → B → D。从 linux-rockchip 列表的网页存档取 Daniel Golle 系列 v6 的 5 个补丁（存档把 `@` 写成 " at "，拼 mbox 时还原），`git am` 到 7.3.7 的树上：第 4 个在 `rk356x-base.dtsi` 里和 Z96A 的 eDP PHY 节点撞了上下文，手工合；导出为 `kernel-7.3/patches/0007`–`0011`。增量编译通过（3495 个模块；`rockchip-vdec.ko` 认 `rockchip,rk3568-vdec`；dtb 里有 `vdec`、`vdec_mmu`、SRAM 三个节点，时钟 400 MHz）。检查：设备树绑定校验四个变体各 3 条已知 LED 告警、新节点没有报出，并做了对照（把解码器的 `clocks` 删掉再查，报出 3 条）；QEMU 冒烟通过；在临时目录里用基线源码包加 `patches/` 重建，树对象和开发树逐字节一致。**没有上机**：设备上跑的还是 12-26 的内核包（它的 `rockchip-vdec.ko` 不认这颗解码器）；上机要从 TF 卡试启动，需要人插卡，eMMC 的默认项没动。记在 [`kernel-7.3/README.md`](../kernel-7.3/README.md) 的"2026-12-28"一节 |
| 2026-12-28 | **B：GStreamer 的协商修复上机** | 按 `desktop/gst-plugins-bad-tyc4a/` 的脚本在 Debian 13 容器里重编 Debian 自己的 `gst-plugins-bad` 源码包，加上游提交 `4360044a32f3`（v4l2codecs 把协商推迟到第一帧），版本 `1.26.2-3+deb13u4+tyc4a1`，Debian 的安全补丁全保留。装到设备前先 `apt-get download` 留了原版的两个包。**实测**：解码器出帧（关时钟）H.264 1080p60 从 32.8 到 87–91 帧/秒，和不用拷贝的 1088p（87.6 → 88–91）持平；经 playbin 放 1080p60 从 **0.4 帧/秒（卡死）到 36.9 帧/秒**、每秒丢 5 帧；1080p30 不变（30 帧、不丢）。剩下的瓶颈是 XvImageSink 的 CPU 拷贝（方案 C）。测量时桌面锁着，画面没人看过。一个已知的小毛病：每个码流开头多一条 `GStreamer-Video-CRITICAL`，不影响速率。没有 `apt-mark hold`，Debian 更新这个包时修复会被换掉。过程中自己出的错：第一次补丁路径没处理对，第二次 `dch` 调用两次把版本号变成 `+tyc4a2`，都在上机前改掉。报告 `reports/video-fix-20261228/` |
| 2026-12-28 | **D：Chromium 的 V4L2 开关——不行，默认关** | `tyc4a-tuning` 1.9 给 Chromium 加 `--enable-features=PreferV4L2VideoAcceleration` 的开关（`TYC4A_CHROMIUM_HWDEC`，只在存在主线内核的无状态解码器时生效，逻辑有测试）。**上机量出来不行**：解码器（Hantro，`/dev/video1`）建起来、设成 NV12，然后 Chromium 在这个 GL 栈上不把 NV12 当可直接渲染的格式，挂的转换器都失败（GL 的导入不了 NV12；CPU 的 LibYUV 拿到的帧布局 3655712 字节大于缓冲区 3133440），回落软解：视频照常放，CPU 和不加一样（237% 对 238%，后来一对 145% 对 150%）。换 `--use-angle=default`、`gl` 也不行。按 Chromium 156.0.8078.129 的源码逐段核对过。所以开关**默认 `off`**，1.9 装到设备。**Vulkan 路线也试了**：为实验装了 `mesa-vulkan-drivers`（G52 的 PanVK，实验性驱动），ANGLE 走 Vulkan 因驱动版本低于 ANGLE 要求而失败；合成走 Vulkan 时 NV12 可渲染了，但 GPU 进程建不出这帧的共享图像、崩溃，视频报解码错误。试完卸掉。**撤回一个结论**：上午写的“开关有效”只看了初始化成功的日志；下午一度写“加了开关反而放不了、CPU 0%”，那是第一版测试工具的错（读 `/proc/<pid>/stat` 的字段号写错、测试页的视频被 mute），修掉工具后才有上面这对数字。工具 `tools/video/chromium-decode-test.sh`。报告 `reports/video-fix-20261228/` |
| 2026-12-28 | **用 kexec 试启动 H.265 的内核，没做成** | 卡槽被串口占用，改用 kexec：新包的 Image 和设备上的逐字节相同，只换设备树（`kernel-7.3/deploy/kexec-trial.sh`）。11:46 跳转，会话完整起来（用户空间 9 秒、WiFi 18.5 秒关联），**但没有拿到地址，SSH 进不去**；往串口发的字节得不到回应（原因没查清，见 12-29 的更正），登录和 SysRq 都到不了。会话没有到点自动结束，挂到 12 点多用户断电。**H.265 没量到。** 我的错：跳转前只验证了串口能收没验证能发；喂狗脚本的 ioctl 请求号算错（方向位没移位），而“和内核头文件核对过”的那条检查命令中途出错、根本没出结果，我没看输出就当作对了；内核参数名也写错（应为 `handle_boot_enabled`）。之后设备到 12-29 19:12 才正常启动，中间为什么起不来没查清（启动分区核对过，没被改过）。报告 `reports/kexec-trial-20261228/` |
| 2026-12-29 | **设备恢复；救援卡；清掉试启动的东西** | 12-29 19:12 设备正常启动（用户在设备前操作之后，原因没查清）：喂狗单元按条件被跳过，启动分区的默认项和三个文件的校验值都和 12-28 一致。按承诺清掉试启动留下的单元、脚本、`/root` 下的副本、`kexec-tools` 和 10 个 Xen 库，`dpkg --audit` 无问题。查清并修进脚本：内核会给没人打开的看门狗喂狗，看门狗不是用户空间里的保险，改成计时器到点自动重启；参数名改正；ioctl 号用内核头文件编程序对照（`scripts/check-wdt-keep.sh`）；这台 Armbian 的日志在 zram 里、断电就丢，试启动单元改成每分钟落盘。救援卡：`make-rescue-sd.sh` 加 `--also`，做了一张带两个启动项的卡（默认 5.10，另一项是 eMMC 上原来的 7.3），写前把卡上原有的系统（`skysi-x5` 的 Armbian）转储了一份，写后回读逐字节一致。**从卡启动这条路在板子上还没试过**。卡上的旧系统从 10-20 起没动过，没启动过 |
| 2026-12-29 | **串口网页终端：适配器重插后端口没重设；设备登录服务的波特率** | 用户在串口上登录失败，让我查串口服务程序。构建机这头：USB 串口适配器 20:47 前后被重插，内核给新设备的是默认设置（9600 波特、熟模式、带回显和 XON/XOFF 流控），`tyc4a-serialweb` 沿用设备名重新打开时没有再设端口——于是横幅被回显回板子（登录名成了“Armbian 26.8.3 Trixie ttyS2”）、输出被流控挂起。程序改成每次打开都设端口并解除挂起，`tools/serialweb/serialweb-port-test.py` 不用硬件验证（旧程序不通过）。设备这头：`serial-getty@ttyS2` 的 `--keep-baud 115200,…,9600` 在登录失败重启后回到 9600，和 1500000 的串口服务对不上；`tyc4a-tuning` 1.10 用覆盖片段把波特率钉在 1500000。**上机验证**：ttyS2 重启两次后仍是 1500000，收发都经串口服务走通。我之前说“串口只能收不能发、适配器的 TX 没接”是错的：线路没毛病 |
| 2026-12-29 晚 | **又试了两次 kexec，结论是不适合这块板子；新设备树至今没上过机** | 串口修好后用户让继续。第一次（21:54）：不碰看门狗、会话自带诊断和 20 分钟自动重启的计时器。会话起来、网络是通的（12-28 没地址的毛病没复现），但解码器驱动没设备可绑——内核跑的还是旧设备树：**kexec-tools 2.0.29 默认走 `kexec_file_load`，`--dtb` 被忽略**（给不存在的文件也返回 0），所以 12-28 那次也是旧树。第二次（22:04）加 `-c` 重跳：原样使用给的 dtb，而源码编出的 dtb 没有内存节点（引导程序开机时填），**内核一启动就 panic**（`Failed to allocate page table page`）；panic 后的复位又让板子停在引导阶段，串口上再没有内核启动，直到用户断电重启（22:15）。已清理，启动分区核对没变。我犯的错：跳之前没检查 dtb 有没有内存节点；会话脚本判断“有没有地址”的正则写错，白白重装了一次 WiFi 驱动（倒看到它能安全重装）。看门狗内核参数的正确名字是 `watchdog.handle_boot_enabled`。报告 `reports/kexec-trial-20261228/`（补了 12-29 一节和三份证据） |
| 2026-12-29 夜 | **插着 TF 卡仍从 eMMC 启动：救援卡这条路不成立** | 做了一张试启动卡（`make-trial-sd.sh`：默认项 7.3 + 新设备树，另有 7.3 + 旧设备树和 5.10 救援），用户插卡断电重启，设备起来但跑的是 eMMC 的设备树（没有解码器节点，`/sys/firmware/fdt` 和 eMMC 那棵一样）。只读取出 eMMC 上的引导程序：Armbian U-Boot 2026.01（给 Z96A 编的），`boot_targets` 里 SD 卡（mmc1）确实排在最前，但它的设备树里 SD 卡槽没有 `pinctrl`、没有 `cd-gpios`——焊盘不会切到 SD 功能，每次开机都有的 `Card did not respond to voltage select -110` 就是它试卡失败。所以只放内核文件的卡它读不到。另外查了资料：RK3566 的 BootROM 先试 eMMC、后试 SD 卡（Quartz64 文档），eMMC 上有引导程序时 BootROM 根本不读卡——所以卡里放什么都没用。仓库里所有“插卡就从卡启动”的说法都已更正。**现在没有救援卡**：动 eMMC 引导区和默认启动项之前，得先有一条验证过的退路（换一个给卡槽配了引脚的 U-Boot，本身就是风险操作，等用户定）。H.265 当时仍未上机：kexec 试了三次也不成。设备上试启动的东西已清掉，启动分区核对没变。报告 `reports/sd-card-boot-20261229/` |
| 2026-12-29 夜 | **换第四条上机路：设备树覆盖，构建机上验证通过；上机等设备的登录凭据** | TF 卡和 kexec 都不成之后：五个补丁只改三个设备树节点和一个模块，内核 Image 不变，所以不用再启动一次——运行中把节点作为设备树覆盖加进正在跑的树，再从文件加载新的 `rockchip-vdec.ko`。内核有 `CONFIG_OF_OVERLAY=y` 但没有 configfs 接口，配了一个小模块 `dt-apply.ko`。覆盖和补丁 0010/0011 逐字一致；并进设备那棵树的副本后其余节点不变、三个节点和内核构建产物的一样、`dt-validate` 告警不变；两个故意改错的对照都被抓住；QEMU 里用同一个 Image 冒烟通过（加、节点和平台设备出现、撤、都消失；坏覆盖被拒绝）。不写引导区、启动分区，不装模块，重启即回。**还没有上机**：`vdec-trial.sh` 要设备的登录凭据。报告 `reports/vdec-overlay-20261229/` |
| 2026-12-29 夜 – 12-30 | **H.265 硬解上机：406–411 帧/秒，和软解逐帧相同；装成开机服务** | 用户给了登录方式。23:43 只读检查，23:44 `vdec-trial.sh --apply`：覆盖加上（overlay 1），`rkvdec` 绑上，`v4l2slh265dec` 在。量的（10 倍长的片子，关时钟）：1080p30 内容 407 帧/秒、1080p60 内容 406–411 帧/秒，整机 CPU 14–15%；软解 53–57 帧/秒、78%。两段测试片（600 + 1200 帧）硬解和 FFmpeg 软解逐帧相同（sha256）；12000 帧连解 412 帧/秒、26.7→28.9 °C，内核日志没有报错。00:10 用旧脚本撤覆盖：`rmmod dt_apply` 内核先 WARN 再 oops（设备链接，`rk_iommu_release_device`），系统没死——所以覆盖只能加不能撤，模块改成加载后不许卸载，脚本去掉撤覆盖。00:19 装成开机服务（只动根文件系统）。00:20 重启后 13 分钟 ping 通、SSH 连不上，我当时误判成“服务让设备起不来”；07:35 读设备日志：服务 00:20:04 就完成了，`sshd` 00:20:07 在监听，我的连接一个都没到过它，原因没查到。今早复核：解码器在，解码正常。没验证：休眠唤醒、10 位片子、桌面播放（C 项）。报告 `reports/vdec-overlay-20261229/` |
| 2026-12-30 上午 | **验证桌面播放、10 位片；休眠试了两次设备都没醒** | 用户让直接验证。桌面（playbin，屏幕亮着）：H.265 1080p30 是 30 帧/秒不丢帧；1080p60 屏幕上 36.6 帧/秒、每秒丢 10 帧，和 H.264 一样卡在显示那一段（C 项）。10 位（Main 10，现编的测试图）：能解，画面正确，和 FFmpeg 在 8 位精度下相同。`decrate.py` 的日志监听修了一个一直在抛异常的毛病。**休眠**：08:13 和 08:29 用 `rtcwake` 休眠（绕过了系统 12-20 起 mask 的 sleep），两次设备都没醒——串口上内核到 `Suspending console(s)` 为止，没有恢复输出，RTC 闹钟和按键都没用，用户断电重启才回来。卡在哪不知道（内核没有 pm_test，控制台在那一行之后被挂起）；要查得加 `no_console_suspend initcall_debug`，并和不带解码器服务的启动对比；和这次的解码器改动有没有关系没分清。第一次没醒之后不该做第二次。测试脚本已删 |
