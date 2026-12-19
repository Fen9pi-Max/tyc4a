# CURATION：这个仓库是怎么整理出来的

记录时间 2026-12-19，2026-12-20 更新；作者 ZCode（GLM），执行端 user。

本仓库把原来分散在几个私有仓库和本地目录里的 TYC4A 相关内容收成一处，目录结构参照
`rk3588_livedeck_really`。这份说明记录每一块的来源和处理方式。

## 一处需要知道的事实

旧文档里把 `tyc4a-kernel`、`tyc4a-uboot`、`tyc4a-rootfs` 标成"公开"。2026-12-19 核对，
GitHub 上这些仓库都不是公开的（作者的 19 个公开仓库里没有任何 `tyc4a-*`）。
所以这个仓库是这些内容第一次公开。凡是带"收录说明"的文档都来自当时未公开的仓库。

## 来源对照

### 新写的

| 文件 | 说明 |
| --- | --- |
| `README.md`、`README.en.md` | 总览 |
| [`USAGE.md`](USAGE.md) | 使用说明。流程取自各脚本的头注释和原 README；5.10 的构建步骤是按记录整理的，没有一份验证过的脚本可抄 |
| [`STATUS.md`](STATUS.md) | 当前实际进展，每条标了证据等级 |
| `dts-5.10-bsp/FIXES.md`、`dts-6.18-linux/FIXES.md` | 内容取自设备树文件本身、[`PORTING-HISTORY.md`](PORTING-HISTORY.md) 和 `kernel-6.18/README.md` |
| `kernel-5.10/README.md`、`kernel-6.18/baseline/README.md`、`reports/README.md` | 说明 |
| `kernel-6.18/scripts/prepare-tree.sh` | 重建内核源码树的脚本。2026-12-19 实际跑过，结果与原树哈希一致 |

### 原样收录

| 本仓库位置 | 来源 | 备注 |
| --- | --- | --- |
| `dts-5.10-bsp/` | 本地 5.10 内核树的 `arch/arm64/boot/dts/rockchip/` | 定稿两份、它们的 dtb，实验变体在 `history/`。设备上的 dtb 与这里的 `rk3566-tyc4a-ser.dtb` 校验值相同 |
| `kernel-5.10/` 的源码和配置 | 本地 5.10 内核树 | `sdlog.c`、`gadget.c`、`.config` |
| `kernel-5.10/patches/0001-tyc4a-board-port.patch` | 导出 | 公开的 unifreq 基线（`6c6e1238`）到本地内核树之间的差异，见下 |
| `kernel-5.10/scripts/`、`armbian/build/extract-rootfs.sh`、`build-desktop.sh` | 新写 | 重建、构建和一键出镜像的脚本 |
| `dts-6.18-linux/*.dts` | `tyc4a-kernel-6x/linux` 仓库提交 `24945a9` | `shared-files.patch` 是从同一棵树导出的 diff |
| `kernel-6.18/patches/` | 同上，`25bd396..24945a9` 的 11 个提交 | `git format-patch` 导出，作者信息保持原样（`tyc4a-kernel-6x <tyc4a@localhost>`） |
| `kernel-6.18/baseline/` | 同上，`8823f98..25bd396` 的 diff | |
| `kernel-6.18/configs/`、`scripts/`、`deploy/` | 本地目录 `tyc4a-kernel-6x/` | |
| `armbian/build/extract-rootfs.sh`、`build-desktop.sh`、`kernel-5.10/scripts/` | 新写 | 提取基础 rootfs、一键出桌面镜像、重建并构建 5.10 内核。2026-12-20 在构建机上完整跑过一遍，结果见 [STATUS.md](STATUS.md) |
| `u-boot/` 里的源码 | `tyc4a-uboot` 仓库 2026-11-20 的工作区 | `include/configs/nanopi5.h` 的启动顺序改动在那边没有提交 |
| `armbian/overlay/`、`initramfs/`、`build/` | `tyc4a-rootfs` 仓库提交 `6e108a4` | `initramfs/init` 和 `build-desktop-img.sh` 各有一处改动，见下 |
| `desktop/` | `tyc4a-desktop` 仓库提交 `e4a277e` | |
| `vpu/` | `tyc4a-rootfs` 仓库 | |
| `scripts/ch9329-hid/*.py` | 本地目录 `hid_test/` | |
| `docs/PORTING-HISTORY.md` | `tyc4a-porting` 仓库的 README（未公开） | 改了 3 处引用：两个指向附录的链接、一处"本仓库，私有" |
| `docs/TYC4A.zh-CN.md` | `tyc4a-porting` 仓库（未公开） | 改了 5 处：指向 GitHub 上私有仓库的链接换成本仓库目录 |
| `docs/flash-guide.md` | `tyc4a-rootfs/docs/` | 改了 3 处引用 |
| `docs/UBOOT-DESIGN.md` | `tyc4a-uboot` 的 `DESIGN.md`（在那边未提交） | |
| `kernel-6.18/README.md` | `tyc4a-kernel-6x/README.md` | 改了指向其它文档的链接、源码树的来源、目录一节、末尾的网络说明 |
| `u-boot/README.md`、`u-boot/BOOT-ASSETS.md` | `tyc4a-uboot` 的 README、`tyc4a-porting` 的 `boot-assets/README.md` | 改写了开头和编译一节；BOOT-ASSETS 是重写的 |
| `armbian/README.md`、`scripts/ch9329-hid/README.md`、`desktop/README.md`、`vpu/README.md` | 各原仓库的 README | armbian 的是改写；其余只加了收录说明、修了链接 |
| `reports/` 下的记录 | `tyc4a-porting/appendix/`、本地目录下几份 md、`tyc4a-kernel-6x/ondevice/` | 除下面注明的一处外原样。dwc3 的故障报告在本仓库里改名为 `fault-report.md` |

