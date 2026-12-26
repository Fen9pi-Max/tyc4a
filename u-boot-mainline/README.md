# u-boot-mainline：主线 U-Boot 2026.07 和 ATF 2.14，装进 TYC4A 的 FIT

记录时间 2026-12-21；作者 ZCode（GLM），执行端 user。

对标 Z96A 的"U-Boot 主线 2026.07、开源 ATF 主线 2.14"。这一套**只有构建产物，还没有上机**，等级是产物。

## 引导链，以及为什么只换 FIT

TYC4A 的启动链是三段：

```text
BootROM → LBA 0x40    原厂 MiniLoader（DDR 初始化代码 + Boot1，二进制，不随仓库分发）
        → LBA 0x4000  FIT：U-Boot 本体 + bl31 + U-Boot 的控制设备树
        → 16 MiB      GPT：启动分区、根分区
```

BootROM 那一关只认原厂 MiniLoader，这是之前在这台设备上试出来的（[`u-boot/BOOT-ASSETS.md`](../u-boot/BOOT-ASSETS.md)）。所以
MiniLoader 不动，只替换 LBA 0x4000 起的 FIT。FIT 占到 16 MiB 的分区表之前，一共 8 MiB。

之前同一份记录里还有两条约束。这次把设备上原厂 FIT 的转储（2026-10-20 的
`production-fit-0x4000.itb`）拆开对了一遍，结论如下：

| 约束 | 原厂 FIT 的实际情况 | 这次的做法 |
| --- | --- | --- |
| config 的 `compatible` 要是 `sunniwell,z96a-rk3568-laptop-v2` | 是这个值 | 照办，见下面的设备树 |
| 要用 `mkimage -E -p 0x1000` 紧密打包，binman 的布局会被拒 | 原厂 FIT 就是 binman 的布局：头部 0xe00，载荷紧跟其后 | 用 binman 的默认输出 |
| U-Boot 段必须落在 0x00a00000 | 原厂 FIT 里是 0x00800000 | 0x00800000（主线默认） |

后两条与原厂 FIT 自身对不上，原厂 FIT 又是设备天天在启动的那一份，所以以它为准。当时的实验结论大概来自自编的
U-Boot 本身，而不是布局。**这一点上机之前不能算证实**：如果新 FIT 不启动，先怀疑这里。

## 补丁

`patches/` 里是主线 v2026.07 之上的三个提交：

| 补丁 | 内容 |
| --- | --- |
| `0001` | `loader` 和 `maskrom` 命令。前者往启动模式寄存器写 `BOOT_LOADER` 后 PSCI 复位，下一次启动由 Boot1 进入 usbplug
刷机模式；后者写 `BOOT_BROM_DOWNLOAD`，DDR 初始化代码把控制权交回 BootROM（Maskrom）。两者都不改存储里的内容 |
| `0002` | 选项 `ROCKCHIP_RK3568_CPU_BOOST`：U-Boot 本体先升内核电压（设备树里第一个 CPU 的 `cpu-supply`，1.1 V），再把主频从
816 MHz 提到 1.416 GHz。默认关闭 |
| `0003` | TYC4A 板级文件：`rk3566-tyc4a-u-boot.dtsi` 和 `tyc4a-rk3566_defconfig` |

另外两个文件是补丁里的原件，放一份方便阅读：`dts/rk3566-tyc4a-u-boot.dtsi`、`configs/tyc4a-rk3566_defconfig`。

### 设备树

U-Boot 的控制设备树就是内核那份 `rk3566-tyc4a.dts`，加上 `rk3566-tyc4a-u-boot.dtsi`。覆盖层只做三件事：

- 根节点的 `compatible` 写成原厂指纹。binman 把它抄进 FIT 的 config，Boot1 按它挑配置。
- 删掉内核 7.3 设备树里的 eFuse 节点，让 U-Boot 自己的同名标签节点顶上。
- 启动顺序保持主线的默认：SD 卡、eMMC、NVMe、USB……（`boot_targets` 在默认环境里，设备树里写不管用）。
  SD 卡排在 eMMC 前面，插一张带启动分区的卡就能把机器救起来。

### defconfig 里和板子有关的

| 开关 | 值 | 说明 |
| --- | --- | --- |
| `ROCKCHIP_BOOT_MODE_REG` | 0xFDC20200 | 启动模式寄存器（PMU_GRF 的 OS_REG0） |
| `CMD_LOADER`、`CMD_MASKROM` | y | 上面两个命令 |
| `PREBOOT` | `sleep 1; usb start` | 开机先起 USB：键盘和 U 盘都要它 |
| `BOOTCOMMAND` | `bootflow scan -lb` | 边列边启动第一个可用的引导项，和 Z96A 一样 |
| `USB_KEYBOARD` | y | USB 键盘 |
| `DM_PMIC_FAN53555` | y | CPU 供电 SYR827 的驱动，`CPU_BOOST` 要用 |
| `ROCKCHIP_RK8XX_DISABLE_BOOT_ON_POWERON` | y | 插上充电器不自动开机，和 Z96A 的配置一致 |
| `ROCKCHIP_RK3568_CPU_BOOST` | 关 | 见上 |

没有 `CMD_ADC`，所以启动时不会去读 SARADC 通道 1 判断"下载键"。这块板子通道 1 上是什么不清楚，悬空读到低电平会让 U-Boot
误以为按键按下、自己进刷机模式。

### 串口控制台：在 UART2 的 M0 引脚上，不在转接板那组线上

