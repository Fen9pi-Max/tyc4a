# kernel-5.10：Rockchip 5.10.160 内核的板级移植

记录时间 2026-12-20，2026-12-26 更正；作者 ZCode（GLM），执行端 user。

设备上跑的内核出自这一套源码树，但和这里编出来的不是同一个内核，差别在配置，见下面"和设备的差别"。
它可以从公开的源码完整重建：公开的 unifreq
内核树，加上本目录的一个补丁和一份配置。引导加载器和 FIT 不在这里，见 [`u-boot/BOOT-ASSETS.md`](../u-boot/BOOT-ASSETS.md)。

## 从源码重建

```sh
scripts/prepare-tree.sh     # 生成 linux/
JOBS=3 scripts/build.sh stage
```

`prepare-tree.sh` 从公开基线重建内核源码树，两层各留一个 git 提交：

| 层 | 内容 |
| --- | --- |
| 基线 | unifreq `linux-5.10.y-rk35xx`，提交 `6c6e1238ebb1f17a0daebc5d4f16ba4cae7ef5e4`，版本 5.10.160 |
| 移植 | `patches/0001-tyc4a-board-port.patch`，21 个文件 |

脚本不下载任何东西。把基线的源码包放到 `src/` 下，或者把路径作为参数交给它：

```text
https://github.com/unifreq/linux-5.10.y-rk35xx/archive/6c6e1238ebb1f17a0daebc5d4f16ba4cae7ef5e4.tar.gz
SHA256: 08a1bade346c89c85b8768d0af1365c3c6e38243b3c64aa77ac624ab2854510c
```

`build.sh` 是原生 arm64 构建，产物收在 `out/5.10.160/`：内核 `Image-5.10.160`、两份 dtb、
去掉调试信息的模块。默认编三份并行；这台内核开着调试信息，每个编译进程都很大。

## 复现验证

2026-12-19 做的验证。

- 把补丁打到一份干净的基线上，得到的源码树和设备上这棵内核树逐文件比对，83937 个文件内容全部一致。
  比对的另一方是内核仓库 `tyc4a-kernel` 在提交 `d467b44b` 的快照，再加上之后改过的
  `.config`、两份设备树、`sdlog.c` 和 `gadget.c`。
- 2026-12-20 用这两个脚本从基线出发实际构建了一遍：4 个编译进程并行，约 21 分钟，产出内核和 882 个模块。
  新编出的 `rk3566-tyc4a-ser.dtb` 与设备上正在用的那份校验值相同；内核的大小与设备上那份一样。
  内核里有构建时间，两次构建不会逐字节相同。

## 和设备的差别（2026-12-26 复查）

上面"dtb 与设备上正在用的那份校验值相同"这句，对启动分区里实际在用的那份不成立。复查的结果：

| | 设备上在跑的 | 这里编出来的 |
| --- | --- | --- |
| 内核 | `5.10.160+`，10 月 20 日编的排障内核，30861824 字节，sha256 `7e578819…` | `Image-5.10.160`，30865920 字节，sha256 `6e0e65ec…` |
| 配置 | **没有** `CONFIG_DRM_PANFROST`（连带没有 `DRM_GEM_SHMEM_HELPER`、`DRM_SCHED`），也没有 `USB_MASS_STORAGE`；多一个 `BPFILTER_UMH=m` | 有 `CONFIG_DRM_PANFROST=y` 和 `USB_MASS_STORAGE=m`，没有 `BPFILTER_UMH`。两份配置其余的差别是编译器探测出来的那几十行 |
| 默认项用的 dtb | `rk3566-tyc4a-ser.dtb`，10 月 20 日，175495 字节，sha256 `5b090679…` | `out/5.10.160/dtb/` 和 [`dts-5.10-bsp/`](../dts-5.10-bsp/) 里是同一份，175291 字节，sha256 `66e33031…` |

两份 dtb 反编译后比，差别在 OTG 控制器：设备上那份是 `dr_mode = "otg"` 加 `usb-role-switch`，
仓库现行的 ser 变体是 `peripheral`（给 KVM 用的，见 [`dts-5.10-bsp/FIXES.md`](../dts-5.10-bsp/FIXES.md)）。
设备上那份对应的源码版本是哪一个，没有查清。

后果：设备上的 GPU 现在是关着的。原厂驱动 `MALI_BIFROST` 探测时匹配不上按 panfrost 写的设备树，
日志里是 `IRQ JOB not found`、`Register map failed error = -5`。用这里编的内核，GPU 能起来
（10 月用带 panfrost 的内核实测过 OpenGL 3.1）。往设备上试的时候 **dtb 沿用设备上那份，只换内核**。
见 [`docs/ADAPTATION.md`](../docs/ADAPTATION.md) 2.7 和 4.6。

## 补丁里有什么

