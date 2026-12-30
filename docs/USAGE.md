# 使用说明

记录时间 2026-12-19，2026-12-20 更新；作者 ZCode（GLM），执行端 user。

这份说明讲怎么用这个仓库：从一块原厂状态的 TYC4A 到能跑的 Linux 系统，以及怎么试 6.18 内核。
每一步只写要点，细节都指向专门的文档。这块板子现在处在什么状态，见 [STATUS.md](STATUS.md)。

## 先弄清两条线

| | 5.10.160 BSP | Linux 6.18 |
| --- | --- | --- |
| 适合 | 想把这台机器当日常系统用 | 想继续做移植 |
| 设备上的状态 | 可用，外设基本都通 | **第一次上机启动失败，原因未定位** |
| 能否只靠这个仓库重建内核 | 能：公开基线加一个补丁，已验证 | 能：基线补丁加 11 个移植补丁，已验证 |

如果是第一次接触这块板子，先把 5.10 系统跑起来。6.18 那条线只在手边有救援卡的时候再去碰。

## 想做什么，去哪找

| 想做的事 | 看这里 |
| --- | --- |
| 把现成的 5.10 镜像刷进 eMMC | [flash-guide.md](flash-guide.md) |
| 从源码构建带桌面的 5.10 镜像 | 本文"路线二"，入口是 [`build-desktop.sh`](../build-desktop.sh) |
| 给 5.10 系统装桌面 | [desktop/](../desktop/README.md)、[`armbian/`](../armbian/README.md) |
| 编 5.10 的 U-Boot 和 FIT | [`u-boot/`](../u-boot/README.md) |
| 改设备树 | [`dts-5.10-bsp/FIXES.md`](../dts-5.10-bsp/FIXES.md)、[`dts-6.18-linux/FIXES.md`](../dts-6.18-linux/FIXES.md) |
| 构建并试 6.18 内核 | 本文"路线三"，细节在 [`kernel-6.18/README.md`](../kernel-6.18/README.md) |
| 设备起不来了 | 本文"救砖" |
| 没有串口怎么调试 | 本文"无串口调试"，以及 [UBOOT-DESIGN.md](UBOOT-DESIGN.md) §8 |
| 遇到怪现象 | [PORTING-HISTORY.md](PORTING-HISTORY.md) 第 9 节的坑典 |

## 准备

### 硬件

| 物品 | 用途 |
| --- | --- |
| USB-A 转 USB-C **数据线** | 刷机和 MaskRom 救砖。插设备的 USB-C 口，USB-A 口是主机口，不能用来刷机 |
| 功率足够的 USB-C 充电器（24 W 以上的 PD 头） | 供电不足时，负载一上来（点屏、USB 枚举、eMMC 上电）就会随机冻结 |
| USB 网卡 | 板上没有以太网口 |
| TF 卡 | 目前没有用：只放内核文件的卡这台机器不读，救援卡不成立（2026-12-29 实测，见 [`reports/sd-card-boot-20261229/`]） |
| SD 卡槽转串口的小板（可选） | 全双工串口控制台，1500000 波特。代价是 SD 卡槽不能再用 |
| HDMI 显示器和 USB 键盘（可选） | 本地看启动过程 |

### 主机上装什么

- `rkdeveloptool`：刷机和 MaskRom 用。
- 编译 U-Boot：`gcc bison flex libssl-dev python3-dev swig`，另加 `u-boot-tools`（`mkimage`、`dumpimage`）。
- 装配镜像：`sfdisk mkfs.vfat losetup`。`armbian/build/` 的两个脚本要在一台 arm64 主机上跑，因为它们用原生 chroot。
- 构建 6.18 内核：原生 arm64 主机。`JOBS=4` 时内存峰值约 1.6 GB。
- 6.18 的离线检查：`qemu-system-aarch64`、静态链接的 `busybox`、`dtc`、`fdtoverlay`、`kexec-tools`、`dtschema`。

### 需要自己准备的文件

这些不在仓库里，原因见 [CURATION.md](CURATION.md)。两个内核的源码基线、输入法数据和字体不需要自己找，
构建脚本会下载。

