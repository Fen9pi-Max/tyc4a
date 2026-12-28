# TYC4A（天翼云笔记本 / RK3566）Linux 移植

[English version](README.en.md)

本仓库保存 TYC4A 云笔电的 Linux 板级移植成果：三套内核（Rockchip 5.10.160 BSP、Linux 6.18、
Linux 7.3 主线）的板级设备树与代码、两套 U-Boot 的板级文件、根文件系统定制层，以及排障记录。
硬件事实以设备自带 Android 固件里的 dtb 为准，按内核分别维护。正在进行的方向是 7.3 主线这一条。

- 怎么用这个仓库：[docs/USAGE.md](docs/USAGE.md)
- 现在做到哪一步：[docs/STATUS.md](docs/STATUS.md)
- 完整的排障史：[docs/PORTING-HISTORY.md](docs/PORTING-HISTORY.md)
- 这个仓库是怎么整理出来的：[docs/CURATION.md](docs/CURATION.md)
- 对标 Z96A 的全面适配（主线 7.3 内核、U-Boot 2026.07、桌面）：[docs/ADAPTATION.md](docs/ADAPTATION.md)

## 目录

| 目录 | 内容 |
| --- | --- |
| `dts-5.10-bsp/` | Rockchip 5.10.160 BSP 内核的板级设备树。设备上在跑的这一套 |
| `dts-6.18-linux/` | Linux 6.18 的板级设备树，四个变体 |
| `kernel-5.10/` | 5.10 内核里的板级代码：`sdlog` 驱动、dwc3 修复、内核配置 |
| `kernel-6.18/` | 6.18 的全部移植：基线补丁、11 个移植补丁、配置、构建和部署脚本、诊断 initramfs |
| `dts-7.3-linux/` | Linux 7.3 的板级设备树，四个变体和超频覆盖层 |
| `kernel-7.3/` | 7.3 主线内核的移植：十一个补丁（后五个是上游的 H.265 解码器驱动，编出来了、没有上机）、两层配置、构建脚本。对标 Z96A 的主线方向 |
| `u-boot-mainline/` | 主线 U-Boot 2026.07 和 TF-A 2.14，装进 TYC4A FIT 的补丁、构建脚本、写入脚本 |
| `u-boot/` | FriendlyElec v2017.09 上的板级移植：两份设备树、两个 defconfig、`ublog` 命令、FIT 骨架 |
| `armbian/` | 根文件系统定制层、自诊断 initramfs、镜像装配脚本 |
| `desktop/` | XFCE 桌面包的源码；`desktop/tyc4a-tuning/` 是对标 Z96A 的桌面适配包（温度守卫、性能、合盖息屏、亮度键、adb、时区、声音）；`desktop/gst-plugins-bad-tyc4a/` 重编 Debian 的 GStreamer 包，带上 1080p 硬解不逐帧拷贝的修复 |
| `tools/` | 串口网页终端（`serialweb/`）、键盘那个 USB Hub 的只读记录器（`hub-monitor/`）、视频路径的测试片和测量脚本（`video/`） |
| `vpu/` | RKVDEC 硬件视频解码的 GStreamer 插件（只适用于 5.10） |
| `scripts/ch9329-hid/` | CH9329 串口转键鼠线的测试脚本 |
| `build-desktop.sh` | 一条命令从源码构建带 KDE Plasma 6 桌面的镜像（5.10 内核） |
| `build-mainline.sh` | 一条命令构建主线系统的 XFCE 镜像：Linux 7.3、U-Boot 2026.07、桌面适配包 |
| `docs/` | 使用说明、当前进展、移植全记录、刷机教程、U-Boot 设计文档 |
| `reports/` | 带日期的排障记录和从设备上取的快照 |

## 板级硬件

| 项 | 配置 |
| --- | --- |
| 型号 | TYC4A，中国电信天翼云笔记本，Sunniwell 代工 |
| SoC | Rockchip RK3566，四核 Cortex-A55，Mali-G52 |
| 内存 | 4 GB DDR3L |
| 存储 | 29.1 GB eMMC（AK411G），HS200 |
| 屏幕 | 14 英寸 1920×1080 eDP |
| 无线 | Realtek RTL8822CS，802.11ac 加蓝牙 4.2（SDIO 加 UART） |
| PMIC | RK809，含音频编解码 |
| 充电 | SouthChip SC8886（TI BQ25700 的兼容件）加 CW2015 电量计 |
| Type-C | Hynetek HUSB311（Richtek RT1711H 的兼容件），充电、OTG、U 盘 gadget 三合一 |
| 其它 | HDMI 输出、USB 2.0 和 3.0 主机口各一个、720P UVC 摄像头、USB 键盘和触摸板、盖板霍尔开关、三色充电指示灯 |
| 没有的 | 以太网口、引出来的调试串口 |

