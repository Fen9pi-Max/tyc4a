# tyc4a (RK3566 天翼云笔记本) 收尾任务清单

> 设备: root@192.168.1.180 (SSH 免密 + 密码 tyc4a123；串口 serial-getty@ttyFIQ0 同账号)
> 系统: Armbian 26.8.3 Trixie / 内核 5.10.160-g13dab87d7491 自编 / eMMC 引导 / 2026-10-20 v18 收官
> 工作机: skysi-x5 (192.168.1.147)。串口工具: /tmp/ser.sh "命令" (1500000 波特, 长输出易丢码)
> 硬件参考: cankao/rk3566-tyc4a-vendor-firmware-dump.dts (原厂 dump, 一切硬件描述以此为准, 不重复造轮子)
> 状态图例: ☐ 待办 | ◐ 进行中 | ☑ 完成 | ⛔ 阻塞(等条件)

## 已完成基线 (2026-10-20 v18, 重启验证通过)

- ☑ eMMC: pinctrl/SFC/GPIO 三重冲突修复, HS200 稳定枚举; 根分区 28G (首启自动扩容)
- ☑ USB VBUS: GPIO0_B6→A6 (第 4 处 bank 错), dtb 已热更新进 boot 分区; RTL8153 网卡 + USB 键盘恢复
- ☑ initramfs: init v4 mount 试测找根 (busybox 无 blkid 教训); r8152/ax88179 内建
- ☑ 网络: networkd 01-wired.network 静态 192.168.1.180; fstab UUID / modules 目录名 / panic=15 全修
- ☑ systemd 零失败单元; sshd / usb-vbus-fix(兜底) enabled
- (历史排查全程见 git log 与记忆文件, 此处只保留结论)

## P1 系统基础 (SSH)

- [x] T1.3 ☑ apt 全部换 USTC(含 security), apt update 4s/15.3MB
- [x] T1.4 ☑ Asia/Shanghai + NTPSynchronized=yes
- [x] T1.5 ☑ hostname=tyc4a + /etc/hosts 127.0.1.1
- [x] T1.6 ☑ /root/.not_logged_in_yet 已删, 串口登录不再弹向导
- [x] T1.2 ☑ AK411G MMC 顺序读 67.9 MB/s (dd 1M direct)

## P2 cankao dts 对照审计 (本机分析, 不上设备)

- [x] T2.1 ☑ 逐节点 diff 完成: 原厂 dump vs 自编 rk3566-tyc4a.dts, 产出差距表 (音频 codec/WiFi sdio/触摸/摄像头/CW2015 电量计/SC8886 充电/hall/RTC/背光)
- [x] T2.2 ☑ DTS-AUDIT.md 已产出 (含 WiFi/音频/电量/充电/eDP/LED 全表): 每项标注 已移植/未移植/故意禁用(无硬件)/需移植

## P3 WiFi RTL8822CS (依赖 T2.1 引脚对照)

[x] T3.1 ☑ dts: &sdmmc1 解禁 + pinctrl/wifi_reg_on/wake 引脚按原厂 dump 校准 → 重编 dtb 热部署
[x] T3.2 ☑ 树内 rtw88_8822cs(CC=gcc 绕 gcc-wrapper): rtl8822cs-full 源码 (libc0607 v5.15.8.3, 在 build 目录) 编译过 gcc15 → 8822cs.ko
[x] T3.3 ☑ 冷启动自动加载, iw scan 12 BSS, wlan0 重启持久: 模块装入 /lib/modules + depmod + modprobe; iw scan 见 AP = 通过
[x] T3.4 ☑ wpa_supplicant 已装 + 配置模板(.example), networkd 20-wlan 骨架(disabled): systemd-networkd + wpa_supplicant 骨架 (不强制连 AP)

## P4 外设 (硬件条件允许时)

- [x] T4.1 ☑ eDP 内屏点亮: connected+enabled 1920x1080, 背光 120/255 可控(用户插线即亮, 时序早按原厂写好)
[x] T4.2 ☑ aplay -l 两卡全在(HDMI+RK809 codec): 按 T2 审计结果移植 codec 节点, aplay -l 验证 (可推迟)
- [x] T4.3 ☑ CW2015 cap=100%/4.195V(改 cellwise,cw2015); SC8886 树内无驱动 ⛔ 移植 vendor 驱动属低优先(硬件充电正常)

## P5 稳定性与收尾

