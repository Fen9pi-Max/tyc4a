# 超频测试：频点加得上，硬件不执行

2026-12-26 晚，设备上，主线 7.3.7-tyc4a，带串口的超频变体（`tyc4a-ser-oc`：设备树覆盖层
[`rk3566-tyc4a-overclock.dtso`](../../dts-7.3-linux/rk3566-tyc4a-overclock.dtso)，CPU 加 2.088 GHz @ 1.225 V、
2.208 GHz @ 1.3 V，GPU 加 900 MHz @ 1.05 V、1000 MHz @ 1.1 V）。

## 结论（已验证）

**在设备现有的引导固件下，这两处超频不起作用。** 内核接受了新的频点，但 CPU 的真实时钟停在 1.992 GHz、
GPU 停在 594 MHz，电压也没有升到超频档。设备的 CPU 时钟和 GPU 时钟都由原厂 ATF 通过 SCMI 接口控制，
它不放行 1.992 GHz / 594 MHz 以外的请求。

## 证据

频率表是生效的：`scaling_available_frequencies` 多了 `2088000 2208000`，GPU 的 `available_frequencies` 多了
`900000000 1000000000`。启动正常，stress-ng 60 秒 0 次失败，温度和原厂频率时一样。

吞吐没有变：

| | 原厂频率 | 超频设备树 |
| --- | --- | --- |
| stress-ng 4 线程 60 秒（bogo ops/s） | 365.9 | 350.3 |
| sha256 单核，8192K 块 | 784 MB/s | 785 MB/s |

把 CPU 上限逐档钉住、跑同一个纯计算循环（温度守卫停掉时测的）：

| 上限 | 电压 | 循环用时 | APLL（时钟框架读数） |
| --- | --- | --- | --- |
| 408 MHz | 0.850 V | 3830 ms | 408 MHz |
| 1104 MHz | 0.900 V | 1194 ms | 1104 MHz |
| 1608 MHz | 1.100 V | 833 ms | 1608 MHz |
| 1992 MHz | 1.150 V | 777 ms | 1992 MHz |
| 2088 MHz | **1.150 V** | 775 ms | **1992 MHz** |
| 2208 MHz | **1.150 V** | 776 ms | **1992 MHz** |

到 1.992 GHz 为止，用时随频率等比例变化，电压也按表走；再往上，时钟和电压都不动了。
（这个循环到 1.8 GHz 就饱和了，1.8、1.992、2.208 的用时本来就一样，所以判定靠的是 APLL 和电压，不是用时。）

请求 2208 MHz 时：`scaling_cur_freq` = 2208000，`clk_scmi_cpu` = 1992000000，`apll` = 1992000000，`vdd_cpu` = 1150000 µV。

GPU 同样：负载下把上限分别钉在 800 MHz 和 1000 MHz，`clk_scmi_gpu` 都是 594 MHz，`vdd_gpu` 都是 1.1 V。
对照：回到原厂频率的设备树之后，重负载下 `clk_scmi_gpu` 是 **800 MHz、1.00 V**，轻负载和空闲 396 MHz。
也就是说超频设备树不仅没让 GPU 变快，负载时反而从 800 MHz 掉到了 594 MHz（固件把它不认的频率向下取整）。
超频设备树下的 GPU 读数只取了两次，没有深究是哪一步请求被取整的。

## 为什么

`cpus/cpu@0` 和 `gpu` 的 `clocks` 指向 `scmi_clk`（`SCMI Protocol v2.0 'rockchip:'`，由原厂 BL31 提供）。
调频时内核发 SCMI 请求，固件按它自己认得的频率表去配 PLL；表外的频率不执行，内核这边却以为成功了。
Z96A 镜像能超，应当是它的引导固件（它自己的 U-Boot 和 ATF）那边允许，这一点没有验证。

## 要真的超频

得动固件：改 ATF 的 SCMI 时钟表（有源码才行），或者换成不经过 SCMI、由内核直接配 PLL 的时钟路径（如果 CRU 允许）。
都不在这次的范围里。**在换掉引导固件之前，`-oc` 变体没有意义**，默认项保持原厂频率的 7.3。

## 顺带

- 安装脚本有个 bug：判断"要不要加串口控制台"时只认以 `-ser` 结尾的变体名，`tyc4a-ser-oc` 没匹配上，
  超频变体的启动参数里没有串口。重启前核对时发现，已修（`install-kernel.sh`，`build-mainline-img.sh`，6.18 的安装脚本），
  冒烟测试加了断言。
- 试启动用的是守卫：默认项换成超频变体，另加一个原厂频率的 7.3 条目 `linux-7.3.7-tyc4a-stock` 当退路，
  守卫的回退目标指向它。

## 这次在设备上装了什么

`stress-ng`、`glmark2-es2`。

## 守卫计时器的自动回退（实测）

没有人碰设备：

```
22:08:05  tyc4a-7p3-revert.service: tyc4a-7p3-trial: over, the boot default is linux-7.3.7-tyc4a-stock again; rebooting
22:08:07  systemd-shutdown[1]: Rebooting.          （串口）
22:08:20  Booting Linux on physical CPU 0x0       （串口）
22:08:40  设备回到网络
```

之后：默认项 `linux-7.3.7-tyc4a-stock`，频率表回到原厂的 8 档 CPU / 5 档 GPU，标记已删，守卫服务已停用，看门狗配置已撤。
守卫的两半现在都在真机上验证过：initramfs 数启动次数（19:26，两次 SysRq 之后回 5.10）和根里的 20 分钟计时器（这里）。

试启动之后启动配置已经收干净：默认项是原厂频率的 7.3（`tyc4a-ser`，带串口控制台和 earlycon），`# previous default: serial-v6`，
临时的两个条目和超频的 dtb 都删了。

