# Linux 7.3 第一次走到用户空间，和守卫把它卡住的那一次

2026-12-26 19:20。依据是串口日志 [`serial-7.3-boot-20261226-1920.txt`](serial-7.3-boot-20261226-1920.txt)，
以及 SysRq 让内核列出的任务状态 [`sysrq-t.txt`](sysrq-t.txt)。

## 发生了什么

设备被强制断电后冷启动，默认项是 7.3（`tyc4a-ser` 设备树变体，带 `earlycon`；启动分区上的内核是 14:41 编的那份，
带 eMMC 补丁 `0003`，不带 I2C 补丁 `0004`）。

- **冷启动没有中断风暴。** 内核一路走完：4 个 CPU、内存、pstore、GPIO、eMMC（`mmc`、`mmcblk` 都有）、initramfs
  找到根并切换、systemd 起来（journald、zram、networkd、resolved、蓝牙固件）。这是主线内核在这块板子上第一次走到用户空间。
- **然后停住了**：没有 dbus、没有 NetworkManager、没有登录服务、没有 sshd，一个模块都没加载（内核 16 秒时还在等
  GPU、VOP、eDP 这些模块来探测）。设备不联网，串口上没有登录提示符。内核没有死（SysRq 有回应，没有被阻塞的任务）。
- 17:39 那次是热重启，有中断风暴，根本没走到这里；这次冷启动没有风暴，才暴露出后面的问题。

## 原因（实测）

SysRq `t` 列出的任务里有两个不该还在的：`trial-guard.sh` 和它的子进程 `systemd-run`。

守卫的 `arm()` 用 `systemd-run --on-active=20min` 建一个 20 分钟后回退的计时器。它只给要启动的**服务**去掉了默认依赖
（`--property=DefaultDependencies=no`），**计时器**本身还带着默认依赖，其中有一条 `After=sysinit.target`。
而守卫的服务 `tyc4a-7p3-trial.service` 正是 `sysinit.target` 要等的：它排在 `systemd-udev-trigger.service` 之前，
后者又排在 `sysinit.target` 之前。于是：计时器的启动作业等 `sysinit.target` 完成 → `sysinit.target` 等 udev-trigger →
udev-trigger 等守卫服务退出 → 守卫服务等 `systemd-run` 返回 → `systemd-run` 等计时器启动作业。循环等待，启动停在这里。

在设备上（5.10，systemd 257）两种写法的对照：

| 写法 | 建出的计时器 | 命令是否返回 |
| --- | --- | --- |
| 旧：只给服务 `DefaultDependencies=no` | `After=[sysinit.target]` | 系统跑起来之后调用能返回；启动早期由 `sysinit.target` 在等的服务调用就死锁 |
| 新：计时器也 `--timer-property=DefaultDependencies=no`，外面加 `timeout 30` | `After=[]` | 立刻返回 |

这个 bug 在 QEMU 冒烟测试里测不到：那边的启动没有根文件系统，守卫在真实根里的这一半从来没在真启动里跑过
（`kernel-7.3/README.md` 里当时注明过）。修法在 `deploy/trial-guard.sh` 的 `arm()`。

## 怎么回来的（实测）

initramfs 那一半守卫在这次启动里数到 1（17:39 那次没走到 initramfs，没数上）。从串口发两次 SysRq `b`：

```
19:26:04 SysRq b          19:26:17 [init] guard: boot 2 of 7.3.7-tyc4a
19:26:26 SysRq b          19:26:38 [init] guard: third boot of 7.3.7-tyc4a without a root system that confirmed it
                          19:26:38 [init] guard: going back to serial-v6
                          19:26:48 Linux version 5.10
```

默认项自动改回 `serial-v6`、标记删除、设备回到 5.10 并联网，全程 44 秒，没有人碰设备。initramfs 的守卫在真机上验证通过。

## 串口 SysRq

这版内核 `CONFIG_MAGIC_SYSRQ=y`、`CONFIG_MAGIC_SYSRQ_SERIAL=y`，默认全部功能开启。串口上先发 BREAK，再发一个字符，
就是一次 SysRq：`h` 帮助、`w` 被阻塞的任务、`t` 全部任务、`b` 立刻重启、`o` 关机。构建机上的脚本在
`/tmp/tyc4a-srnd.py`（通过 `tyc4a-serialweb` 的 `/send` 发字符）和 `/tmp/tyc4a-revert.sh`（两次 SysRq `b` 回 5.10）。

19:13 对中断风暴中那次启动发的 SysRq `h` 没有回应；19:21 对这次启动发的有回应。风暴状态下能不能用，没有定论。

## 另一条对照

19:26 那次 5.10 启动（从 7.3 热重启过来）的内核日志里有一条
`rk3x-i2c fdd40000.i2c: irq in STATE_IDLE, ipd = 0x60`：热重启之后 I2C0 上留着挂起中断是常态，5.10 也碰到；
0x60 在低 7 位里，驱动清得掉，只警告一声。13:26 和 17:39 那两次是 5.10 热重启进 7.3，留的是第 18 位，主线驱动清不掉。

## 第四次启动（19:31，从 5.10 热重启）

带上 `0004` 和守卫修复的内核。串口日志里：

```
[    0.332434] rk3x-i2c fdd40000.i2c: interrupts left by the firmware, IPD 0x60 IEN 0x20: cleared
[    0.554065] mmc0: new HS200 MMC card at address 0001
[    0.867212] mmc2: new high speed SDIO card at address 0001
[init] guard: boot 1 of 7.3.7-tyc4a … root found: /dev/mmcblk0p2 … switching to the real root in 3s
[    6.231208] systemd[1]: Started tyc4a-7p3-revert.timer - [systemd-run] /usr/local/lib/tyc4a-7p3/trial-guard.sh revert.
[    6.973278] systemd[1]: Finished systemd-udev-trigger.service - Coldplug All udev Devices.
[    8.133221] [drm] Initialized panfrost 1.7.0 for fde60000.gpu on minor 0
[   17.766904] wlan0: associated
```

- 没有 I2C 中断风暴：补丁 `0004` 在申请中断之前读到了残留（这次是 `IPD 0x60 IEN 0x20`）并清掉。
- 守卫的计时器挂上了，冷插拔跑完，模块开始加载。WiFi 关联，设备回到网络。
- **主线 Linux 第一次在这块板子上启动到可以 SSH 进去。** 之后 `--confirm`，7.3 是默认启动项。

`check-kernel.sh`：55 ok，8 项失败，3 项留意。失败项：

- `panel_edp` 空指针 Oops：设备树给通用的 `edp-panel` 写了 `panel-timing`，这版驱动只拿它在已知面板的时序里挑。面板驱动崩掉之后
  显示子系统没有组装出 DRM 设备（只有 Panfrost 的 `card0`），HDMI 连接器也没出来。补丁 `0005` 去掉 `panel-timing`。
- HDMI 声卡：它的音频总线 I2S0 在设备树里没开。补丁 `0005` 打开。
- Hantro VPU、video decoder：设备名是 5.10 的，功能其实在（`/dev/video3` 解码、`/dev/video4` 编码、`/dev/video0` RGA）。体检脚本改了。
- CPU 最高频率：读早了。蓝牙 RFCOMM：`bluetoothd` 没在跑，没查。

守卫服务被启动了三次（`[    9.219] Starting … Finished … Starting … Failed … Starting … Failed`）：跑完就结束的服务，
没有保持激活，后面关联到 `sysinit.target` 的单元又把它拉起来，第二次起因为计时器已存在而失败。单元加 `RemainAfterExit=yes`。