| 文件 | 从哪来 | 用在哪 |
| --- | --- | --- |
| MaskRom 下载引导 `rk356x_spl_loader_verified.bin` | GitHub `hqnicolas/Rockchip-Library` | 刷机第一步 |
| 引导链 loader 和 FIT | 从一台还能启动的设备上读 eMMC；提取命令见 [`u-boot/BOOT-ASSETS.md`](../u-boot/BOOT-ASSETS.md) | 装配镜像 |
| ATF 段 | 从原厂 FIT 里导出，方法同上 | 组装自己的 FIT |
| Armbian Rock 5B 镜像（Trixie minimal） | Armbian 官方下载，版本的要求见"路线二" | 镜像里的根文件系统是装配的基础 |
| U-Boot 源码树 | FriendlyElec `uboot-rockchip` v2017.09（nanopi5 分支） | 编 U-Boot |
| `linux-6.18.65.tar.xz` | kernel.org，SHA256 见 [`kernel-6.18/baseline/README.md`](../kernel-6.18/baseline/README.md) | 构建 6.18 |

## 路线一：刷现成的 5.10 镜像

镜像不随仓库分发，可以用路线二自己构建。拿到镜像之后，完整的步骤、每一步的期望输出和故障排除都在
[flash-guide.md](flash-guide.md)。核心是四条命令：

```sh
rkdeveloptool ld                               # 确认设备在 MaskRom（2207:350a）
rkdeveloptool db rk356x_spl_loader_verified.bin # 必需，没有这一步后面全被拒
sleep 5
rkdeveloptool wl 0 <镜像>.img                   # 整镜像写到 LBA 0
rkdeveloptool reset
```

进 MaskRom 的方法：拆后盖，短接 JTP1 处 eMMC CLK 的测试点，保持短接上电后松开。

刷完第一次开机大约 2 分钟。默认登录是 `root`，口令 `tyc4a123`，**第一次登录就改掉**。
之后的基本配置（改口令、连 WiFi、U 盘模式）见 flash-guide 第 4、5 节。

## 路线二：从源码构建带桌面的 5.10 镜像

一条命令：

```sh
./build-desktop.sh --loader <loader> --fit <fit.itb> --image <Armbian Rock 5B 镜像>
```

产物在 `out/` 下，默认 8 GiB，KDE Plasma 6 桌面，X11。脚本依次做四件事：

1. **内核**。从公开的 unifreq 源码树出发，打上本仓库的板级补丁，编译 5.10.160 内核、
   设备树和模块（[`kernel-5.10/`](../kernel-5.10/README.md)）。基线源码包自动下载，只下一次。
2. **根文件系统**。从 Armbian Rock 5B 镜像里把根分区打包出来
   （[`armbian/build/extract-rootfs.sh`](../armbian/build/extract-rootfs.sh)）。
3. **输入法数据和字体**。从 GitHub 下载，只下一次。
4. **镜像**。写入引导链、分区、内核、模块和根文件系统，再在 chroot 里装上 KDE Plasma 6、
   Chromium 和 fcitx5 并做好配置（[`armbian/build/build-desktop-img.sh`](../armbian/build/build-desktop-img.sh)）。
   最后把镜像只读挂载，打印里面有什么。

最后打印出来的内容就是对镜像的检查：分区、启动菜单、内核和设备树是不是刚才编出来的那两个文件、
模块目录、桌面软件包、用户。脚本不验证镜像能不能在设备上启动，这一点也没有人在设备上试过。

**需要什么**：arm64 主机（桌面软件包要在原生的 chroot 里装）、root、能访问 GitHub 和中科大的镜像站、
约 16 GB 的空闲空间（内核源码树连编译产物约 6 GB，镜像 8 GB，缓存约 1 GB）。

在一台 12 核、7 GB 内存的 arm64 构建机上实测（2026-12-20）：内核约 21 分钟（4 个编译进程并行），
之后的根文件系统提取、下载和镜像装配约 18 分钟。`JOBS=N` 调编译进程数。

镜像里 root 和桌面用户 `tyc4a` 的口令都是 `tyc4a123`，第一次登录就改掉。

### `--image` 给哪一个

已验证的是 Armbian 26.8.3 Trixie minimal 的 Rock 5B 镜像，`.img.xz` 的 SHA256 是
`29d4ced236a979bb0f56ea40f3ae4e8723aedd4faa4ee29209c308fc3f909ce5`。这个版本已经不在 Armbian 的
下载位置上，更新的版本没有验证过。`.img` 和 `.img.xz` 都可以给，也可以直接给一个网址。

