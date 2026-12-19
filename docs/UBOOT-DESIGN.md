# TYC4A U-Boot 整体设计文档

> 收录说明：本文从原私有仓库 `tyc4a-uboot` 的工作区收录（该文件在那里尚未提交），写于 2026-11-20。文中相对于 U-Boot 源码树的路径（`fit-assembly/`、`include/configs/nanopi5.h` 等）对应本仓库的 [`u-boot/`](../u-boot/) 目录。

> 版本:v2(2026-11-20,含 USB→TF→eMMC 启动顺序改造)
> 基线:本仓库 HEAD;血统:FriendlyElec uboot-rockchip v2017.09(nanopi5 分支)
> 配套:`tyc4a-kernel`(内核)/ `tyc4a-rootfs`(文件系统+刷机)/ `tyc4a-porting`(排障史)

---

## 1. 项目概述

**目标**:为 TYC4A(RK3566 天翼云笔记本,无官方支持的无串口消费级设备)建立一块可自主演进的第一级引导,支持从 USB / TF / eMMC 三种介质启动 Linux 发行版(Armbian extlinux 形态为主),并保留 Rockchain(Android/GPT 镜像)兼容路径。

**硬约束**(决定了全部设计取舍):

| 约束 | 后果 |
|---|---|
| BootROM 只接受 universal 原厂 loader 头 | loader1 必须沿用原厂 MiniLoader,我们只能替换 FIT 段(U-Boot 本体) |
| SPL 按 FIT config 的 `compatible` 挑配置,非原厂指纹被拒 | config 必须携带 `sunniwell,z96a-rk3568-laptop-v2` 系指纹 |
| 无调试串口,HDMI/eDP 可能不亮 | 全部排障依赖 SD 卡信标 + ublog 控制台落卡(§8) |
| FIT 必须紧密打包(`-E -p 0x1000`) | 别家 binman 0x800 对齐布局会被拒,统一用本树 mkimage |

---

## 2. 引导链总体架构

```
上电
 │
 ▼
BootROM(按 Rockchip 介质顺序找 loader)
 │  读 LBA 0x40:universal MiniLoader(原厂 loader1,含 DDR 初始化)
 ▼
MiniLoader(原厂 TPL/SPL,不可替换)
 │  DDR init → 按 compatible 挑 FIT config → 加载 LBA 0x4000(8MB)处 FIT
 ▼
FIT(config-1 指纹门禁,见 §4)
 │  atf-1   → 0x00040000(BL31 主入口,EL3)
 │  u-boot  → 0x00a00000(本树编译的 U-Boot 本体)
 │  atf-2..6→ SRAM/PMU 段(0x5a000 / 0x5c000 / 0xfdca0000 / 0xfdb30000 / 0xfdb50000)
 │  fdt-1   → 板级 DTB(base 或 ser 变体)
 ▼
BL31(TF-A)→ 跳转 U-Boot proper @0x00a00000
 │  console = serial(UART2 1500000)+ vidconsole(HDMI/eDP)
 │  bootdelay 3s → 自动执行三介质逐级启动链(§7)
 ▼
Linux(extlinux / boot.scr / Android GPT / FIT)
```

**内存布局要点**(`include/configs/rk3568_common.h`):

| 符号 | 值 | 用途 |
|---|---|---|
| `CONFIG_SYS_TEXT_BASE` | 0x00a00000 | U-Boot 本体加载/入口(FIT 同址) |
| `CONFIG_SYS_LOAD_ADDR` | 0x00c00800 | 通用加载地址 |
| `CONFIG_SPL_LOAD_FIT_ADDRESS` | 0x10000000 | SPL 加载 FIT 用 |
| `kernel_addr_r` | 0x00280000 | distro 内核加载 |
| `fdt_addr_r` | 0x08300000 | distro DTB |
| `ramdisk_addr_r` | 0x0a200000 | distro initrd |
| `scriptaddr` | 0x00c00000 | boot.scr / 信标写入暂存(mw.l 填充后写卡) |

> 注:本树构建的 `spl/u-boot-spl.bin` 在生产流程中**不使用**(DDR 初始化由原厂 MiniLoader 完成),仅作实验预留。FIT 装的是 `u-boot-nodtb.bin + dtb`。