## 改动过的内容

### 功能性的改动，两处

**`armbian/build/build-desktop-img.sh`**。原稿假设内核的版本串不带加号而模块目录带加号，
在两者之间建一个软链。内核和模块出自同一次构建时目录名本来就相同，那一行 `ln` 会对着一个
已经存在的目录执行并失败。改成了只在需要时才建软链。

`armbian/initramfs/init` 原稿写死了项目作者的 SSH 公钥，每次启动都注入 root 的
`authorized_keys`。公开仓库里把那个变量改成留空，并加了判断：不填公钥就不注入。
initramfs 这处改动只在主机上做过语法检查，没有在设备上跑过。

### 去掉的信息

| 位置 | 去掉了什么 | 换成了什么 |
| --- | --- | --- |
| `kernel-6.18/README.md` 末尾 | 中转服务器的域名和端口、构建机的两个地址 | 一段中性的说明，讲脚本里哪些地址要按环境改 |
| `reports/kvm-msd-20261027/README.md` | 两处指向内部 GitLab wiki 页面的链接（只有路径，没有主机名） | 纯文字，并注明该页面没有收录 |

### 保留的信息

下面这些在文档里保留了，公开前请自己判断是否合适：

- 局域网地址（`192.168.68.x` 和 `192.168.1.x` 两个网段）和几台机器的主机名。
- 默认口令 `tyc4a123`。它是构建脚本的默认值，文档里已经提示修改。
- 排障记录里的设备和构建机地址。

### 敏感信息扫描

2026-12-19 对仓库里的全部文本文件做过扫描，2026-12-20 加入构建脚本和补丁后又扫了一遍，
找令牌、私钥、带凭据的 URL、口令字段。
没有发现令牌或私钥。命中口令类字段的只有默认口令 `tyc4a123` 和一个 WiFi 凭据模板里的占位符。

## 5.10 内核补丁是怎么导出的

本地那棵 5.10 构建树没有 git 历史。整理时在工作目录里找到了 `kernel-main.tar.gz`，它是内核仓库
`tyc4a-kernel` 在提交 `d467b44b` 时的源码快照。把这棵快照和本地构建树逐文件比对，只有 5 个文件
不同，而这 5 个文件都已经在仓库里。

