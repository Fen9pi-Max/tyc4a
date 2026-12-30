# kernel-7.3：Linux 7.3 主线内核的板级移植

记录时间 2026-12-21；作者 ZCode（GLM），执行端 user。

对标 Z96A 的"内核：主线 7.3"。这是 5.10 BSP 和 6.18 之外的第三条内核线，取代 6.18 线成为主线方向；
6.18 那条线保留不动，作为记录。**2026-12-26 起在设备上启动、联网、出图**，之后一直是设备的默认内核
（见下面"上机结果"）。**H.265 硬解（VDPU346）2026-12-29 夜起在设备上跑着**：解码器的三个节点用设备树覆盖在运行中加上（开机服务），内核和启动分区没换，见下面“2026-12-29 夜”一节。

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

`patches/` 里是基线之上的十一个提交。`0001`–`0006` 是本仓库自己写的；`0007`–`0011` 是上游邮件列表里
Daniel Golle 的 VDPU346 系列（第 6 版，2026-11-21，`git am` 原样打上，作者和提交说明都没动）：

| 补丁 | 内容 |
| --- | --- |
| `0001` | RK817 codec：`spk-ctl-gpios` 跟随扬声器 DAC 通断功放；`hp-det-gpios` 检测耳机插入，自动在耳机和扬声器之间切换播放通路，并上报 ALSA jack |
| `0002` | TYC4A 设备树：基础版和 `-ser`、`-kvm`、`-kvm-ser` 三个变体，超频覆盖层 `rk3566-tyc4a-overclock`，dts Makefile，`rockchip.yaml` 里的板级条目 |
| `0003` | eMMC 按 5.10 上能工作的写法来：设备树 `&sdhci` 不再声明 `vmmc`/`vqmmc`，加 `rockchip,skip-low-speed-dll`；驱动里这个属性的实现和绑定文档。来由见下面"上机结果"：那是没有日志时的怀疑，后来证明内核根本没走到 eMMC。带着它的内核在设备上 eMMC 是好的（HS200），但**它本身是否必要没有验证** |
| `0004` | Rockchip I2C 驱动：探测时在申请中断之前关掉中断使能、清掉所有挂起位，并把读到的值打进日志。这是主线内核在这块板子上起不来的原因，见 [`reports/i2c-irq-storm-20261226/`](../reports/i2c-irq-storm-20261226/README.md)。**19:31 上机验证：热重启下抓到并清掉了残留中断，没有风暴** |
| `0005` | 设备树：eDP 面板去掉 `panel-timing`（这版驱动里它只用于在已知面板的时序里挑，通用的 `edp-panel` 带着它就崩）；开 I2S0（HDMI 声卡的音频总线） |
| `0006` | 设备树：ADC 的两个亮度键从 `KEY_F10`/`KEY_F11` 改成 `KEY_BRIGHTNESSDOWN`/`KEY_BRIGHTNESSUP`。**22:22 上机**：内核报的键码对了，桌面适配包 1.4 的亮度键服务据此工作，见 [`reports/brightness-7.3-20261226/`](../reports/brightness-7.3-20261226/README.md) |
| `0007` | 上游：RK3568 视频解码器（VDPU346）的设备树绑定，`rockchip,rk3568-vdec`，写进已有的 `rockchip,vdec.yaml` |
| `0008` | 上游：`rkvdec` 驱动加 VDPU346 这一种变体，H.264 和 H.265，最大 4096×2304 |
| `0009` | 上游：解码前把三个码流读缓存设好、清掉（照原厂驱动的做法）。驱动原先让它们停在复位状态，RK3568 上有些码流会解出错的画面（提交说明里列了几个 conformance 向量）。这是修画面错误的，不是提速的 |
| `0010` | 上游：RK3566/RK3568 的设备树加解码器节点 `vdec`、它的 IOMMU `vdec_mmu` 和一段 SRAM。**冲突是手工合的**：上游这一版写的时候，`rk356x-base.dtsi` 里 `pmucru` 前面还没有 Z96A 的 eDP PHY 节点，两处插入点的上下文对不上，按同一位置放进去的 |
| `0011` | 上游：解码器的 AXI、core、CABAC 三个时钟从 297 MHz 改成 400 MHz（GPLL 的三分之一，原厂内核对 1080p 以上的码流用的值；`hevc_cabac` 还是 600 MHz）。这个驱动不调频也不调压，所以所有码流都是这个频率 |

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
包 41.6 MB。2026-12-28 带补丁 `0007`–`0011` 的结果：内核 32.6 MB，3495 个模块，收拾出来 214 MB，包 41.7 MB；
多出来的模块里有 `rockchip-vdec.ko`（130 KB），它现在也认 `rockchip,rk3568-vdec`。

另外三个脚本：