手头已经有根文件系统的 tar.gz 时用 `--tarball`；已经有输入法数据和字体时用 `--assets`，
目录里要有 `rime-ice.tar.gz` 和 `maple-nf-cn.zip`。其它选项见 `./build-desktop.sh --help`。

### 只要其中一部分

| 要什么 | 怎么做 |
| --- | --- |
| 只要内核 | `cd kernel-5.10 && scripts/prepare-tree.sh && JOBS=3 scripts/build.sh stage`，产物在 `kernel-5.10/out/5.10.160/` |
| 不要桌面的基础镜像 | `armbian/build/build-sd.sh <out.img> <size-mib> <loader> <fit.itb> <Image> <dtb> <rootfs-tarball> <modules-dir>` |
| 内核已经编好，重新出一次镜像 | 上面的命令加 `--skip-kernel` |
| 用串口以外的方式，保留 SD 卡槽 | 加 `--dtb base`。默认用的是设备上现在这一份，串口走 SD 卡焊盘 |

### 刷机

同路线一。

### 给已经装好的 5.10 系统加桌面

轻量的做法是 [`desktop/`](../desktop/README.md) 里的 XFCE deb 包，`dpkg -i` 安装。

### 自己编 U-Boot

设备用的是出厂自带的那一套，平时不需要。自研 U-Boot 的编法见 [`u-boot/README.md`](../u-boot/README.md)。

## 路线三：试 6.18 内核

整个过程不覆盖正在运行的 5.10：新内核和旧内核在启动分区并存，靠 extlinux 菜单切换。
详细的解释和每一步的原因在 [`kernel-6.18/README.md`](../kernel-6.18/README.md)，这里是流程。

> 2026-12-01 的第一次尝试失败了：设备启动后没有回到网络，首启保护也没有回退。
> 读完 STATUS.md 再决定要不要往下走。

**前提**：设备正跑着 5.10 系统，能通过网络登录；手边有一张 TF 卡。

1. **重建内核源码树并构建**（在 arm64 主机上）：

   ```sh
   cd kernel-6.18
   scripts/prepare-tree.sh /path/to/linux-6.18.65.tar.xz   # 生成 linux/
   JOBS=4 scripts/build.sh stage
   ```

2. **过离线检查**：

   ```sh
   scripts/smoke-test.sh --kexec      # QEMU 里能启动到用户态
   ```

   QEMU 模拟不了这块板子的外设，这一步只能拦住"根本起不来"的镜像。

3. **先做救援卡，不要跳过**。设计是这样：只要卡在卡槽里，设备就从卡启动，eMMC 上是什么都无所谓。**但 2026-12-29 实测，只放内核文件的卡这台机器不读**（见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)），下面这一步目前不能当作退路：

   ```sh
   scripts/make-diag-sd.sh            # 生成 out/tyc4a-rescue-diag.img
   dd if=out/tyc4a-rescue-diag.img of=/dev/<TF卡> bs=4M conv=fsync
   ```

   这个脚本是给作者自己那块板写的：它要读取从板上拷来的文件，还写死了根分区的 PARTUUID、
   板上内核文件的校验值、构建机的地址和网卡 MAC。换一块板子，这些都要先改。
   建议实际验证一次：插卡重启，确认进的是旧内核，再拔卡。

4. **安装并开始试运行**。把构建出的 `out/tyc4a-kernel-<版本>.tar.xz` 拷到设备上：

   ```sh
   mkdir /root/kernel-6x && tar -xJf /root/tyc4a-kernel-<版本>.tar.xz -C /root/kernel-6x
   cd /root/kernel-6x
   ./install-kernel.sh --variant tyc4a-kvm-ser   # 装模块、加启动项；默认启动项不变
   ./install-kernel.sh --set-default             # 切换默认项，开始试运行，然后重启
   ```

   试运行结束前不要删 `/root/kernel-6x`，确认用的脚本在里面。

5. **验证**。设备回来以后：

   ```sh
   ./check-kernel.sh            # 逐项报告板上每个功能的状态
   ./check-kernel.sh --list     # 没绑上驱动的设备、失败的探测、内核报错
   ```

6. **确认**。对结果满意就执行 `./install-kernel.sh --confirm`，6.18 成为正式的默认项。

7. **之后每改一次内核，用 kexec 试**，不再动引导。`kexec-boot.sh` 的用法见
   [`kernel-6.18/README.md`](../kernel-6.18/README.md)「部署」一节的第 4 步。

