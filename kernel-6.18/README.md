# TYC4A 6.18 内核

> 收录说明：本文从本地工作目录 `tyc4a-kernel-6x/` 收录，写于 2026-12-01，是该目录 README 的副本。相对原稿只改了四处：指向其它文档的链接、`linux/` 源码树的来源（改为先运行 `scripts/prepare-tree.sh`）、目录一节、末尾的网络说明。之后的状态见 [../docs/STATUS.md](../docs/STATUS.md)。

TYC4A（RK3566 天翼云笔记本）的 6.x 内核移植。目标是取代现在跑的
Rockchip 5.10.160 BSP 内核，同时保住板上的全部功能。

**状态：首次启动失败，原因还没有定位，设备等救援卡恢复。** 6.18 已经装到
设备上并设为默认项，但重启后设备一直没有回到网络（局域网和 FRP 中转都没有，
ARP 也不应答），首启保护也没有回退——说明它卡在了保护生效之前：内核最早期，
或者 initramfs 找不到根。这块板子在 5.10 上首启时 eMMC 就是最大的坎（见
[`../docs/PORTING-HISTORY.md`](../docs/PORTING-HISTORY.md) 第 5 节），而现用的 initramfs 找不到根会无限重启，
所以 eMMC 在 6.18 下没枚举出来是目前最可能的解释，但没有日志不能下结论。

构建、设备树 schema 校验、部署脚本、QEMU 冒烟和 kexec 测试都通过了，QEMU
模拟不了 RK3566 的外设，所以这些只能证明"能编译、能启动到用户态"。