| 脚本 | 作用 |
| --- | --- |
| `scripts/make-initrd.sh` | 用主机的静态 busybox 加上 `deploy/initramfs/init` 编一个完整的 initramfs。装到设备上用不到它（那里接着用设备现有的那份），镜像构建和冒烟测试用 |
| `scripts/dt-check.sh` | 把四个变体的设备树对着内核里的绑定校验一遍 |
| `scripts/smoke-test.sh` | 在 QEMU 里把安装脚本、内核、initramfs 和守卫从头走一遍，见下 |
| `scripts/check-wdt-keep.sh` | 不用设备：`wdt-keep.py` 里的两个 ioctl 请求号和内核头文件算出来的是否一致（编一个小程序对照） |
| `scripts/smoke-test-card.sh` | 同上，走的是从 TF 卡试启动那条路：救援卡改成试启动卡、新内核装到卡上、从带分区表的卡启动两次、再退回去。（**这条路在板子上不成立**：2026-12-29 实测，只放内核文件的卡它不读，见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)）它检验的是脚本，不是板子从卡启动这件事 |
| `deploy/make-rescue-sd.sh` | 用设备启动分区里的 5.10 内核做一张救援卡镜像（128 MB）：做出来的卡**在这块板子上不生效**（2026-12-29 实测，插着卡仍从 eMMC 启动：eMMC 上的 U-Boot 没给 SD 卡槽配引脚，读不到卡，见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)）。`--also <启动项>` 再把一个启动项原样放到卡的菜单里，比如 eMMC 上那个 7.3 的条目；2026-12-29 做了一张带两个启动项的，用来自救一次起不来的设备（见 `out/` 之外的记录：调包试启动之后设备不联网也看不到串口）。**卡的这条路还没有在板子上试过** |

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
- **设备树绑定校验**（`dt-check.sh`，四个变体）：2026-12-21 每个变体是 4 条告警，都是已知的。`panel-timing` 那一条：
  `panel-edp` 的绑定没有列这个属性，但驱动支持它，是 EDID 读不到时的兜底时序，留着——**补丁 `0005`（12-26）把它从设备树里去掉了**，
  这一条随之消失。另外三条是充电指示灯的 `linux,default-trigger`：内核的 power supply 类在运行时注册
  `cw2015-battery-charging` 这类触发器，绑定的枚举表里没有。
  Z96A 的设备树过同一个检查，是同样的三条 LED 告警，外加一条真的错误。
- **2026-12-28，加上解码器节点之后重跑**：四个变体每个仍然只有那 3 条 LED 告警，解码器、它的 IOMMU 和 SRAM 节点没有报出。
  为了确认这不是空检，做了对照：把编出来的 `rk3566-tyc4a-ser.dtb` 反编译、删掉解码器节点的 `clocks`、再编回去，
  用内核构建用的那份处理过的绑定校验，报出 3 条（`'clocks' is a required property` 等）；原样编回去的那份只有 3 条 LED 告警。
  上游绑定里有一处小毛病：`rockchip,vdec.yaml` 的 `sram` 属性只写了 `maxItems` 和说明，没写类型，单独校验绑定文档会报
  `sram: missing type definition`；内核构建的校验不看这一层，运行时也没有影响。上游还没合并，可以提给他们。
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
- **从 TF 卡试启动的全程**（`smoke-test-card.sh`，2026-12-26）（**这条路在板子上不成立**：2026-12-29 实测，只放内核文件的卡它不读，见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)）。eMMC 和 TF 卡都是回环设备。标签不对的卡被 `make-test-sd.sh` 拒绝；
  救援卡（分区 63 MB、卡 256 MB）被重写成覆盖整卡的分区，上面的三个文件和 eMMC 的逐字节相同；`install-kernel.sh --boot <卡的分区>
  --set-default` 把新内核装到卡上，守卫的单元指向卡的分区；真内核在 QEMU 里从这张带分区表的卡启动两次，守卫在卡上数到 2，
  `7P3-boot.log` 写在卡上；`--set-default=previous` 把卡退回救援条目。同样没有碰板子上的驱动。

## 部署和试启动：`deploy/`

设备没有串口（`-ser` 变体走 SD 卡焊盘），U-Boot 不保存环境变量，所以第一次启动要能自己回来：

| 文件 | 作用 |
| --- | --- |
| `install-kernel.sh` | 在设备上运行：模块装到 `/lib/modules/<版本>/`，启动分区上加 `initrd-<版本>.gz`、dtb 和一个新条目；旧条目原样保留。带 `--boot <分区>` 时新内核装到那个分区上（TF 卡），守卫也到那里数次数 |
| `initramfs/init` | 新的 initramfs：在设备现有那份（带着 busybox）后面追加一个只含它的 cpio。第一件事就是数启动次数；试启动期间把内核日志写到启动分区的 `7P3-boot.log` |
| `trial-guard.sh`、`tyc4a-7p3-trial.service` | 真实根里的那一半：`--set-default` 之后开一个 20 分钟的计时器，不 `--confirm` 就回到旧内核 |
| `make-test-sd.sh` | 在设备上运行：把卡槽里的救援卡改成试启动卡（5.10 的救援条目，留出放新内核的地方） |
| `make-rescue-sd.sh` | 在构建机上运行：用设备启动分区的副本做救援卡镜像；`--also <启动项>` 加第二个启动项 |
| `make-trial-sd.sh` | 在构建机上运行：做一张**试启动卡**——已装的内核带新设备树从 SD 卡启动（默认项），卡上另有“已装的内核 + 旧设备树”和 5.10 救援两项。设计上拔卡即回 eMMC，eMMC 上什么都不写。**2026-12-29 晚做了一张并插上试了：设备仍从 eMMC 启动，卡不生效**（原因见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)） |
| `kexec-trial.sh`、`kexec-trial-session.sh`、`wdt-keep.py`、`tyc4a-kexec-trial.service` | 在设备上运行：已装好的内核带另一份设备树用 kexec 再启动一次，不动启动分区。**2026-12-28、12-29 试了三次，都没做成，不建议再用**：见下面“2026-12-28–29”一节 |
| `tyc4a-rtw88.conf` | WiFi 关掉深度省电（Z96A 也这么做） |
| `usbdisk-gadget.sh` | U 盘 gadget，运行时找 USB 设备控制器（5.10 和这边的名字不同） |
| `check-kernel.sh` | 上机之后的体检表：逐项报告外设在跑着的内核下的状态，只读 |
| `vdec-trial.sh`、`dt-apply/` | 在设备上运行：解码器的三个节点用设备树覆盖加进正在跑的系统，新的解码器模块从文件加载。`--stop` 只卸解码器模块；覆盖不能在运行中撤（撤会让内核 oops），靠重启。`--install` 装成开机服务（设备上已装，12-30 起），`--remove` 撤掉。见下面“2026-12-29 夜”一节 |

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
  这个计时器不能带默认依赖（`After=sysinit.target`），否则在启动早期建它会让 `systemd-run` 不返回、整个启动停住，19:20 就是这样。
  修好之后 19:31 上机：计时器 6.23 秒挂上，`--confirm` 把它撤掉，两样都正常。