### 试运行的保护能管什么

`--set-default` 会装一个首启保护：15 分钟内没有确认，或者连续第三次启动都没有确认，
就自动改回 5.10。

它管不到的范围比看起来大。保护要等内核起来、initramfs 挂上根分区、systemd 跑到计数那一步
才开始工作。内核早期卡死，或者 initramfs 找不到根，都到不了它。第一次启动就栽在这里。
所以真正靠得住的回退是插在卡槽里的救援卡。保护的价值在于之后的试运行：内核能起来但功能有问题
（比如没有网络）时，不用人到设备旁边就能回到上一个内核。

### 回退

- 新内核能启动：`./install-kernel.sh --set-default=previous`，然后重启。
- 试运行期间没去确认：什么都不用做，到时间自动回退。
- 新内核起不来：插救援卡启动，进系统后执行上一条。安装前的启动菜单备份在
  `extlinux/extlinux.conf.before-6x`。

## 路线四：主线 7.3 系统（对标 Z96A，进行中）

状态、差距和每一步的证据都在 [`ADAPTATION.md`](ADAPTATION.md)，这里只列命令。**7.3 内核 2026-12-26 起在设备上能启动、联网**，
是当前的默认启动项；内屏、HDMI、桌面（带 GPU 加速）都在跑，还在调的是声音试听、休眠这些没验证的。两次启动失败的原因和经过见 [`kernel-7.3/README.md`](../kernel-7.3/README.md) 的“上机结果”。

调试这种"内核起不来、设备又不联网"的局面，靠的是串口（`tools/serialweb/`）：串口网页终端、串口登录、串口 SysRq，
设备联系不上时也能重启回 5.10，见 [tools/serialweb/README.md](../tools/serialweb/README.md)。
`tyc4a-ser` 变体启动到用户空间之后，串口上有登录提示符（`tyc4a login:`，root，和 SSH 同一个密码），
可以直接在串口上执行 `reboot`。

电源键（RK809 电源管理芯片的，2026-12-30 从芯片里读出来的设置，对照 RK809 手册 V2.4）：

| 设备状态 | 按法 | 效果 |
| --- | --- | --- |
| 关机 | 按住 **0.5 秒**以上 | 芯片上电开机。按得比这短没反应（芯片设置 `0xF7<7>=0` → 500 ms；另一种是 100 ms） |
| 开着，桌面登录着 | 短按 | 什么都不做（`xfce4-power-manager` 的 `power-button-action=0`，它拦住了 systemd） |
| 开着，停在登录界面 | 短按 | 系统正常关机（systemd 的 `HandlePowerKey=poweroff`，没人拦） |
| 开着或休眠中 | 按住 **1 秒** | 芯片发一个“长按”中断，内核里有定义，没人处理 |
| 任何状态 | 按住 **6 秒** | 芯片自己断电关机，软件拦不住（`PWRON_LP_OFF_TIME=00` → 6 秒，可选 8/10/12 秒） |

芯片里有两个只读寄存器记着上一次的原因，可以用 `i2cget -f -y 0 0x20 0xf5`（开机原因，bit7 = 按电源键）和 `i2cget -f -y 0 0x20 0xf6`
（关机原因，bit2 = 长按电源键）读出来。**这台机器不要休眠**：2026-12-30 两次休眠都没醒（RTC 闹钟、按键都没用），只能长按 6 秒断电；
系统里 `sleep.target` 从 12-20 起就是 mask 的，合盖只关背光，保持这样。

亮度键和合盖靠桌面适配包（1.4 起）：两个亮度键每按一下调 6%，按住连续调，配置 `/etc/default/tyc4a-brightness-keys`；合盖关背光、开盖恢复，配置 `/etc/default/tyc4a-lid-blank`（合盖时屏幕反而亮着就设 `TYC4A_LID_INVERT=1`）。改完 `systemctl restart tyc4a-brightness-keys tyc4a-lid-blank`。来由见 [`reports/brightness-7.3-20261226/`](../reports/brightness-7.3-20261226/README.md)。


系统的几处设置不在调包里，设备上要手工做一遍（镜像构建脚本里已经带了禁用 networkd 和 hold 两项）：