下一步用**救援 + 诊断卡**（见下面"救援和诊断卡"）：U-Boot 优先从 TF 卡启动
（**2026-12-29 更正：实测不成立**，只放内核文件的卡这台机器不读，见 [`../reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)），
卡上默认是已知能启动的 5.10，另有一个把内核日志送到构建机的 6.18 诊断入口。

第二轮拿同门机型 Z96A 的主线移植（`ref/z96a`，同一块主板思路、同样的 eDP /
SC8886 / HUSB311 / RTL8822CS）逐项对照，修掉了内屏的两个致命问题和几处引脚
状态。第一轮打出的包里内屏点不亮，请用现在这个包。

## 基线

| 层 | 内容 |
| --- | --- |
| 内核 | kernel.org linux-6.18.65（SHA256 已对 kernel.org 校验） |
| 补丁 | Armbian `rockchip64-6.18` 补丁集 217 个，全部干净打上；在本仓库里是 `baseline/0001-armbian-rockchip64-6.18.patch`（补丁集叠加后的结果，原样导出） |
| 配置 | Armbian `linux-rockchip64-current` 配置 + `configs/tyc4a-6.18.fragment` |
| 移植 | 11 个提交，在本仓库里是 `patches/` 下的 11 个补丁，见下表 |

内核 release 是 `6.18.65-tyc4a`，模块目录 `/lib/modules/6.18.65-tyc4a/`。

选这条基线的原因：它和你手上那份 Armbian 26.8.3 镜像里的 6.18.45 内核同源，
Armbian 的补丁带来了 VOP2、DW-HDMI、rkvdec2、Hantro 等驱动；而纯主线没有
RK3568 的 eDP，也没有 SC8886 可用的充电驱动。

## 移植内容

| 功能 | 做法 | 提交（`linux/` 仓库） |
| --- | --- | --- |
| eDP 内屏 | Analogix DP 核心和 Rockchip 胶水加 RK3568 芯片类型，配置 PHY 时传通道数；NANENG eDP PHY 驱动从 5.10 BSP 搬来；dtsi 加控制器和 PHY 节点 | `558463e`、`88936ab`、`9f4f311` |
| SC8886 充电 / OTG 供电 | `bq25700_charger.c` 从 5.10 BSP 搬来并适配 6.18 接口 | `558463e`、`08ea5c1` |
| HUSB311 Type-C | `tcpci_rt1711h` 增加 `hynetek,husb311`（只差 VID） | `ee3121c` |
| 耳机检测 / 扬声器使能 | 直接在 RK817 codec 驱动里实现，不再用 BSP 的独立耳机驱动 | `146bc0c` |
| 板级设备树 | 按主线 binding 重写，四个变体 | `c380864`、`f96ddb2`、`f443f9d`、`2eefe0a` |
| 面板 | 认识 Z96A 的 BOE NV140FHD-N43；按 EDID 匹配，对不上没有影响 | `9f4f311` |

`25bd396` 是 Armbian 补丁集，`8823f98` 是原始源码。

充电驱动在搬运时顺带修了 5.10 上记录在案的两个问题：

- 充电状态每次从芯片实时读取。原来用的是事件时缓存的值，所以恒报"放电"。
- 适配器重插后自动恢复充电电流。原来靠 `charge-led.sh` 守护补写，现在内核自己做。

四个设备树变体：

| 文件 | 用途 |
| --- | --- |
| `rk3566-tyc4a.dts` | 完整功能，Type-C 双角色 |
| `rk3566-tyc4a-ser.dts` | 串口控制台走 UART2 M1（SD 卡焊盘），SD 卡槽不可用 |
| `rk3566-tyc4a-kvm.dts` | USB 控制器固定为设备角色 |
| `rk3566-tyc4a-kvm-ser.dts` | 上面两条同时成立，即 5.10 现网的部署配置；首次启动用它 |

脚本里的变体名是去掉 `rk3566-` 的后半段：`tyc4a`、`tyc4a-ser`、`tyc4a-kvm`、
`tyc4a-kvm-ser`。

### 5.10 的经验不能直接搬到主线

对照时发现的几处问题都出自同一个原因，以后改这块板要记住：

- **5.10 BSP 从不关时钟**，它的 eDP 驱动甚至不申请任何时钟，所以 BSP dtsi 里的
  时钟名只是摆设。主线会在启动末尾关掉没人用的时钟，每个时钟都得由驱动显式
  打开。eDP 控制器的 `dp` 时钟因此必须是 `CLK_EDP_200M`，而不是 BSP 写的
  24 MHz 参考时钟。
- **不是设备的节点，它的 `pinctrl` 不会被应用**。PMIC 下的 `codec` 子节点就是
  这种情况，耳机检测脚的上拉要挂在 PMIC 节点上。
- 主线 binding 要求的写法和 5.10 相反时以主线为准：PWM 的 `pinctrl-names`、
  蓝牙节点的 GPIO 名、SDIO 不写 1.8V 的 `vqmmc-supply`。

## 和 5.10 的差异

这些是有意或不得不的变化，上机时不要当成故障：

- **CPU 最高 1.8 GHz**。主线 OPP 表到 1.8 GHz；5.10 BSP 表里有 1.99 GHz 一档，这次没有加。
- **GPU 有完整六档调频**（200–800 MHz）。5.10 上是单点定频，桌面包里的温度守卫对 GPU 降频因此不生效；6.18 上生效。
- **UDC 名字变了**：`fcc00000.dwc3` → `fcc00000.usb`。`usbdisk-gadget.sh` 已改成运行时发现；One-KVM 本来就是动态发现的，不受影响。
- **没有 fiq-debugger**。串口控制台是普通的 `ttyS2`（ser 变体）。
- **没有 sdlog**。启动参数里的 `sdlog.*` 被安装脚本去掉；ramoops 保留并内建。
- **VPU 走 V4L2**。MPP 不存在，`rockchipmpp` GStreamer 插件失效。内核提供 Hantro（H.264/VP8/MPEG2 解码）和 rkvdec2（H.264/H.265 解码），要用 GStreamer 的 V4L2 无状态解码器。
- **系统休眠（suspend-to-RAM）预计不可用**。5.10 BSP 负责协调 RK3568 休眠的 `rockchip_suspend` 驱动这次没有搬，是否还能合盖休眠没有验证。先在电源管理里把"合盖"设成只关屏。
- **标准 USB 口输入限流 500 mA**，PD 充电器和专用充电口仍是 3 A。5.10 的 dts 三种口都是 3 A，弱电源下靠 `charge-led.sh` 守护事后改小。
- **WiFi 禁用深度省电**。安装脚本会放一个 `/etc/modprobe.d/tyc4a-rtw88.conf`（`disable_lps_deep=y`），Z96A 用同一款模块和驱动，带这个 workaround。代价是待机功耗略高。两个内核的驱动都有这个参数，文件在 5.10 下也无害。
- **6.18 内核支持 kexec**（5.10 的不支持），见下面"之后的迭代"。
- LED 的 sysfs 名字（`charge-led-l/g/w`、`work`）保持不变，守护脚本不用改。

## 构建

内核源码树 `linux/` 不在本仓库里，它是三层叠起来的：kernel.org 的 6.18.65 → Armbian 补丁集 → 11 个移植提交。第一次先把它重建出来（脚本会校验源码包的 SHA256，再逐层打补丁，每层一个提交）：

```sh
scripts/prepare-tree.sh /path/to/linux-6.18.65.tar.xz   # 生成 linux/
JOBS=4 scripts/build.sh stage
```

`scripts/prepare-tree.sh` 的说明见 [baseline/README.md](baseline/README.md)。

产物在 `out/`：

| 文件 | 内容 |
| --- | --- |
| `out/6.18.65-tyc4a/` | 内核、四个 dtb、模块、部署脚本 |
| `out/tyc4a-kernel-6.18.65-tyc4a.tar.xz` | 上面整个目录，传到设备用 |
| `out/diag/diag.cpio.gz` | 诊断 initramfs（`scripts/make-diag-initramfs.sh`） |
| `out/tyc4a-rescue-diag.img` | 救援 + 诊断 TF 卡镜像（`scripts/make-diag-sd.sh`） |

构建机内存紧的话把 `JOBS` 调小：`JOBS=4` 峰值约 1.6 GB。脚本在有 systemd 的机器上
把编译放进带内存上限的 cgroup，内存不够时只杀编译器。

每次重编之后先过两道离线检查，再上机：

```sh
scripts/smoke-test.sh --kexec   # 内核镜像在 QEMU 里能启动到用户态，并能被 kexec 切入
make -C linux O=../build ARCH=arm64 CHECK_DTBS=y rockchip/rk3566-tyc4a.dtb   # 设备树 schema
```

前者需要 `qemu-system-arm`、静态链接的 busybox，`--kexec` 另需 `kexec-tools`、
`dtc`、`fdtoverlay`；后者需要 dtschema，本目录的 `.pytools/` 里装了一份，运行前
把它加进 `PATH` 和 `PYTHONPATH`。设备树 schema 对视频解码器节点有 5 条
`reset-names` 告警，是 Armbian 补丁自己的 dtsi 和绑定文档不一致，与本板无关。

## 部署

整个过程不覆盖正在运行的 5.10：新内核和旧内核在启动分区并存，靠 extlinux 菜单切换。

```sh
# 构建机 → 设备
scp out/tyc4a-kernel-6.18.65-tyc4a.tar.xz root@<设备>:/root/
ssh root@<设备>
mkdir /root/kernel-6x && tar -xJf /root/tyc4a-kernel-6.18.65-tyc4a.tar.xz -C /root/kernel-6x
cd /root/kernel-6x
```

### 1. 先做救援卡（不要跳过）

现用 U-Boot 的启动顺序在配置上是 TF 卡在 eMMC 之前（**2026-12-29 实测：只放内核文件的卡它读不到，这张救援卡不成立**，见 [`../reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)）。把**现在能启动的**内核做到一张 TF 卡上，
新内核起不来时插卡即可回到旧内核。这张卡同时是诊断卡，见下面"救援和诊断卡"：

