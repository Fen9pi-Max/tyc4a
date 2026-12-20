# 全面对标 Z96A：内核、U-Boot、桌面

记录时间 2026-12-20；作者 ZCode（GLM），执行端 user。

目标：以 Z96A 镜像的发布说明为标准，把 TYC4A 的内核、U-Boot、桌面系统做到同一水平。
设备地址 192.168.68.77。每完成一个小任务就推送代码并更新本文末尾的进度。

证据等级和 [`STATUS.md`](STATUS.md) 一样分三档：**实测**（有设备上的记录）、**产物**（只有代码或
构建出的文件）、**未知**。本文里凡是写“Z96A 的做法”的，都是直接从 Z96A 镜像文件里读出来的，
不是转述发布说明。

## 一、依据：发布说明逐条

| 组 | 条目 |
| --- | --- |
| 基线 | Armbian 主线 26.11.0-edge；U-Boot 主线 2026.07；内核 主线 7.3.0-rc6；开源 ATF 主线 2.14 |
| 1005 | 1 U-Boot 增加屏幕显示、键盘驱动、加载 U 盘文件系统启动；2 CPU 最高频率 1.992G → 2.208G；3 GPU 最高频率 800M → 1G；4 U-Boot 阶段频率 816M → 1.4G；5 修好 Chromium 网络视频硬解；6 砍掉根文件系统里的 snap |
| 1007 | 1 优化电池电量计算；2 修复 HDMI 显示；3 修复“设置-声音-测试”；4 修复 USB 3.0 接口速度；5 加入 CPU/GPU 温度控制服务；6 修复桌面自动时区 |
| 1008 | 1 内核升级到 7.3.0-rc6；2 U-Boot 增加 loader 命令 |
| 1011 | 1 修复 loader/maskrom 命令，无损进入/退出刷机模式；2 修复蓝牙；3 流畅度：启动服务顺序、多 app 缓存改到 DDR、加快网页视频加载；4 CPU 默认性能模式，GPU 最低频率 400M；5 修复摄像头；6 开机默认开启 adb |
| 1013 | 增加 XFCE 镜像 |
| 用法 | 用 eMMC 上的 U-Boot 从 U 盘根文件系统启动（`setenv boot_targets; boot`）；不超频的配置文件 |

## 二、调研结论：Z96A 各项是怎么做的

### 2.1 内核

| 项 | 结论 | 证据 |
| --- | --- | --- |
| 镜像里的内核 | `7.3.0-rc6-edge-z96a`，设备树是 DC 供电版的 `rk3568-z96a.dtb`（RK817），不是 Type-C 版 | 实测：读镜像 `/boot` |
| 超频频点 | 设备树里 CPU 加了 2088 MHz@1.225 V、2208 MHz@1.3 V；GPU 加了 900 MHz@1.05 V、1000 MHz@1.1 V。默认可用，靠 `cpufrequtils` 的 `MAX_SPEED` 限频来“不超频” | 实测：反编译镜像的 dtb |
| 公开的源码 | `yjun123/linux` 的分支 `add_sunniwell_z96a_typec_sc8886s_v7.3.y`，提交 `f08fe8e48f83797085d44bae4c80682e846181b4`。内容是上游 v7.3.7（`c75c928bb4af`）加 30 个文件的补丁 | 实测：逐文件比对 |
| 那 30 个文件是什么 | RK3568 的 eDP 支持和 naneng eDP PHY（上游预计 7.5 合入）、ES7202 音频 ADC、SC8886S 充电芯片和电量计（在主线 bq257xx 驱动上扩展）、Z96A Type-C 设备树、设备树绑定 | 实测 |
| 镜像那一版内核的源码 | 没有公开。镜像记录的构建仓库 `Evaneee/armbian-rp2` 的 `main`、`rp3576-work` 分支里都没有 Z96A 的板级文件，提交号带着 `-dirty` | 实测 |

### 2.2 U-Boot 和 ATF

