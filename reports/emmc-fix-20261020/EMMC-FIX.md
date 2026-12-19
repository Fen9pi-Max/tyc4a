# tyc4a eMMC 修复完整记录

> 日期: 2026-10-20
> 硬件: TYC4A 天翼云笔记本 (RK3566, 4GB DDR3L, 32GB KIOXIA AK411G eMMC)
> 成功版本: v17 (md5: 813ff754181eda022b9d1943286410b5)

## 一、症状

内核启动后 eMMC 控制器注册但卡片永不枚举,零错误信息:

```
mmc0: SDHCI controller on fe310000.sdhci using ADMA
(然后...什么都没有)
```

- 无 `mmc0: new` 行
- 无 `error -110` 等超时错误
- 卡在位 (PRESENT_STATE bit16=1)
- 中断触发 24-27 次/探测
- U-Boot 每次都能读同一颗 eMMC (引导链正常)
- 同一镜像时好时坏(极少命中,约 1/10)

## 二、根因(三层叠加)

### 根因 1: dtsi 无 pinctrl

unifreq 5.10 内核树的 `rk3568.dtsi` 中,`sdhci@fe310000` 节点**没有 pinctrl 属性**。
pin 组(`emmc_bus8` 等)在 `rk3568-pinctrl.dtsi` 中定义了,但从未被引用。
→ eMMC 的 CMD/DAT/CLK 物理引脚从未从 GPIO 默认态切到 eMMC 功能。

### 根因 2: SFC 占用同组引脚

dts 从 vendor dump 抄来 `&sfc { status = "okay"; }`(SPI Flash Controller)。
SFC 的 `flash_bus8` pin 组与 `emmc_bus8` 共享**完全相同的 GPIO1_B4-C3 引脚**。
本板没有 SPI NOR Flash,SFC 先到先得抢了引脚。

### 根因 3: GPIO hex→macro 转换系统性错误

从 vendor dump 的 phandle 值转换为 dts 宏时,**D-bank(24-31, hex 0x18-0x1f)被
误映射为 C-bank(16-23, hex 0x10-0x17)**,导致三个设备的引脚抢占 eMMC:

| 设备 | 属性 | vendor hex | 正确宏 | 错误宏 | 抢占的 eMMC 线 |
|---|---|---|---|---|---|
| SC8886 充电 | interrupt | 0x1c (28) | RK_PD4 | RK_PC4 | emmc_cmd |
| SC8886 充电 | otg-mode-en | 0x1b (27) | RK_PD3 | RK_PC3 | emmc_d7 |
| HUSB311 TypeC | interrupt | 0x18 (24) | RK_PD0 | RK_PC0 | emmc_d4 |

### 引脚冲突链

```
SC8886 (i2c5@0x6b) 先 probe (I2C 早于 SDHCI)
  → 占用 GPIO1_C3(d7), C4(cmd), C0(d4)
  → SDHCI 后 probe 时 pinctrl 申请失败 (-22)
  → "Error applying setting, reverse things back"
  → 控制器无法初始化 → 卡片永不枚举
```

## 三、修复(v13→v17 四轮迭代)

### v13: 添加 eMMC pinctrl

```dts
&sdhci {
    pinctrl-names = "default";
    pinctrl-0 = <&emmc_bus8 &emmc_clk &emmc_cmd &emmc_datastrobe>;
};
```

结果: pinctrl 开始尝试配置,但报 `could not request pin 51 (gpio1-19) from group emmc-bus8`

### v14: 禁用 SFC

```dts
&sfc {
    status = "disabled";
};
```

结果: emmc_bus8 通过,但 `emmc-cmd` 组仍冲突:`pin gpio1-20 already requested by 5-006b`

### v15: 修正 otg-mode-en-gpios

```dts
/* SC8886: PC3(19) → PD3(27) */
otg-mode-en-gpios = <&gpio1 RK_PD3 GPIO_ACTIVE_HIGH>;
```

结果: 只改了 GPIO 引用,但 pinctrl 组里还是 PC3 → 仍冲突

### v17: 修正所有 pinctrl 组 + 中断