```sh
scripts/make-diag-sd.sh              # 构建机上：生成 out/tyc4a-rescue-diag.img
dd if=out/tyc4a-rescue-diag.img of=/dev/<TF卡> bs=4M conv=fsync
```

建议先实际验证一次：插卡重启，确认进入旧内核后拔卡。在设备上现场生成只有 5.10
的简化版用 `./make-rescue-sd.sh`。

### 2. 第一次启动是一次"试运行"

U-Boot 不保存环境变量、不记启动次数，设备的 5.10 内核也不支持 kexec，引导
层没有任何回退。所以回退放在内核这一侧：

```sh
./install-kernel.sh --variant tyc4a-kvm-ser   # 装模块、加启动条目；默认启动项不变
./install-kernel.sh --set-default             # 切换默认启动项，开始试运行；然后重启
```

`--set-default` 同时装上"首启保护"（`6x-trial-guard.sh`）并在启动分区放一个
标记。6.18 每次启动都会经过它：

- 启动后 **15 分钟内没有确认**，就把默认启动项改回 5.10 并重启。
- **连续第三次启动**都没有确认（例如崩溃后反复重启），立即回退。
- 试运行期间 systemd 开着硬件看门狗（60 秒）：系统启动到一半卡死会被复位，
  复位算一次启动，所以卡死三次也会回退。