| 项 | 结论 | 证据 |
| --- | --- | --- |
| 来源 | 主线 v2026.07（`ece349ade2`）加一个**没有公开**的板级补丁目录 `v2026.07/board_z96a-rk3568-laptop` | 实测：镜像里的 `u-boot-metadata.sh` |
| ATF | 主线 2.14，版本串 `v2.14.0(release):armbian` | 实测：拆开 FIT 读 `bl31` |
| DDR 初始化 | rkbin 的 `rk3568_ddr_1560MHz_v1.13_maskrom.bin`，加厂商的 Boot1（SPL） | 实测：`u-boot-rockchip.bin` 里的字符串 |
| 配置要点 | 环境变量不保存（`ENV_IS_NOWHERE`）；`bootcmd=bootflow scan -lb`，先 `usb start`；启动顺序 `mmc0 usb`，**不含 SD 卡**；开了 USB 键盘、显示（`DRM_ROCKCHIP`、eDP PHY、HDMI）；内置 `bootflow` 菜单 | 实测：`u-boot-config-target-1` |
| 屏幕和键盘 | 控制设备树由内核设备树加 U-Boot 覆盖层编出，带 eDP 面板、背光、HDMI、USB 键盘供电 | 实测：反编译 FIT 里的 dtb |
| loader / maskrom 命令 | 自定义命令：往启动模式寄存器写 `BOOT_LOADER` / `BOOT_BROM_DOWNLOAD`，再走 PSCI 复位。下一次启动由 Boot1 接管进入刷机模式。补丁没有公开，二进制里的帮助文本是 `Write BOOT_LOADER and PSCI reset; SPL starts the vendor …` | 实测：二进制字符串 |
| U-Boot 阶段 1.4G | 补丁没有公开，实现位置待在主线源码里定位 | 未知 |
| 固件包布局 | `u-boot-rockchip.bin`：LBA 64 起 idbloader，LBA 16384 起 FIT（头部 2560 字节 + 载荷 1289712 字节，共 2524 个扇区） | 实测 |

### 2.3 桌面

都在镜像的根文件系统里，逐个读过了：

| 功能 | 文件 |
| --- | --- |
| CPU 性能模式、不超频 | `/etc/default/cpufrequtils`（`GOVERNOR=performance`，`MIN_SPEED=408000`，`MAX_SPEED=2208000`） |
| 温度控制 | `/usr/local/bin/z96a-thermal-guard`、`z96a-thermal-guard.service`、`/etc/default/z96a-thermal-guard`（降频 82 °C，热限 86.5 °C，硬限 88 °C） |
| GPU 最低频率 400M | `/etc/udev/rules.d/90-z96a-gpu-minfreq.rules` |
| 合盖息屏 | `z96a-lid-blank` 及其服务、`/etc/systemd/logind.conf.d/10-z96a-lid.conf` |
| 默认 adb | `z96a-adb`、`z96a-adb.service` |
| 自动时区 | `z96a-geoip-timezone` |
| 声音测试 | `z96a-ensound`、`z96a-set-pipewire-sink`、`speaker-route.service`、wireplumber 的 lua 脚本 |
| 蓝牙 | `z96a-bt-fw-link`、`z96a-bt-post`、`z96a-bt-ready.service`、`z96a-bt-fw-link.service`、`bluetooth-rtl8821cs.service` |
| Chromium 硬解 | `/etc/chromium.d/zz-z96a-perf`、`/usr/local/bin/create-chromium-vda-vea-devices.sh` |
| app 缓存放内存 | `/usr/lib/systemd/user-environment-generators/90-z96a-xdg-cache` |
| 摄像头 | `z96a-rkmpp-v4l-nodes.service` |

### 2.4 TYC4A 和 Z96A 的关系

Z96A 的公开文档（`yjun123/e-waste`，`sunniwell-z96a`）写明 TYC4A 是它的后续产品。两块板子很像，
所以 Z96A 的主线移植是 TYC4A 最合适的起点，差别只在下面这些地方：

| | Z96A Type-C 版 | TYC4A |
| --- | --- | --- |
| SoC | RK3568 | RK3566（单簇 A55，没有 NPU 之外的区别） |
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

## 三、差距矩阵

“现状”一栏是 TYC4A 在 2026-12-20 的状态，等级是实测（那天在线时读的）；“计划”一栏全部是**产物**或
**未开始**，在设备上验证过之前不算完成。