2026-12-26 用户要求 U-Boot 必须带串口。这份 FIT 的三段都用 UART2 这个控制器、1500000 波特，和原厂 FIT 一样。
但 UART2 有两组引脚，用的是 **M0 组**（GPIO0_D0、GPIO0_D1）：

| 阶段 | 引脚组由什么决定 | 值 |
| --- | --- | --- |
| SPL 和 U-Boot 的早期输出 | U-Boot 自己的 RK3568 移植代码 `board_debug_uart_init()` | 明确选 M0（`UART2_IO_SEL_M0`，PMU GPIO0_D0/D1 的复用） |
| U-Boot 本体 | 控制设备树（内核的基础版 `rk3566-tyc4a.dts` 加本目录的 `rk3566-tyc4a-u-boot.dtsi`） | `stdout-path = "serial2:1500000n8"`，`&uart2` 用 `uart2m0_xfer`；U-Boot 的 `rk356x-u-boot.dtsi` 也只把 `uart2m0_xfer` 标成各阶段可用 |
| ATF 2.14（BL31） | RK3568 平台的默认值（`rk3568_def.h`） | UART2，1500000，24 MHz 时钟 |

板子上引出来的是 **M1 组**（SD 卡槽的 DAT0/DAT1 焊盘），内核的 `tyc4a-ser` 变体和 [`tools/serialweb/`](../tools/serialweb/README.md)
用的是这一组。所以换上这份 FIT 之后，转接板上仍然**看不到 U-Boot**，和现在看到原厂 FIT 的情况一样。

（这里原先写的是“三段都在转接板那组线上”，2026-12-26 核对编译产物和 U-Boot 源码后更正。）

要让 U-Boot 的串口到 M1，得改两处：`board_debug_uart_init()` 改选 M1（`iofunc_sel3` 选 M1，GPIO1_D5/D6 的复用），
控制设备树里 `&uart2` 改用 `uart2m1_xfer`。代价是 M1 和 SD 卡槽是同一组焊盘：这份 FIT 的启动顺序里 SD 卡最先，
U-Boot 探测 SD 卡时会把这两根线切回 SD 功能，串口从那一刻起就断了。所以它只能做成一个不从 SD 启动的“调试版 FIT”。
这是要用户定的事，没有做。

以上都是从源码和编译产物里读出来的。**这份 FIT 没有在设备上启动过。**
## 构建

```sh
scripts/prepare-tree.sh          # 生成 src/u-boot 和 src/atf，见脚本开头的下载地址
JOBS=8 scripts/build.sh          # 产物在 out/
```

`build.sh` 做三件事：编 TF-A 的 `bl31.elf`（`PLAT=rk3568`）；把内核的设备树（`../kernel-7.3/linux`）同步进 U-Boot 的
`dts/upstream`；编 U-Boot，得到 `u-boot.itb`。源码包的校验值写在 `prepare-tree.sh` 里；两个源码包都和提交逐文件比对过。

`out/u-boot.itb` 就是写到 LBA 0x4000 的内容。构建可复现：2026-12-21 在同一台机器上从干净源码树构建两次，
三个产物的 sha256 完全一致，`u-boot.itb` 是 `8437a31bc51525ff7ccf634d565c2cd1eb95413118fdb04f475a71ac8671f032`。
`scripts/fit-info.py` 的输出：

```text
u-boot   load 0x800000   0xcd318 字节
atf-1    load 0x40000    0x1a000 字节   (TF-A v2.14)
atf-2    load 0x5a000
atf-3    load 0xfdcd0000
fdt-1    fdt-rockchip/rk3566-tyc4a
config-1 compatible "sunniwell,z96a-rk3568-laptop-v2", "rockchip,rk3568"
```

和原厂 FIT 逐项对得上，区别只在 ATF 段：原厂是 6 段的厂商 bl31，这里是主线 2.14 的 3 段。

## 装到设备

```sh
# 在设备上，三个文件放一起：install-fit.sh、fit-info.py、u-boot.itb
./install-fit.sh check u-boot.itb            # 只检查，不动盘
./install-fit.sh dump                        # 把 LBA 0x4000 起的 8 MiB 存下来
FIT_WRITE_ACK=yes ./install-fit.sh write u-boot.itb
```

`write` 自己会先转储（`fit-before-<时间>.itb`），写入后回读逐字节比对，不重启。回退就是把转储写回 LBA 0x4000。

风险要说清楚：新 FIT 要是不启动，机器就没有引导程序了，只能拆机进 Maskrom。所以第一次写之前请人在机器旁边。

## 没有做的

- **屏幕显示**。Z96A 的 U-Boot 能在屏上显示，用的是 Rockchip 厂商 U-Boot 的 `drivers/video/drm/` 驱动栈
  （二进制里有 `rockchip_display_helper.c`、`analogix_dp`、`rockchip_edp_phy`），主线 2026.07 里没有，Z96A 那份补丁也没有公开。
  把那 68 个文件、四万多行搬到主线上是单独的一件大事，放在内核和桌面在设备上跑通之后再说。没有显示，`bootflow` 菜单只能在串口上看，
  键盘也就暂时用不上。
- **1.4 GHz 默认关闭**。第一次上机先试不带它的 FIT，启动确认后再开，一次只改一个变量。
- `loader`/`maskrom` 依赖 Boot1 和 DDR 初始化代码认这两个标志位。它们和 Z96A 是同一家的，但是否编进了这段逻辑，上机才能验证。
