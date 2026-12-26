# dts-7.3-linux：Linux 7.3 的板级设备树

记录时间 2026-12-21；作者 ZCode（GLM），执行端 user。

这些是 [`kernel-7.3/patches/0002`](../kernel-7.3/patches/) 打进内核树的文件的可读副本，`kernel-7.3/scripts/stage.sh`
会核对两处一致。基线是上游 7.3.7 加 Z96A Type-C 的 30 个文件，所以设备树按主线绑定写，骨架取自同门的
`rk3568-sunniwell-z96a-typec.dts`。

**还没有在板上启动过。**

## 文件

| 文件 | 用途 |
| --- | --- |
| `rk3566-tyc4a.dts` | 基础版：保留 SD 卡槽，完整功能 |
| `rk3566-tyc4a-ser.dts` | 串口控制台走 UART2 M1（SD 卡焊盘），SD 卡槽不可用 |
| `rk3566-tyc4a-kvm.dts` | USB 控制器固定为设备角色 |
| `rk3566-tyc4a-kvm-ser.dts` | 上面两条同时成立 |
| `rk3566-tyc4a-overclock.dtso` | 超频覆盖层：CPU 加 2.088 / 2.208 GHz，GPU 加 900 MHz / 1 GHz。编出的 `-oc`、`-ser-oc` 两个 dtb 是它叠上去的结果 |

## 和 Z96A 的设备树不一样的地方

| | Z96A Type-C | TYC4A | 依据 |
| --- | --- | --- | --- |
| SoC | `rk3568.dtsi` | `rk3566.dtsi` | SoC 不同 |
| CPU 供电 | TCS4525（i2c0 0x1c） | SYR827（i2c0 0x40） | 5.10 设备树 |
| 充电芯片 | SC8886S，`southchip,sc8886s`，I2C0，无电量计 | SC8886，`ti,bq25703a`，I2C5，另有 CW2015 | 5.10 设备树；2026-12-21 在设备上读寄存器核对过，见下 |
| OTG 供电 | 固定稳压器，GPIO0_A5 | 充电芯片的升压输出，另加 GPIO1_D3 | 5.10 设备树 |
| Type-C 数据 | USB 3，有 orientation switch | 只有 USB 2 | 5.10 设备树 |
| 扬声器 | RK809 的耳机输出，经 `simple-audio-amplifier` | RK809 的 SPK 输出，功放使能 GPIO3_A2 由 codec 驱动管 | [`TYC4A.zh-CN.md`](../docs/TYC4A.zh-CN.md)：5.10 上实测"RK809 SPK 路径出声" |
| 耳机检测 | 声卡上的 `hp-det-gpios` | codec 的 `hp-det-gpios`（GPIO3_A1，低有效） | 同上 |
| 蓝牙 | UART1，无 `max-speed` | 同 Z96A | 6.18 那份写了 `max-speed = <3000000>`，那是 5.10 厂商驱动的用法；主线以 Z96A 验证过的写法为准 |
| 电池 | 充电芯片电量计 + OCV 表 | CW2015，带原厂的 64 字节电池曲线 | 硬件不同 |
| 电池温度 | `generic-adc-thermal` 读 SARADC 通道 4 | 没有 TYC4A 电池的 NTC 表，暂缺 | 主线 cw2015 不读 ADC |
| 充电指示灯 | 内核 power supply 类的触发器 | 同样的机制，触发器名换成 `cw2015-battery-*` | 主线为每个 power supply 注册 `<名字>-charging`、`-full`、`-online` 触发器 |

## 从 5.10、6.18 两份设备树带过来的决定

- **IO 域**照抄 5.10：`pmuio1/2`、`vccio1..7` 的供电和原厂一致。这一项写错可能伤硬件。
- **eMMC**：HS200，8 位。**不声明 `vmmc`/`vqmmc`**，和 5.10 一样；另加 `rockchip,skip-low-speed-dll`（补丁 `0003`）。
  这是 2026-12-26 白天在没有日志的情况下按"5.10 能工作的写法"改的，当时怀疑 eMMC 让主线内核起不来。
  晚上有了串口日志才明白内核根本没走到 eMMC，真正的原因是 I2C0 中断风暴（补丁 `0004`）。
  带着这两处改动的内核在设备上 eMMC 正常（HS200）；但这两处本身是不是必要，没有验证过。
- **WiFi**：SDIO 3.3 V，不开 UHS。Z96A 的设备树写了 `sd-uhs-sdr104`，但它的 VCCIO3 同样是固定的 3.3 V、没有 vqmmc，
  上机时可以对一下两边实际的链路速率。
- **Type-C 和充电芯片的中断脚**、`hp_en`（GPIO3_A6）、`hp_mic_det`（GPIO3_A4）用 gpio-hog 固定：沿用 6.18 从原厂固件
  读出来的状态。