| # | 条目 | Z96A 的做法 | TYC4A 现状 | 计划 | 状态 |
| --- | --- | --- | --- | --- | --- |
| 1 | 主线内核 | 7.3 + eDP/ES7202/SC8886S 补丁 | 5.10.160 BSP；6.18 移植启动失败 | 以 Z96A 的 7.3 分支为基底，加 TYC4A 设备树 | 未开始 |
| 2 | CPU 2.208G | 设备树加 2088/2208 频点 | 最高 1.992G | 同样加频点；TYC4A 是 DDR3L，能不能稳要上机压测后才能下结论 | 未开始 |
| 3 | GPU 1G / 最低 400M | 设备树加 900/1000 频点 + udev 规则 | 最高 800M | 同样加频点 + udev 规则 | 未开始 |
| 4 | 温度控制服务 | `z96a-thermal-guard` | 没有 | 移植成 `tyc4a-thermal-guard` | 未开始 |
| 5 | 电池电量 | 充电芯片电量计 + 电量曲线 | CW2015，5.10 上正常 | 主线 `cw2015` 驱动 + 核对电量显示 | 未开始 |
| 6 | HDMI | 主线 VOP2 + DW HDMI | 5.10 上正常 | 主线设备树 + 上机验证 | 未开始 |
| 7 | 内屏 eDP | 主线 eDP + 面板 | 5.10 上正常 | 同上 | 未开始 |
| 8 | 声音 | RK809 codec，wireplumber 路由 | 5.10 上正常 | 主线 `rk817-codec` + 路由脚本 | 未开始 |
| 9 | USB 3.0 速度 | combphy + dwc3 | 5.10 上正常 | 主线设备树 + 上机测速 | 未开始 |
| 10 | 摄像头 | UVC | 5.10 上正常 | 主线 `uvcvideo` + 上机验证 | 未开始 |
| 11 | 蓝牙 | `rtl8822cs-bt` + 固件链接服务 | 5.10 上正常 | 同上 | 未开始 |
| 12 | Chromium 硬解 | chromium 启动参数 + V4L2 节点 | 没有 | 等内核的解码器在设备上跑通后再做 | 未开始 |
| 13 | 去掉 snap | 镜像里没有 snapd | 设备上没有 snapd；镜像构建也不装 | 构建时显式排除并检查 | 未开始 |
| 14 | 自动时区 | `z96a-geoip-timezone` | 没有 | 移植 | 未开始 |
| 15 | U-Boot 屏幕、键盘、U 盘启动 | 主线 2026.07 + USB 键盘 + 显示 | 原厂 2026.01，没有显示和键盘，不读 SD | 主线 2026.07 + TYC4A 覆盖层 | 未开始 |
| 16 | U-Boot 1.4G | 补丁，未公开 | 816M | 自己实现 | 未开始 |
| 17 | loader / maskrom 命令 | 自定义命令 | 没有 | 自己实现（写启动模式寄存器 + PSCI 复位） | 未开始 |
| 18 | ATF 2.14 | 主线 | 原厂 FIT 里的厂商 ATF | 从主线源码编 `bl31.elf` | 未开始 |
| 19 | 默认 adb | USB gadget + adbd | 设备上没有；仓库里有 5.10 用的 gadget 脚本 | 移植 | 未开始 |
| 20 | 流畅度 | 服务顺序、缓存放内存 | 没有 | 移植 | 未开始 |
| 21 | XFCE / GNOME 镜像 | 两种 | 设备上是 XFCE；仓库构建的是 KDE | 镜像构建加 XFCE 桌面 | 未开始 |
| 22 | 不超频开关 | `MAX_SPEED=1992000` | — | 同样两个配置文件 | 未开始 |

## 四、方案

### 4.1 内核：`kernel-7.3/`

基线取 `yjun123/linux` 的 `add_sunniwell_z96a_typec_sc8886s_v7.3.y`（7.3.7 + Z96A 的 30 个文件），
做法和 `kernel-5.10/` 一样：公开基线加一个本仓库的补丁。选它而不是继续 6.18 线的理由：

