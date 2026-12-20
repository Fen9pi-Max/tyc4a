# armbian：根文件系统定制层与镜像装配

记录时间 2026-12-19；作者 ZCode（GLM），执行端 user。改写自原私有仓库 `tyc4a-rootfs` 的 README。

这是跑在 TYC4A 上的 Armbian 26.8.3（Trixie）系统的定制层：覆盖到根分区的配置、
initramfs 和镜像装配脚本。

## 目录结构

```text
overlay/                      直接覆盖到根分区的定制文件
  usr/local/bin/              charge-led.sh / typec-sink-ensure.sh / usbdisk-gadget.sh
  etc/systemd/system/         charge-led / typec-rebind / usbdisk-gadget / usb-vbus-fix 四个服务
  etc/systemd/network/        01-wired.network（有线）、20-wlan.network.disabled（WiFi，改名启用）
  etc/wpa_supplicant/         WiFi 凭据模板
  etc/modules-load.d/         bluetooth.conf → hci_uart
  etc/dnsmasq.d/              本地 DNS 缓存
  etc/profile.d/              WebKit 的 GPU 合成参数
initramfs/init                自诊断 init（v4）
build/build-sd.sh             可刷镜像的装配
build/build-desktop-img.sh    在 build-sd.sh 的基础上装 KDE Plasma 6（X11）
build/extract-rootfs.sh       从 Armbian Rock 5B 镜像里把根分区打包成 tar.gz
build/build-mainline-img.sh   主线系统的镜像：Linux 7.3 + XFCE + 桌面适配包，两个分区（入口是仓库根目录的 build-mainline.sh）
```

把这几步串起来、连内核一起从源码构建的入口是仓库根目录的
[`build-desktop.sh`](../build-desktop.sh)，用法见 [docs/USAGE.md](../docs/USAGE.md) 的"路线二"。

## 根文件系统来源

基础 rootfs 取自 Armbian 26.8.3 Trixie minimal 的 Rock 5B 镜像：挂载镜像后把根分区
提取成 tar.gz，约 545 MB，`build/extract-rootfs.sh` 做的就是这件事。选它是因为同为 aarch64
加 Rockchip 家族，内核模块目录重建之后没有残留的依赖。镜像和 tar.gz 都不随本仓库分发，
而且 26.8.3 这个版本已经不在 Armbian 的下载位置上；更新的版本没有验证过。

## 装配一个可刷镜像

```sh
build/build-sd.sh <out.img> <size-mib> <loader.bin> <fit.itb> <Image> <dtb> <rootfs-tarball> [modules-dir]
```

`loader.bin` 和 `fit.itb` 是引导链的二进制，来源见 [`u-boot/BOOT-ASSETS.md`](../u-boot/BOOT-ASSETS.md)。
脚本做的事：

```text
0x40    扇区  loader
0x4000  扇区  FIT
16 MiB 起     GPT
  p1  FAT32 "TYC4ABOOT" 512 MiB   extlinux.conf + Image + dtb
  p2  ext4  "armbian_root"       根文件系统（tarball 解开，模块装进 /lib/modules）
  p3  无文件系统 "sdlog_window"   256 MiB 裸扇区窗口，留给 sdlog（见 kernel-5.10/）
```

p3 不做文件系统：sdlog 往那里写裸扇区，崩溃现场能活下来，文件系统也不会被写坏。
启动参数里的 `sdlog.lbase` 是按镜像大小算出来的，和 p3 的起始扇区严格一致。

`build-sd.sh` 只装基础系统。overlay、用户和桌面是后面的步骤：

- 手工装配时把 `overlay/` 覆盖到 p2，再处理下面"装配流程里出过事故的几件事"。
- `build-desktop-img.sh` 会自动做完这些并装上 KDE Plasma 6。它比 `build-sd.sh` 多一个参数
  `<assets-dir>`，里面要有 `rime-ice.tar.gz` 和 `maple-nf-cn.zip`（输入法和字体，各自的主页去取）。
  只能在 arm64 主机上跑（原生 chroot）。

## 装配流程里出过事故的几件事

1. p2 实际的文件系统 UUID 要写进 `/etc/fstab`。tarball 自带的是旧值，不改会挂载超时进 emergency。
2. `/lib/modules` 的目录名必须等于内核的 release（`uname -r`）。重编内核时如果版本后缀漂移，
   WiFi 会静默失效。
3. `initramfs/init` 是自己写的 v4，不依赖 busybox 的 `blkid`：靠"挂载试测 + 检查 `/sbin/init`"
   找根分区，外加每 15 秒重绑一次 eMMC 控制器的自愈循环。

## 运行中的系统定制速查

| 功能 | 机制 |
| --- | --- |
| 三色充电灯 | `charge-led.service` 直读 SC8886 寄存器（绿=充电中、白=已充满、红=低电），并在适配器重插后补写充电电流 |
| Type-C | `typec-rebind.service` 开机确保落在 sink 角色 |
| U 盘 gadget | `usbdisk-gadget.service`，configfs Mass Storage，后端是 `/root/usbdisk.img` |
| USB 供电 | `usb-vbus-fix.service`，给老 dtb 兜底拉高 VBUS 使能脚 |
| 蓝牙 | `hci_uart` 开机自动加载 |
| 网络 | `01-wired.network` 是按一块 USB 网卡的 MAC 写的静态地址 `192.168.1.180`，换环境要改 |
| DNS | dnsmasq 本地缓存，上游是两个公共 DNS |

## 安全提示

- 镜像构建脚本和这里的一些文档里出现的默认口令 `tyc4a123`（root，以及 KDE 镜像里的桌面用户）
  是公开的已知值。刷完第一次登录就改掉。
- WiFi 凭据模板 `overlay/etc/wpa_supplicant/wpa_supplicant-wlan0.conf.example` 里是占位符，
  复制一份去掉 `.example` 再填。

## 公开仓库里的两处代码改动

原稿的 `initramfs/init` 写死了项目作者的 SSH 公钥，每次启动都把它注入 root 的
`authorized_keys`。公开仓库里把那个变量改成留空，并加了判断：不填公钥就不注入。
想要免密登录，把脚本里的 `PUBKEY` 换成你自己的公钥。

另一处在 `build/build-desktop-img.sh`。原稿在内核的版本串和模块目录名之间建一个软链，
内核和模块出自同一次构建时那一行会失败；改成了只在需要时才建。

## 已知事项

- SC8886 的输入限流寄存器（`0x3F`）写保护。接弱电源（电脑的 USB 口）时链路会周期性重连，
  PD 充电器没有这个问题。
- CW2015 电量计已经注入原厂的 64 字节电池曲线（在设备树里），百分比可信。