---

## 3. 存储介质布局(SD/eMMC 同构)

```
LBA 0x40   (64 扇区 / 32KB)   universal MiniLoader(原厂头,BootROM 唯一接受)
LBA 0x4000 (8MB)              本树编译的 FIT(u-boot + ATF + DTB)
LBA 0x5800-0x5804 (≈11MB)     信标裸扇区 ×5(§8,GPT 前保留区,零风险)
LBA 0x5900+ (≈11.25MB)        ublog 快照①:bootcmd 起点时的控制台全量
LBA 0x5F00+ (≈11.6MB)         ublog 快照②:booti 跳内核前最后状态(累积)
16MiB 起                      GPT:uboot/trust/boot/…(Rockchain)或
                              FAT32(/boot/extlinux)+ ext4(Armbian)
```

信标与 ublog LBA 全部 < 16MiB,落在 GPT 起点前的保留裸区,不会破坏任何文件系统。

---

## 4. FIT 镜像设计(`fit-assembly/`)

**段表**(`tyc4a-uni.its`,两变体共用骨架,仅 `fac/` 产物不同):

| 段 | 类型 | 加载地址 | 来源 |
|---|---|---|---|
| u-boot | standalone | 0x00a00000 | `fac/u-boot-nodtb.bin`(本树编译) |
| atf-1 | firmware | 0x00040000 | `uni/u-atf-1.bin`(原厂 BL31 主段) |
| atf-2/3 | firmware | 0x5a000 / 0x5c000 | 原厂 SRAM 段 |
| atf-4 | firmware | 0xfdca0000 | PMU SRAM 段 |
| atf-5/6 | firmware | 0xfdb30000 / 0xfdb50000 | PMU SRAM 段 |
| fdt-1 | flat_dt | — | `fac/fdt.dtb`(板级 DTB 变体) |

**config-1 门禁**:`compatible = "sunniwell,z96a-rk3568-laptop-v2", "rockchip,rk3568"` —— 原厂 SPL 按此指纹挑选配置,写 evb 的会被拒(实测结论)。

**打包纪律**:`mkimage -E -p 0x1000`(外部紧密布局)。段结构由原厂 FIT `fdtdump` 解码所得,ATF 六段拆分必须保持。

**产物**:`tyc4a-uni-rebuilt.itb`(base)/ `tyc4a-ser-uni-rebuilt.itb`(ser),同一 its + 不同 `fac/` 产物。

---

## 5. 板级配置

### 5.1 变体矩阵

| 变体 | dts | 串口 | TF 卡槽 | 用途 |
|---|---|---|---|---|
| base | `rk3566-tyc4a.dts` | 无外部串口 | 可用 | 日常/量产形态 |
| ser | `rk3566-tyc4a-ser.dts` | UART2 复用 SD 卡槽 DAT0/DAT1 | 物理占用,禁用 | 深度调试(§9) |

两 defconfig 仅 `DEFAULT_DEVICE_TREE` 一行之差,其余全部共用(`include/configs/nanopi5.h`)。

### 5.2 外设拓扑(dts 实配)

- **显示**:HDMI @VP0(4K phy-table)+ eDP 面板 1920x1080@60 @VP1(force-hpd)+ pwm4 背光(GPIO0_C7 使能、GPIO0_C4 面板使能);VOP2 + IOMMU;vidconsole 双输出
- **存储**:eMMC = sdhci(HS200)/ TF = sdmmc0 / SDIO WiFi = sdmmc1
- **USB**:`usbdrd30`+dwc3(**otg**:gadget rockusb 救援 / host)/ `usbhost30`+dwc3(host)/ usb_host0/1 ehci+ohci(USB2 主机口:键盘 + U 盘)
- **电源**:RK809 PMIC(i2c0,io-domain)、SYR837 vdd_cpu、fuel-gauge rk817

### 5.3 关键 Kconfig 决策