- [x] T5.1 ☑ soc 50°C/gpu 48°C, ondemand 1.99GHz: thermal zone 读数, governor 确认
- [x] T5.2 ☑ journal 无重启循环/USB 掉线/eMMC 重绑; 错误项均无害(eDP 无屏/udev 规则瑕疵): journal 无反复重启/USB 掉线/eMMC 重绑记录
- [x] T5.3 ☑ 头 64MB 已 dd 出库 (md5 03b1993e, 2026-10-20): 头 64MB (loader+FIT+GPT) dd 出库存档
- [x] T5.4 ☑ 见 git log

## 执行顺序

1. T1.3→T1.6 (一批 SSH 命令)
2. T2 审计 (本机 diff, 产出喂给 T3/T4)
3. T3 WiFi (最大工作量)
4. T4.3/T4.2 可选项
5. T5 收尾

## 2026-10-20 末轮·LED 与 dmesg 清理（用户报告:电源灯/充电灯不亮）

- [x] ☑ **电源灯根因**:原厂 work_led(GPIO0_B7, gpio-leds default-on) 节点从未移植 → 补入 4 个基础 dts → /sys/class/leds/work 亮度 255,灯亮
- [x] ☑ **充电灯结论**:原厂 dts 无充电灯 GPIO → SC8886 STAT 引脚硬件直控;电池 100%/Full 时不亮属正常(硬件行为,放电后再充可验证)
- [x] ☑ SC8886 身份反转:SC8886 是 BQ25700 兼容克隆,unifreq 树 Rockchip 改版 bq25700 驱动 of_match 原生支持 "southchip,sc8886"(这就是厂商 dump 全用 ti,* 属性的原因) → **充电一直在工作**(online=1/Charging),此前"无驱动"结论作废
- [x] ☑ cw2015 `Failed to get supply state -19` 根治:cw2015 节点补 `power-supplies = <&sc8886>` psy 链 → 告警清零,电量计状态正确翻转(Discharging→Full)
- [x] ☑ dmesg 剩余项定性(全部厂商固件同款、无害): rk817-battery/charger 探测噪音(原厂同样没有 dt 节点)、"Looking up *-supply failed"×84(可选属性)、mpp power_model/rkvenc(无热模型节点)、SCMI protocol 22、drm-logo 0 尺寸保留内存、eDP max link rate(屏线未插)

## 2026-10-20 充电灯轮（用户:充电时还有一个灯,驱动下）

- [x] ☑ **充电灯三色找到**:厂商 dump 的 cw2015 节点里 charge-led-l/g/w-gpios = GPIO4_C3/C4/C2(此前盘点漏了 gpio4 的 phandle 0xca);厂商 SDK cw201x 驱动本会驱动它们,主线 cw2015 驱动无此功能 → 三个灯从未亮过
- [x] ☑ 方案:dts 挂 gpio-leds(charge-led-l/g/w) + /usr/local/bin/charge-led.sh 守护(systemd charge-led.service):充电=绿/满电=白/低电<15%=红
- [x] ☑ **充电功能真相**:dts `extcon=<&usbc0>`(HUSB311 无 extcon)导致驱动从未收到充电器事件 → CHARGE_CURRENT 永不写入;改 `extcon=<&usb2phy0>`(BC1.2 DCP 检测源)后,DCP 事件 12s 到达 → bq25700_enable_charger 写入 2.5A → **芯片 IN_FCHRG=1 实充**
- [x] ☑ 读数解读:CONSTANT_CHARGE_CURRENT=0 是 ADC 通道未使能假象(该属性读 ADC 实测值);CONSTANT_CHARGE_VOLTAGE=7.68V 实为电池包压(2S,≈55-70%电量);STATUS=Charging 来自芯片 IN_FCHRG 硬件位=真相
- [x] ☑ CW2015 无电池曲线时 %/Full 不可信(报 100% 实为 ~7.7V)——守护脚本已改为以充电芯片状态为准;补电池曲线(cellwise,battery-profile)列改进项
- [x] ☑ 教训留档:此驱动 unbind 会 Oops(devm regulator 双释放),勿运行时重绑;中间尝试的内核轮询补丁已回滚(与延迟重探测竞态崩),干净内核 #8(12:06)+纯 dts extcon 修正为最终方案

## 2026-10-20 拔插充电线修复轮（用户:拔插后充电灯不亮）

