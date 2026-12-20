# kernel-7.3：Linux 7.3 主线内核的板级移植

记录时间 2026-12-21；作者 ZCode（GLM），执行端 user。

对标 Z96A 的"内核：主线 7.3"。这是 5.10 BSP 和 6.18 之外的第三条内核线，取代 6.18 线成为主线方向；
6.18 那条线保留不动，作为记录。**这一套只有构建产物，还没有在设备上启动过**，等级是产物。

## 基线

基线是 `yjun123/linux` 的分支 `add_sunniwell_z96a_typec_sc8886s_v7.3.y`，提交 `f08fe8e48f83`：上游 Linux 7.3.7
（`c75c928bb4af`）加 30 个文件。那 30 个文件是 Z96A Type-C 版的主线移植：

- RK3568 的 eDP 控制器和 naneng eDP PHY（上游预计 7.5 才合入）
- ES7202 音频 ADC
- SC8886S 充电芯片和电量计（在主线 bq257xx 驱动上扩展）
- Z96A 的设备树和绑定

选它的理由在 [`docs/ADAPTATION.md`](../docs/ADAPTATION.md) 的 4.1 节：TYC4A 是 Z96A 的后续产品，PMIC、无线网卡、
Type-C 控制器、键盘都一样，这块板子上"纯主线没有"的东西它已经有，而且是在同一家的板子上验证过的。

`scripts/prepare-tree.sh` 从源码包重建这棵树：sha256 校验之后，再把解出来的文件的 git 树对象和那个提交的树对象比对，
一致才继续。所以基线是精确钉住的。

## 补丁

`patches/` 里是基线之上的两个提交：

| 补丁 | 内容 |
| --- | --- |
| `0001` | RK817 codec：`spk-ctl-gpios` 跟随扬声器 DAC 通断功放；`hp-det-gpios` 检测耳机插入，自动在耳机和扬声器之间切换播放通路，并上报 ALSA jack |
| `0002` | TYC4A 设备树：基础版和 `-ser`、`-kvm`、`-kvm-ser` 三个变体，超频覆盖层 `rk3566-tyc4a-overclock`，dts Makefile，`rockchip.yaml` 里的板级条目 |

设备树的可读副本在 [`dts-7.3-linux/`](../dts-7.3-linux/)，取舍记录在那一目录的 `FIXES.md`。`scripts/stage.sh` 会核对
两处是否一致。

## 配置

配置分两层，`scripts/make-config.sh` 把它们合成 `configs/config-7.3.7-tyc4a`：

| 层 | 文件 | 内容 |
| --- | --- | --- |
| 底 | `configs/config-7.3.0-rc6-edge-z96a` | Z96A 镜像自带的内核配置（Armbian edge，模块很全）。取自镜像的 `/boot/config-7.3.0-rc6-edge-z96a` |
| 板 | `configs/tyc4a-7.3.fragment` | bq257xx 充电、CW2015 电量计、combo PHY、pstore、功放和声卡内建；关调试信息 |

## 构建

```sh
scripts/prepare-tree.sh            # 生成 linux/，源码包放 src/，地址和校验值见脚本开头
scripts/make-config.sh             # 生成 configs/config-7.3.7-tyc4a
JOBS=8 scripts/build.sh stage      # 编译并收拾到 out/7.3.7-tyc4a/
```

原生 arm64 构建，产物放在 `build/`（不在源码树里），`linux/` 保持补丁打完的样子。`stage` 收拾出 `Image-7.3.7-tyc4a`、
`dtb/rockchip/` 下的 6 个 dtb 和覆盖层、去掉调试信息的模块、配置、`deploy/` 的脚本和 initramfs 的追加包，
打成 `out/tyc4a-kernel-7.3.7-tyc4a.tar.xz`。2026-12-21 的结果：内核 33.3 MB，3476 个模块，收拾出来 212 MB，
包 41.6 MB。

另外三个脚本：

| 脚本 | 作用 |
| --- | --- |
| `scripts/make-initrd.sh` | 用主机的静态 busybox 加上 `deploy/initramfs/init` 编一个完整的 initramfs。装到设备上用不到它（那里接着用设备现有的那份），镜像构建和冒烟测试用 |
| `scripts/dt-check.sh` | 把四个变体的设备树对着内核里的绑定校验一遍 |
| `scripts/smoke-test.sh` | 在 QEMU 里把安装脚本、内核、initramfs 和守卫从头走一遍，见下 |
| `deploy/make-rescue-sd.sh` | 用设备启动分区里的 5.10 内核做一张救援卡镜像：原厂 U-Boot 先看 SD 卡，插着卡就起 5.10 |

不要绕过这些脚本直接在 `build/` 里跑 `make`：少了 `LOCALVERSION=`，内核版本串会多一个 `+`，编出来的模块就对不上目录名。
`build.sh` 和 `dt-check.sh` 都会检查这一点。