管不到的有两种。一种是内核在 initramfs 的 init 之前就挂：那时什么都数不了，要人在机器前断电，并让引导程序从 SD 卡启动——**这条路 2026-12-29 实测不通**，只放内核文件的卡 eMMC 上的 U-Boot 读不到（[`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)）。
另一种是**新内核下 eMMC 不工作**：标记文件在 eMMC 的启动分区上，根文件系统也在 eMMC 上，initramfs 挂不上启动分区就"无从计数"，
等 180 秒重启，如此循环，三次回退永远数不到。2026-12-26 第一次试启动就是撞在这一类上，见下面"上机结果"。
新内核起来但失败的日志，如果热复位后内存还在，旧内核的 `/sys/fs/pstore` 里能读到（两边 ramoops 的地址和布局一样）。

initramfs 相对 5.10 那份还改了两处：等 180 秒找不到根就重启（不再永远等下去、也不再留 shell）；去掉 5.10 专用的 eMMC 重新绑定。

`install-kernel.sh` 和两个守卫在构建机上用一个假的启动分区（回环设备上的 vfat，放设备快照里的 `extlinux.conf`）和一个
假的根文件系统走了一遍：安装、三次启动回退、确认、手动回退、换变体重跑。内核参数清理后是 `root=PARTUUID=… rootwait rw panic=15 console=tty1`
（`-ser` 变体多一个 `console=ttyS2,1500000`）。

## 和设备上现在那一套的差别

上机时不要把这些当成故障：

- **没有 fiq-debugger，没有 sdlog**。串口控制台是普通的 `ttyS2`（`-ser` 变体，走 SD 卡焊盘）。
- **没有 MPP**。视频解码走 V4L2：内核里是 Hantro（H.264、VP8、MPEG2）和补丁 `0007`–`0011` 加的 rkvdec（VDPU346：H.264、H.265），要用 GStreamer 的无状态解码器。
- **没有 NPU**。主线没有 RK3568 的 NPU 驱动。
- **电池温度读不到**。5.10 的驱动从 SARADC 通道 3 读 NTC，主线 cw2015 没有这个功能。
- **蓝牙的免提通话（HFP）不可用**。6.18 设备树里的那张 `bt-sco` 声卡去掉了：主线的 UART 蓝牙驱动不提供 SCO 通路。
- **WiFi 没有 SDR104**。模块的 IO 固定在 3.3 V，和 5.10 一样只到高速模式。
- **系统休眠预计不可用**。5.10 负责协调休眠的 `rockchip_suspend` 没有对应物。
- **CPU 最高 1.992 GHz**（原厂固件的频率）。Z96A 的超频频点在覆盖层里，默认不带；**在设备的原厂 ATF 下实测不生效**：CPU、GPU 的时钟经 SCMI 由固件控制，表外频率不执行（[`reports/overclock-7.3-20261226/`](../reports/overclock-7.3-20261226/README.md)）。

## 在设备上做到哪一步了（2026-12-21）

设备凌晨回到局域网。做过的：把 eMMC 上 LBA 64–32767（loader 加 FIT）转储存档，和 10 月的转储逐字节一致；
读了一串状态；把 7.3 内核的条目装到了设备上（`install-kernel.sh`，当时**没有改默认启动项**，设备照常在跑 5.10）：
模块在 `/lib/modules/7.3.7-tyc4a`，启动分区上有 `Image-7.3.7-tyc4a`、dtb、拼好的 `initrd-7.3.7-tyc4a.gz` 和新条目，
校验值和包里的一致。还用设备自己的 5.10 内核做了一张救援卡镜像（`deploy/make-rescue-sd.sh`，64 MB）。

**新内核一次都还没有在设备上启动过。** 下一步就是把默认项切过去（`--set-default`）再重启，这一步要人确认，见
[`docs/ADAPTATION.md`](../docs/ADAPTATION.md) 的 4.5 节。

## 上机结果（2026-12-26）

### 第一次试启动（13:26）：失败，没有日志

用户确认后做的，和看到的：

- 试启动之前逐项核对过：设备上的包（12-21 构建）和启动分区、`/lib/modules` 里的文件哈希一致；部署脚本和仓库里的逐字节相同；
  initramfs 挂根要用的驱动（eMMC、ext4、vfat、GPT、devtmpfs）都是内建；fstab 和自定义服务里没有会卡住启动的；适配器供电，电池满。
- `--set-default` 之后：默认项 `linux-7.3.7-tyc4a`，标记 `7.3.7-tyc4a 0`，守卫的服务和看门狗配置都装好，自检显示"20 分钟内不确认就回退"。
- 13:26 重启。**31 分钟内 ping 没有通过一次，SSH 不通，整个网段里找不到设备的 MAC**（换了地址的可能排除）。

结论（实测）：7.3 内核没有让设备回到网络，两道保护都没有执行到。设备上的默认项停在了 7.3，要人到机器前救援
（救援卡镜像 `out/tyc4a-rescue-sd.img`，内容 12-26 核对过：就是设备自己的 5.10 内核、设备树和 initramfs；没有在设备上试过）。

现象和 12-01 试 6.18 时一模一样（[`STATUS.md`](../docs/STATUS.md)）：也是设为默认后重启，再没有回到网络，保护没有回退。两次都是主线系的内核。

原因在同一天傍晚由串口定位了，见下面"第二次试启动"。

**13:26 那次之后、串口接通之前**，手里只有下面这些。现在看都不是原因，但做出来的东西留着：

- 怀疑过 eMMC：5.10 能工作的写法同 7.3 相比，eMMC 有两处不同（设备树把 IO 电源声明成固定的 1.8 V；低速时的 DLL 操作），
  据此做了补丁 `0003`，全量重编过（Image `062eb696…`）。后来的串口日志显示内核根本没走到 eMMC 那一步，
  所以这个怀疑没有被证实，`0003` 是否必要还不知道。
- 为了让下一次失败有日志可看，把试启动改成从 TF 卡走：`deploy/make-test-sd.sh`、`install-kernel.sh --boot`（守卫的两半都到卡上数次数）、
  initramfs 把内核日志写到卡上的 `7P3-boot.log`。连同 `scripts/smoke-test-card.sh` 一起留着。（**这条路在板子上不成立**：2026-12-29 实测，只放内核文件的卡它不读，见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)），这一套在板子上没有生效过。

### 第二次试启动（17:39，串口接通之后）：定位到 I2C0 中断风暴

用户在设备前接好了串口，并要求做成网页服务：`tyc4a-serialweb.service`（端口 8091，改自 `/data/ruili/tools/serialweb`，
启动时不开"拦截"）。用户要求临时把引导配置切到 7.3、随时能退回 5.10：用 `tyc4a-ser` 设备树变体（控制台在 UART2 上，
就是 SD 卡槽的 DAT0/DAT1 焊盘，1500000 波特），内核参数加了 `earlycon`。

串口上看到的（原始日志和分析在 [`reports/i2c-irq-storm-20261226/`](../reports/i2c-irq-storm-20261226/README.md)）：

- 内核从第一行正常启动，PSCI、GIC、内存、时钟都对。
- 走到 0.005 秒，`rk3x-i2c fdd40000.i2c: irq in STATE_IDLE, ipd = 0x40000` 开始无限重复，头 60 秒 160 万次。
  60 秒和 242 秒内核各报一次 RCU 停顿，卡住的是往串口打印的线程。其余驱动一条探测消息都没有。
- 也就是说：设备不回网络、两道守卫都不回退，是因为 CPU 被这个中断吃光，启动走不到 initramfs 之后。
  12-01 的 6.18 没有日志，但现象一样。

**原因（有证据）**：主线的 Rockchip I2C 驱动在申请中断之前不清挂起位、不关中断使能；中断处理里控制器空闲时只清低 7 位。
I2C0 被交到内核手上时第 18 位是挂起的，清不掉，于是无限重入。残留状态是谁留下的属于猜测（怀疑是上一个内核热重启留下的）：
补丁在探测时把读到的两个寄存器打进日志，下一次启动就有数据。

**修法**：补丁 `0004`，探测时先关中断使能、清掉所有挂起位，再申请中断。

**怎么退回来的**：原厂 U-Boot 的控制台不在这两根线上（5.10 关机到 7.3 第一行之间串口上没有任何 U-Boot 输出），
从串口打断不了它。要人在开机菜单里用键盘选 `serial-v6`；5.10 起来后守卫自己把默认项改回去。

### 第三次启动（19:20，冷启动）：走到了用户空间，被守卫自己卡住

设备强制断电后冷启动，默认项还是 7.3（内核是 14:41 编的那份，带 `0003`，不带 `0004`）。

- **冷启动没有中断风暴。** 内核走完了：4 个 CPU、eMMC、initramfs 挂根、systemd 起来。主线内核在这块板子上第一次走到用户空间。
- 然后停住：没有 dbus、NetworkManager、登录服务，一个模块都没加载。原因是守卫自己的 bug：`arm()` 里的 `systemd-run` 建出的
  计时器带着默认依赖 `After=sysinit.target`，而 `sysinit.target` 正在等这个守卫服务，循环等待。分析和证据在
  [`reports/first-boot-7.3-20261226/`](../reports/first-boot-7.3-20261226/README.md)。
- 修了：计时器也 `--timer-property=DefaultDependencies=no`，外面加 `timeout 30`。在设备上对照实测过两种写法。
- **initramfs 那一半守卫在真机上验证通过**：从串口发两次 SysRq `b`，它数到 3，自动把默认项改回 `serial-v6` 并重启进 5.10，44 秒。
- 串口 SysRq 可用（`BREAK` + 字符），是设备不联网时的最后一个把手。

### 第四次启动（19:31，从 5.10 热重启）：走到了用户空间，联网了

装的是带 `0003`、`0004` 和守卫修复的内核（Image `60fb92c6…`）。

- `rk3x-i2c fdd40000.i2c: interrupts left by the firmware, IPD 0x60 IEN 0x20: cleared`：I2C 补丁抓到了残留的中断并清掉，
  **没有风暴**。这次留的是 0x60 和 0x20，不是 13:26 那次的第 18 位；热重启之后 I2C0 上有残留是常态，清掉就是了。
- eMMC（`mmc0: new HS200 MMC card`）、WiFi 模块（`mmc2: new high speed SDIO card`）、initramfs 挂根都正常。
- 守卫服务 6.24 秒结束，`tyc4a-7p3-revert.timer` 挂上，冷插拔 6.97 秒跑完，模块开始加载：Panfrost（Mali-G52）、WiFi 固件。
- WiFi 17.7 秒关联，设备回到网络。`check-kernel.sh`：**55 ok，8 项失败，3 项留意**。之后 `--confirm`，7.3 成为默认项。

8 项失败的真实情况：

| 体检表上的 | 实际 |
| --- | --- |
| 内屏面板、eDP 连接器、eDP PHY、HDMI 连接器 | `panel_edp` 空指针 Oops：设备树里给通用 `edp-panel` 写了 `panel-timing`，这版驱动只拿它在已知面板的时序里挑，没有已知面板就崩。面板在模块初始化的上下文里崩掉之后，显示子系统没有组装出 DRM 设备，HDMI 连接器也没出来。**补丁 `0005`：去掉 `panel-timing`**，面板时序从 AUX 通道读，和 Z96A 一样。eDP PHY 那一项是体检脚本找的设备名不对，驱动其实绑上了 |
| HDMI 声卡 | 它的音频总线 I2S0 在设备树里没开（Z96A 开了）。**补丁 `0005`：开 `&i2s0_8ch`** |
| Hantro VPU、video decoder | 早就好了：解码 `/dev/video3`、编码 `/dev/video4`、RGA `/dev/video0`。体检脚本查的是 5.10 的设备名（`fdea0400`、`fdf80200`），主线里节点叫 `fdea0000`、`fdee0000`，RKVDEC2 主线在 RK3566 上没有节点。**体检脚本已改** |
| CPU 最高频率 | sysfs 文件在（408 MHz–1.992 GHz），体检那一刻读早了 |
| 蓝牙 RFCOMM | `bluetoothd` 没在跑，用户空间的事，没查 |

另外两处顺手改了：守卫服务起三次（跑完就结束的服务，没有保持激活，后面每个关联到 `sysinit.target` 的单元都把它再拉起来一次，
第二次起因为计时器已存在而失败）→ 单元加 `RemainAfterExit=yes`；`dnsmasq` 在 7.3 下启动失败（53 端口被占），
是 5.10 桌面包留下的服务，不影响使用，没动。

设备不联网时的把手也验证过了：串口 SysRq 可用（`BREAK` + 字符）。`tools/serialweb/serial-sysrq-reboot-to-5.10.sh`
用两次 SysRq `b` 让 initramfs 的守卫数到 3，44 秒回到 5.10。

### 第五次启动（19:57，冷启动）：内屏、HDMI、声卡都起来了

带上补丁 `0005` 的设备树（内核还是 17:46 编的那份）。串口日志在
[`reports/display-7.3-20261226/`](../reports/display-7.3-20261226/README.md)，没有 Oops：

```
[    8.612537] panel-simple-dp-aux aux-fe0c0000.edp: Unknown panel BOE 0x07c9, using conservative timings
[    8.615620] rockchip-drm display-subsystem: bound fe0c0000.edp
[    8.623407] dwhdmi-rockchip fe0a0000.hdmi: Detected HDMI TX controller v2.11a with HDCP
[    8.625698] rockchip-drm display-subsystem: bound fe0a0000.hdmi
```

- 内屏：`card1-eDP-1` 已连接、1920x1080、已输出。X 服务器：`glamor X acceleration enabled on Mali-G52 r1 (Panfrost)`，lightdm 在跑。
  面板通过 AUX 通道认出来了，型号 BOE 0x07c9。驱动发了一条 WARNING：这个型号不在它的已知面板表里，用的是保守的上电时序。
- HDMI：连接器 `card1-HDMI-A-1` 在，没插显示器所以是 disconnected；HDMI 声卡 `RK3566 HDMI` 注册了。
- `check-kernel.sh`：**63 ok，0 项失败，6 项留意**（没插 SD 卡、没接 HDMI 显示器、看门狗没上弦这一类）。
  体检脚本的两处旧路径也改了（CPU 最高频率、蓝牙 RFCOMM）。
- 串口登录可用：`tyc4a login:` 提示符，root，和 SSH 同一个密码。

### 19:46 那次重启卡死

从 19:31 那次启动（内屏驱动崩过的那一次）用 SSH `systemctl reboot`，串口上关机流程走到
`systemd-shutdown[1]: Rebooting.` 之后就没有了下文，十几分钟没有任何内核输出，SysRq 没有回应，设备离线。
最后是人断电重启的。原厂 U-Boot 和 ATF 不在这根串口线上，所以看不到停在哪。

修好显示之后从串口登录、用命令行 `reboot` 两次（用户要求的）：

| | 看门狗 | 结果 |
| --- | --- | --- |
| 20:04 | 没上弦 | 15 秒后新内核启动 |
| 20:06 | 上弦（`RuntimeWatchdogSec=60s`，systemd 在喂，超时 89 秒） | 15 秒后新内核启动 |

两个猜测被排除：空闲时 CPU 电压低（实测空闲时 `vdd_cpu` 是 1.15 V，ondemand 的采样在 CPU 空闲时不跑，停在最高一档）；
看门狗上弦影响复位（上弦后重启照样通）。剩下的解释是那一次启动里内屏驱动崩过、显示子系统停在半初始化状态，
关机钩子跑在那种状态上出了问题——**没有单独验证**，只是修复之后两次正常重启都通了。

### 22:22 的启动：亮度键的键码改对

带上补丁 `0006` 的设备树，默认项 `linux-7.3.7-tyc4a`（`tyc4a-ser`）。用户反馈“亮度调节异常”：原因是这两个 ADC 按键在设备树里
是 F10/F11，而且用户态没有程序处理亮度键（xfce4-power-manager 在 modesetting 下调不了背光）。内核这边就是补丁 `0006`；
桌面这边是 `tyc4a-tuning` 1.4 的 `tyc4a-brightness-keys`。注入按键验证通过，**真实按键等用户确认**。
合盖息屏服务从 12-21 起因 ioctl 编码写反从未生效，一并修掉。经过和证据见 [`reports/brightness-7.3-20261226/`](../reports/brightness-7.3-20261226/README.md)。
同一次启动里键盘和触摸板的 USB Hub 自己断开过四次：内核每次给内屏面板上电（使能脚拉高后约 100 微秒）它都掉线，开机第 8 秒和每次亮屏各一次，接不接 HDMI 都一样（12-27 晚更正；之前“和 HDMI 有关”“不接 HDMI 不掉”都是量错了）；试过的绕法让内屏不出图，已撤回，问题没解决，见 [`reports/hub-drop-20261226/`](../reports/hub-drop-20261226/README.md)。

## 2026-12-28：加上 VDPU346（H.265 解码器）；12-29 夜上了机

**为什么加**：需求规格里 H.265 硬解是"必须"。RK3566 这颗 SoC 有 H.265 解码器（原厂叫 VDPU346），主线到 7.3 都没有它的驱动，
所以 7.3 上 H.265 一直是软解。调研和方案比较见 [`reports/video-plan-20261228/`](../reports/video-plan-20261228/README.md)。

**补丁从哪来**：linux-rockchip 邮件列表上 Daniel Golle 的系列第 6 版（2026-11-21，共 5 个补丁），7.3 和 7.4-rc 都还没合入。
从列表的网页存档（`lists.infradead.org`，2026 年 11 月，编号 080831–080836）取的正文，拼成 mbox 后 `git am`。
网页存档把邮件地址和 diff 里的 `@` 写成了 " at "，拼 mbox 时还原；第 4 个补丁在 `rk356x-base.dtsi` 里的上下文和这棵树对不上
（Z96A 的 eDP PHY 节点），手工按同一位置放进去，然后 `git am --continue`。

**做过什么检查（都在构建机上，没有上机）**：

| 检查 | 结果 |
| --- | --- |
| 编译（`JOBS=12 scripts/build.sh stage`，增量） | 通过。`rockchip-vdec.ko` 多了 `rockchip,rk3568-vdec` 这个别名；`-ser` 的 dtb 里有 `video-codec@fdf80100`、`iommu@fdf80800`、`sram@fdcc0000` 三个节点，时钟 400 MHz |
| 设备树绑定校验（`dt-check.sh`，四个变体） | 每个变体 3 条已知的 LED 告警，新节点没有报出。做了对照，见上面"验证过什么" |
| QEMU 冒烟（`smoke-test.sh`） | PASSED：安装脚本的启动项把内核起到 init 三次，守卫第三次回到 5.10；串口变体有串口控制台 |
| 从 `patches/` 重建（临时目录里跑 `prepare-tree.sh`） | 树对象和现在这棵逐字节一致（`79fde536…`），十一个补丁都干净打上，包括手工合过冲突的那个 |

**产物**：`out/tyc4a-kernel-7.3.7-tyc4a.tar.xz`，sha256 `b7d253e0…`，41.7 MB；
`rk3566-tyc4a-ser.dtb` sha256 `199cc394…`。

**上机的结果**（2026-12-29 夜；见下面“2026-12-29 夜”一节和 [`reports/vdec-overlay-20261229/`](../reports/vdec-overlay-20261229/README.md)）：

- 设备上的内核还是 12-26 编的那份（它的 `rockchip-vdec.ko` 不认 `rk3568-vdec`），所以三个节点用**设备树覆盖**在运行中加进去，
  解码器模块换上新包里那个。引导区和启动分区没动。TF 卡和 kexec 这两条路都不成（见下面两节）。
- `v4l2slh265dec` 在；1080p 的 H.265 硬解 **406–411 帧/秒，整机 CPU 约 15%**（软解 53–57 帧/秒、78%）；两段测试片硬解和软解**逐帧相同**；
  12000 帧连解内核日志没有报错。H.264 仍走 Hantro（两路同时解：H.265 354、H.264 55 帧/秒）。
  H.265 解码器的驱动一加载，`v4l2slh265dec` 就会出现；之前写的“已经带着”没说清这个条件。mpv 和 VLC（FFmpeg）用不上它。
- 已知的上游问题（v6 的说明信里写的）：FFmpeg 的 v4l2-request 路径不设 HEVC 的 ST/LT RPS 控制项，解出来是错的；
  一次解码错误可能以 IOMMU 页错误和 oops 收场，修复另在排队。**试的时候只放正常的码流，串口接着。**

## 2026-12-28–29：用 kexec 试启动，没做成；设备失联一天

卡槽被串口占用，没法插 TF 卡，我改用 kexec：新包的内核 Image 和设备上正在跑的逐字节相同（sha256 `60fb92c6…`），
五个补丁改的只是设备树（多三个节点）和一个模块文件，所以让同一个内核带新设备树再启动一次就够了，不动启动分区。
12-28 11:46 跳转。**会话完整起来了**（用户空间 9 秒，WiFi 18.5 秒关联），但没有拿到地址，SSH 进不去；
往串口发的字节也得不到回应（原因没查清；12-29 查到串口网页服务在适配器重插后不重设端口，见 [`tools/serialweb/README.md`](../tools/serialweb/README.md)），登录和 SysRq 都到不了板子。会话里没有“到点自动结束”，一直挂到 12-28 12 点多用户断电。
之后到 12-29 19:12 设备一次都没起来，19:12 正常启动（原因没查清，报告里有猜测）。试启动留下的东西 12-29 已全部清掉。
**H.265 没有量到。** 经过、证据和我犯的错在 [`reports/kexec-trial-20261228/`](../reports/kexec-trial-20261228/README.md)。

12-29 晚串口修好后又试了两次，结论是 **kexec 不适合在这块板子上试内核**（都在同一个报告里）：kexec-tools 2.0.29 默认走
`kexec_file_load`，`--dtb` 被忽略，所以两次会话跑的都是旧设备树；加 `-c` 之后原样使用给的 dtb，而源码编出来的 dtb 没有内存节点
（引导程序开机时填），新内核立刻 panic；panic 后的复位又让板子停在引导阶段，直到用户断电。当时新设备树没有上过机（12-29 夜用设备树覆盖上去了，见下一节）。

这一天查清的事（都有证据），脚本已经按这些改过：

- 看门狗在用户空间里不是保险：内核会给一个在跑、没人打开的看门狗持续喂狗。喂狗脚本当时每次都死（ioctl 请求号算错，
  方向位没左移 30 位），会话照样活了一个多小时。现在会话靠计时器结束（`TRIAL_MINUTES`，默认 15 分钟后重启）。
- 内核参数是 `handle_boot_enabled`，不是 `watchdog_handle_boot_enabled`；之前传错了，内核没认。
- `scripts/check-wdt-keep.sh` 拿内核头文件编出来的真实值对照脚本里的请求号；带旧错的副本会报 FAIL。
- 这台 Armbian 的 `/var/log` 在 zram 里（`armbian-ramlog`），每天和正常关机时才落盘，journald 上限 20 MB：
  断电结束的会话几乎不留日志。试启动的单元现在每分钟让 ramlog 落盘。平时排障也要记得这一条。
- `panel-edp.c:829` 的内核告警正常启动里也有，不是 kexec 带来的。

## 2026-12-29 夜：插着 TF 卡仍从 eMMC 启动；改走设备树覆盖

**卡这条路不通。** 试启动卡（`make-trial-sd.sh`）插上、断电重启，设备起来了，但跑的是 eMMC 的设备树（没有解码器节点）。
只读取出 eMMC 上的引导程序看：Armbian 的 U-Boot 2026.01，给 Z96A 编的，`boot_targets` 里 SD 卡确实排在最前，
但它的设备树里 SD 卡槽没有 `pinctrl-0`、没有 `cd-gpios`——焊盘不切到 SD 功能，每次开机都有的
`Card did not respond to voltage select -110` 就是它试卡失败。所以只放内核文件的卡它读不到，**现在没有救援卡**。
经过和证据见 [`reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)。
仓库里所有“插卡就从卡启动、拔卡就回 eMMC”的说法都已更正。

