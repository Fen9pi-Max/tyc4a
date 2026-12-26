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
  2026-12-26 之前这里写的是 6.18 的写法，`vqmmc` 接固定的 1.8 V。那样主线驱动会去掉 3.3 V 信号方式、只按 1.8 V 的 OCR 初始化，
  而这颗 eMMC 只在 3.3 V 的 OCR 下被见过应答（原厂 U-Boot、5.10）。两次主线内核上机都失败在它身上（6.18 12-01，7.3 12-26），
  这一处和低速时的 DLL 操作是嫌疑；都没有单独验证过，见 [`kernel-7.3/README.md`](../kernel-7.3/README.md) 的"上机结果"。
- **WiFi**：SDIO 3.3 V，不开 UHS。Z96A 的设备树写了 `sd-uhs-sdr104`，但它的 VCCIO3 同样是固定的 3.3 V、没有 vqmmc，
  上机时可以对一下两边实际的链路速率。
- **Type-C 和充电芯片的中断脚**、`hp_en`（GPIO3_A6）、`hp_mic_det`（GPIO3_A4）用 gpio-hog 固定：沿用 6.18 从原厂固件
  读出来的状态。
- **ramoops** 放在 `0x110000`，布局和 5.10 一模一样，为的是 5.10 内核能在热复位之后读到这份日志。
- **VOP 时钟**取 Z96A 的写法（`DCLK_VOP0` 跟 HPLL，`PLL_VPLL` 132 MHz，`DCLK_VOP1` 跟 VPLL），和 eDP 补丁配套。
- **`vop` 的面板**：`edp-panel` 加原厂固件的时序，EDID 读不到时兜底。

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

设备树绑定校验（`kernel-7.3/scripts/dt-check.sh`）每个变体 4 条告警：`panel-timing` 驱动支持但绑定没列，留着；
三条是 LED 触发器的名字，运行时才注册，绑定的表里没有。Z96A 的设备树也是这三条 LED 告警。

## 从 6.18 那份里去掉的

- `bt-sco` 声卡：主线的 UART 蓝牙驱动没有 SCO 通路，这张卡是空的。
- `codec` 子节点里的 `compatible`：绑定里这个节点没有 compatible，codec 也不是一个独立的设备。
- `wifi_host_wake` 的引用保留，只是改成挂在 `sdio_pwrseq` 的 pinctrl 上。