## 验证过什么（2026-12-21）

都在构建机上做，没有一样是在设备上：

- **编译**：`Image dtbs modules` 通过，`dtc` 对四个变体没有警告。
- **引脚和 GPIO 对照 5.10**：用 6.18 线留下的 `pin-diff.py` 比 pinctrl 组和 hog，另外写了一个脚本比交给驱动的每一条
  `*-gpios`。结论：5.10 设备树交给驱动的 20 条 GPIO 线，在 7.3 里都能按同一引脚找到（属性名换成了主线的写法）；
  真正少掉的只有厂商专用的几项：HUSB311 的 `int-n-gpios`（主线用中断）、`rk-headset` 的两个 GPIO（改成 hog）、
  cw2015 驱动名下的三色灯（改成 `gpio-leds`）、蓝牙的 `uart_rts_gpios`；多出来的只有 codec 的 `spk-ctl-gpios`（同一个引脚，
  5.10 里有）和主线的 tsadc 功能脚。
- **设备树绑定校验**（`dt-check.sh`，四个变体）：每个变体只有 4 条告警，都是已知的。`panel-timing` 那一条：
  `panel-edp` 的绑定没有列这个属性，但驱动支持它，是 EDID 读不到时的兜底时序，留着。另外三条是充电指示灯的
  `linux,default-trigger`：内核的 power supply 类在运行时注册 `cw2015-battery-charging` 这类触发器，绑定的枚举表里没有。
  Z96A 的设备树过同一个检查，是同样的三条 LED 告警，外加一条真的错误。
- **充电芯片的寄存器**（2026-12-21，设备上只读）：TYC4A 的 SC8886 和主线驱动叫 "BQ25703A" 的那一类用的是同一张寄存器表，
  不是 Z96A 的 SC8886S：充电电流在 0x02 的位 12:6，最高充电电压在 **0x04** 的位 14:4（16 mV 一步、没有偏移），
  输入限流在 0x0E。设备上 5.10 驱动写进去的值逐个对得上（2.5 A、8.4 V、6.144 V、2.5 A）。所以设备树里写 `ti,bq25703a` 是对的；
  写成 `southchip,sc8886s` 反而会因为它校验厂商号（这里读到 0x01，它要 0x03）而探测失败。例外是 OTG 输出电压：
  5.10 驱动给 SC8886 用的是 1.28 V 起步、128 mV 一步的范围，主线驱动按 TI 的算，对外供电的电压上机前要实测。
- **WiFi 和蓝牙的固件**：主线的 `rtw88_8822cs` 用的是 `rtw88/rtw8822c_fw.bin`，设备上已经有；蓝牙的 `rtl_bt/rtl8822cs_*` 也在。
- **QEMU 冒烟测试**（`smoke-test.sh`）：在一个假的启动分区上跑真实的 `install-kernel.sh --set-default`，再用它装出来的
  initramfs 在 QEMU 里启动真实的内核三次（virt 机型，没有根文件系统）。三次都走到 initramfs 的 init，守卫数到 1、2，
  第三次把默认项改回 `serial-v6`、删掉标记。这证明内核能起、两段归档拼起来的 initramfs 用的是新 init、守卫在真内核上管用；
  板子上的驱动它一点也没碰。

## 部署和试启动：`deploy/`

设备没有串口（`-ser` 变体走 SD 卡焊盘），U-Boot 不保存环境变量，所以第一次启动要能自己回来：

| 文件 | 作用 |
| --- | --- |
| `install-kernel.sh` | 在设备上运行：模块装到 `/lib/modules/<版本>/`，启动分区上加 `initrd-<版本>.gz`、dtb 和一个新条目；旧条目原样保留 |
| `initramfs/init` | 新的 initramfs：在设备现有那份（带着 busybox）后面追加一个只含它的 cpio。第一件事就是数启动次数 |
| `trial-guard.sh`、`tyc4a-7p3-trial.service` | 真实根里的那一半：`--set-default` 之后开一个 20 分钟的计时器，不 `--confirm` 就回到旧内核 |
| `tyc4a-rtw88.conf` | WiFi 关掉深度省电（Z96A 也这么做） |
| `usbdisk-gadget.sh` | U 盘 gadget，运行时找 USB 设备控制器（5.10 和这边的名字不同） |
| `check-kernel.sh` | 上机之后的体检表：逐项报告外设在跑着的内核下的状态，只读 |

安装脚本还给 5.10 系统里七个专用服务（codec 通路、三色灯、Type-C 和 VBUS 的补丁、合盖休眠、WiFi 自愈）加一个
`ConditionKernelVersion=<7` 的 drop-in：它们只在 5.10 内核下运行，脚本本身不动，回到 5.10 就恢复。

```sh
# 设备上，解开 tyc4a-kernel-<版本>.tar.xz 之后
./install-kernel.sh                      # 只加条目，不动默认项
./install-kernel.sh --set-default        # 切成默认，开始试启动
./install-kernel.sh --confirm            # 起来之后确认，结束试启动
./install-kernel.sh --set-default=previous   # 手动回去
```