**换一条路：设备树覆盖。** 五个补丁改的只是三个设备树节点和一个模块文件，内核 Image 是同一个文件——那就不用再启动一次：
系统运行的时候把三个节点加进正在跑的那棵树，再从文件加载新的 `rockchip-vdec.ko`。内核配置里有 `CONFIG_OF_OVERLAY=y`，
但没有 configfs 那种接口，所以配了一个小模块 `dt-apply.ko`。不写引导区、不写启动分区、不装模块，卸载或重启即回。

| 文件 | 作用 |
| --- | --- |
| `dts/rk356x-vdec-overlay.dts` | 三个节点（`sram@fdcc0000`、`video-codec@fdf80100`、`iommu@fdf80800`），和补丁 0010、0011 逐字一致，做成覆盖；引用 `cru`、`power` 两个符号 |
| `scripts/make-vdec-overlay.sh <设备的设备树.dtb>` | 编覆盖文件（cpp 参数和 `dtc -@` 和内核编自己的设备树一样）、对着 `build/` 编 `dt-apply.ko`，然后核对。产物在 `out/vdec-overlay/` |
| `scripts/check-dtbo.py`、`scripts/dtlib.py` | 核对：用 `fdtoverlay` 把覆盖并到设备那棵树的副本上，要求其余节点一字不变，三个节点和内核构建产物的一样（按引用指向的节点比，不比 phandle 的编号和属性的顺序）。`dtlib.py` 是它和 `graft-dtb.py` 共用的读设备树代码 |
| `deploy/dt-apply/dt-apply.c` | `insmod dt-apply.ko dtbo=<文件>`：读文件、调 `of_overlay_fdt_apply()`，`rmmod` 时撤掉。加不上就 `insmod` 失败，不留东西 |
| `scripts/smoke-test-dt-apply.sh` | QEMU 里用 `out/<版本>` 那份 Image（和设备上的是同一个文件）试这个模块 |
| `deploy/vdec-trial.sh` | 上机：`--pack` 在构建机上打成 `trial.tar.gz`；设备上 `--check`（只读）→ `--apply`（覆盖，再加载新的解码器模块）→ `--measure`（`v4l2slh265dec` 在不在，h265 片子的帧率）→ `--takeback`。文件放 `/root/tyc4a-vdec-trial/` |