| 配置 | 值 | 理由 |
|---|---|---|
| `CONFIG_USING_KERNEL_DTB` | 关 | U-Boot 使用自带全量 DTB,不受内核 DTB 漂移影响 |
| `CONFIG_BOOTDELAY` | 3 | USB 键盘人工干预窗口 |
| `CONFIG_CONSOLE_RECORD` | 开(128KB) | ublog 无串口排障的数据源 |
| `CONFIG_EFI_LOADER` | 关 | 2017.09 vendor 树 EFI 成熟度风险;extlinux/boot.scr 已覆盖 Armbian |
| `CONFIG_USB_KEYBOARD` | 开 | 无串口设备唯一交互通道 |
| `CONFIG_ANDROID_BOOTLOADER/AVB` | 开 | 保留 Rockchain(Android GPT 镜像)兼容路径 |

---

## 6. 设备编号模型(启动顺序的基础)

**mmc 序号由 `rk3568-u-boot.dtsi` aliases 锁定**(编译产物实测),与节点启停、启动介质无关:

| U-Boot 设备 | 控制器 | 物理介质 |
|---|---|---|
| **mmc 0** | sdhci@fe310000 | eMMC |
| **mmc 1** | sdmmc0@fe2b0000 | **TF 卡槽** |
| mmc 2 | sdmmc1@fe2c0000 | SDIO WiFi(非存储) |

推论:ser 变体禁用 sdmmc0 后 `mmc dev 1` **空缺报错**(不会重排、不会误指向 eMMC)——信标/ublog 天然安全跳过。

**USB**:`usb start` 枚举所有 host 控制器,`usb 0:1` = 第一块 mass storage 的第一分区;枚举失败仅意味着该介质不存在,链路继续。

---

## 7. 启动顺序设计(核心)

### 7.1 设计原则(ylboot 思路)

**逐介质完整尝试**:每个介质把该介质上所有可启动形态全部试完,才轮到下一个介质。避免"全局先试 A 形态再试 B 形态"导致跨介质优先级错乱(如 eMMC 的 Android 抢在 TF 的 Armbian 之前)。

### 7.2 启动链全景(`include/configs/nanopi5.h` 的 `RKIMG_BOOTCOMMAND`)

```
bootcmd
 ├─ mmc dev 1; 信标 'TYC4'@0x5800; ublog@0x5900        ← 排障通道(§8,有 TF 才生效)
 ├─ usb start                                           ← 提前枚举 U 盘(幂等,失败不阻塞)
 │
 ├─ 信标 'USBC'@0x5802
 ├─ ① USB 段:run bootcmd_usb0
 │      └─ distro 扫描:extlinux.conf → boot.scr(分区表 bootable 优先)
 │
 ├─ 信标 'TFSD'@0x5803
 ├─ ② TF 段:setenv devtype mmc; setenv devnum 1
 │      boot_fit → boot_android mmc 1 → bootrkp        ← rockchain(Rockchip 镜像)
 │      → run bootcmd_mmc1                              ← distro 扫描
 │
 ├─ 信标 'EMMC'@0x5804
 ├─ ③ eMMC 段:setenv devtype mmc; setenv devnum 0
 │      boot_fit → boot_android mmc 0 → bootrkp        ← rockchain
 │      → run bootcmd_mmc0                              ← distro 扫描
 │
 └─ 信标 'RSDI'@0x5801; run distro_bootcmd              ← 终局兜底(全量重扫)
```

每段命中即启动不再返回;全部失败则落入 3s 交互提示符。

### 7.3 两条启动路径

**distro 路径**(Armbian 等标准发行版):`boot_targets=usb0 mmc1 mmc0` 驱动,逐介质执行 `usb start / mmc dev` → `part list -bootable` → `fstype` 探测 → `/extlinux/extlinux.conf`、`/boot.scr` 扫描。EFI(grub)预留位未启用(§5.3)。

**rockchain 路径**(Rockchip Android/GPT 镜像):
- `boot_android mmc N` —— **显式参数**直解析设备(`blk_get_dev(argv)`),逐介质精确
- `boot_fit` / `bootrkp` —— 内部走 `rockchip_get_bootdev()`(param→atags→scan 一次性锁定),设备选择维持出厂现状;放在每段开头作为兼容尝试,失败快速返回

### 7.4 实现机制:`BOOT_TARGET_DEVICES` 惰性重定义

