# dts-6.18-linux：Linux 6.18 内核的板级设备树

记录时间 2026-12-19；作者 ZCode（GLM），执行端 user。

基线是 kernel.org 6.18.65 加 Armbian `rockchip64-6.18` 补丁集。设备树按主线 binding 重写，
没有沿用 5.10 BSP 的写法。

**这一套还没有在板上启动成功。** 构建、设备树 schema 校验、QEMU 冒烟和 kexec 测试都过了，
但 2026-12-01 的首次实机启动失败，原因没有定位，见 [STATUS.md](../docs/STATUS.md)。

## 文件

四个变体共有一份基础文件：

| 文件 | 用途 |
| --- | --- |
| `rk3566-tyc4a.dts` | 完整功能，Type-C 双角色（1104 行） |
| `rk3566-tyc4a-ser.dts` | 串口控制台走 UART2 M1（SD 卡焊盘），SD 卡槽不可用 |
| `rk3566-tyc4a-kvm.dts` | USB 控制器固定为设备角色 |
| `rk3566-tyc4a-kvm-ser.dts` | 上面两条同时成立，即 5.10 现网的部署配置；首次启动用它 |
| `shared-files.patch` | 移植对两个共享文件的改动：dts Makefile 登记四个 dtb；`rk356x-base.dtsi` 加 eDP 控制器（`rockchip,rk3568-edp`）和 PHY（`rockchip,rk3568-edp-phy`）节点 |

根 compatible 是 `sunniwell,tyc4a`。5.10 那一份沿用的是原厂的 `rockchip,rk3566-telecom-notebook`。

完整的改动（包括设备树之外的驱动）在 [`kernel-6.18/patches/`](../kernel-6.18/patches/)，
构建、部署和救援流程在 [`kernel-6.18/README.md`](../kernel-6.18/README.md)。

## 5.10 的经验不能直接搬到主线

对照时发现的几处问题都出自同一个原因，以后改这块板要记住：

- **5.10 BSP 从不关时钟**，它的 eDP 驱动甚至不申请任何时钟，所以 BSP dtsi 里的时钟名只是摆设。
  主线会在启动末尾关掉没人用的时钟，每个时钟都得由驱动显式打开。eDP 控制器的 `dp` 时钟因此
  必须是 `CLK_EDP_200M`，而不是 BSP 写的 24 MHz 参考时钟。
- **不是设备的节点，它的 `pinctrl` 不会被应用**。PMIC 下的 `codec` 子节点就是这种情况，
  耳机检测脚的上拉要挂在 PMIC 节点上。
- 主线 binding 要求的写法和 5.10 相反时以主线为准：PWM 的 `pinctrl-names`、蓝牙节点的 GPIO 名、
  SDIO 不写 1.8V 的 `vqmmc-supply`。

## 和 5.10 上行为不同的地方

这些是有意或不得不的变化，上机时不要当成故障：

- **CPU 最高 1.8 GHz**。主线 OPP 表到 1.8 GHz；5.10 BSP 表里有 1.99 GHz 一档，这次没有加。
- **GPU 有完整六档调频**（200–800 MHz）。5.10 上是单点定频。
- **UDC 名字变了**：`fcc00000.dwc3` → `fcc00000.usb`。
- **没有 fiq-debugger**。串口控制台是普通的 `ttyS2`（ser 变体）。
- **没有 sdlog**。
- **VPU 走 V4L2**。MPP 不存在；内核提供 Hantro 和 rkvdec2，要用 GStreamer 的 V4L2 无状态解码器。
- **系统休眠预计不可用**。5.10 BSP 负责协调 RK3568 休眠的 `rockchip_suspend` 驱动没有搬。
- **标准 USB 口输入限流 500 mA**，PD 充电器和专用充电口仍是 3 A。
- **WiFi 禁用深度省电**。安装脚本会放一个 `/etc/modprobe.d/tyc4a-rtw88.conf`。

## 待上机确认

按风险从高到低。每一项都对应 `check-kernel.sh` 里的一行。

| 项目 | 为什么有风险 | 看什么 |
| --- | --- | --- |
| eDP 内屏 | RK3568 eDP 控制器和 PHY 的组合没有在 6.18 上跑过；两个致命问题是靠对照别的移植找出来的，不保证没有第三个 | `eDP panel: connected`、`eDP clock users` |
| SC8886 充电 | 驱动是搬过来的，充电电流恢复逻辑是新加的 | `charger status`、`battery (%)`，插拔适配器各看一次 |
| OTG 对外供电 | 靠搬过来的驱动置升压模式并拉高 GPIO1_D3，这条路径在 6.18 上没有跑过 | 接被控机时 `VBUS output (OTG): enabled` |
| Type-C 角色切换 | 6.18 的 dwc3 role switch 代码和 5.10 差异很大，5.10 上的三处崩溃补丁没有也不该搬过来 | 反复插拔、重载 gadget |
| 耳机检测 / 扬声器 | 走的是新写的 codec 内建路径 | 插耳机看 `headphone jack control`，听扬声器是否静音 |
| Type-C、充电器的中断 | 本板已把两个中断脚固定为输入，是否真的需要不知道 | `Type-C interrupt`、`charger interrupt` |
| TF 卡 | IO 电平固定 3.3V，只开了高速模式 | 插卡后 `TF card: card present` |