**构建机上验证到的**（[`reports/vdec-overlay-20261229/`](../reports/vdec-overlay-20261229/README.md)）：设备那棵树有 `cru`、`power` 两个符号；
覆盖并进去以后其余节点不变，三个节点和内核构建产物的一样，`dt-validate` 的告警和设备那棵树相同（都是已知的 LED 那几条）。
故意改错一处时钟频率、故意引用不存在的符号，核对都抓住了。`dt-apply.ko` 在 QEMU 里的冒烟通过：加得上，节点和平台设备出现。

**上机（12-29 23:44 起，等级：已验证）**：覆盖加上，`/dev/video5: rkvdec`，`v4l2slh265dec` 在。1080p 的 H.265 硬解 406–411 帧/秒、整机 CPU 约 15%，
两段测试片和 FFmpeg 软解逐帧相同（sha256），12000 帧连解没有报错。之后装成开机服务 `tyc4a-vdec.service`（只动根文件系统：
`/lib/modules/<版本>/extra/dt-apply.ko`、`/lib/firmware/tyc4a/rk356x-vdec.dtbo`、换掉 `rockchip-vdec.ko`（旧的留着）、一个单元），
12-30 00:20 那次启动设备日志写着 `decoder up: video5`，一秒内完成。

**两件要记住的事**：
- **覆盖不能在运行中撤。** 旧版脚本撤过一次，内核先 WARN 再 oops（`__device_link_del`，来自 `rk_iommu_release_device`），系统没死。
  现在 `dt-apply.ko` 加载后不许卸载，`vdec-trial.sh --stop` 只卸解码器模块，回来靠重启。