确认就是在 6.18 上执行一次：

```sh
cd /root/kernel-6x && ./install-kernel.sh --confirm
```

之后标记、保护服务、看门狗配置全部撤掉，6.18 成为正式的默认项。

**保护管不到的范围比它看起来大**（首次启动就是这样失败的）：它要等内核起来、
initramfs 把根挂上、systemd 跑到计数那一步才开始工作。内核早期卡死，或者
initramfs 找不到根（这块板的 initramfs 此时会无限重启），都到不了它。所以首次
启动一个新内核时，真正靠得住的回退是插在卡槽里的救援卡，而不是这个保护。
保护的价值在于之后的试运行：内核能起来但功能有问题（比如没有网络）时，自动
回到上一个内核，不用人到设备旁边。

`--variant` 可选 `tyc4a`、`tyc4a-ser`、`tyc4a-kvm`、`tyc4a-kvm-ser`；不带
`--variant` 重跑时沿用上一次的变体。

试运行结束前别删 `/root/kernel-6x`：`--confirm` 用到的脚本在里面。

### 3. 验证

```sh
./check-kernel.sh          # 逐项报告板上每个功能的状态
./check-kernel.sh --list   # 没绑上驱动的设备、延迟或失败的探测、内核报错
```

### 4. 之后的迭代用 kexec，不再动引导

6.18 启动成功一次以后，每一轮内核改动都可以先在运行中的系统里用 kexec 切入
新内核。引导分区不变：新内核崩溃会由 `panic=15` 重启回已装好的 6.18，卡死
则断电重启，起来的同样是已装好的 6.18。

在构建机上先给新内核的 dtb 补上设备当前的内存大小和保留区：

```sh
scp -P <端口> root@<设备>:/sys/firmware/fdt /tmp/live.dtb
scripts/make-kexec-dtb.py out/6.18.65-tyc4a/dtb/rk3566-tyc4a.dtb /tmp/live.dtb /tmp/kexec.dtb
```

再到设备上：

```sh
./install-kernel.sh                 # 新内核若带来新模块，先让它们落盘
./kexec-boot.sh Image-6.18.65-tyc4a /tmp/kexec.dtb
```

设备上需要 `kexec-tools`（`apt-get install kexec-tools`）。

### 5. 回退

- 新内核能启动：`./install-kernel.sh --set-default=previous`，重启。
- 试运行期间没去确认：什么都不用做，到时间自动回退。
- 新内核起不来：插救援卡启动，进系统后同样执行上一条，或直接编辑启动分区上的
  `extlinux/extlinux.conf`（安装前的原文件备份在 `extlinux.conf.before-6x`）。