调试串口可以从 SD 卡槽的焊盘引出来（UART2 的 M1 引脚组），代价是 SD 卡槽不能再用。

## 当前状态

| 内核 | 状态 |
| --- | --- |
| 5.10.160 BSP | 日常可用。2026-10-20 的全硬件终审里外设基本都通，设备上现在跑的就是它 |
| Linux 6.18 | 移植代码完成，离线检查通过。**2026-12-01 第一次上机启动失败，原因没有定位** |
| 从源码构建带桌面的镜像 | 可以，一条命令。2026-12-20 在构建机上构建成功并核对了镜像内容；没有在设备上验证启动 |

逐项的状态、证据和下一步见 [docs/STATUS.md](docs/STATUS.md)。

## 启动链和存储布局

```text
BootROM → 0x40 扇区   MiniLoader（厂商的二进制，DDR 初始化）
        → 0x4000 扇区 FIT（U-Boot + ATF）
        → 16 MiB 起   GPT
                        p1  FAT32 "TYC4ABOOT"  extlinux 菜单、内核、设备树
                        p2  ext4  "armbian_root"
                        p3  可选：不做文件系统的裸扇区窗口，留给 sdlog
```

p3 是 `armbian/build/build-sd.sh` 在镜像末尾留出来的，给 5.10 上的 `sdlog` 当崩溃日志的落点。
设备上现装的系统（2026-11-28 的快照）没有这个分区，它的启动参数还把 `sdlog` 指向 SD 卡。

设备上用的是原厂固件自带的 loader 和 U-Boot。BootROM 只接受原厂那种 universal 头的 MiniLoader，
自研的 idbloader 会被拒；仓库里自研的 U-Boot 是排障期间的替代品。这些二进制不随仓库分发，
来源和提取方法见 [`u-boot/BOOT-ASSETS.md`](u-boot/BOOT-ASSETS.md)。

## 上手

- 想把机器用起来：用 `./build-desktop.sh` 从源码构建一个带桌面的镜像，再按 [docs/flash-guide.md](docs/flash-guide.md) 刷进去。
  镜像不随仓库分发；你只需要提供设备出厂自带的那一套引导链。
- 想继续做移植：先读 [docs/STATUS.md](docs/STATUS.md)。正在进行的对标 Z96A 的适配见
  [docs/ADAPTATION.md](docs/ADAPTATION.md)，代码在 [`kernel-7.3/`](kernel-7.3/README.md)、
  [`u-boot-mainline/`](u-boot-mainline/README.md)、[`desktop/tyc4a-tuning/`](desktop/tyc4a-tuning/README.md)，
  这三样都还没有上机。6.18 那条线按 [`kernel-6.18/README.md`](kernel-6.18/README.md)
  准备救援卡。6.18 那条线现在还起不来，不要在没有救援卡的情况下往设备上装。

## 不在本仓库里的

内核和 U-Boot 的整棵源码树、构建产物、基础镜像、厂商的二进制，以及几份含内部信息的运维文档。
完整清单和原因见 [docs/CURATION.md](docs/CURATION.md)。

两个内核的源码树都能用各自的 `scripts/prepare-tree.sh` 从公开的源码精确重建，
结果与开发时的树逐文件一致。

## 许可证

本仓库整体按 **GPL-2.0** 使用，许可证全文见 [LICENSE](LICENSE)。各文件自带的声明优先于这一句：

| 文件里的声明 | 出现在 |
| --- | --- |
| `GPL-2.0-only`、`GPL-2.0` | 从 Rockchip 5.10 BSP 搬来的驱动（在 `kernel-6.18/patches/` 里）、`kernel-5.10/` 的文件、Armbian 补丁集里的部分文件 |
| `GPL-2.0-or-later`、`GPL-2.0+` | `u-boot/` 里的板级文件 |
| `GPL-2.0+ OR MIT` | 两个目录下的设备树 |
| `LGPL-2.0-or-later` | `vpu/gstmpp-noenc.c` |

没有写声明的文件（构建、部署、诊断脚本，文档，排障记录）按 GPL-2.0-or-later 发布。

`kernel-6.18/baseline/` 是 Armbian 的补丁集，`u-boot/cmd/Makefile`、`u-boot/cmd/booti.c`、
`u-boot/include/configs/nanopi5.h`、`vpu/gstmpp-noenc.c` 来自上游并带有修改。
这些文件的版权归各自的原作者。