- **重启后连不上 SSH，不等于设备没起来。** 12-30 00:20 重启后 13 分钟里 ping 通、22 端口连不上，我当时判断成“服务让设备起不来”，错了：
  设备日志显示服务 00:20:04 就完成了、`sshd` 00:20:07 在监听，只是我的连接一个都没到过它。原因没查到，报告里有经过。

## 还没有验证的

按风险从高到低。写**已上机**的是 2026-12-26 晚在设备上看到的，其余还没有结论：

| 项目 | 为什么有风险 |
| --- | --- |
| 能不能启动 | **已上机**：冷启动和从 5.10、从 7.3 热重启都起来过。补丁 `0003`（eMMC）是最初的怀疑，没有被证实，带着它的内核在设备上 eMMC 正常 |
| eDP 内屏 | **已上机**（19:57）：1920x1080 输出，X 用 Panfrost 加速。面板 BOE 0x07c9 不在驱动表里，用的是保守时序。亮度键**注入验证通过**（补丁 `0006` + 桌面适配包 1.4，真实按键等用户确认）；休眠唤醒没试。亮屏时面板上电会让键盘的 USB Hub 掉线 1.5 秒，没解决（绕法让内屏不出图，已撤回），见 [`reports/hub-drop-20261226/`](../reports/hub-drop-20261226/README.md) |
| HDMI | **接了显示器**（12-26 晚）：X 里 `HDMI-1 connected 1920x1080+1920+0`，和内屏并排输出；**画面本身等用户确认** |
| 充电芯片 | **已上机**：`bq257xx` 绑上了，电量计 97%、Charging，PD 合同在读。OTG 对外供电的电压范围按 TI 的算，没试过对外供电 |
| 功放和耳机 | 声卡和控件都在；12-26 晚放了扬声器、耳机两段测试音和录音回放，**听到什么等用户说**。驱动的插孔开关报"没插耳机" |
| 启动后的引脚初始状态 | Type-C 和充电芯片的中断脚、`hp_en`、`hp_mic_det` 的 hog：读数在（见 `check-kernel.sh` 的 audio and interrupt pins 一行），和 6.18 的写法一致 |
| ramoops 能不能留到下一次启动 | 注册成功，但到现在没有留下过记录（几次失败都不是 panic），**没有验证过能读到** |
| 重启 | 正常 `reboot` 通了两次（看门狗上弦和不上弦）；19:46 卡死过一次，见上 |
| 视频解码 | **已上机**（`reports/vpu-7.3-20261226/`）：Hantro 的 H.264 / MPEG2 / VP8 硬解经 GStreamer `v4l2codecs` 可用，对齐 16 行的分辨率 CPU 几乎不占；1080p 因元件的软件整帧拷贝变慢（用户态的事，12-28 修掉了）。**H.265：VDPU346 的驱动补丁 `0007`–`0011`，12-29 夜用设备树覆盖上了机，1080p 硬解 406–411 帧/秒**，见“2026-12-29 夜”一节。VP9 / AV1 主线在 RK3566 上没有驱动 |
| VDPU346（H.265） | **已上机**（12-29 夜）：406–411 帧/秒，CPU 约 15%，两段测试片和软解逐帧相同。**桌面播放**（12-30 上午）：1080p30 是 30 帧/秒不丢；1080p60 屏幕上 36.6 帧/秒、每秒丢 10 帧，卡在显示那一段（C 项）。**10 位（Main 10）**：能解，画面正确，和 FFmpeg 在 8 位精度下相同。面板上的画面只能靠眼睛看（这套显示栈截不了屏）。**休眠**：12-30 试了两次（`rtcwake`），设备进去就没出来——串口到 `Suspending console(s)` 为止，没有恢复输出，RTC 闹钟和按键都没用，用户断电重启才回来。这台机器不要休眠（系统本来也 mask 了 sleep）；卡在哪不知道，要查得加 `no_console_suspend initcall_debug`；和这次的解码器改动有没有关系没分清。已知的上游问题还在：解码出错可能以 IOMMU 页错误甚至 oops 收场（上游的修复不在这五个补丁里），所以只放正常的码流。覆盖不能在运行中撤（会 oops） |
| 日常用的 `tyc4a` 变体 | 现在默认项是 `tyc4a-ser`（串口在，SD 卡槽不能用）。不带串口的 `tyc4a` 变体**还没在设备上启动过** |