```sh
# 网络只由 NetworkManager 管：停掉 systemd-networkd 和开机空等网络的那个服务（它要等满 20 秒才放弃）
systemctl disable --now systemd-networkd-wait-online.service systemd-networkd.socket systemd-networkd.service
# Armbian 给 apt-daily-upgrade 加的预步骤是 systemd-networkd-wait-online，networkd 停了它每次都超时失败。
# 换成用 NetworkManager 等、失败不算错（文件名要排在 Armbian 那个片段之后）
mkdir -p /etc/systemd/system/apt-daily-upgrade.service.d
printf '[Service]\nExecStartPre=\nExecStartPre=-/usr/bin/nm-online -q -x -t 30\n' > /etc/systemd/system/apt-daily-upgrade.service.d/zz-tyc4a-wait-online.conf
systemctl daemon-reload
# 原厂内核的 FIQ 调试串口留下的登录服务：主线内核没有那个设备，它每次开机白等 90 秒，
# 期间排在 multi-user.target 之后的温度守卫起不来。要 mask 而不是 disable：5.10 的命令行里
# 有 console=ttyFIQ0，每次启动 5.10，systemd 的 getty 生成器都会把它重新启用
systemctl mask serial-getty@ttyFIQ0.service
# apt 能直连以后，把指向连不上的代理的那份配置挪走
mkdir -p /root/tyc4a-before-tuning && mv /etc/apt/apt.conf.d/95proxy /root/tyc4a-before-tuning/
# 重装这几个包会把错误的 U-Boot 写进 eMMC：hold 住，不卸载（卸载会跑它们的脚本）
apt-mark hold linux-image-current-rockchip64 linux-dtb-current-rockchip64 linux-u-boot-rock-5b-current armbian-bsp-cli-rock-5b-current
# ADB 默认是关的（tyc4a-tuning 1.7 起）；要打开：
apt install adbd && sed -i 's/^TYC4A_ADB=.*/TYC4A_ADB=on/' /etc/default/tyc4a-tuning && systemctl restart tyc4a-adb
```

动 networkd 之前先确认 WiFi 确实是 NetworkManager 在管（`networkctl list` 里 wlan0 是 unmanaged），并且挂一个两分钟后自动恢复的任务再动手。
软件源：这台设备所在的网络访问中科大镜像一律 403，换成了阿里云；别处不一定需要。

本地播放器是 Parole（XFCE 自带，基于 GStreamer，默认走硬解）。mpv 和 VLC 在这个内核上只能软解。
**Debian 13 自带的 GStreamer 1.26.2 有一个毛病**：1080p（编码高度 1088）的硬解要为每一帧做软件整帧拷贝，1080p60 放不了。
设备上 2026-12-28 换成了带回移修复的包（`1.26.2-3+deb13u4+tyc4a1`，[`desktop/gst-plugins-bad-tyc4a/`](../desktop/gst-plugins-bad-tyc4a/README.md)）：

```sh
# 构建机上（第一次约 20 分钟，之后 4 分钟；产物在 out/）
cd desktop/gst-plugins-bad-tyc4a && ./build.sh
# 设备上：两个包必须一起装；Debian 的原版包留一份在设备上，退回去就是 dpkg -i 那两个
apt-get download gstreamer1.0-plugins-bad libgstreamer-plugins-bad1.0-0    # 先留底（放进一个目录）
dpkg -i gstreamer1.0-plugins-bad_1.26.2-3+deb13u4+tyc4a1_arm64.deb libgstreamer-plugins-bad1.0-0_1.26.2-3+deb13u4+tyc4a1_arm64.deb
# Debian 以后更新这个源码包时 apt upgrade 会把它换掉，修复随之消失：重跑 build.sh 再装一遍
```

换过之后的结果：1080p60 的解码从 33 帧/秒到 90 帧/秒，经 playbin 放 1080p60 从卡死到屏幕上 37 帧/秒
（剩下的是 XvImageSink 的 CPU 拷贝，换 Wayland 才能解决）；见 [`reports/video-fix-20261228/`](../reports/video-fix-20261228/README.md)。
Chromium 的网页视频是软解，经 V4L2 硬解试过不行（同一个报告）。

量视频路径：`tools/video/make-test-clips.sh` 生成测试片，`tools/video/playstats.py <文件> 20` 走 playbin 报告帧率、丢帧和 CPU，
`tools/video/chromium-decode-test.sh` 量 Chromium，见 [tools/video/README.md](../tools/video/README.md)。
12-27 的基线在 [`reports/player-20261227/`](../reports/player-20261227/README.md)。