- Z96A 发布说明用的就是 7.3，基底一致，对标才有意义。
- RK3568 的 eDP、ES7202、SC8886 系充电芯片这些“纯主线没有”的东西，这个分支已经有，而且是和
  TYC4A 同一家的板子上验证过的；6.18 线是把这些驱动移植过去的第二手代码。
- RK809 + RTL8822CS + HUSB311 + 同款键盘，和 TYC4A 的组合一致，设备树大部分可以对照着写。

TYC4A 的设备树以 Z96A Type-C 的设备树为骨架，换成本板的引脚和外设；硬件事实来自 5.10 的设备树
（[`dts-5.10-bsp/`](../dts-5.10-bsp/FIXES.md)）和 6.18 那份已经对过引脚的
[`dts-6.18-linux/`](../dts-6.18-linux/)。6.18 线保留不动，作为记录。

### 4.2 U-Boot：`u-boot-mainline/`

设备上现在的引导链是 BootROM → 原厂 MiniLoader（LBA 0x40）→ FIT（LBA 0x4000）→ GPT。
之前在这台设备上的实测记录（[`u-boot/BOOT-ASSETS.md`](../u-boot/BOOT-ASSETS.md)、
[`docs/UBOOT-DESIGN.md`](UBOOT-DESIGN.md)）有三条约束，这次沿用，不重新试：

1. LBA 0x40 的原厂 MiniLoader 不动，BootROM 只认它；**只替换 LBA 0x4000 的 FIT**。
2. FIT 的 config 要带原厂指纹 `sunniwell,z96a-rk3568-laptop-v2`，Boot1 按它挑配置。
3. 用 `mkimage -E -p 0x1000` 紧密打包。

所以 TYC4A 的 U-Boot = 主线 v2026.07 + 本仓库的补丁（设备树、defconfig、`loader`/`maskrom` 命令、
1.4G），配主线 ATF 2.14 编出的 `bl31.elf`，装进 FIT，写到 LBA 0x4000。屏幕显示、USB 键盘、
U 盘启动都是主线现成的功能，靠 defconfig 和 U-Boot 覆盖层打开。

`loader`/`maskrom` 依赖 Boot1 识别启动模式标志位。TYC4A 的 Boot1 是同一家的，但有没有编进这个
识别逻辑，**未知**，上机才能验证。

### 4.3 桌面：`desktop/`

把 2.3 节的文件逐个移植，名字改成 `tyc4a-*`，引脚、设备和阈值按本板改；叠到镜像的根文件系统上。

### 4.4 镜像

`build-desktop.sh` 增加一条路线：7.3 内核 + 自编 FIT + 桌面适配，出 XFCE 镜像。5.10 的 KDE 路线保留。

### 4.5 上机顺序和回退

设备只有 WiFi，没有串口，U-Boot 不保存环境变量，所以每一步都要先想好失败之后怎么回来：

| 步骤 | 做法 | 失败时怎么回来 |
| --- | --- | --- |
| 试启动新内核 | 在 `extlinux.conf` 里加一项并设为默认；initramfs 里的守卫在没看到“确认”标记时把默认项改回去再重启；内核开硬件看门狗 | 内核走到 initramfs 之后失败的，自动回到旧内核。initramfs 之前就挂的，要人在机器前操作（按键进菜单或断电重启后选旧项） |
| 写入 FIT | 先把 LBA 0x4000 起的内容转储出来存好，写入后逐字节回读比对 | 用转储写回；写不回去就进 Maskrom，需要拆机 |
| 全盘刷镜像 | 用之前 Z96A 那套自刷流程（只动分区，不动引导区） | 同上 |

前两条约束来自之前的实测记录；这一轮在设备上验证之前，等级都是“产物”。

## 五、进度

| 日期 | 任务 | 结果 |
| --- | --- | --- |
| 2026-12-20 | 调研 | 读完 Z96A 镜像的内核配置、设备树、U-Boot 配置和固件包，找到公开的内核分支；定下 4.1–4.5 的方案。设备当天 22:50 起不在线 |
| 2026-12-20 | S1 本文档 | 建立差距矩阵 |