## 救援和诊断卡

`scripts/make-diag-sd.sh`（构建机上运行）生成 `out/tyc4a-rescue-diag.img`，
一张三个启动项的 TF 卡镜像。原以为 U-Boot 先找 TF 卡，只要卡在卡槽里，设备就
从卡启动，eMMC 上是什么都无所谓（**2026-12-29 实测不成立**，见 [`../reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)）：

| 启动项 | 内容 |
| --- | --- |
| `rescue-sd`（默认） | 设备现在跑的 5.10 内核 + initramfs，设备树用基础版，**卡槽在系统里可用**，所以从运行的系统里就能读写这张卡 |
| `rescue` | 同上，设备树用 ser 版（串口在 SD 焊盘上），和设备平时的配置一样 |
| `diag` | 6.18 内核 + 诊断 initramfs（`deploy/diag/init`） |

`diag` 不启动真正的系统。它把内核看到的情况整理成报告，在 `192.168.68.160`
上等构建机来取，并在 `telnet 192.168.68.160 2323` 留一个 root shell：

- 构建机上 `scripts/diag-listen.py` 接收四路信息：`9998/tcp` 完整报告（内核日志、
  eMMC/USB/网卡/稳压器/中断的状态、eMMC 和 SD 控制器的寄存器）、`9999/tcp`
  诊断过程的日志流、`6666/udp` 内核消息（诊断启动后由 initramfs 通过 configfs
  打开 netconsole）、`2323` 上的 shell。
- 报告同时留一份在存储上：有卡时写到卡上 `diag/` 目录，没有卡时写到 eMMC
  启动分区的 `6x-diag/` 目录（只新增文件，不动启动菜单）。所以只要 eMMC、SD、
  USB 三者里有一个能用，报告就拿得到。
- **`diag` 一启动就把卡的默认项改回 `rescue-sd`**，所以下一次启动不会再用
  6.18。要再试一次，在卡上的 `extlinux/extlinux.conf` 里把 `default` 改成
  `diag`。从 `rescue-sd` 启动的 5.10 里就能改，于是迭代不需要再碰卡。
- 没有网络时 3 分钟后重启，有网络时 1 小时后重启。重启是热复位，这段内核
  日志会留在 ramoops 里，下一次启动的系统从 `/sys/fs/pstore` 能读到（两边的
  ramoops 节点相同）。这是三个存储都不能用时的最后一道线索。
- 在 shell 里 `mount /dev/mmcblk0p2 /newroot && touch /run/go` 才切到真正的
  系统。

构建机上的接收端装成了开机自启的服务 `tyc4a-diag-listen.service`
（单元文件在 `/etc/systemd/system/`，监听所有网卡上的这三个端口，只是把收到的
数据写进文件）。整个事情结束后删掉它：

```sh
systemctl disable --now tyc4a-diag-listen.service
rm /etc/systemd/system/tyc4a-diag-listen.service && systemctl daemon-reload
```

收到的东西在 `out/diag/received/`。

netconsole 不能写在内核命令行上：这个内核只在启动早期尝试一次，那时 USB
网卡还没枚举出来，之后不会重试。诊断 initramfs 里用的是网卡就绪后再通过
configfs 建立目标。

这几样都在 QEMU 里验证过能工作（initramfs 流程、报告回传、日志流、telnet
shell、netconsole）。QEMU 的测试里顺带发现并修掉了三个会让诊断白跑的问题：
initramfs 少了 `/bin/sh` 软链导致 init 起不来；`/dev/pts` 建在 devtmpfs 挂载
之前被盖住导致 telnet 分配不了终端；netconsole 不能写在内核命令行上。QEMU 没有这块板子的外设，所以诊断入口本身能不能在板子上
走到网络这一步，要等上卡才知道；走不到的话，它 3 分钟后重启，拔卡即回 5.10（**2026-12-29 实测：这台机器不读只放内核文件的卡，这一条不成立**，见 [`../reports/sd-card-boot-20261229/`](../reports/sd-card-boot-20261229/README.md)）。

## 待上机确认

按风险从高到低。每一项都对应 `check-kernel.sh` 里的一行。

| 项目 | 为什么有风险 | 看什么 |
| --- | --- | --- |
| eDP 内屏 | RK3568 eDP 控制器和 PHY 的组合没有在 6.18 上跑过；两个致命问题是靠对照别的移植找出来的，不保证没有第三个。面板走 AUX 读 EDID，读不到时回落到固件里的时序 | `eDP panel: connected`、`eDP clock users`、`eDP panel (EDID name)` |
| SC8886 充电 | 驱动是搬过来的，充电电流恢复逻辑是新加的 | `charger status`、`battery (%)`，插拔适配器各看一次 |
| OTG 对外供电 | 靠搬过来的驱动置升压模式并拉高 GPIO1_D3，这条路径在 6.18 上没有跑过 | 接被控机时 `VBUS output (OTG): enabled` |
| Type-C 角色切换 | 6.18 的 dwc3 role switch 代码和 5.10 差异很大，5.10 上的三处崩溃补丁没有也不该搬过来 | 重绑压力测试：反复插拔、`One-KVM` 重载 gadget |
| 耳机检测 / 扬声器 | 走的是新写的 codec 内建路径。GPIO3_A6 在原厂固件里一直拉高，作用没有文档（Z96A 上是功放使能），这里保持了拉高 | 插耳机看 `headphone jack control`，听扬声器是否静音；开机后放一段声音 |
| Type-C、充电器的中断 | Z96A 的引导加载器把 HUSB311 的中断脚留成输出，导致驱动申请中断失败。本板已把两个中断脚固定为输入，是否真的需要不知道 | `Type-C interrupt`、`charger interrupt` |
| TF 卡 | IO 电平固定 3.3V，只开了高速模式 | 插卡后 `TF card: card present` |

如果 eDP 起不来，先用 HDMI 显示继续排查，串口版变体配合 SD 转串口卡能拿到完整日志。

## 目录

```
baseline/   Armbian 补丁集（一个补丁）和重建源码树的说明
patches/    11 个移植补丁，一个提交一个
linux/      内核源码（不在本仓库，由 scripts/prepare-tree.sh 重建；重建后每一步一个提交，可逐个回退）
configs/    定稿配置和增量片段
scripts/    build.sh、stage.sh、prepare-tree.sh、smoke-test.sh、make-kexec-dtb.py、
            make-diag-initramfs.sh、make-diag-sd.sh、diag-listen.py、pin-diff.py
deploy/     设备上用的脚本：安装、首启保护、救援卡、自检、kexec、U 盘 gadget；
            diag/init 是诊断 initramfs 的启动脚本
out/        产物
build/      构建目录
src/        可选：放内核源码包 linux-6.18.65.tar.xz（scripts/prepare-tree.sh 不带参数时从这里取）
.pytools/   dtschema（设备树 schema 检查用），pip --target 安装
ondevice/   设备快照：scripts/make-diag-sd.sh 要用到从板上 5.10 系统取来的
            initramfs 和 ser 设备树副本，放在这里（文本快照在
            ../reports/device-snapshot-5.10-20261128/）
```

## 网络说明

脚本里写死的几个地址要按自己的环境改，它们都能用环境变量覆盖（见各脚本开头）：诊断入口回连的构建机地址（默认 `192.168.68.57`）和它的网卡 MAC，设备在诊断时使用的地址（默认 `192.168.68.160`）。`scripts/make-diag-sd.sh` 还写死了救援项的根分区 PARTUUID 和板上内核文件的校验值，换一块板子要一并改掉。
