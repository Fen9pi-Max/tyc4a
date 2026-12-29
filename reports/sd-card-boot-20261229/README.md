# 插着 TF 卡，设备仍从 eMMC 启动：只放内核文件的卡，这块板子的引导程序不读

2026-12-29 22:56。证据：[`evidence-uboot-device-tree.txt`](evidence-uboot-device-tree.txt)
（eMMC 上引导程序的环境字符串和它自己的设备树，只读取出来的）。

## 发生了什么

试启动卡（`kernel-7.3/deploy/make-trial-sd.sh` 做，128 MB：默认项是 7.3 内核 + 新设备树，
另两项是 7.3 + 旧设备树和 5.10 救援）插进卡槽，用户断电重启。设备起来了，网络正常，但：

- 内核里的设备树没有解码器节点（新设备树有 3 个），`/sys/firmware/fdt` 是 126,976 字节，
  和 eMMC 上原来的那棵一样大小——**是从 eMMC 启动的，不是从卡**。
- 卡在卡槽里（读卡器已空）。

这是“从卡启动”第一次在板子上真的试。以前所有靠它的打算（救援卡、从卡试启动新内核）都建立在
一个没验证过的假设上：引导程序先读 SD 卡。

## 为什么（有证据）

eMMC 上的引导程序是 **Armbian 的 U-Boot 2026.01，给 Z96A 板子编的**（`board=z96a_rk3568`，
设备树是 `rockchip/rk3568-z96a-laptop-v2.dtb`）。它自己的环境里写着：

```
bootcmd=bootflow scan -lb
boot_targets=mmc1 mmc0 nvme scsi usb pxe dhcp spi      # mmc1 = SD 卡槽，mmc0 = eMMC
```

顺序上 SD 卡确实在最前面。但它的设备树里，SD 卡槽这个节点是这样的：

```
sdmmc0: mmc@fe2b0000 {
	status = "okay";
	bus-width = <0x04>;
	cap-sd-highspeed;
	disable-wp;
	...               # 没有 pinctrl-0，没有 cd-gpios
};
```

**没有引脚设置**：U-Boot 不会把那几个焊盘切到 SD 功能，所以和卡说不上话；**没有插卡检测**：
它每次都当卡在，试一下，失败，落到 eMMC。每次开机都有的那句 `Card did not respond to voltage select -110`
就是这一下。它的控制台在 UART2 **M0**（`uart2m0_xfer`，GPIO0_C0/C1），不在 SD 焊盘上，
所以这两件事不冲突——只是卡槽在它手里是坏的。

**还有一层更前面的原因（有证据：别人的文档，没有在这块板子上单独做实验）：RK3566 的 BootROM 先试 eMMC，后试 SD 卡。**
Pine64 Quartz64（同样是 RK3566）的文档“Boot Order”一节写明：BootROM 找有效引导块的顺序是 SPI NOR → SPI NAND → eMMC → SD 卡，
都没有才进 USB（Maskrom）。barebox 的 RK3568 文档是同一回事：启动顺序不可配置，别的介质上有有效的引导程序就不进 Maskrom，
要从 SD 启动就得把 eMMC 弄开路（EV 板上有按键，Quartz64 要拔 eMMC 模块）。Armbian 论坛里 Station M2（RK3566）的用户也是：
eMMC 上有系统，SD 卡就不启动。所以只要 eMMC 上有引导程序，**卡里放什么 BootROM 都不读**，和卡里是内核文件还是完整镜像无关。

**2026-12-29 更正**：这里原来写的是“Z96A 的 Armbian 镜像能从 SD 卡启动，因为卡上有 Rockchip 的引导程序，BootROM 直接启动”。
那是没验证过的说法，按上面的资料它是错的：那种镜像能从卡启动，只能在 eMMC 上还没有引导程序的时候（第一次刷机）。

两层叠起来：BootROM 从 eMMC 起 → eMMC 上的 U-Boot 轮到试 SD 卡（`boot_targets` 里排第一）→ 它的设备树没给卡槽配引脚，读不到 → 回到 eMMC。
所以在这块板子上，**任何只靠“插卡”的办法都不成立**。要让卡槽有用，只有两条路：换一个给卡槽配了引脚的 U-Boot
（BootROM 仍然从 eMMC 起，但这个 U-Boot 会先读卡——写进 eMMC 就是下面第 3 条），或者把 eMMC 的引导区擦掉（破坏性的，退路只有 Maskrom）。

串口适配器的线当时摘没摘干净，已经不重要：BootROM 不看卡，U-Boot 这一层又不配引脚，两种情况结果一样。
（板子 TX 那根肯定摘了：开机日志没有上串口。）

资料（2026-12-29 查的）：
- Pine64 Quartz64 文档，Boot Order：<https://pine64.org/documentation/Quartz64/_full>
- barebox，RK35xx：<https://www.barebox.org/doc/latest/boards/rk35xx.html>
- Armbian 论坛，Station P2 / M2：<https://forum.armbian.com/topic/18852-board-bring-up-station-p2-rk3568-m2-rk3566/page/3>

## 这意味着什么

1. **`make-rescue-sd.sh`、`make-trial-sd.sh`、`make-test-sd.sh` 做出来的卡，在这块板子上都不生效。**
   仓库里所有“插卡就从卡启动、拔卡就回 eMMC”的说法，从今天起都不成立，文档已逐处更正。
2. **现在没有救援卡。** 动 eMMC 的引导区或默认启动项，出了问题只能进 Maskrom（要拆机）。
   所以在有一条验证过的退路之前，**不要动 eMMC 的引导区和默认启动项**。
3. 要让卡槽有用，得换一个给 SD 卡槽配了引脚的 U-Boot——比如本仓库为 TYC4A 编的主线 FIT
   （`u-boot-mainline/`）：BootROM 还是先从 eMMC 起，但这个 U-Boot 会先读卡。把它写进 eMMC 本身就是需要退路的那一步；先有鸡还是先有蛋。
   可能的路：先在构建机上把 FIT 和启动顺序验到底；写入前后都转储比对；人在设备前，
   万一失败用 Maskrom（`rkdeveloptool`，USB）救。这要用户决定。

## H.265（VDPU346）的上机状态

还是**没有上机**。两条路今天都试过：kexec（三次，见 [`kexec-trial-20261228/`](../kexec-trial-20261228/README.md)）
和 TF 卡（本报告）。内核包、模块、新设备树都是产物，在构建机上。