- [x] ☑ **拔插故障链**:拔线→重插后芯片 AC_STAT=1(适配器在)但 IN_FCHRG=0(不充);真因=**ICHG(reg 0x02)被清零**且驱动重插事件路径不再重写(enable_charger 只在事件边沿跑,重插后事件虽到但写入用的原始µA值编码错乱)
- [x] ☑ **寄存器地图澄清**:SC8886 用驱动内 bq25703 备用表(ICHG@0x02/VREG@0x04/EN_HIZ@0x34);0x12-0x16 是未实现区读恒 0xFFFF(此前"寄存器锁死"是误判)
- [x] ☑ **修复=charge-led.sh v3**:直读芯片 reg 0x20(bit15 AC_STAT/bit10 IN_FCHRG)驱动 LED + **自愈**(适配器在但 ICHG==0 时自动补写 0x09c0=2.5A,3 秒轮询);实测手动清零 ICHG 后 7 秒内自动恢复、充电不中断
- [x] ☑ i2c 通道:i2cget/i2cset -f(驱动占用地址需 -f);psy 因字段表位址错乱恒报 Discharging,守护已绕开(psy 修复=对齐 sc8886 字段表,列改进项)
- [x] ☑ 验证:写 ICHG 后 reg20 0x8000→0x8c00(IN_FCHRG=1),绿灯亮,voltage_now 回升
- [x] ☑ 2026-10-20 终验:用户实际拔插充电线,绿灯自动恢复——拔插场景闭环(手动模拟+真机双验证)

## 2026-10-20 终局轮(用户:edp 亮了,清剩余任务)

- [x] ☑ eDP 核验:card0-eDP-1 connected enabled 1920x1080;backlight-edp sysfs 亮度可调
- [x] ☑ CW2015 电池曲线:原厂 dump bat_config_info(64字节)→cellwise,battery-profile 注入 4 个 dts;电量从假 100% → 可信 76%@3.97V
- [x] ☑ 蓝牙 RTL8822CS 全通:
  - 内核 CONFIG_BT_HCIUART_RTL(+3WIRE)=y,模块链 bluetooth/ecdh/ecc/hci_uart/btrtl/btqca/btbcm/btintel 装齐(modules-load.d/bluetooth.conf 只需 hci_uart)
  - 引脚让位:老 wireless-bluetooth(rfkill platdata) 禁用,其占的 GPIO2_B5/B7 让给 serdev
  - **关键坑:dts 里 shutdown-gpios 不是 h5 认识的属性→改成 enable-gpios(GPIO2_B7)驱动 open 时自动上电芯片**;症状=H5 每 100ms 发 sync 无应答
  - 验证:重启 hci0 自动注册(F4:3C:3B:35:36:7D),bluetoothctl scan 9 设备
- 排障技巧留档:serdev/hci_uart 静默失败用 dynamic_debug(file hci_serdev.c/hci_h5.c +p)看 H5 tx/rx;"tx type 15 重发"=芯片没上电/没应答

## 2026-10-20 Type-C 轮（用户:要充电+OTG）

- [x] ☑ **dwc3 复活**:&usbdrd_dwc3 缺 phys(原厂=纯 USB2 单 phy)→补 `phys=<&u2phy0_otg>; phy-names="usb2-phy"`;"failed to initialize core"消失
- [x] ☑ **HUSB311/typec 子系统复活**:之前卡 defer 列表;dwc3 修好后自动 probe,/sys/class/typec/port0 + PD 协商 + tcpm-source-psy 全出来
- [x] ☑ **Type-C 充电(确定性)**:发现 unifreq tcpci_husb311 在本芯片上 CC 评估必然误落 [source]→tcpm set_vbus→SC8886 otg 脚(GPIO1_D3)拉高→OTG 模式锁死充电;**对策=connector power-role 改 sink-only**→角色 100% 落 sink→PD 充电,IN_FCHRG=1,绿灯,重启验证通过,电压爬升实测
- [x] ☑ typec-sink-ensure.sh + typec-rebind.service 留作保险(sink-only 后通常直接 exit 0)
- [ ] ⛔ **Type-C OTG 自动角色**:被上述 husb311 CC 评估 bug 挡住(源角色误判+OTB vbus 锁死是死循环);USB-A 口已具备 host 能力(键鼠/hub/网卡实测);根治=移植厂商版 husb311 驱动(rockchip SDK),列后续任务
- 排障实录:husb311 IRQ 只 1 次=正常(线没动);tcpm.c 无 dyndbg 站点(unifreq 树无 pr_debug);/dev/mem 被 STRICT_DEVMEM 锁;cc 读数(0x1d)=充电器呈 Rp 正常→误判在驱动侧

## 2026-10-20 Type-C OTG 移植轮（用户:从 rockchip SDK 源拉取移植）

