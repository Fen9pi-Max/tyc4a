# tyc4a DTS 对照审计（原厂 dump vs 自编 dts）

> 依据: `cankao/rk3566-tyc4a-vendor-firmware-dump.dts`（原厂固件反编译, 唯一硬件事实源）
> 对照对象: kernel 树 `arch/arm64/boot/dts/rockchip/rk3566-tyc4a*.dts`
> 结论日期: 2026-10-20。原则: 原厂有的不重复造轮子, 只做适配修正。

## 逐项结论

| 硬件 | 原厂节点 | 我们的状态 | 结论 |
|---|---|---|---|
| eMMC (sdhci) | vendor dump | pinctrl 补齐+SFC 禁用+GPIO 冲突清 | ☑ HS200 稳定 (v17+) |
| USB VBUS | vcc5v0_host = GPIO0_**A6** | B6→A6 已修 | ☑ USB 口有电 (v18) |
| WiFi RTL8822CS | sdio_pwrseq GPIO2_B1 / host_wake GPIO2_B2 / sdmmc1 bus4+cmd+clk | 引脚本就正确, 仅 sdmmc1 曾禁用; **原厂无 sd-uhs-sdr104** | ☑ rtw88_8822cs 扫描 12 BSS |
| WiFi 32k 时钟 | sdio_pwrseq clocks=rk809 clkout1 | 已带 | ☑ (rfkill 提示 ref_wifi_clk 缺失, 不影响枚举) |
| BT RTL8822CS | wireless-bluetooth 老节点(rfkill 占脚) | 老节点禁用; uart1 serdev realtek,rtl8822cs-bt + **enable-gpios**(原 shutdown-gpios 不被 h5 认) | ☑ hci0 注册+scan 9 设备 |
| 音频 HDMI | hdmi_sound simple-audio-card | 已移植 | ☑ aplay card0 |
| 音频模拟 | rk809_sound (PMIC 内置 codec) + i2s | 已移植 | ☑ aplay card1 |
| 耳机检测 | rk_headset (gpio3 A1/A4/A6) | 已移植 | ☑ (未物理验证) |
| 电量计 CW2015 | cw2015@62 compatible="cw201x"(SDK 风格) | **改 "cellwise,cw2015"** 适配主线驱动 | ☑ cap=100% volt=4.195V |
| 充电 SC8886 | sc8886@6b (southchip=BQ25700 克隆, ti,* 属性) | **bq25700 驱动原生支持 sc8886**(of_match 实证), online=1/Charging; cw2015 补 power-supplies 链 | ☑ 充电读数+状态全通 |
| bq25700 幽灵 | 无此节点 | power_supply 里出现 bq25700-charger | 无害 (来源为 USB 充电检测兜底), 不追 |
| eDP 内屏 | panel 148.5MHz 1920x1080 + pwm4 背光 | 时序已移植 | ⛔ 等插屏线 (journal 报 max link rate 读不到=无屏) |
| Hall 盖板 | hall-mh248 (vendor 驱动) | 改用 gpio-keys lid (等效) | ☑ |
| work LED(电源灯) | gpio-leds GPIO0_B7 default-on | 已移植 | ☑ /sys/class/leds/work=255 灯亮 |
| 充电灯×3 | cw2015 节点 charge-led-l/g/w-gpios = GPIO4_C3/C4/C2 | gpio-leds + charge-led.sh 守护(以充电芯片 IN_FCHRG 为准) | ☑ 充电=绿(已亮)/满=白/低电=红 |
| SC8886 extcon | extcon=<husb311>(无 extcon 功能) | 改 &usb2phy0(BC1.2 源) | ☑ DCP 事件→enable_charger→实充 |
| USB-C (HUSB311) | usbc0 typec, connector dual/try-sink | **改用 rt1711h 驱动**(上游认证 HUSB311 兼容,VID 放宽 0x2E99);dwc3 补 usb2-phy;PD 充电 ✓ | ☑ 充电+DRP 角色双通(OTG 待物理实测) |
| OTG vbus | vcc_otg_vbus GPIO0_B7?? (0x36 0x12) | 未单独移植 | ☐ 与 work LED 同脚? 0x12=18=B2, 需要时再查 |

