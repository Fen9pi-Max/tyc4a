# dts-5.10-bsp：Rockchip 5.10.160 BSP 内核的板级设备树

记录时间 2026-12-19；作者 ZCode（GLM），执行端 user。

这里是在 unifreq `linux-5.10.y-rk35xx`（5.10.160）上为 TYC4A 写的板级设备树。
板上在跑的系统（内核 `5.10.160 #3`）用的就是这一套，2026-11-28 从设备上取的快照在
[`reports/device-snapshot-5.10-20261128/`](../reports/device-snapshot-5.10-20261128/)。

硬件事实取自设备自带 Android 固件里的 dtb（compatible `rockchip,rk3566-telecom-notebook`），
板级骨架参照了同门机型 Z96A 的 `rk3568-z96a.dts`。

## 文件

| 文件 | 内容 |
| --- | --- |
| `rk3566-tyc4a.dts` | 完整功能版（1403 行）。SD 卡槽可用，控制台走 fiq-debugger。 |
| `rk3566-tyc4a-ser.dts` | 在上面的基础上把 UART2 的 M1 引脚组复用到 SD 卡槽焊盘（DAT0=TX、DAT1=RX，1500000 波特），关掉 SD 卡槽；Type-C 口按 KVM 部署固定（见下）。板上实际使用的是这一份。 |
| `rk3566-tyc4a.dtb`、`rk3566-tyc4a-ser.dtb` | 上面两份的编译产物，取自内核树 2026-10-27、10-28 的构建。 |
| `history/` | 2026-10-20 排障期的实验变体（`-a/-b/-c` 及各自的 ser 版、`ser-lean`），只作留档，不要部署。 |

## 板级要点

每一项都有当时的寄存器读数、串口日志或枚举记录，出处列在右边。
PORTING-HISTORY 指 [`docs/PORTING-HISTORY.md`](../docs/PORTING-HISTORY.md)。

| 项目 | 做法 | 出处 |
| --- | --- | --- |
| eMMC | `&sdhci` 补上 `emmc_bus8/clk/cmd/datastrobe` 引脚组；关掉 `&sfc`（板上没有 SPI NOR，它的引脚组和 eMMC 撞在同一组 GPIO1_B4–C3 上） | PORTING-HISTORY §5，[EMMC-FIX.md](../reports/emmc-fix-20261020/EMMC-FIX.md) |
| GPIO bank | 从原厂 dump 换算引脚时 D 段（0x18–0x1f）被误当成 C 段，共 5 处。SC8886 中断、OTG 使能、HUSB311 中断因此撞在 eMMC 数据脚上 | 同上 |
| USB 供电 | 主机口 VBUS 使能是 GPIO0_A6（不是 B6）。改对之前 USB 总线上一个设备都没有 | PORTING-HISTORY §6.2 |
| NPU | RK3566 没有这颗硅片，关掉 `&rknpu`，否则启动即 panic | PORTING-HISTORY §5 |
| WiFi（RTL8822CS） | `sdmmc1` 上不写 `sd-uhs-sdr104`：原厂没有 1.8V IO 切换，写了会在 CMD11 超时处卡死 | PORTING-HISTORY §7.1 |
| 蓝牙（RTL8822CS） | 走 UART1 上的 H5 serdev；使能脚的属性名必须是 `enable-gpios` | PORTING-HISTORY §7.5 |
| 充电（SC8886） | `southchip,sc8886`，用树内的 bq25700 驱动；`extcon` 指向 `&usb2phy0`（BC1.2），不是 `usbc0` | PORTING-HISTORY §7.3 |
| 电量计（CW2015） | `cellwise,cw2015`，并把原厂的 64 字节电池曲线作为 `cellwise,battery-profile` 注入 | PORTING-HISTORY §7.2 |
| 指示灯 | 三色充电灯（GPIO4_C2/C3/C4）用 gpio-leds，由用户态 `charge-led.sh` 驱动；电源灯 GPIO0_B7 走 pwm-leds | PORTING-HISTORY §7.4、§11.3 |
| Type-C（HUSB311） | 用 `richtek,rt1711h`（HUSB311 是 RT1711H 的 pin-to-pin 兼容件），弃用 SDK 的 husb311 驱动 | PORTING-HISTORY §8.2 |
| OTG 控制器 | `dwc3` 只挂 `usb2-phy`（原厂 Type-C 是纯 USB2），并开 `usb-role-switch` | PORTING-HISTORY §8.1 |
| GPU | 给 panfrost 一张主线格式的 OPP 表；BSP 的 leakage 风格表会被 opp core 拒绝 | PORTING-HISTORY §11.1 |
| eDP 内屏 | 面板使能 GPIO0_C4，背光使能 GPIO0_C7，PWM4 调光，时序取自原厂 dump | 文件头注释 |
| 崩溃现场 | `ramoops@110000` 作为 pstore 后端 | 文件 |

## ser 变体里的 KVM 配置

`rk3566-tyc4a-ser.dts` 对 Type-C 和 OTG 做了两件事，文件里的注释写明了原因：

- `&usbdrd_dwc3`：`dr_mode = "peripheral"`，去掉 `usb-role-switch` 和 `port`。数据角色不再跟随 CC 协商。
- `&usb_con`：`data-role`、`power-role` 保持 `dual`，`try-power-role = "sink"`。不做成 sink-only 的原因见文件注释：有些被控机只有收到 VBUS 才会打开主机口。

这部分对应的排障过程在 PORTING-HISTORY §14（dwc3 崩溃）和 §15（OTG 角色死锁）。

## 使用时注意

- 这两份 dts `#include` 的头文件只有 BSP 树里才有。要编 dtb 先用 [`kernel-5.10/scripts/prepare-tree.sh`](../kernel-5.10/README.md)
  重建内核源码树，再运行 `kernel-5.10/scripts/build.sh`。这里的文件是补丁里那几份的副本，内容相同，方便直接阅读；
  改动以 `kernel-5.10/patches/` 里的补丁为准。
- ser 变体下 SD 卡槽和串口互斥，系统必须装在 eMMC。
- 换 dtb 不需要重刷：挂载启动分区直接替换文件即可。部署后按三步核对（挂载之后再写、写后比对校验值、重启后看 `/proc/device-tree`），否则很容易出现"改了没生效"的假部署（PORTING-HISTORY §15）。