- [x] ☑ 拉源对比:Firefly rk3588_android12 镜像(kernel-5.10)的 tcpci_husb311.c 与 unifreq 版**逐字节相同**;tcpm.c 仅 72 行差异、tcpci.c 仅 vconn 处理——SDK 同代码在原厂能跑,bug 在芯片适配层
- [x] ☑ **上游线索定音**:2026-03 主线补丁(v4)披露 HUSB311=RT1711H 替代芯片,"现有 rt1711h 驱动直接可用"(上游作者实测),仅 VID/PID 不同(0x2E99/0x29CF);SDK 的独立 husb311 驱动是被上游放弃的路线
- [x] ☑ 移植:tcpci_rt1711h.c 的 check_revision 放宽接受 Hynetek VID 0x2E99(照上游"Drop unnecessary VID/PID checks"精神);CONFIG_TYPEC_RT1711H=y;dts usbc0 compatible 改 "richtek,rt1711h";**connector 恢复 power-role dual + try-power-role sink**
- [x] ☑ 验证(两次重启):dual DRP 开机确定性落 [sink],IN_FCHRG=1 充电+绿灯,pin=lo,零失败零 Oops——SDK 驱动的 CC 误判彻底消失
- [ ] ⛔ OTG 物理实测:等用户插 Type-C OTG 转接器(预期:tcpm 翻 [source]/[host],vbus5v0_typec1+otg 脚自动上电)——链路各环节已就绪

## 2026-10-20 Type-C 直连实测（用户:tyc4a↔skysi-x5 USB 连线）

- [x] ☑ **链路三面全通**:CC 角色协商(tyc4a 正确落 [sink]/[device],本机供 VBUS)✓;数据面(tyc4a 默认 RockChip USB-MSC gadget 2207:350a 在本机 bus3 多次枚举)✓;充电面(**从本机 USB 口实充**,IN_FCHRG=1 绿灯)✓
- [x] ☑ RT1711h 移植后 dual DRP 在真实对端面前表现正确——Type-C 口全功能收工
- 已知限制:本机 USB 口 ~900mA,芯片输入限流寄存器(0x3F)写保护改不动(默认 3.2A 意图),弱源场景链路会周期性掉线重连;PD 充电器场景无此问题;tyc4a gadget 目前是内核默认 MSC 无存储后端,要传数据需配 RNDIS/ECM 或 MSC gadget(后续可加)

## 2026-10-20 晚·RTC + 轻量桌面轮

- [x] ☑ RTC:rk809 pmic 节点补 3 行(rockchip,rk808-rtc)+rtc-rk808.ko 模块 → /dev/rtc0 注册,hwclock -w 已同步 NTP 时间(断电电池保持);最后一个 ❌ 项清零
- [x] ☑ tyc4a-desktop v1.0.2 独立 deb:XFCE 最小组件(合成器关,软件渲染调优,xfce4-power-manager 接管合盖+电池托盘,LightDM,CJK 字体);Debian 无 xfce4-core/gtk3-engines-xfce(元包名两坑)——依赖全部验名后通过
- [x] ☑ GitHub 新仓 Fen9pi-Max/tyc4a-desktop(含 .deb 直下+打包源码+build.sh);安装一条命令:dpkg -i && apt-get -f install

## 2026-10-20 GPU 轮（Mali-G52 Panfrost 上线）
- [x] ☑ CONFIG_DRM_PANFROST=y 内建(模块方式撞未导出 drm 符号);dts &gpu 原就 status okay(等驱动半月)
- [x] ☑ OPP 表坑:BSP leakage 风格表被 opp core 拒(静默"no supported OPPs"→devfreq 致命失败);补主线格式单点表 594MHz@0.9V(进根 /{} 块——**此树老 dtc 不接受根块外新根级节点**,最小用例复现定位)
- [x] ☑ 部署陷阱:一次 scp 静默 255 失败+tar 保留旧 mtime 伪装,两轮旧 dtb 空转;终版=强制 rm 重编+两侧 md5 对质
- [x] ☑ 验证:panfrost 1.1.0 初始化(mali-g52 id 0x7402,L2/Shader/Tiler/MMU 全枚举);glxinfo=Mali-G52 r1 (Panfrost) GL3.1 Mesa25;glxgears 60.6FPS(屏上实测)
- 改进项:OPP 单点(594MHz 定频)——可扩完整阶梯做 DVFS;NM 静态 profile 重启后仍输给自动 DHCP(.176 漂移)待修