键盘和触摸板在**每次亮屏和开机时**会断 1.5 秒左右：内核每次给内屏面板上电，键盘的 USB Hub 就掉线，半秒后回来。
**还没有修**；试过的绕法（熄屏不断面板电）会让内屏不出图，已撤回。见 [`reports/hub-drop-20261226/`](../reports/hub-drop-20261226/README.md)。

```sh
# 内核（Linux 7.3）和部署包
cd kernel-7.3 && scripts/prepare-tree.sh && scripts/make-config.sh && JOBS=8 scripts/build.sh stage
# U-Boot 2026.07 + TF-A 2.14 的 FIT（写到 eMMC 的 LBA 0x4000，先别写）
cd ../u-boot-mainline && scripts/prepare-tree.sh && JOBS=8 scripts/build.sh
# 桌面适配包
cd ../desktop/tyc4a-tuning && ./build.sh
# 带着协商修复的 GStreamer 包（视频硬解 1080p 不再逐帧拷贝）
cd ../gst-plugins-bad-tyc4a && ./build.sh
# 整个镜像（XFCE）
cd ../.. && ./build-mainline.sh --loader <原厂 loader@0x40.bin> --tarball <rootfs.tar.gz>
```

**在设备上试新内核，只从 TF 卡启动，不要动 eMMC 的默认启动项。** 12-01（6.18）和 12-26（7.3）两次都是把 eMMC 的默认项切过去试的，
新内核下 eMMC 不工作时标记文件和根分区都读不到，守卫数不了，设备就回不来了。**2026-12-29 更正：这条路实测不通。** 插着只放内核文件的卡，设备仍从 eMMC 启动——eMMC 上的 U-Boot 没给 SD 卡槽配引脚，读不到卡。现在没有可用的救援卡，见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)。

```sh
# 构建机上：救援卡镜像，写到 TF 卡上（dd if=... of=/dev/sdX bs=4M conv=fsync）。原以为插进卡槽开机就是 5.10——不生效，见上面
#   --also linux-7.3.7-tyc4a 把 eMMC 上那个 7.3 的启动项也放进卡的菜单（2026-12-29 做了一张这样的）
#   2026-12-29 在板子上试过：不生效。写卡前先转储卡上原有的东西
kernel-7.3/deploy/make-rescue-sd.sh <设备启动分区的副本> [--also <启动项>]

# 设备上，5.10 系统里，卡留在卡槽，在解开部署包的目录里：
./make-test-sd.sh /dev/mmcblk1                        # 救援卡改成试启动卡：还是 5.10 的救援条目，留出放新内核的地方
./install-kernel.sh --boot /dev/mmcblk1p1 --set-default   # 新内核装到卡上并设为卡上的默认项；eMMC 不动
reboot
# 起来了：./install-kernel.sh --confirm；没起来：卡上的守卫第三次启动自动回到救援条目，之后看它写下的日志
mount /dev/mmcblk1p1 /mnt && less /mnt/7P3-boot.log
```

只是设备树不同（内核 Image 不变）时，**不用卡**：把新节点做成设备树覆盖，运行中加进正在跑的设备树，不用再启动一次。
不用再启动一次，不写启动分区。试的那部分重启就回原样；`--install` 会装一个开机服务（设备上 2026-12-30 起已装）。覆盖不能在运行中撤（会让内核 oops）。