试启动的回退分两层：

- **initramfs 数次数**。启动分区上有个标记文件 `7P3-TRIAL`，新内核每起来一次加一；第三次还没被确认，就把默认项改回
  旧内核、删标记、重启。它在挂载根文件系统**之前**跑，所以新内核起来了但找不到根、或者根起不来，也能自己回来。
- **真实根里计时**。systemd 一启动就开 20 分钟的计时器，到点回退；期间 systemd 喂硬件看门狗（`RuntimeWatchdogSec=60`），
  挂死会被复位，复位后的那一次被 initramfs 记上。

管不到的只有一种：内核在 initramfs 的 init 之前就挂。那时什么都数不了，要人在机器前断电，并让原厂 U-Boot 从 SD 卡启动。
新内核起来但失败的日志，如果热复位后内存还在，旧内核的 `/sys/fs/pstore` 里能读到（两边 ramoops 的地址和布局一样）。

initramfs 相对 5.10 那份还改了两处：等 180 秒找不到根就重启（不再永远等下去、也不再留 shell）；去掉 5.10 专用的 eMMC 重新绑定。

`install-kernel.sh` 和两个守卫在构建机上用一个假的启动分区（回环设备上的 vfat，放设备快照里的 `extlinux.conf`）和一个
假的根文件系统走了一遍：安装、三次启动回退、确认、手动回退、换变体重跑。内核参数清理后是 `root=PARTUUID=… rootwait rw panic=15 console=tty1`
（`-ser` 变体多一个 `console=ttyS2,1500000`）。

## 和设备上现在那一套的差别

上机时不要把这些当成故障：

- **没有 fiq-debugger，没有 sdlog**。串口控制台是普通的 `ttyS2`（`-ser` 变体，走 SD 卡焊盘）。
- **没有 MPP**。视频解码走 V4L2：内核里是 Hantro 和 rkvdec2，要用 GStreamer 的无状态解码器。
- **没有 NPU**。主线没有 RK3568 的 NPU 驱动。
- **电池温度读不到**。5.10 的驱动从 SARADC 通道 3 读 NTC，主线 cw2015 没有这个功能。
- **蓝牙的免提通话（HFP）不可用**。6.18 设备树里的那张 `bt-sco` 声卡去掉了：主线的 UART 蓝牙驱动不提供 SCO 通路。
- **WiFi 没有 SDR104**。模块的 IO 固定在 3.3 V，和 5.10 一样只到高速模式。
- **系统休眠预计不可用**。5.10 负责协调休眠的 `rockchip_suspend` 没有对应物。
- **CPU 最高 1.992 GHz**（原厂固件的频率）。Z96A 的超频频点在覆盖层里，默认不带。

## 在设备上做到哪一步了（2026-12-21）

设备凌晨回到局域网。做过的：把 eMMC 上 LBA 64–32767（loader 加 FIT）转储存档，和 10 月的转储逐字节一致；
读了一串状态；把 7.3 内核的条目装到了设备上（`install-kernel.sh`，**没有改默认启动项**，设备照常在跑 5.10）：
模块在 `/lib/modules/7.3.7-tyc4a`，启动分区上有 `Image-7.3.7-tyc4a`、dtb、拼好的 `initrd-7.3.7-tyc4a.gz` 和新条目，
校验值和包里的一致。还用设备自己的 5.10 内核做了一张救援卡镜像（`deploy/make-rescue-sd.sh`，64 MB）。

**新内核一次都还没有在设备上启动过。** 下一步就是把默认项切过去（`--set-default`）再重启，这一步要人确认，见
[`docs/ADAPTATION.md`](../docs/ADAPTATION.md) 的 4.5 节。

## 还没有验证的

按风险从高到低。每一项都要上机才有结论：

| 项目 | 为什么有风险 |
| --- | --- |
| 能不能启动 | 这块板子上主线内核一次都没起来过；6.18 那次失败原因没查出来 |
| eDP 内屏 | RK3568 的 eDP 是 Z96A 的补丁，在 RK3566 上没有跑过 |
| 充电芯片 | 寄存器表已经在设备上核对过（见上），`ti,bq25703a` 是对的；驱动本身还没有在设备上跑过。OTG 对外供电的电压范围按 TI 的算，可能不对 |
| 功放和耳机 | 扬声器走 codec 的 SPK 输出、功放使能在 GPIO3_A2，这是 5.10 上听出来的；codec 的改动本身没跑过 |
| 启动后的引脚初始状态 | Type-C 和充电芯片的中断脚、`hp_en`、`hp_mic_det` 的 hog 沿用 6.18 的写法 |
| ramoops 能不能留到下一次启动 | 地址和布局照抄 5.10；FIT 的加载位置会不会盖掉它，没有验证 |