| 文件 | 改动 |
| --- | --- |
| `arch/arm64/boot/dts/rockchip/rk3566-tyc4a*.dts`（新增 9 个） | 板级设备树：定稿两份和排障期的实验变体。逐项说明见 [`dts-5.10-bsp/FIXES.md`](../dts-5.10-bsp/FIXES.md) |
| `arch/arm64/boot/dts/rockchip/Makefile` | 登记这些 dtb |
| `drivers/char/sdlog.c`、`drivers/char/Kconfig`、`drivers/char/Makefile`（新增） | 裸扇区控制台日志驱动，见下 |
| `drivers/mmc/host/sdhci-of-dwcmshc.c` | eMMC 控制器：复位后从 MISC 寄存器重新打开内部时钟（上游修复的回移）；低速时跳过 DLL 寄存器的写入，这块板子上那一段会让 eMMC 失去响应 |
| `drivers/usb/typec/tcpm/tcpci_rt1711h.c` | 接受 HUSB311 的厂商号（`0x2e99`），不再校验产品号 |
| `drivers/usb/dwc3/gadget.c` | 整机偶发崩溃的修复，见下 |
| `drivers/net/wireless/rockchip_wlan/Kconfig`、`Makefile` | 接入 `rtl8822bs` 驱动目录 |
| `include/linux/ieee80211.h`、`drivers/net/caif/caif_virtio.c` | 各一处小改动：补一个 `IEEE80211_EHT_PHY_CAP5…` 的定义；`netif_napi_add` 改为 `netif_napi_add_weight` |
| `scripts/gcc-wrapper.py` | 编译警告不再当作致命错误 |

最后三项没有留下当时的说明，这里只描述改了什么。

## sdlog

这块板子没有调试串口。`sdlog` 把内核控制台的输出写进一个块设备的一段裸扇区，
启动失败后把卡拿到主机上读。模块参数 `sdlog.dev`、`sdlog.lbase`、`sdlog.lcount`，
扇区格式写在文件头。镜像装配时专门留了一个不做文件系统的分区给它，
见 [`armbian/build/build-sd.sh`](../armbian/build/build-sd.sh)。

驱动文件头提到的主机侧解析脚本 `tools/sdlog-dump.sh` 没有保存下来。

## dwc3 的修复

`gadget.c` 里是三处崩溃根因的修复，逐行说明在
[`reports/dwc3-crash-20261027/DWC3-CRASH-FIX.md`](../reports/dwc3-crash-20261027/DWC3-CRASH-FIX.md)：

1. `gadget->irq` 从未赋值，UDC core 解绑路径里的 `synchronize_irq()` 被整段跳过，
   线程化中断里的回调与 `driver->unbind` 并发，造成中断上下文里的释放后使用。
2. 四处事件回调在放锁后重读 `gadget_driver`，改为缓存指针并判空。
3. `dwc3_gadget_pullup()` 与 `__dwc3_set_mode()` 并发重编控制器，用 `mutex_trylock` 串行化。

## 编译时要注意的

- **必须在源码树里构建**，`build.sh` 就是这么做的，所以 `linux/` 里会多出编译产物。这棵树里有些
  Makefile 的头文件路径是相对源码树写的，用 `O=` 把产物放到别的目录，编到无线驱动时会报
  `brcmu_utils.h` 找不到。整理这个仓库时这样失败过一次。
- **必须用 `CC=gcc`**，`build.sh` 已经带了。不这样的话，这棵树会通过 `scripts/gcc-wrapper.py`
  调编译器，它的解释器写的是 `python`，很多机器上只有 `python3`，构建第一步就失败。
- `CONFIG_LOCALVERSION_AUTO` 关着，`build.sh` 把版本串固定为 `5.10.160`。模块目录名必须等于它。
- panfrost 要 `=y` 内建，编成模块会撞上未导出的 drm 符号。
- 蓝牙的模块链按 `modinfo depends` 逐层补齐。

出处都在 [`docs/PORTING-HISTORY.md`](../docs/PORTING-HISTORY.md)。

## 其它文件

| 文件 | 内容 |
| --- | --- |
| `config-5.10.160-bsp` | 定稿的内核配置，`build.sh` 用的就是它 |
| `drivers/char/sdlog.c`、`drivers/usb/dwc3/gadget.c` | 和补丁里的内容相同，放一份方便直接阅读 |

## 这份配置里和板子有关的开关

| 开关 | 值 |
| --- | --- |
| `CONFIG_SDLOG` | `y` |
| `CONFIG_DRM_PANFROST` | `y` |
| `CONFIG_TYPEC_RT1711H` | `y` |
| `CONFIG_BATTERY_CW2015` | `y` |
| `CONFIG_BT_HCIUART_RTL` | `y` |
| `CONFIG_RTW88_8822CS` | `m` |
| `CONFIG_PSTORE_RAM` | `y` |
| `CONFIG_KEXEC` | 未开（5.10 上做不了 kexec，6.18 那边开了） |