- **ramoops** 放在 `0x110000`，布局和 5.10 一模一样，为的是 5.10 内核能在热复位之后读到这份日志。
- **VOP 时钟**取 Z96A 的写法（`DCLK_VOP0` 跟 HPLL，`PLL_VPLL` 132 MHz，`DCLK_VOP1` 跟 VPLL），和 eDP 补丁配套。
- **`vop` 的面板**：通用的 `edp-panel`，时序从 AUX 通道读，和 Z96A 一样。2026-12-26 之前带着原厂固件的时序（`panel-timing`），
  想的是 EDID 读不到时兜底；但这版驱动只拿 `panel-timing` 在已知面板的时序里挑，通用的 `edp-panel` 没有已知面板，
  驱动空指针 Oops（设备上实测）。补丁 `0005` 去掉了它。
- **I2S0**：HDMI 声卡（`hdmi-sound`）的音频总线，开着。2026-12-26 之前漏了，声卡一直等它的 DAI。
- **ADC 的两个亮度键**：报 `KEY_BRIGHTNESSDOWN`/`KEY_BRIGHTNESSUP`。2026-12-26 之前是 `KEY_F10`/`KEY_F11`（照 5.10 的写法，那边备注“MCU 不发码”；实际发的是功能键），所以按了亮度不变。补丁 `0006`。用户态由 `tyc4a-brightness-keys` 处理，见 [`reports/brightness-7.3-20261226/`](../reports/brightness-7.3-20261226/README.md)。

## 对照 5.10 的结果

2026-12-21 拿 5.10 的两个 dtb（`dts-5.10-bsp/`）和这份编出来的 dtb 比，`kernel-6.18/scripts/pin-diff.py` 比 pinctrl 组和 hog，
另一个脚本比 `*-gpios` 属性。交给驱动的 GPIO 线一条不少；有差别的几处和原因：

| 引脚 | 5.10 | 这一份 | 说明 |
| --- | --- | --- | --- |
| GPIO0_A1 | tsadc，功能 0 | tsadc，功能 2 | 主线 SoC 文件里的硬件关温输出脚 |
| GPIO0_C4、GPIO0_C7 | 面板和背光的使能，走驱动 | 同样，另加了 pinctrl 组 | 电平没变 |
| GPIO1_C0 | HUSB311 的 `int-n-gpios` | 没有 | 主线用 `interrupts`（GPIO1_D0） |
| GPIO1_D3 | 充电芯片的 `otg-mode-en-gpios` | 充电芯片升压稳压器的 `enable-gpios` | 同一个引脚，换了名字 |
| GPIO2_B7、C0、C1 | 蓝牙的三个 GPIO，不加 pinctrl | 同样三个 GPIO，加了 pinctrl 组 | 5.10 里另有 `uart_rts_gpios`、`BT,reset_gpio` 两个厂商属性，这里没有 |
| GPIO2_C2–C5 | i2s2（蓝牙通话声卡） | 没有 | 主线没有那条通路，声卡去掉了 |
| GPIO3_A1、A2 | `rk-headset`、codec 的 `spk-ctl-gpios` | codec 的 `hp-det-gpios`、`spk-ctl-gpios` | 同样的引脚 |
| GPIO3_A4、A6 | `rk-headset` 的两个 GPIO | gpio-hog | 电平没变：A4 输入，A6 输出高 |
| GPIO4_C2、C3、C4 | cw2015 驱动名下的三色灯 + `gpio-leds` | 只有 `gpio-leds` | 引脚和有效电平一致 |

充电芯片的 `compatible`：主线 bq257xx 驱动里叫 "BQ25703A" 的那一类，寄存器表和这块板子上的 SC8886 一致（最高充电电压在 0x04 的位 14:4、
输入限流在 0x0E），和 5.10 驱动写进设备的值逐个对得上；Z96A 的 `southchip,sc8886s` 是另一张表，还要校验厂商号，这里读到的是 0x01。
所以写 `ti,bq25703a`。上机之前这一条写错过一次假设，是读了寄存器才定的。

设备树绑定校验（`kernel-7.3/scripts/dt-check.sh`）每个变体 3 条告警（去掉 `panel-timing` 之前是 4 条，那一条就是后来让驱动崩掉的属性）：
三条是 LED 触发器的名字，运行时才注册，绑定的表里没有。Z96A 的设备树也是这三条 LED 告警。

## 从 6.18 那份里去掉的

- `bt-sco` 声卡：主线的 UART 蓝牙驱动没有 SCO 通路，这张卡是空的。
- `codec` 子节点里的 `compatible`：绑定里这个节点没有 compatible，codec 也不是一个独立的设备。
- `wifi_host_wake` 的引用保留，只是改成挂在 `sdio_pwrseq` 的 pinctrl 上。
