# tyc4a-uboot — TYC4A（RK3566 天翼云笔记本）U-Boot

> 收录说明：本文从原私有仓库 `tyc4a-uboot` 的 README 收录并改写了开头与编译一节。本目录的文件取自该仓库 2026-11-20 的工作区，其中 `include/configs/nanopi5.h` 的启动顺序改动（USB → TF 卡 → eMMC）在那边还没有提交，GitHub 上的仓库里没有。

> 基于 **FriendlyElec uboot-rockchip v2017.09**（nanopi5 分支）的板级移植。
> 本目录只放相对 FriendlyElec 上游新增或修改的文件，路径与源码树一致；上游整树不在本仓库。配套内容：`dts-5.10-bsp/`、`kernel-5.10/`（内核）/ `armbian/`（文件系统）/ `docs/flash-guide.md`（刷机教程）/ `docs/PORTING-HISTORY.md`（全排障史）。引导 loader 与 FIT 的来源见 [BOOT-ASSETS.md](BOOT-ASSETS.md)。
> **整体设计文档：[UBOOT-DESIGN.md](../docs/UBOOT-DESIGN.md)**（引导链、启动顺序、信标/ublog、ser 变体、FIT 组装、ADR）。

## 为什么是 FE 血统

BootROM 只接受 universal 原厂 loader 头；FIT 段（U-Boot 本体）由我们编译。
FE v2017.09 是唯一同时具备：可用的 rk356x DDR 初始化链、HDMI vidconsole、
boot_fit→distro_bootcmd（extlinux）路径的树，且 gcc15 原生编译可过。

## 本树相对上游的改动

| 文件 | 内容 |
|---|---|
| `arch/arm/dts/rk3566-tyc4a.dts` | 板级 dts：eDP 面板 148.5MHz 时序 + pwm4 背光 + HDMI + USB + SD |
| `arch/arm/dts/rk3566-tyc4a-ser.dts` | 调试变体：UART2 复用 SD 卡槽 DAT0/DAT1（无串口设备的救命通道） |
| `configs/tyc4a_defconfig` | 板配置：关 CONFIG_USING_KERNEL_DTB（全量 dtb 生效）、bootdelay=3、USB 键盘、vidconsole |
| `configs/tyc4aser_defconfig` | ser 变体配置 |
| `cmd/ublog.c` | **ublog 命令**：把 CONFIG_CONSOLE_RECORD 环形缓冲的 U-Boot 控制台日志写到 SD 裸扇区（'ULOG' 魔数格式）——无串口时代 U-Boot 死前最后一屏 |
| `include/configs/nanopi5.h`（改） | **启动顺序 USB → TF → eMMC**（ylboot 式逐介质回退）：覆盖 `BOOT_TARGET_DEVICES` 为 `usb0 mmc1 mmc0`；bootcmd 逐介质完整尝试（USB distro 扫描 → TF/eMMC 各自 rockchain+distro）后才轮到下一个。bootcmd 信标：SD LBA 0x5800 'TYC4' / 0x5802 'USBC' / 0x5803 'TFSD' / 0x5804 'EMMC' / 0x5801 'RSDI'（注意 hush 十六进制解析陷阱） |

## 编译

先取得 FriendlyElec `uboot-rockchip` v2017.09（nanopi5 分支）的源码树，再把本目录的文件按相同路径放进去（`cmd/Makefile`、`cmd/booti.c`、`include/configs/nanopi5.h` 是在 upstream 文件上改的，直接覆盖即可）：

```bash
# 依赖: gcc, bison, flex, libssl-dev, python3-dev, swig
export CROSS_COMPILE=                 # RK3588/同架构本机原生编译；交叉编译填 aarch64-none-linux-gnu-
make tyc4a_defconfig                  # 或 tyc4aser_defconfig
make -j$(nproc)
# 产物: u-boot-dtb.bin / spl/u-boot-spl.bin（打进 FIT 用 uboot-dtb.bin）
```

## FIT 组装（见 fit-assembly/）

`.its` 骨架关键点（血泪结论）：
1. config 的 **compatible 必须用原厂指纹**（`sunniwell,z96a-rk3568-laptop-v2` 系），SPL 按 compatible 挑配置，写 evb 的会被拒
2. **必须用本机 mkimage 紧密打包**（`-E -p 0x1000`）；别家用 binman 0x800 对齐填充的布局会被拒
3. 段地址：uboot@0x00a00000、atf1@0x40000 atf2@0xfdcc1000 atf3@0x6b000 … optee@0x08400000（原厂结构，fdtdump 解码所得）

```bash
mkimage -E -p 0x1000 -f tyc4a-uni.its tyc4a-uni.itb
```

## 镜像最终布局

```
0x40    universal MiniLoader（原厂头，BootROM 唯一接受）
0x4000  本树编译的 FIT
16MiB+  GPT / FAT32(extlinux) / ext4 —— 见 tyc4a-rootfs 的 build-sd.sh
```

License: GPL-2.0+（随上游 U-Boot）
