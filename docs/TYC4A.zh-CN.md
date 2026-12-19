# TYC4A 天翼云笔记本

> 收录说明：本文从原私有仓库 `tyc4a-porting/TYC4A.zh-CN.md` 收录，写于 2026-10-20 前后；除了指向本仓库其它文档的链接，正文没有改。正文里的旧仓库名与路径对应当时的环境，与本仓库目录的对应关系见 [CURATION.md](CURATION.md)；两条内核线的现状见 [STATUS.md](STATUS.md)。

TYC4A 是一款基于 **RK3566** 的 ARM 云笔电（中国电信天翼云定制，Sunniwell 系代工），预装定制 Android，用于云桌面 VDI 场景。它是 [Z96A](https://github.com/yjun123/e-waste/blob/master/sunniwell-z96a/README.zh-CN.md) 的后继产品——Z96A 文档中"后续的产品 TYC4A 支持充电口对外供电"一句，本文已实测验证（Type-C OTG 输出 ✓）。

与 Z96A Type-C 版（RK3568 + RK817 + FUSB302 + CN3705）不同，TYC4A 的外围配置为 RK3566 + RK809 + HUSB311 + SC8886，并**多了 CW2015 电量计**与三色充电指示灯。

## 硬件

| 规格 | 描述 |
| --- | --- |
| 型号 | TYC4A（天翼云笔记本） |
| SoC | Rockchip RK3566 @1.99GHz / 四核 Cortex-A55 / Mali-G52 |
| PMIC | Rockchip RK809（电源树 + 音频编解码 + RTC*） |
| DRAM | 4GB DDR3L |
| eMMC | 29.1GB（AK411G）/ HS200 实测 67.9MB/s |
| WiFi/BT | Realtek RTL8822CS / 802.11ac / BT4.2（SDIO + UART） |
| 显示屏 | 14 英寸 1920x1080 eDP（148.5MHz 时序，原厂 dump 提供） |
| 键盘 | SinoWealth SH61F83Q 系 / **AMR-TOUCH-MOUSE 220822 USB KEYBOARD** / USB 1.1 / 6080:8060（与 Z96A 同款方案） |
| 触控板 | 连接至键盘 MCU（USB HID Mouse 接口） |
| USB Hub | Terminus 1a40:0101（内置，挂键盘/触摸板/摄像头） |
| 摄像头 | Alcor Micro 720P USB Webcam2 / UVC / 003f:00c1 |
| Type-C 控制器 | Hynetek HUSB311（RT1711H pin-to-pin 兼容） |
| 电池充电芯片 | SouthChip SC8886（TI BQ25700 兼容克隆，故原厂 dts 全用 `ti,*` 属性） |
| 电量计 | CellWise CW2015 / i2c5 0x62 / 原厂 64 字节电池曲线已提取注入 |
| 霍尔开关 | MH248（盖板检测，gpio-keys 形态接入） |
| 音频 | RK809 内置 codec + spk-ctl 使能脚（GPIO3_A2） |
| 电池 | 2S 8.4V（充电设定 2.5A / VREG 8.4V） |
| CPU Buck | Silergy SYR827（fan53555 系） |

\* RK809 内置 RTC 未配置节点——**原厂 dump 同样没有**（厂商固件也用网络时间）。

| 接口 | 描述 |
| --- | --- |
| 电源/数据 | USB Type-C ×1（PD 充电 + OTG + U 盘 gadget 三合一，DRP 双角色） |
| USB | USB 2.0 Type-A ×1 / USB 3.0 Type-A ×1（RTL8153 实测 SuperSpeed） |
| HDMI | HDMI ×1 |
| 音频 | 3.5mm 耳机孔 ×1 / 扬声器 |
| LED | 电源灯（GPIO0_B7）/ 充电三色灯：绿=充电中（GPIO4_C4）、白=已充满（GPIO4_C2）、红=低电（GPIO4_C3） |

## 调试串口

TYC4A **没有专用调试串口**——但 SD 卡槽焊盘复用了 UART2（M1 引脚组）：

- **UART** — UART2（`uart2m1_xfer`）
- **引脚** — SD 卡槽 DAT0=TX（GPIO1_D5）、DAT1=RX（GPIO1_D6）
- **波特率** — 1500000, 8N1（注意：长输出必丢码，属线材物理极限；命令宜短）

使用"幽兰"类 SD 转串口小板插入 SD 卡槽即得全双工控制台（ser 变体 dtb 下）。**代价：SD 卡与串口互斥**，调试态系统须装 eMMC。

## Maskrom 模式

拆后盖，短接 JTP1/eMMC CLK 测试点，保持短接状态上电后松开。USB-C 连电脑：

```
rkdeveloptool ld    # 期望显示 Maskrom (2207:350a)
```

完整刷机流程见 [flash-guide.md](flash-guide.md)。

## Linux 移植

- **内核**：unifreq linux-5.10.y-rk35xx（5.10.160）板级移植，gcc15 原生编译
- **U-Boot**：FriendlyElec uboot-rockchip v2017.09 血统（BootROM 只认 universal 原厂 loader 头 + 自研 FIT）
- **发行版**：Armbian 26.8.3 Trixie minimal
- **特色**：无串口时代发明了 SD 裸扇区日志（ublog/sdlog/信标魔数）三板斧排障

### 设备树

板级 dts 在本仓库 [`dts-5.10-bsp/`](../dts-5.10-bsp/)（定稿两份，另有历史实验变体）。移植中修复的**原厂 dump GPIO 换算错误**（hex→macro 时 D-bank 误映射为 C-bank，共 5 处）是 eMMC/USB 全灭的根因，详见 [DTS-AUDIT.md](../reports/dts-audit-20261020/DTS-AUDIT.md)。

### 驱动

| 组件 | 芯片 | 驱动 | 状态 |
| --- | --- | --- | --- |
| PMIC | RK809 | `rk808` MFD/regulator/codec | BSP |
| eMMC | AK411G | `sdhci-dwcmshc` | BSP（需 dts 补 pinctrl + 清 SFC/SC8886 引脚冲突） |
| WiFi | RTL8822CS | `rtw88`（`CONFIG_RTW88_8822CS`，树内回移） | 主线驱动；**dts 必须去掉 sd-uhs-sdr104**（CMD11 1.8V 切换挂死） |
| 蓝牙 | RTL8822CS | `hci_uart` H5 serdev + `btrtl` | 主线；**dts 必须用 `enable-gpios` 而非 `shutdown-gpios`** |
| 键盘/触摸板 | SH61F83Q 系 | `usbhid` | 主线 |
| 摄像头 | Alcor 003f:00c1 | `uvcvideo` | 主线 |
| 显示 | eDP 面板 | `vop2` + `panel-edp` + pwm 背光 | BSP（时序取自原厂 dump） |
| Type-C | HUSB311 | **`tcpci_rt1711h`**（VID 检查放宽接受 0x2E99） | 主线驱动；SDK 的独立 husb311 驱动 CC 评估有 bug 已弃用（上游 2026-03 补丁确认 HUSB311=RT1711H 直接兼容） |
| 充电 | SC8886 | `bq25700_charger`（Rockchip 改版，of_match 原生含 southchip,sc8886） | BSP；dts `extcon` 必须指 `&usb2phy0`（BC1.2 源）而非 usbc0 |
| 电量计 | CW2015 | `cw2015_battery`（compatible 须用 `cellwise,cw2015` + 注入原厂电池曲线） | 主线 |
| 霍尔 | MH248 | gpio-keys（等效改写） | 无需专用驱动 |
| 音频功放 | — | spk-ctl-gpios（GPIO3_A2） | GPIO |

### 外设状态

unifreq 5.10 内核 + 本移植的实际测试状态：

- ✅ 正常
- ❌ 异常
- 🟡 部分可用
- ⬜ 未测试（驱动就绪，待感官/物理确认）

| 外设 | 状态 | 备注 |
| --- | --- | --- |
| WiFi（RTL8822CS） | ✅ | scan 11 BSS；凭据模板就绪 |
| 蓝牙（RTL8822CS） | ✅ | hci0 + Realtek 固件加载，扫描 9 设备 |
| 显示 — eDP 面板 | ✅ | 1920x1080，背光 sysfs 无级调节 |
| 显示 — HDMI | ✅ | 排障期全程主力输出 |
| 键盘（内置） | ✅ | USB 枚举即用（USB VBUS 修复后自然恢复） |
| 触控板（内置） | ✅ | HID 全链正常；**出厂默认关闭——按 Fn+F10 开启**（MCU 硬件级开关，实测 4535 事件流） |
| 摄像头（Alcor） | ✅ | MJPG 1280x720@30fps 实际取流成功 |
| 音频 — 扬声器 | ✅ | RK809 SPK 路径实测出声（人耳确认） |
| 音频 — 耳机 | ✅ | 插拔检测精确（extcon HEADPHONE 0→1→0）；出声未单独听测 |
| 音频 — 麦克风 | ⬜ | RK809 录音通路在，未测 |
| 电池 / 充电（SC8886） | ✅ | 芯片级实充（IN_FCHRG），PD 协商正常 |
| 电池监测（CW2015） | ✅ | 原厂曲线注入后百分比可信 |
| 充电提示（三色 LED） | ✅ | 绿=充电/白=满/红=低电，**拔插自愈**（ICHG 清零自动补写） |
| 电源 LED | ✅ | PWM 硬件调光（pwm0_m0 = GPIO0_B7），守护自动 60/255 柔亮 |
| USB 2.0 Type-A | ✅ | 键盘/集线器实测 |
| USB 3.0 Type-A | ✅ | RTL8153 SuperSpeed 实测 |
| Type-C（HUSB311） | ✅ | PD 充电 + OTG 数据 + U 盘 gadget + DRP 角色协商 |
| 霍尔开关（盖板） | ✅ | SW_LID 合/开事件实测 |
| SD 卡槽 | 🟡 | base dtb 下可用；ser 变体故意复用为串口 |
| RTC（RK809 内置） | ❌ | 节点未配置（原厂 dump 亦无），NTP 替代；补齐仅需 3 行 dts |
| 电源键 | ✅ | 输入节点注册 |
| Fn 亮度组合键 | 🟡 | 键盘本体完美（42 事件实测）；亮度组合 MCU 不发码（固件层）。**注意：Fn+F10 触摸板开关是 MCU 硬件实现、有效** |

### 电池与充电

- 电池：2S 8.4V；充电设定 ICHG 2.5A（reg 0x09C0）、VREG 8.4V、输入限流 3.2A
- 充电链：Type-C VBUS → SC8886（i2c5 0x6b，BQ25700 兼容）→ 电池；CW2015（i2c5 0x62）监测
- 寄存器地图注意：SC8886 走驱动内 **bq25703 备用表**——ICHG 在 **reg 0x02**；0x12-0x16 为未实现区读恒 0xFFFF（勿误判锁死）
- 已知 quirk：①重插充电线会把 ICHG 清零且驱动不再重写——`charge-led.service` 守护自动补写；②输入限流寄存器（0x3F）写保护，弱源（电脑 USB 口）场景链路周期性重连，PD 头无碍；③psy 的 CONSTANT_CHARGE_* 读的是 ADC 实测值，判断充电真相用状态位 IN_FCHRG（reg 0x20 bit10）
- **勿运行时 unbind bq25700 驱动**（devm regulator 双释放 Oops）

### 键盘

内置键盘为 USB HID（6080:8060，AMR-TOUCH-MOUSE 220822），零配置即用。Fn 功能键映射未做 hwdb 修正（Z96A 社区有现成方案可参考移植：`99-sunniwell-z96a-typec-keyboard.hwdb`）。

### GPU

Mali-G52 由**主线 Panfrost** 驱动（内核内建 + Mesa 25）：`CONFIG_DRM_PANFROST=y` + 标准格式 OPP 表（594MHz@0.9V 单点起步）。实测 `OpenGL renderer: Mali-G52 r1 (Panfrost)`、glxgears 60FPS。注：BSP leakage 风格 OPP 表会被 opp core 拒绝（devfreq 致命失败），必须给主线格式表。

## 固件

| 资产 | 位置 |
| --- | --- |
| 板级 dts、sdlog 驱动、内核配置 | 本仓库 `dts-5.10-bsp/`、`kernel-5.10/`（unifreq 5.10.160 整树不在本仓库） |
| U-Boot 板级文件（含 ublog/信标/FIT 骨架） | 本仓库 [`u-boot/`](../u-boot/) |
| 文件系统定制层 + 镜像装配脚本 | 本仓库 [`armbian/`](../armbian/)；刷机教程见 `docs/flash-guide.md` |
| 移植全记录与排障报告 | 本仓库 `docs/PORTING-HISTORY.md`、`reports/` |
| 引导 loader / 生产引导链（厂商衍生二进制） | 不随仓库分发，来源与提取方法见 [`u-boot/BOOT-ASSETS.md`](../u-boot/BOOT-ASSETS.md) |
| 完整 eMMC 快照镜像 | 不随仓库分发 |

## 问题

以下细节尚未完全弄清或待收尾：

1. SC8886 输入限流（reg 0x3F）为何写保护？厂商固件如何做弱源自适应？——疑似需驱动级方案
2. psy 层 sc8886 字段表错位（STATUS 恒 Discharging）——守护已绕开，根治需对齐字段表
3. RK809 RTC 未配节点（原厂亦无）——可选补齐
4. 感官待测项：扬声器出声 / 耳机 / 麦克风 / 合盖事件 / Fn 功能键

### 硬件加速状态
| 加速器 | 驱动 | 状态 |
|---|---|---|
| Mali-G52 GPU | panfrost（主线） | ✅ GL3.1 60FPS |
| RKVDEC 视频解码 | rockchipmpp GStreamer | ✅ H.264/H.265/MPEG4/VP8 硬解 |
| RKVENC 视频编码 | — | ⬜ API 不兼容待移植 |
| RGA 2D 加速 | — | ⬜ 未暴露 |

### 暂未实现的功能

| 功能 | 描述 |
| --- | --- |
| Fn 功能键修正 | 需 udev hwdb（可移植 Z96A 现成方案） |
| RNDIS 网卡 gadget | Type-C 变网卡（configfs 框架已就绪，加一个 function 的事） |
| RTC | 3 行 dts |
| Chromium 硬件解码 | VDEC 具备，软件侧待配 |
| 扬声器/耳机/麦克风标定 | ALSA 通路在，需实测调音 |

## 参考

- [yjun123/e-waste — Sunniwell Z96A（本文结构母本，同门兄弟机型）](https://github.com/yjun123/e-waste/blob/master/sunniwell-z96a/README.zh-CN.md)
- [LKML — Add HUSB311 Type-C controller 补丁 v4（HUSB311=RT1711H 兼容的定音依据）](https://lkml.iu.edu/2603.2/06172.html)
- [Firefly rk3588_android12 内核镜像（SDK 版 tcpci_husb311.c 对比源）](https://gitlabhost.argos-navy.ru/rockchip/firefly/rk3588_android12/-/blob/e12ba531a1ef63b99ce4d8b17b9daf2ea30f69ec/kernel-5.10/drivers/usb/typec/tcpm/tcpci_husb311.c)
- [hqnicolas/Rockchip-Library（rk356x_spl_loader 来源）](https://github.com/hqnicolas/Rockchip-Library)
- [移植全记录](PORTING-HISTORY.md) 与 `reports/`（TASKS / EMMC-FIX / DTS-AUDIT）

*本文档状态截至 2026-10-20（系统 v27）；每条结论均有当时的寄存器读数、串口日志或枚举记录背书。*