快照是私有仓库的内容，不能当公开的基线。它的起点是公开的 unifreq 内核树，所以直接拿公开基线来比：
unifreq `main` 分支的 `6c6e1238`（5.10.160）到"快照加那 5 个文件"之间，修改了 11 个文件、
新增了 10 个文件，没有删除任何文件。这份差异导出为 `kernel-5.10/patches/0001-tyc4a-board-port.patch`，
`.config` 不在补丁里，单独放在 `kernel-5.10/config-5.10.160-bsp`。

验证：把补丁打到一份干净的公开基线上，与"快照加 5 个文件"逐文件比对，83937 个文件内容全部一致。

两点保留：

- 基线的版本是靠比对确定的，没有当时的记录佐证。unifreq 仓库的历史已经被压成单个提交，
  当年 `git describe` 给出的 `5.10.160-g13dab87d7491` 里那个提交在公开仓库里找不到。
- 修改的 11 个文件里有 3 个没有留下当时的说明：`include/linux/ieee80211.h`、
  `drivers/net/caif/caif_virtio.c`、`scripts/gcc-wrapper.py`。文档里只描述了它们改了什么。

## 没有收进来的

| 内容 | 在哪 | 原因 |
| --- | --- | --- |
| MiniLoader、生产引导链、历史 FIT 等二进制 | `tyc4a-porting/boot-assets/` | 厂商衍生的二进制，不能再分发。来源和提取方法写进了 [`u-boot/BOOT-ASSETS.md`](../u-boot/BOOT-ASSETS.md) |
| 组装好的 FIT 和 ATF 段 | `tyc4a-uboot/fit-assembly/` | 同上 |
| FRP 远程访问、VPN、One-KVM 远程操作三份运维文档 | 本地目录 | 含内部服务器的域名、端口、公网地址和账号名 |
| One-KVM fork 里约 1200 行未提交的改动 | 本地目录 `One-KVM/` | 属于另一个项目，不是板级移植 |
| WCH 的 CH9329 数据手册 | `hid_test/docs/` | 第三方版权文档 |
| 5.10 和 6.18 的内核源码树、U-Boot 整树 | 本地目录 | 体积大，且绝大部分不是本项目的代码。两个内核都能用各自的 `scripts/prepare-tree.sh` 精确重建 |
| Armbian 镜像、rootfs tarball、构建产物 | 本地目录 | 产物和第三方镜像 |
| 字体和输入法的压缩包 | `desktop-assets/` | 第三方 |
| Z96A 移植的源码副本、Armbian 的内核配置 | `tyc4a-kernel-6x/ref/` | 第三方代码 |
| 从板上拷来的 initramfs 和内核配置 | `tyc4a-kernel-6x/ondevice/` 的两个压缩文件 | 二进制。其余文本快照和 dtb 收在 `reports/device-snapshot-5.10-20261128/` |
| 给同门机型 Z96A 刷机用的工具 | 本地目录 `z96a-flash/` | 另一块板子 |

## 许可证

`LICENSE` 是 Debian 和 Ubuntu 系统自带的 GPL-2.0 标准文本（`/usr/share/common-licenses/GPL-2`），
一个字没有改。

README「许可证」一节里，各文件自带的声明是按文件实际内容核对的。其中"没有写声明的文件按
GPL-2.0-or-later 发布"这一句是整理时定的默认值，不是仓库所有者此前明确定过的：原来的几个
仓库里只有 U-Boot 和桌面包的 README 写过一句 `GPL-2.0+`。发布前请确认这一句是否合意。

## 收录时发现的几处不一致

照原样保留，没有改：

- `desktop/build.sh` 打出来的文件名还是 `1.0.5`，而仓库里的包是 `2.0.1`。
- `desktop/pkg/` 下有一个重复的 `DEBIAN/DEBIAN/` 目录。
- 10 月的文档把自研的 FIT 写成最终的引导链。核对 2026-11-28 的设备快照：eMMC 上的 FIT 与
  原厂引导链备份 `production-fit-0x4000.itb` 逐字节相同，设备一直由原厂的 U-Boot 引导。
  自研的那套没有在引导链里。区别写在 [STATUS.md](STATUS.md)。
- `kernel-5.10/drivers/char/sdlog.c` 的文件头提到一个主机侧解析脚本 `tools/sdlog-dump.sh`，
  本机上找不到这个脚本。