```dts
/* SC8886 中断: PC4(20) → PD4(28) */
interrupts = <RK_PD4 IRQ_TYPE_LEVEL_LOW>;
sc8886_irq: sc8886-irq {
    rockchip,pins = <1 RK_PD4 RK_FUNC_GPIO &pcfg_pull_up>;
};

/* HUSB311 中断: PC0(16) → PD0(24) */
interrupts = <RK_PD0 IRQ_TYPE_LEVEL_LOW>;
usbc0_int: usbc0-int {
    rockchip,pins = <1 RK_PD0 RK_FUNC_GPIO &pcfg_pull_up>;
};

/* SC8886 OTG 使能 pinctrl: PC3 → PD3 */
sc8886_otg_en: sc8886-otg-en {
    rockchip,pins = <1 RK_PD3 RK_FUNC_GPIO &pcfg_pull_none>;
};
```

### 成功输出

```
mmc0: new HS200 MMC card at address 0001
mmcblk0: mmc0:0001 AK411G 29.1 GiB
mmcblk0: p1 p2
vendor storage:20190527 ret = 0
```

## 四、经验教训

1. **Rockchip pin bank 计算**: pin 24-31 = D-bank,不是 C-bank。从 hex 转换时: `if (pin >= 24) → D-bank (pin - 24)`,不是 `pin / 8 = 3 → C`
2. **vendor dump 的 phandle 值必须精确转换**,一个 bank 的错误就能杀死整个总线
3. **SoC dtsi 可能缺少关键 pinctrl**,board dts 必须显式配置(even if vendor tree doesn't)
4. **"supports-emmc" 是旧绑定**,5.10 内核用 `no-sd` + `no-sdio` + `cap-mmc-highspeed`
5. **pinctrl 冲突报错是诊断金矿**: `already requested by <device>` 直接告诉你是谁抢了引脚

## 五、关键文件

| 文件 | 作用 |
|---|---|
| `kernel/arch/arm64/boot/dts/rockchip/rk3566-tyc4a.dts` | 主 dts(包含全部修复) |
| `kernel/arch/arm64/boot/dts/rockchip/rk3566-tyc4a-ser.dts` | 串口变体(SD 槽 UART2 m1) |
| `kernel/drivers/mmc/host/sdhci-of-dwcmshc.c` | 驱动(MISC_CON 修复 + DLL 跳过) |
| `build-sd.sh` | SD/eMMC 镜像组装脚本 |
| `initramfs/init` | 自诊断 init(公钥注入 + eMMC 自愈) |

## USB VBUS 根因（2026-10-20 v18 收官）

现象：v18 全系统起来后 USB 零枚举、RTL8153 网卡灯不亮、USB 键盘失灵。
排查：`vcc5v0_host` regulator state=enabled、GPIO0_B6 实测 hi，但 /sys/bus/usb 只有 root hub。
根因：厂商 dts dump 中 vcc5v0_host 使能脚是 **GPIO0_A6**（`rockchip,pins=<0 6 …>` = bank0 pin6），
适配时误写成 **GPIO0_B6**（pin14）——本板第 4 处 GPIO bank/位号错误（前三处：SC8886 PD4/PD3、HUSB311 PD0）。
驱动拉高的是无关引脚，真实 VBUS 使能脚恒低 → USB 口无电。

修复：
1. 运行态验证：`echo 6 > /sys/class/gpio/export; … value=1` → 立刻 RTL8153 SuperSpeed 枚举 + link up（实锤）
2. 永久修复：4 个基础 dts（tyc4a/-a/-b/-c）`RK_PB6→RK_PA6`（regulator gpio + pinctrl 组两处），重编 dtb
   经 SSH 直接替换 eMMC boot 分区（/dev/mmcblk0p1）内全部 dtb，无需 MaskRom 重刷
3. 保险：usb-vbus-fix.service（宽容模式）兜底旧 dtb
验证：重启后网卡在内核 20s 即随新 dtb 枚举（先于保险 unit），eMMC 顺利再枚举，systemd 零失败，
192.168.1.180 静态 IP（networkd 01-wired.network）SSH 可达。

附：v18 全链路修复清单（本次一次刷机实际解决的全部问题）
- busybox 无 blkid applet + findfs 不认 PARTUUID → initramfs 必掉 shell → init v4 改 mount 试测找根
- r8152/ax88179 由模块改内建
- rootfs fstab UUID 与实际 p2 fs UUID 不符（tarball 旧值）→ 修正
- /lib/modules 目录名 5.10.160 ≠ 内核 release 5.10.160-g13dab87d7491 → 改名 + depmod
- cmdline 加 panic=15（init 崩溃自动重启重试）
- GPIO0_B6→A6（USB VBUS，见上）
- root 密码已设：root / tyc4a123；SSH 公钥已注入
