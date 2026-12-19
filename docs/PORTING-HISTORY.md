# TYC4A（天翼云笔记本 / RK3566）Armbian 移植全记录

> 收录说明：本文从原私有仓库 `tyc4a-porting/README.md` 收录，写于 2026-10-17 ~ 10-28；除了指向本仓库其它文档的链接，正文没有改。正文里的旧仓库名与路径对应当时的环境，与本仓库目录的对应关系见 [CURATION.md](CURATION.md)；两条内核线的现状见 [STATUS.md](STATUS.md)。

> 从一台没有任何调试接口、连 BootROM 都不认自编引导的"砖头候选"，到 WiFi/蓝牙/eDP/Type-C 充电+OTG/电量计/三色充电灯全通的日常可用 Linux 主机——完整排障史。
> 配套仓库：`tyc4a-kernel`（内核与板级 dts）、`tyc4a-rootfs`（文件系统定制层）。
> 时间线：2026-10-17 ~ 2026-10-20，全程在另一台 RK3588 主机（skysi-x5）上远程/本地混合推进。

---

## 目录

1. [开局：硬件勘察与死局](#1-开局硬件勘察与死局)
2. [引导链考古](#2-引导链考古)
3. [SD 卡调试法（无串口时代的眼睛）](#3-sd-卡调试法无串口时代的眼睛)
4. [系统灌装（镜像组装与 MaskRom 刷写）](#4-系统灌装镜像组装与-maskrom-刷写)
5. [eMMC 血案（v1→v17 的十七轮）](#5-emmc-血案v1v17-的十七轮)
6. [initramfs 自愈与全系统首启](#6-initramfs-自愈与全系统首启)
7. [外设逐个点亮](#7-外设逐个点亮)
8. [Type-C 完结篇（充电 + OTG + U 盘）](#8-type-c-完结篇充电--otg--u-盘)
9. [坑典（速查表）](#9-坑典速查表)
10. [资产地图与遗留](#10-资产地图与遗留)

---

## 1. 开局：硬件勘察与死局

**设备**：中国电信天翼云笔记本 TYC4A——RK3566（4×A55）、RK809 PMIC、RTL8822CS（WiFi+BT）、SC8886 充电、CW2015 电量计、HUSB311 Type-C 控制、AK411G eMMC 29.1G、eDP 内屏 1920x1080、无以太网口。

**死局三件套**：
- 没有调试串口（板上无 UART 焊盘引出，JTP1 只有裸测试点）
- 原厂固件是 Android/定制，TYC4ALOG 显示从未有自编内核执行过的痕迹
- 自研 U-Boot 被 BootROM 静默拒绝（连串口都没有，"静默"就是全部信息）

**破局钥匙**：厂商固件 dump（`cankao/rk3566-tyc4a-vendor-firmware-dump.dts` + boot.img 拆解件）——后续所有硬件事实（GPIO、引脚、电源树、面板时序）都以它为准，**绝不重复造轮子**。

## 2. 引导链考古

RK3566 启动链：`BootROM → 0x40 处 MiniLoader（DDR init）→ 0x4000 处 FIT（U-Boot + ATF 段）→ 内核`。

关键考古结论：
- **BootROM 只认 universal 原厂 loader**（自研 idbloader 连同型号 DDR blob 都拒）；最终采用"universal 头 + 自研 FIT"的杂交链
- **SPL 按 FIT config 的 compatible 挑配置**：把 ITS 骨架的 compatible 改成 `sunniwell,z96a-rk3568-laptop-v2` 系（原厂指纹）后，SPL 立刻放行——这是第一次让自编内容被加载
- **mkimage 打包布局是雷**：外部打包的 0x800 对齐填充会被拒，本机 mkimage 紧密打包可通过
- 原厂 FIT 结构经 fdtdump 解码（uboot@0xa00000、atf×6、optee@0x8400000），据此组装 fac/uni 双 FIT

## 3. SD 卡调试法（无串口时代的眼睛）

没有串口的设备怎么调试？三个发明，按时间顺序：

### 3.1 信标（beacon）
U-Boot bootcmd 首行向 SD 卡裸 LBA 写魔数（'TYC4'=U-Boot 活、'RSDI'=到 distro）。插卡开机、读卡判位——**无输出条件下的三态判定**：落 MaskRom=FIT 被拒；无信标=死在 board_init；信标齐=引导链通。
> 坑：U-Boot hush 把数字按**十六进制**解析，`0x22000` 实写十进制 139264 扇区，信标全错位——统一改用 0x5800/0x5801。

### 3.2 ublog（U-Boot 控制台录制）
FE 树 console.c 自带 CONFIG_CONSOLE_RECORD（环形 membuff）。使能后新增 `cmd/ublog.c`：在 bootcmd 起点和 `do_booti` 入口把环形缓冲线性化写到 SD 裸扇区（'ULOG' 魔数+长度+文本）。U-Boot 死前最后一屏由此可读。

### 3.3 sdlog（内核侧裸扇区日志）
`drivers/char/sdlog.c`：printk 全量回放 + panic notifier + 裸扇区环形写。CONFIG_SDLOG=y 进 Image，插卡即录。

### 3.4 SD 槽复用为 UART（最终主角）
查 rk3568-pinctrl.dtsi 实锤：**uart2m1_xfer 就复用在 SD 卡槽的 DAT0/DAT1 焊盘上**（RX=GPIO1_D6=SD DAT1、TX=GPIO1_D5=SD DAT0），与幽兰 SD 转串口工具天然配套。构建 ser 变体 dts（fiq-debugger 换 uart2m1、sdmmc0 禁用）+ ser 版 U-Boot/FIT——**插上转接板即得 1500000 波特全双工控制台**。代价：SD 卡与串口互斥，调试态系统必须在 eMMC。
> 工程铁律从此确立："提升代码的准确性，减少刷机次数才是提升效率的核心"——每一次 MaskRom 循环（手动序列 `ld → db → sleep5 → ld → sleep2 → wl → reset`）约 5 分钟。
> 教训：1500000 波特下长输出必然丢码（线材极限），长命令写 startup.nsh、诊断用短命令。

### 3.5 供电疑云
v7 时代 11.8s"漂移冻结"反复出现——真凶是负载尖峰（HDMI 点亮/USB 枚举/eMMC 上电）撞上供电不足。换单口强供电后消失。**所有"随机冻结"先查电源**。

## 4. 系统灌装（镜像组装与 MaskRom 刷写）

### 4.1 镜像布局（build-sd.sh）
```
0x40    扇区  vendor MiniLoader（universal 头，唯一被 BootROM 接受的）
0x4000  扇区  FIT（自研 U-Boot + 原厂 ATF/optee 段）
16MiB 起       GPT：p1=FAT32 TYC4ABOOT(extlinux+Image+dtb+initrd)  p2=ext4 rootfs
```

### 4.2 刷写铁律（MaskRom）
```
rkdeveloptool ld                              # 确认 Maskrom（2207:350a）
rkdeveloptool db rk356x_spl_loader_verified.bin   # 必须，Maskrom 下 wl 全被拒
sleep 5
rkdeveloptool wl 0 tyc4a-emmc-vXX.img
rkdeveloptool reset
```
- 任何遗留 watch/循环进程会抢 USB 造成 wl 秒败——干净环境
- 本机 rkdeveloptool 的复位命令是 `reset`（文档里的 `rst` 报 invalid）
- 进 MaskRom：JTP1/ED 焊盘短接；eMMC 头部清零（`wl 0 zero16m.bin`）后不插卡自动回 MaskRom，**清头不砖**

### 4.3 灌装内容三件套
基础 rootfs（Armbian 26.8.3 trixie minimal，USTC rock-5b 镜像提取）+ 内核模块（`/lib/modules/<release>` 目录名必须精确等于 `uname -r`）+ overlay（详见 tyc4a-rootfs 仓库）。

## 5. eMMC 血案（v1→v17 的十七轮）

症状：U-Boot 每次都能读 eMMC（内核就是从它启动的），Linux 里 sdhci 探测静默失败或 CMD 卡死。十七轮排查的完整因果链：

| 轮次 | 尝试 | 结论 |
|---|---|---|
| v1-v2 | 首启 | NPU panic——RK3566 无 NPU 硅片但 dts 启用了 rknpu，禁用即过 |
| v3 | — | SDIO WiFi（dwmmc）锁死总线，禁用 sdmmc1 |
| v7-v12 | 驱动层四连补（上游 MISC_CON 时钟修复、tapnum 采样点、DLL bypass 模拟 U-Boot、复位脉冲去除） | **全部无效**——问题不在驱动逻辑 |
| v13 | 对比 yjun123 参考树 | **真因一**：rk3568.dtsi 的 sdhci 节点根本没有 pinctrl——eMMC 引脚从未切到功能模式（控制器 AXI 可访问、中断会触发、PRESENT_STATE 卡在位，但 CMD/DAT 物理断线） |
| v14 | 加 pinctrl 后引脚申请失败 | **真因二**：&sfc（SPI Flash 控制器，板子根本没有 SPI NOR）先到先得占了同一组 GPIO1_B4-C3 |
| v15 | 禁 SFC 后仍冲突 "pin gpio1-19 already requested by 5-006b" | **真因三**：厂商 dump 的 GPIO hex→macro 换算时 D-bank(0x18-0x1f=24-31) 被误映射成 C-bank(0x10-0x17=16-23)：SC8886 中断 PC4→**PD4**、OTG 使能 PC3→**PD3**（撞 emmc_d7）；随后 HUSB311 中断 PC0→**PD0**（撞 emmc_d4） |
| v17 | 三重修复齐装 | **串口首次出现 `mmc0: new HS200 MMC card` + `mmcblk0: p1 p2`**——项目史上第一次 eMMC 枚举 |

> 活体诊断手法（无 blkid 时代）：busybox devmem 读 sdhci PRESENT_STATE/CLOCK_CONTROL 寄存器、`/proc/interrupts` 看 midi 中断计数、手工写 ICE→ICS→SDCLKEN 时钟序列点亮后再看 CMD_INHIBIT 卡死。
> 后续固化：eMMC 引脚范围 GPIO1_B4-C7（12-23）任何设备不得触碰；厂商 dump 的 0x18-0x1f 一律对应 D-bank。

## 6. initramfs 自愈与全系统首启

### 6.1 initramfs 找根三连坑（v18）
自编 busybox initramfs 必掉 shell，三因：①busybox 没编译 blkid applet；②findfs 不认 `PARTUUID=`；③找根逻辑依赖二者。重写 init v4：**mount 试测 + 检查 /sbin/init**（不依赖任何 applet），无限重试 + eMMC 自愈重绑循环（15s 周期，6 轮失败自动重启重抽签）+ switch_root 前注入 SSH 公钥。另修：fstab 的 UUID 是 tarball 旧值（会挂载超时进 emergency）；cmdline 加 panic=15。

### 6.2 USB 零枚举真凶（v18 收官）
全系统起来后 RTL8153 网卡灯不亮、USB 键盘失灵、总线零设备——`vcc5v0_host` regulator state=enabled、GPIO0_B6 实测 hi，但都是假象：**厂商 dump 里使能脚是 GPIO0_A6**（`rockchip,pins=<0 6>`），适配时误写 B6——本板第 4 处 bank 错。运行态验证：`echo 6 > /sys/class/gpio/export; …value=1` → RTL8153 立刻 SuperSpeed 枚举 + link up。永久修复后 dtb 热部署（挂 boot 分区直接换 dtb，**免重刷**）——此后所有 dts 迭代零 MaskRom。

### 6.3 内核版本后缀漂移（隐雷）
重编内核时 git describe 后缀变化（g13dab87→g2532afe）→ `/lib/modules` 目录全部失配 → WiFi 静默失效。修复：按当前树重编模块对齐 + `CONFIG_LOCALVERSION_AUTO=n` 根治。

## 7. 外设逐个点亮

（以下全部遵循"先对照 cankao 原厂 dump，有现成的不造轮子"原则）

### 7.1 WiFi RTL8822CS
- 外部驱动（libc0607 v5.15.8.3，面向 6.x 内核）在 5.10 上 API 断裂 + **内核树 Android gcc-wrapper.py 会静默吞编译输出**（编译失败零诊断的元凶）——弃用
- **树内 rtw88 主线回移版原生支持 8822cs**：`CONFIG_RTW88_8822CS=m`（记得先开 RTW88 总开关），CC=gcc 绕 wrapper 编四模块
- **SDIO error -5 根因**：dts 抄了 `sd-uhs-sdr104` 而原厂没有（板无 1.8V IO 切换）→ CMD11 超时 → 初始化死。**原厂没有的属性不要加**。删掉即 HS 枚举，scan 12 BSS

### 7.2 CW2015 电量计
原厂 compatible 是 SDK 风格 `cw201x`，主线驱动只认 `cellwise,cw2015`——改名即探出；再把原厂 `bat_config_info`（64 字节电池特征）转成 `cellwise,battery-profile` 注入 dts，电量从假 100% 变可信读数。

### 7.3 SC8886 充电（身份大反转）
一度结论"树内无驱动"——实为 **SC8886 是 TI BQ25700 的兼容克隆**（所以厂商 dts 全用 ti,* 属性），unifreq 树的 Rockchip 改版 bq25700 驱动 of_match 原生含 `southchip,sc8886`。充电从未启动的真因：dts `extcon=<&usbc0>`（HUSB311 不注册 extcon）→ DCP 事件永远到不了驱动；改 `extcon=<&usb2phy0>`（注意标签带 usb 前缀）后 12 秒事件到达 → 2.5A 写入 → 芯片 IN_FCHRG=1 实充。
> 读数陷阱：`CONSTANT_CHARGE_CURRENT` 读的是 ADC 实测（ADC 未使能恒 0，别当没充电）；`CONSTANT_CHARGE_VOLTAGE` 7.68V 其实是电池包压。**芯片状态位（IN_FCHRG）才是真相源**。
> **勿运行时 unbind bq25700**：devm regulator 双释放 Oops。
> SC8886 用驱动内 bq25703 备用寄存器表：**ICHG 在 0x02**；0x12-0x16 是未实现区读恒 0xFFFF（别当成锁死）。

### 7.4 三色充电灯 + 拔插自愈
三色灯藏在原厂 dump 的 cw2015 节点里（`charge-led-l/g/w-gpios` = GPIO4_C3/C4/C2；首次 GPIO 盘点漏了 gpio4 的 phandle 0xca）。主线 cw2015 驱动无此功能 → gpio-leds + 用户态守护 `charge-led.sh`。**拔插充电线故障**：重插事件把 ICHG(0x02) 清零且驱动不再重写——守护直读芯片 reg 0x20（bit15=AC/bit10=IN_FCHRG）+ ICHG==0 自动补写 0x09c0，实测清零后 7 秒自愈。电源灯（work_led GPIO0_B7 gpio-leds default-on）同批点亮。

### 7.5 蓝牙 RTL8822CS（三坑）
①内核缺 `CONFIG_BT_HCIUART_RTL`（bool，自动选 3WIRE）；模块链按 `modinfo depends` 逐层补齐（bluetooth→ecdh_generic→ecc + hci_uart + btrtl/btqca/btbcm/btintel）；②老 `wireless-bluetooth`（rfkill platdata）节点占着 GPIO2_B5/B7 与 serdev 冲突——禁用让位；③**dts 写了 `shutdown-gpios` 而 h5 驱动只认 `enable-gpios` → 芯片使能脚从没人拉高**（症状：H5 每 100ms 发 sync 包无应答）。改名后 hci0 注册、scan 9 设备。
> 排障神器：`dynamic_debug` 开 `file hci_h5.c +p` 看 H5 tx/rx；"tx type 15 重发"=对端没上电。

### 7.6 音频 / eDP / 功放
音频两张卡（HDMI + RK809 codec）移植时本来就对，`aplay -l` 直接可见；spk-ctl（GPIO3_A2）也早已在 dts。eDP：时序按原厂 dump 早写好，插线即亮（1920x1080 + pwm 背光 sysfs 可调）。

## 8. Type-C 完结篇（充电 + OTG + U 盘）

### 8.1 dwc3 起死回生
Type-C 的 OTG 控制器（fcc000000.dwc3）从第一天起就在 deferred 列表里（"failed to initialize core"）——dts 漏了 `phys`。**原厂 Type-C 是纯 USB2**（单 `u2phy0_otg`，phy-names="usb2-phy"，无 combphy）。补上后整链复活：dwc3 → HUSB311 摆脱 defer → /sys/class/typec/port0 → PD 协商。

### 8.2 husb311 → rt1711h（上游定音）
dual DRP 下 CC 角色评估必然误落 [source] → tcpm set_vbus → SC8886 OTG 脚拉高 → OTG 模式锁死充电且自锁（自己的 VBUS 搅乱 CC，8 连重绑难逃）。拉 Firefly rk3588 Android12 镜像对比 SDK 版 tcpci_husb311.c——**与 unifreq 版逐字节相同**，病灶不在差异。破局线索是 2026-03 主线上游补丁 v4：**HUSB311 是 Richtek RT1711H 的 pin-to-pin 替代，现有 rt1711h 驱动直接可用**（仅 VID 不同：0x2E99 vs 0x29CF）。移植三件套：rt1711h check_revision 放宽 VID + `CONFIG_TYPEC_RT1711H=y` + dts 换 `compatible="richtek,rt1711h"`。**dual DRP 从此确定性落 [sink]，CC 误判绝迹**（两轮重启验证）。

### 8.3 最终形态实测
- **PD 充电器**：sink + PD 合同 + IN_FCHRG=1 + 绿灯
- **接电脑（OTG 线）**：自动 [sink]/[device]，U 盘 gadget 枚举到主机，同时从主机口充电
- **一转二（PD 头 + OTG 数据线）**：边充边传同时在线——日常形态
- **U 盘 gadget**：configfs Mass Storage（2207:0110），后端 `/root/usbdisk.img`（1G FAT32），插线即盘、开机自建，主机↔tyc4a 文件双向 roundtrip 实测通过
- 已知限制：SC8886 输入限流寄存器（0x3F）写保护，弱源（电脑 USB 口）下链路周期性重连；PD 头无碍

## 9. 坑典（速查表）

| 坑 | 解 |
|---|---|
| 自研 U-Boot 被 BootROM 静默拒 | 用 universal loader 头 + ITS compatible 改原厂指纹 + 本机 mkimage 紧密打包 |
| U-Boot hush 数字按 16 进制解析 | LBA 统一写 0x 前缀并核对十进制值 |
| 随机冻结（11.8s 漂移） | 负载尖峰撞供电不足，换强供电 |
| busybox initramfs 找根失败 | mount 试测 + 检查 /sbin/init，不依赖 blkid/findfs |
| eMMC 不枚举但 U-Boot 正常 | dtsi sdhci 无 pinctrl + SFC 抢脚 + GPIO bank 换算错（0x18-0x1f=D bank） |
| USB 零枚举/网卡灯不亮 | VBUS 使能脚 bank 错（A6≠B6）；regulator "enabled" 会说谎，读引脚实测 |
| gcc-wrapper.py 吞编译输出 | CC=gcc 绕过；"零诊断 Error 1"先怀疑 wrapper |
| SDIO error -5（CMD11 超时） | 原厂没有的属性别加（sd-uhs-sdr104） |
| psy 报 Discharging 但在充电 | 读芯片状态位（IN_FCHRG），别信 psy/regmap 缓存 |
| dtb 改了没生效/时灵时不灵 | **部署从未落盘**：/mnt/p1 的 FAT 挂载重启即丢，scp 静默写进根分区同名目录。部署三查：mount 之后再写、写后 md5 比对、重启后 /proc/device-tree 复核 |
| C-to-C 双 DRP 角色死锁（两侧都 device） | 对端口可能**只认 VBUS**（收电才当 host，不协商数据角色）：DRP 掷到 source 供电即通；通不了拔插重掷，别急着改 dts（§15） |
| bq25700/sc8886 运行时 unbind | devm 双释放 Oops，禁止 |
| 重编内核后 WiFi 静默失效 | git 后缀漂移→modules 目录失配；LOCALVERSION_AUTO=n |
| dts 属性名不被驱动认 | shutdown-gpios vs enable-gpios——查驱动 of_property/gpiod_get 名单 |
| serdev/hci 静默失败 | dynamic_debug 开 file +p 看协议层 tx/rx |
| 无串口设备调试 | SD 槽复用 UART2m1 + ublog/sdlog 裸扇区日志 + 信标魔数 |
| dtb 更新 | 挂 boot 分区直接换文件，免 MaskRom 重刷 |

## 10. 资产地图与遗留

- **tyc4a-kernel**：unifreq 5.10.160 树 + 全部板级改动（dts×4 变体、rt1711h VID、cw2015 profile、charge LEDs、sdmmc1、USB VBUS…）+ .config
- **tyc4a-rootfs**：overlay + initramfs init v4 + build-sd.sh + 装配文档
- **tyc4a-porting**（当时的私有仓库，即本记录）：全记录 + TASKS.md / EMMC-FIX.md / DTS-AUDIT.md 附录
- 设备侧资产：`/root/armbain`（工作机）与 `/opt/nvme0n1p2/tyc4a-build`（构建树、镜像历史 v1-v27、引导链备份 64MB）
- 遗留（低优先）：SC8886 输入限流弱源自适应（寄存器写保护，需驱动级方案）、gadget 换 RNDIS 网卡形态、蓝牙 userland 配对实测、eDP 休眠唤醒策略

---

*整理自 2026-10-17~20 的完整排障会话；每个结论都有当时的寄存器读数、串口日志或枚举记录背书。*

## 11. GPU + VPU 硬件加速（2026-10-20 终局）

### 11.1 Mali-G52 Panfrost GPU
- `CONFIG_DRM_PANFROST=y` 内建（模块方式撞未导出 drm 符号）
- dts 补主线格式 OPP 表 594MHz@0.9V（BSP leakage 表被 opp core 拒）
- 此树老 dtc 不接受根块外新根级节点 → OPP 表放 `/ {}` 内
- 验证：`glxinfo` = Mali-G52 r1 (Panfrost) GL3.1 Mesa25，glxgears 60FPS

### 11.2 RKVDEC VPU 硬件视频解码（rockchipmpp GStreamer 插件）
- 源码：`rockchip-linux/mpp`（库）+ `geekerlw/gstreamer-rockchip`（插件，原 rockchip-linux 仓已 404）
- librockchip-mpp：RK3588 本机 cmake 编译，`make install` → `/usr/local/lib/librockchip_mpp.so`
- GStreamer 插件：**必须在 tyc4a 设备上原生编译**（本机编译的 .so 因 GStreamer ABI 差异加载失败）
- 编码器 MPP API 不兼容（geekerlw 分叉基于旧 API）→ **只编解码器**，注释掉编码器注册
- 老的 autotools 需 `common` 子模块（freedesktop git 已挂）→ **手写 82 行 Makefile 绕过**
- 解码能力：H.264 / H.265 / MPEG-1/2/4 / VP8，rank=primary+1 自动优先于软解
- 关键引号坑：SSH 嵌套 heredoc 写 Makefile 时 `-DVERSION="1.0"` 引号丢失 → 需用 `'-DVERSION="1.0"'` 格式

### 11.3 PWM 电源灯调光
- 发现 GPIO0_B7 = pwm0_m0 复用脚
- `CONFIG_LEDS_PWM=m` + pwm-leds dts 节点
- `pinctrl-names = "active"` 与 dtsi 保持一致（写 "default" 会 probe 挂起）
- charge-led 守护启动时自动设 60/255 柔亮度

### 11.4 桌面系统
- XFCE 最小组件（xfwm4/session/panel/settings/desktop/power-manager/terminal/thunar/mousepad）
- 合成器默认关闭（llvmpipe 软件渲染优化）
- Epiphany 浏览器（WebKitGTK）+ NetworkManager 图形配置
- xfce4-battery-plugin 面板电量显示
- deb 包 `tyc4a-desktop_1.0.5_arm64.deb`（GitHub tyc4a-desktop 仓库）

### 11.5 WebKit 浏览器优化
- dnsmasq 本地 DNS 缓存（223.5.5.5/119.29.29.29 上游）
- `WEBKIT_FORCE_COMPOSITING_MODE=1` 写入 /etc/profile.d/
- GPU devfreq governor → performance（常驻 594MHz）
- 瓶颈分析：WebKitGTK 的光栅化在 CPU（架构限制），GPU 只做最终合成（6% 利用率）

## 12. 音频路由 + 桌面音频（2026-10-21）

### PipeWire 音频链路
- 安装：pipewire + pipewire-pulse + wireplumber（Chromium 用 PulseAudio 协议）
- 关键坑：**PipeWire 默认选 HDMI sink**（ID 编号靠前），扬声器被晾着 → 无声
- 修复：`wpctl set-default <RK809_sink_id>` 强制路由到板载扬声器
- RK809 codec Playback Path 设为 SPK（amixer -c 2 cset name="Playback Path" SPK）
- 残留 socket 坑：pipewire-pulse 崩溃后 `/run/user/0/pulse/native` 残留 → 下次启动报 "Address already in use" → `rm -f` 清理后重启

### 桌面 deb v2.0.1 全功能清单
| 功能 | 实现 |
|---|---|
| Chromium 浏览器 | GPU + VPU 加速（Skia 光栅化 + rkvdec 硬解） |
| PipeWire 音频 | 扬声器/耳机自动路由，默认 sink 修正 |
| 温度守卫 | >70°C GPU 降频 / >80°C CPU+GPU / <65°C 恢复 |
| CPU 性能模式 | cpufrequtils 常驻 1.99GHz + 温度保护 |
| DNS 缓存 | dnsmasq（223.5.5.5/119.29.29.29） |
| 电量面板 | xfce4-battery-plugin |
| 网络 GUI | NetworkManager + nm-applet |
| 桌面 | XFCE（合成器关，GPU 加速下可选开） |

## 13. 终局复盘（2026-10-21）

### 13.1 项目全貌

从一台**没有任何调试接口、BootROM 拒绝自编引导**的"砖头候选"，到全功能 Linux 桌面主机：

```
起点:  MaskRom 砖头 + 无串口 + 无显示 + 原厂 Android
终点:  Armbian 26.8.3 + XFCE 桌面 + Chromium + WiFi/BT/摄像头
       + Type-C 充电/OTG/U盘 + 三色充电灯 + 扬声器/耳机
       + VPU 硬件视频解码 + GPU Panfrost + 温度守卫
       + 5 个 GitHub 开源仓库 + 完整刷机教程 + 一键安装 deb
```

### 13.2 硬件支持终态

| 类别 | 项目 | 状态 | 驱动 |
|---|---|---|---|
| **核心** | eMMC 29.1G HS200 | ✅ | sdhci-dwcmshc |
| | DDR3L 4GB | ✅ | (硬件) |
| | RK809 PMIC | ✅ | rk808 MFD |
| **显示** | eDP 内屏 1920x1080 | ✅ | vop2+panel-edp+pwm |
| | HDMI 输出 | ✅ | dw-hdmi |
| **输入** | 内置键盘(USB HID) | ✅ | usbhid |
| | 触摸板(Fn+F2 开关) | ✅ | usbhid Mouse |
| | USB 键盘/鼠标 | ✅ | usbhid |
| **网络** | WiFi RTL8822CS | ✅ | rtw88_8822cs (SDIO) |
| | 蓝牙 RTL8822CS | ✅ | hci_uart serdev |
| | 有线(USB RTL8153) | ✅ | r8152 内建 |
| **视频** | 摄像头 720P UVC | ✅ | uvcvideo |
| | VPU rkvdec2 | ✅ | rockchipmpp GStreamer |
| **GPU** | Mali-G52 | ✅* | panfrost (GLX OK, EGL 有限) |
| **音频** | RK809 codec 扬声器 | ✅ | PipeWire→ALSA |
| | 耳机检测 | ✅ | rk-headset extcon |
| | HDMI 音频 | ✅ | dw-hdmi-audio |
| **电源** | PD 充电 SC8886 | ✅ | bq25700 (BQ25700 兼容) |
| | 电量计 CW2015 | ✅ | cw2015_battery |
| | RTC | ✅ | rk808-rtc |
| | 电源键/音量键 | ✅ | rk805-pwrkey / adc-keys |
| | 盖板开关 | ✅ | gpio-key-lid (MH248) |
| **灯光** | 电源灯 PWM 调光 | ✅ | pwm-leds |
| | 充电三色灯 | ✅ | gpio-leds + 守护 |
| | 键盘 LED | ✅ | usbhid |
| **Type-C** | PD 充电 | ✅ | rt1711h (HUSB311 兼容) |
| | OTG 数据 | ✅ | dwc3 dual-role |
| | U 盘 gadget | ✅ | configfs mass_storage |
| **存储** | SD 卡槽 | 🟡 | base dtb 可用 / ser 复用串口 |

### 13.3 关键突破点时间线

| 时间 | 突破 | 影响 |
|---|---|---|
| 10-18 | universal loader 头 + ITS compatible 指纹 | 引导链首次跑通 |
| 10-18 | SD 槽复用 UART2 串口 | 获得"眼睛" |
| 10-19 | eMMC pinctrl 缺失根因 | eMMC 从不枚举→HS200 稳定 |
| 10-19 | GPIO bank 换算错误(5处) | USB/eMMC/Type-C 全灭的元凶 |
| 10-20 | init v4 mount 试测找根 | initramfs 不再掉 shell |
| 10-20 | USB VBUS GPIO0_A6 | USB 口有电，外设全活 |
| 10-20 | rtw88 树内驱动 + 删 sdr104 | WiFi 扫描 12 BSS |
| 10-20 | hci_uart serdev + enable-gpios | 蓝牙 hci0 注册 |
| 10-20 | rt1711h 替换 SDK husb311 | Type-C 角色确定性落位 |
| 10-20 | SC8886=BQ25700 克隆 | 充电从未启动→实充 |
| 10-20 | cw2015 battery-profile 注入 | 电量从假100%变可信 |
| 10-20 | panfrost OPP 表 | GPU Mali-G52 上线 |
| 10-20 | rockchipmpp GStreamer | VPU 硬件视频解码 |
| 10-21 | PipeWire sink 路由修正 | 浏览器有声了 |

### 13.4 踩坑精要（给后来者）

| # | 坑 | 解 |
|---|---|---|
| 1 | GPIO hex→macro 换算 bank 错(5处) | D-bank=0x18-0x1f, 不是 C-bank |
| 2 | BSP sdhci 无 pinctrl | 手动加 emmc_bus8/clk/cmd |
| 3 | SFC 抢 eMMC 引脚 | 禁用 &sfc |
| 4 | SC8886 用 bq25703 寄存器表 | ICHG@0x02, 不是 0x14 |
| 5 | SDK husb311 CC 评估 bug | 换 rt1711h(上游认证) |
| 6 | busybox 无 blkid | mount 试测找根 |
| 7 | dts 加了原厂没有的属性(sdr104) | CMD11 1.8V 挂死→删掉 |
| 8 | shutdown-gpios vs enable-gpios | h5 驱动只认后者 |
| 9 | rk817-battery/charger 噪音 | 原厂同样无节点,无害 |
| 10 | extcon 指向 usbc0(无 extcon) | 改 &usb2phy0(BC1.2 源) |
| 11 | 老 dtc 不接受根块外新根级节点 | OPP/leds 节点放 /{} 内 |
| 12 | 模块撞未导出 drm 符号 | panfrost 编 =y 内建 |
| 13 | GStreamer 跨机 ABI 不兼容 | 设备上原生编译 |
| 14 | PipeWire 默认选 HDMI sink | wpctl set-default 到 RK809 |
| 15 | BSP 5.10 EGL 无 ES3/GL config | GPU 光栅化受限于内核 DRM |

### 13.5 架构方案（最终部署态）

```
┌─────────────────────────────────────────────────┐
│                  应用层                          │
│  Chromium(SwiftShader) / Epiphany / XFCE       │
├─────────────────────────────────────────────────┤
│              中间件 / 服务                       │
│  PipeWire(音频) / NetworkManager(网络)          │
│  GStreamer+rockchipmpp(视频) / dnsmasq(DNS)     │
│  tyc4a-thermal-guard(温度) / charge-led(灯光)  │
├─────────────────────────────────────────────────┤
│               内核 5.10.160                     │
│  panfrost(GPU) / rkvdec2(VPU) / rtw88(WiFi)   │
│  hci_uart(BT) / bq25700(充电) / cw2015(电量)   │
│  vop2(显示) / dwc3(USB) / sdhci(eMMC)          │
├─────────────────────────────────────────────────┤
│              硬件 RK3566                        │
│  4×A55@1.99GHz / Mali-G52 / RK809 / 4GB DDR3L │
│  29.1G eMMC / RTL8822CS / SC8886 / CW2015     │
│  HUSB311 / AK411G eMMC / MH248 Hall           │
└─────────────────────────────────────────────────┘
```

### 13.6 五仓库资产

| 仓库 | 用途 | 大小 |
|---|---|---|
| tyc4a-kernel | 内核源码+全部板级修复 | 237MB |
| tyc4a-uboot | U-Boot+ublog 信标+FIT | 21MB |
| tyc4a-rootfs | 系统定制层+刷机教程 | 18KB |
| tyc4a-desktop | 一键桌面 deb v2.0.1 | 31KB |
| tyc4a-porting(私有) | 本文档+boot-assets | 6MB |

### 13.7 遗留改进项

| 项目 | 优先级 | 说明 |
|---|---|---|
| GPU EGL 光栅化 | 低 | 需内核 6.x(主线 Panfrost 成熟) |
| SC8886 输入限流自适应 | 低 | 0x3F 写保护，需驱动级方案 |
| Fn 亮度组合键 | 低 | 键盘 MCU 固件层不发码 |
| RKVENC 编码器 | 低 | MPP API 版本差异待移植 |
| RGA 2D 加速 | 低 | 未暴露给用户态 |
| 内核 6.x 移植 | 中 | 解决 GPU EGL + 更多主线驱动 |

## 14. dwc3 偶发整机崩溃 — 根因定位与修复（2026-10-27）

KVM 装机流程中三次确认的整机崩溃（详见 [故障报告](../reports/dwc3-crash-20261027/fault-report.md)）：debugfs mode 写入 100% 挂死、gadget 重绑 × 被控机端口复位并发无预兆静默死机。采集设施全灭（sdlog 死设备名 + ramoops 缺位）条件下以源码倒查法定位三个**行级可证实**的根因：

1. **`gadget->irq` 从未赋值**——udc core 解绑路径的 `if (gadget->irq) synchronize_irq(...)` 恒假，线程化 IRQ 中的 gadget 回调与 `driver->unbind` 释放并发 = IRQ 上下文 UAF（实例 3 主根因，一行修复）
2. **4 处事件回调放锁后重读 `gadget_driver`**——指针缓存 + NULL 防护
3. **`dwc3_gadget_pullup` 与 `__dwc3_set_mode` 零同步并发重编控制器**——`mutex_trylock` 串行化（实例 1/2）

配套：sdlog 降级为 60s 周期重试永不放弃；`build-sd.sh` 尾部 256 MiB 专用 p3 日志窗口（裸写不再可能落进 ext4）。

真机验证（192.168.68.164）：300 轮 rebind 风暴 + 100 次 mode 写入原语 + 并发 debugfs 锤击，零崩溃零 oops，模块 ABI 兼容。已合入 `tyc4a-kernel` main（`2826c78`）。

**完整复盘（含四条弯路：假设清单误导、API 提交技巧、dts 重复节点乌龙、release 漂移二踩）见 [DWC3-CRASH-FIX.md](../reports/dwc3-crash-20261027/DWC3-CRASH-FIX.md)。**

---

## 15. OTG 角色死锁三连败复盘（2026-10-28）

> 背景：MSD OTG 线插测试笔记本唯一 C 口做全链路验证，同一配置"昨天能枚举、今天不通"。三轮 dts 修复（ufp → sink-only → 回退 dual/try-sink）前两轮无效并产生一次错误提交（`38fc37e`，已由 `5604616` 回退）。终局：回退原始配置后重启即通（480Mbps 枚举 + 8MB 读写 roundtrip md5 一致）。**配置从头到尾就没坏过，坏的是观测与部署。**

### 15.1 三层原因

1. **假部署（最大头）**：启动分区 FAT 靠会话内手动 `mount /mnt/p1`，设备一重启挂载即丢；此后每轮"部署"dtb 实际 scp 进了根分区同名目录，启动的始终是旧 dtb。两轮实验的变量从未注入，却在对其结果归因——"ufp 不生效""电源角色主导""sink-only 是解"三个结论全是空中楼阁。
2. **对端口行为非标**：测试本子的 C 口不协商 CC 数据角色，**只认 VBUS**——收到供电才激活 host 方向。标准 DRP 心智模型（"我固定 sink，对端必翻转"）在此口完全不成立；反而 sink-only 让双方都呈现 Rd，无人供电，链路死。
3. **CC 协商本身是掷骰子**：同线同配置，插一次一个结果（≈50/50 谁供电）。单次插拔的结果既不能证明方案有效也不能证明无效——昨天通、今天不通，纯粹骰运不同。

### 15.2 方法论教训（按代价排序）

1. **变更后先验证变量已注入，再看响应**：改 dts 应先比对 `/proc/device-tree` 实际值（运行态），而不是只观察末端行为。末端失败无法区分是配置错还是配置没进去。
2. **随机系统做统计实验**：CC 掷骰子系统里，固定配置连续插拔 N 次再下结论；一次不通就推翻方案 = 被噪声牵着走。
3. **现场事实优先于模型推断**：用户一句"就一个口、之前都能访问"是该口能当 host 的最强证据，却被"属性只读+无 PD"的间接推断压过，得出"物理无解"的错误定论。
4. **假部署会连锁污染上游**：基于假观测写的 git 提交、wiki 结论都需要返工回退——错误不只浪费本轮，还会误导后来者。

### 15.3 防复发

- dtb 部署标准化：`mount → 写入 → sync → md5 三方比对（本地/启动分区/重启后 /proc/device-tree）`，任一不符即中止（已入坑典）。
- `tyc4a-kernel` 提交说明已记录该口 VBUS 特性与"DRP 输了重插"的处置。
- KVM 部署的 connector 终态：`dual + try-sink`（对标准被控机口落 device/sink；对 VBUS 型口靠 source 供电激活对端）。