## 本轮修正汇总 (全部热部署 dtb, 未重刷机)

1. `&sdmmc1`: disabled→okay; **删 sd-uhs-sdr104**（CMD11 1.8V 切换挂死 → mmc2 error -5 根因）
2. cw2015 compatible: `cw201x`→`cellwise,cw2015`
3. (上轮) vcc5v0_host: RK_PB6→RK_PA6

## WiFi 驱动选型记录（避免重复造轮子的关键决策）

- libc0607 rtl8822cs-full (v5.15.8.3) 外部驱动面向内核 6.x, 在 5.10 上 5 处 API 断裂 + **内核树 Android gcc-wrapper.py 会静默吞编译输出**
- unifreq 树自带回移 rtw88 主线驱动: `CONFIG_RTW88_8822CS=m` 即用, 固件 `rtw8822c_fw.bin` 设备已有
- 模块: rtw88_core/sdio/8822c/8822cs 四件套, CC=gcc 绕 wrapper 编译, 冷启动 udev modalias 自动加载

## 追记(2026-10-20 末轮)
- 电源灯=work_led GPIO0_B7 已点亮;充电灯=SC8886 STAT 硬件直控(无 dt 节点),满电不亮正常
- SC8886 由树内 Rockchip 改版 bq25700_charger.c 驱动(支持 southchip,sc8886/8885);cw2015 经 power-supplies 链取充电状态

## 2026-10-20 全硬件终审（原厂 dump vs 实机逐项活体验证）

新增发现：
- **内置键盘+触摸板**：USB 内部设备（AMR-TOUCH 6080:8060，经内置 Terminus hub@fd880000.usb）——USB VBUS 修复后自然恢复，输入设备全注册
- **内置摄像头**：USB UVC（Alcor 003f:00c1 720P），/dev/video0+1，MJPG 1280x720@30fps 实际取流成功
- **RTC（rk809 内置）**：✗ 唯一未配置项——原厂 dump 同样没有 rtc 子节点（厂商也用网络时间）；可选补 3 行 dts
- 输入设备注册清单（/proc/bus/input/devices）：电源键/adc-keys/盖板 hall/耳机检测/HDMI CEC 全部在位
- CIF/ISP 节点：原厂即无 sensor 子节点（本机摄像头走 USB），N/A

## 2026-10-20 感官四项终测（用户配合实测）

- [x] 扬声器:✅ 人耳确认(RK809 SPK 路径 440/660Hz 双音)
- [x] 耳机检测:✅ extcon 精确捕获插拔(HEADPHONE 0→1→0, 3 秒窗口)
- [x] 合盖事件:✅ SW_LID 1(合)→0(开)
- [~] 亮度键:🟡 内置键盘本体完美(evtest 42 事件+扫描码),但 Fn+亮度组合在全部 10 个输入节点零上报——键盘 MCU 不发码(HID consumer 节点有能力码 224/225 却无事件),OS 层无解,属键盘固件层;Z96A 同款键盘可参考其 hwdb/固件研究
- 排障工具链教训:ssh 远程脚本引号嵌套/自匹配 pkill/包名(libinput-utils→libinput-tools)/监听窗口过期,四坑连环;终版方案=全部 event 节点并行 evtest+长窗口

## 2026-10-20 触摸板结案
- 现象:划动零事件 → 非 OS 问题;**Fn+F10(MCU 硬件级触摸板开关,出厂默认关)按一下即恢复**
- 实测:开启后 4535 事件,REL_X/Y 干净滚流;驱动链(HID Mouse 接口)自始正常
- 教训:输入设备"零事件"先查设备侧硬件开关(键盘 MCU 的 Fn 组合里 F10=触摸板开关与 Z96A 一致且有效)
