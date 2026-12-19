# kernel-5.10：5.10.160 BSP 内核里的板级代码

记录时间 2026-12-19；作者 ZCode（GLM），执行端 user。

基线是 unifreq 的 `linux-5.10.y-rk35xx`（5.10.160），由当时的内核版本串 `5.10.160-g13dab87d7491`
推得其提交为 `13dab87d7491`。整棵树不在这个仓库里：它约 5.7 GB，其中绝大部分不是本项目的代码。
这里只放相对上游属于 TYC4A 的几个文件，路径与内核树一致。板级设备树在
[`dts-5.10-bsp/`](../dts-5.10-bsp/)。

## 文件

| 文件 | 内容 |
| --- | --- |
| `drivers/char/sdlog.c` | 裸扇区控制台日志驱动。这块板没有调试串口，驱动把内核控制台输出写进 SD 卡（或其它块设备）的一段裸扇区，启动失败后把卡拿到主机上读。模块参数 `sdlog.dev`、`sdlog.lbase`、`sdlog.lcount`；扇区格式（`SDLG` 魔数、序号、长度）写在文件头。 |
| `drivers/usb/dwc3/gadget.c` | 含 dwc3 崩溃修复的整份文件，见下。 |
| `config-5.10.160-bsp` | 2026-10-27 构建用的 `.config`。 |

## sdlog 怎么接进内核树

两行：

```text
drivers/char/Kconfig
config SDLOG
	bool "Raw block-device console logger (sdlog)"
	help
	  Persists the kernel console stream as raw sectors on a block
	  device (e.g. the SD card) for post-mortem debugging on boards
	  without a debug serial port. Parameters: sdlog.dev, sdlog.lbase,
	  sdlog.lcount.

drivers/char/Makefile
obj-$(CONFIG_SDLOG) += sdlog.o
```

镜像布局里专门留了一个不做文件系统的分区 `sdlog_window`（256 MiB）作为日志窗口，
见 [`armbian/build/build-sd.sh`](../armbian/build/build-sd.sh)。驱动文件头提到的主机侧解析脚本
`tools/sdlog-dump.sh` 没有随这个仓库保存。

## dwc3 的修复

`gadget.c` 是修改后的整份文件。它相对上游的改动是三处崩溃根因的修复，逐行说明在
[`reports/dwc3-crash-20261027/DWC3-CRASH-FIX.md`](../reports/dwc3-crash-20261027/DWC3-CRASH-FIX.md)：

1. `gadget->irq` 从未赋值，UDC core 解绑路径里的 `synchronize_irq()` 被整段跳过，线程化 IRQ 里的
   回调与 `driver->unbind` 并发，造成 IRQ 上下文里的释放后使用。
2. 四处事件回调在放锁后重读 `gadget_driver`，改为缓存指针并判空。
3. `dwc3_gadget_pullup()` 与 `__dwc3_set_mode()` 并发重编控制器，用 `mutex_trylock` 串行化。

那份记录里引用的提交在另一个仓库 `tyc4a-kernel` 的历史里，本仓库没有它，所以这里给不出 diff，
只能给整份文件。

## 没有收进来的板级改动

本地这棵树没有 git 历史。还有一批 2026-10-20 之前做的改动无法从文件时间上和基线区分，
例如 rt1711h 驱动对 HUSB311 VID 的放行、和 cw2015、rtw88 相关的配置项。它们都还在那棵树里。
要完整的 5.10 板级内核树，只能用原来的 `tyc4a-kernel` 仓库。

## 编译时踩过的坑

出处都在 [`docs/PORTING-HISTORY.md`](../docs/PORTING-HISTORY.md)。

- 树里的 Android `gcc-wrapper.py` 会静默吞掉编译输出，编译失败时没有任何诊断。用 `CC=gcc` 绕过。
- `CONFIG_LOCALVERSION_AUTO=n`。否则重编后 `git describe` 的后缀会漂移，
  `/lib/modules` 的目录名对不上，WiFi 静默失效。
- `/lib/modules` 的目录名必须等于 `uname -r`。
- panfrost 要 `=y` 内建，编成模块会撞上未导出的 drm 符号。
- 蓝牙的模块链按 `modinfo depends` 逐层补齐。

## 这份 `.config` 里和板子有关的开关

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