```sh
# 构建机上。<设备的设备树.dtb> 是从设备上取的 /sys/firmware/fdt：ssh root@192.168.68.77 'cat /sys/firmware/fdt' > board.dtb
kernel-7.3/scripts/make-vdec-overlay.sh board.dtb          # 编覆盖文件和 dt-apply.ko，并核对；产物在 kernel-7.3/out/vdec-overlay/
kernel-7.3/deploy/vdec-trial.sh --pack board.dtb           # 打成 trial.tar.gz，拷到设备的 /root/
kernel-7.3/scripts/smoke-test-dt-apply.sh                  # 不用设备：QEMU 里试 dt-apply.ko

# 设备上，root：
mkdir /root/tyc4a-vdec-trial && tar -xzf /root/trial.tar.gz -C /root/tyc4a-vdec-trial
/root/tyc4a-vdec-trial/vdec-trial.sh --check      # 只读：内核版本对不对、设备树里符号在不在、现在有什么
/root/tyc4a-vdec-trial/vdec-trial.sh --apply      # 试：加覆盖，再加载新的解码器模块（到下次重启）
/root/tyc4a-vdec-trial/vdec-trial.sh --measure    # v4l2slh265dec 在不在；片子量一下
/root/tyc4a-vdec-trial/vdec-trial.sh --stop       # 只卸解码器模块。覆盖不能在运行中撤（会让内核 oops），靠重启
/root/tyc4a-vdec-trial/vdec-trial.sh --install    # 长期：开机服务，不动引导区和启动分区（设备上已装）
/root/tyc4a-vdec-trial/vdec-trial.sh --remove     # 撤掉 --install，然后重启

kernel-7.3/deploy/make-trial-sd.sh <设备启动分区的副本> <新设备树.dtb>   # 试启动卡：构建机上做，dd 到卡上。12-29 实测这张卡不生效
```

守卫的规则见 [`kernel-7.3/README.md`](../kernel-7.3/README.md)。新内核确认能启动之后，才用 `./install-kernel.sh --set-default`（不带 `--boot`）
把 eMMC 的默认项切过去。

**不要用 kexec 在这块板子上试内核**（`kernel-7.3/deploy/kexec-trial.sh` 留着，开头写了原因）：kexec-tools 默认忽略 `--dtb`；
加了 `-c` 之后给的 dtb 必须自己带上引导程序的修补（内存节点）；而且从 kexec 起来的内核一复位，板子就停在引导阶段，
直到有人断电。2026-12-28 和 12-29 试了三次，都记在 [`reports/kexec-trial-20261228/`](../reports/kexec-trial-20261228/README.md)。

这台 Armbian 的 `/var/log` 在内存里，每天和正常关机时才写进 eMMC。设备被断电后要查“断电前发生了什么”，先看
`/var/log.hdd` 里最后落盘到哪一刻，别指望日志是完整的。

## 救砖

MaskRom 是芯片固化的能力，清空 eMMC 头部之后设备会自动回到 MaskRom，所以**清头不砖**。

| 情况 | 做法 |
| --- | --- |
| 有自研 U-Boot 且插着 SD 卡 | 看 SD 卡上的信标和 ublog 日志，判断引导链走到了哪一步 |
| 设备能启动，只是新内核起不来 | 插救援卡（**12-29 实测：只放内核文件的卡这台机器不读**，见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)） |
| 什么都启动不了 | 进 MaskRom 重刷：路线一的四条命令 |
| 想全部重来 | `rkdeveloptool db <loader>`，然后 `rkdeveloptool wl 0 zero16m.bin`，`reset`。`zero16m.bin` 是一个 16 MiB 的全零文件，自己生成 |

刷写中途断电或拔线不会变砖，重来即可。进 MaskRom 的手法见 [flash-guide.md](flash-guide.md) 第 2 节。

## 无串口调试

这块板子没有引出调试串口。10 月排障时为此做了三件工具，都在自研 U-Boot 里：

| 工具 | 原理 |
| --- | --- |
| 信标 | U-Boot 的启动命令每走到一个阶段，就往 SD 卡的一个裸扇区写一个魔数。读卡就知道它死在哪一步 |
| ublog | 把 U-Boot 控制台的记录缓冲整段写到 SD 卡的裸扇区，能看到死前最后一屏 |
| sdlog | 内核侧的对应物，把控制台输出写进块设备的裸扇区窗口（[`kernel-5.10/`](../kernel-5.10/README.md)） |

要拿到真正的串口，用 ser 变体的设备树：SD 卡槽的 DAT0、DAT1 焊盘就是 UART2 的发送和接收脚。
插上转串口小板就有 1500000 波特的全双工控制台，代价是 SD 卡槽不能再用。
1500000 波特下长输出会丢码，命令尽量短。

## 安全

- 默认口令 `tyc4a123` 是公开的，刷完就改。
- [`armbian/initramfs/init`](../armbian/initramfs/init) 会往 root 的 `authorized_keys` 里注入一个公钥。
  仓库里这个变量是空的；要免密登录就填自己的公钥，不要留别人的。
- `armbian/overlay/etc/systemd/network/01-wired.network` 是按一块特定网卡写的静态地址，换环境要改。