`nanopi5.h` 在 include `rk3568_common.h` 之后 `#undef BOOT_TARGET_DEVICES` 并重定义为 `usb0 → mmc1 → mmc0`。由于 `CONFIG_EXTRA_ENV_SETTINGS`(含 `BOOTENV`)在 env 编译单元**使用时才展开**,板级重定义生效——与树内既有的 `RKIMG_DET_BOOTDEV` 覆盖惯用法同源,不污染 rockchip-common.h 其他板卡。

编译产物实测:`boot_targets=usb0 mmc1 mmc0`、`bootcmd_usb0/mmc1/mmc0` 均已生成。

---

## 8. 无串口排障设计

### 8.1 信标协议(单扇区魔数)

bootcmd 各阶段向 `mmc dev 1`(TF 卡)裸扇区写 4 字节 ASCII 小端魔数(`mw.l` 填 8 双字)。读卡器回读即知启动走到哪一级:

| LBA | 魔数 | 值 | 含义 |
|---|---|---|---|
| 0x5800 | 'TYC4' | 0x54594334 | bootcmd 已开始执行 |
| 0x5802 | 'USBC' | 0x43425355 | 进入 USB 段 |
| 0x5803 | 'TFSD' | 0x44534654 | 进入 TF 段 |
| 0x5804 | 'EMMC' | 0x434D4D45 | 进入 eMMC 段 |
| 0x5801 | 'RSDI' | 0x49534452 | 三介质全部失败,distro 兜底 |

> 注意:hush 把数字按**十六进制**解析,LBA 均为十六进制(host 工具按十进制读卡会差 5 倍)。

**排障决策树**:无 'TYC4' → 死在 loader/FIT 阶段;有 'TYC4' 无 'USBC' → `usb start` 挂起;有 'USBC' 无 'TFSD' → USB 扫描卡死;… 有 'RSDI' → 介质全空/全不可启动。

### 8.2 ublog(控制台全量落卡)

`cmd/ublog.c`:`CONFIG_CONSOLE_RECORD` 环形缓冲(128KB)线性化后写 TF 裸扇区。帧格式:

```
+0  u32 magic 'ULOG' (0x474f4c55)
+4  u32 payload 长度
+8  u32 保留
+12 控制台文本(旧→新),尾扇区零填充
```

两个快照点:bootcmd 起点 @0x5900;`cmd/booti.c` 跳内核前 @0x5F00(累积,含失败现场)。

**与信标互补**:信标答"走到哪",ublog 答"当时屏幕上是什么"。host 工具:`check-beacon.sh` / `ublog-dump.sh`(tyc4a-porting)。

---

## 9. ser 调试变体(串口 ↔ TF 互斥)

**机制**:`uart2m1_xfer` 把 UART2 复用到 SD 卡槽 DAT0(GPIO1_D5,TX)/DAT1(GPIO1_D6,RX)焊盘,1500000 波特;`sdmmc0` 同步禁用。插上 SD 转串口转接板即得全双工控制台(与幽兰 SD 转串口工具天然配套)。

**推论链**(全部经编译产物验证):

1. 串口在 SPL/最早期初始化,**与启动介质无关** —— 无论最终从 USB 还是 eMMC 启动,日志全程从卡槽引脚出
2. ser 下 TF 永不可选 → 实际启动顺序 = **USB → eMMC**(TF 段 `mmc dev 1` 秒失败跳过)
3. 信标/ublog 的 `mmc dev 1` 因 alias 锁定而空缺报错 → **安全跳过,绝不误写 eMMC**
4. ser 有真串口,本就不依赖信标/ublog;两变体排障闭环各自成立:**base = TF 信标 + ublog,ser = 串口直看**

---

## 10. 救援通道

- **rockusb gadget**:`usbdrd30` dwc3 otg 接 host 时以 PID 0x350a 枚举为 Rockchip 下载设备(rockusb/fastboot 刷机),即使启动链全坏、原厂 loader 在,也可 USB 救砖
- **USB 键盘**:bootdelay 3s 窗口内可按键打断 autoboot 进入 U-Boot shell(无串口设备的人工干预通道)

---

## 11. 构建与产物

```
make tyc4a_defconfig && make -j$(nproc)        # base 变体(gcc 原生编译)
cp u-boot-nodtb.bin u-boot.dtb → fit-assembly/fac/
mkimage -E -p 0x1000 -f tyc4a-uni.its tyc4a-uni-rebuilt.itb

make tyc4aser_defconfig && make -j$(nproc)     # ser 变体,同上换 fac/ 产物
→ tyc4a-ser-uni-rebuilt.itb
```

| 产物 | 用途 |
|---|---|
| `fit-assembly/tyc4a-uni-rebuilt.itb` | base 刷机镜像(→ SD/eMMC LBA 0x4000) |
| `fit-assembly/tyc4a-ser-uni-rebuilt.itb` | ser 调试镜像 |
| `u-boot`(ELF)/ `u-boot.dtb` | 符号调试 / dts 对照 |

构建期验证(本次已过):两 defconfig 编译零新告警;`strings u-boot` 校验 `boot_targets` 与全部信标魔数;`dumpimage -l` 校验 FIT 段结构与哈希。

---

## 12. 设计决策记录(ADR 摘要)

| # | 决策 | 理由 |
|---|---|---|
| 1 | 血统选 FE v2017.09 | 唯一同时具备:可用 rk356x DDR 链(经原厂 loader)、HDMI vidconsole、boot_fit→distro extlinux 路径、gcc15 原生可编 |
| 2 | 逐介质完整尝试(ylboot 式)而非"全局 rockchain→全局 distro"两阶段 | 保证跨介质优先级严格:android-TF 仍优先于 armbian-eMMC |
| 3 | `boot_fit`/`bootrkp` 设备选择维持 atags/scan 现状不动 | 改动其锁定机制风险高且收益小;逐介质精度由 `boot_android mmc N` 显式参数 + distro 扫描保证 |
| 4 | pxe/dhcp 移出默认 `boot_targets` | 用户要求严格三介质顺序;网络兜底可 `setenv boot_targets ... pxe dhcp` 加回 |
| 5 | 信标 LBA 选 0x5800 段并续用 0x5802-0x5804 | GPT 前 11MB 裸区零风险;旧 host 工具(TYC4/RSDI)语义不变 |
| 6 | EFI_LOADER 暂不启用 | 2017.09 vendor 树 EFI 风险 > 收益;Armbian 走 extlinux/boot.scr 已覆盖;需要 grub-EFI U 盘时再评估 |
| 7 | `BOOT_TARGET_DEVICES` 板级重定义,不改 rockchip-common.h | 变更局部化,不波及同树其他 FriendlyElec 板卡 |

---

## 13. 已知限制与风险

- **dwc3 稳定性**:历史上崩溃过一轮(dwc3-fix image round 已修);`usb start` 失败不阻塞启动链,自动落 TF/eMMC
- **USB 枚举时延**:慢速 U 盘可能错过首扫;distro 的 `usb_boot` 会再次 `usb start`,且终局 `distro_bootcmd` 全量重扫一次
- **boot_fit 的 atags 设备锁定**:同一 FIT 启动源下 boot_fit 实际目标由 atags 决定,跨段语义弱化(实测影响:仅多一次快速失败的尝试)
- **树龄**:2017.09 vendor 树,EFI/USB3 协议栈等新特性按需评估,不默认开启

---

## 14. 验证矩阵

| 层级 | 方法 | 判据 |
|---|---|---|
| 构建 | 双 defconfig 编译 | 零新告警 |
| 镜像 | `strings u-boot` / `dumpimage -l` | boot_targets、信标魔数、FIT 段哈希齐全 |
| 上机-信标 | 读卡器回读 0x5800-0x5804 | 依次出现 TYC4→USBC→TFSD→EMMC(按实际介质存在情况) |
| 上机-ublog | 回读 0x5900/0x5F00 | 'ULOG' 帧含 `Scanning usb 0…`/`Scanning mmc 1…` 行 |
| 上机-顺序 | U 盘+TF+eMMC 各放 Armbian extlinux | 只留 U 盘→USB 起;拔 U 盘→TF 起;拔 TF→eMMC 起 |
| 上机-ser | 转接板 1500000 波特 | 全程控制台日志,TF 段快速跳过 |
