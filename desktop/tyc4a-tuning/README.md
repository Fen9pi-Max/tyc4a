# tyc4a-tuning：桌面适配包

记录时间 2026-12-21，2026-12-26 更新；作者 ZCode（GLM），执行端 user。

把 Z96A 镜像里那一组 `z96a-*` 桌面适配，按 TYC4A 的硬件和 XFCE 桌面重做成一个 deb 包。
**2026-12-26 晚装到了设备上**（主线 7.3 内核，版本 1.1）：性能策略、GPU 最低频、温度守卫、合盖息屏、声音默认设备都在跑，等级实测；
没验证的列在下面"上机要确认的"。

和 [`desktop/`](../README.md) 那个 `tyc4a-desktop` 的关系：那个是 5.10 内核上的 XFCE 桌面包，它的温度守卫和 CPU 策略写死在安装脚本里。这一包只做"调优"，不装桌面，可以和它并
存，同名的那份温度守卫被这一包接手。

## 对应关系

Z96A 镜像里的做法都读过原件，下面的实现是照着同样的机制重写的，没有抄代码。

| Z96A 镜像 | 本包 | 说明 |
| --- | --- | --- |
| `z96a-thermal-guard` + `/etc/default/z96a-thermal-guard` | `tyc4a-thermal-guard` + `/etc/default/tyc4a-thermal-guard` | 三档：86.5 °C 限频，88 °C 再限，两个传感器都回到 82 °C 以下才放开；区间内不变（滞回）；温度高时 0.5 秒轮询，否则 2 秒 |
| `/etc/default/cpufrequtils`（性能模式，`MAX_SPEED`） | 同名文件 | Armbian 的 `armbian-hardware-optimize` 开机时读它，不需要装 `cpufrequtils` |
| `90-z96a-gpu-minfreq.rules` | `90-tyc4a-gpu-minfreq.rules` | GPU 最低 400 MHz |
| `z96a-lid-blank` + `10-z96a-lid.conf` | `tyc4a-lid-blank` + `10-tyc4a-lid.conf` | 合盖关背光，不合盖休眠（内核没有休眠） |
| `z96a-adb` | `tyc4a-adb` | Type-C 口上的 ADB gadget，用 Debian 仓库的 `adbd`，不自带二进制 |
| `z96a-geoip-timezone`（GNOME 的定位开关） | `tyc4a-geoip-timezone` | XFCE 没有那个开关，改成开机联网后设一次 |
| `z96a-ensound`、`speaker-route.service`、wireplumber 的 lua | `tyc4a-audio`、`51-tyc4a-rk809-stereo.lua`、`51-tyc4a-bt-priority.lua` | 模拟输出强制立体声并当默认设备；蓝牙耳机连上时优先 |
| `zz-z96a-perf` | `zz-tyc4a-perf` | Chromium：留用 `/dev/shm`，缓存放到内存里 |
| `90-z96a-xdg-cache` | `90-tyc4a-xdg-cache` | 会话的缓存目录放到内存 |
| `20-z96a-runtime-dir.conf` | `20-tyc4a-runtime-dir.conf` | `/run/user` 放宽到 1 GB |

### 和 Z96A 不一样的地方

- **温度上限放开时取内核给出的最高频**，不写死。原厂频率的设备树和带超频覆盖层的设备树都直接可用；要不超频，在
  `/etc/default/cpufrequtils` 里写 `MAX_SPEED=1992000`，或者在 `/etc/default/tyc4a-thermal-guard` 里写 `CPU_MAX_COOL=1992000`。
- **没有 `align_trips`**。Z96A 的守卫会去改内核的被动温控触发点，但它的内核配置没开可写触发点，写了也不生效。
- **没有 `z96a-pwrkey-filter`**。那是给 RK817 机器"插直流电源时电源键抖动"准备的，这块板子有没有这个问题没有记录。

### 没有做的：Chromium 硬解

Z96A 镜像的硬件解码是这样一条链：内核里带着**厂商的 MPP 驱动**（镜像的模块目录里有 `drivers/video/rockchip/mpp`，主线内核之外另编的），
用户态是 `librockchip-mpp` 和 `libv4l-rkmpp`（Ubuntu PPA 的 noble 包），再加一个打了 `+rkmpp` 补丁的 Chromium（132）。
TYC4A 上三样都没有：主线内核没有 MPP 驱动，Debian trixie 没有那两个包，Chromium 也没有那个构建。
要做的话得把厂商驱动移植到 7.3、自己编 Chromium，排在后面。

## 版本

- **1.1**（2026-12-26）：五个服务加 `ConditionKernelVersion=>=7`，只在主线内核下运行。设备的 5.10 和 7.3 共用一个根文件系统，
  5.10 那边有自己的音频、合盖服务（`install-kernel.sh` 给它们加了 `<7` 的条件），两边各管各的。只给 7.3 镜像用的话这一条没有影响。
- **1.2**（2026-12-26）：`zz-tyc4a-perf` 加 `--use-angle=gles`。Chromium 默认先试 ANGLE 的桌面 GL 后端，
  在 Panfrost 上失败（Mesa 给的是 OpenGL 3.1，那个后端要更高）再退到 GLES，能用但多一次失败的尝试；
  加了之后第一次就走硬件。设备上实测：GPU 进程打开 `card1`、`renderD128`，映射 Mesa，GL 初始化零报错。
- 1.0（2026-12-21）：初版。

## 构建

```sh
./build.sh                 # out/tyc4a-tuning_1.2_all.deb
```

只有脚本和配置，任何 Debian/Ubuntu 机器上都能打包。打包前每个脚本都过一遍语法检查。

## 安装

```sh
apt install adbd                       # 可选，ADB 用
dpkg -i --force-confnew tyc4a-tuning_1.2_all.deb   # 系统里已有 /etc/default/cpufrequtils 时要带 --force-confnew
systemctl restart tyc4a-thermal-guard tyc4a-lid-blank tyc4a-audio
```

五个服务开机自启：

| 服务 | 作用 |
| --- | --- |
| `tyc4a-thermal-guard` | 温度限频 |
| `tyc4a-lid-blank` | 合盖关背光 |
| `tyc4a-adb` | ADB gadget，USB 设备控制器出现时由 udev 拉起 |
| `tyc4a-geoip-timezone` | 联网后按时区服务器设时区；`/etc/default/tyc4a-tuning` 里 `TYC4A_GEOIP=off` 关掉 |
| `tyc4a-audio` | ALSA 默认设备指向 RK809 |

## 上机要确认的

2026-12-26 晚在设备上（7.3 内核）的状态：

| 项目 | 状态 |
| --- | --- |
| CPU 策略 `performance` | **已上机**。切换后空闲 21 °C。对照实验（4 轮一致）：空闲后第一次启动比 ondemand 快 10–12%，起终端 117–119 ms 对 129–130 ms；连续负载只差 3% |
| GPU 最低 400 MHz | **已上机**：`min_freq` 写进去了。`udevadm test` 显示规则命中（设备名 `fde60000.gpu`）；开机时实际触发**还没经历一次重启** |
| `tyc4a-thermal-guard` | 在跑。温度阈值照抄 Z96A（86.5 °C / 88 °C），**没有触发过**，这台的散热曲线没看 |
| `tyc4a-lid-blank` | 在跑；合盖的极性沿用 5.10 设备树，**没有合盖试过**；反了就设 `TYC4A_LID_INVERT=1` |
| `tyc4a-audio` | 在跑，日志：`ALSA default is card 1 (rockchiprk809co)`。wireplumber 规则里的节点名（`alsa_output.platform-rk809-*`）**没有对过**；**没有试听**扬声器、耳机、麦克风 |
| `tyc4a-geoip-timezone` | 执行过一次；时区对不对没看 |
| `tyc4a-adb` | **失败**：系统里没有 `adbd`（`apt install adbd`）。板子当 KVM 用（HID gadget）和 ADB 抢同一个控制器，那套脚本启动前要先 `systemctl stop tyc4a-adb` |
| Chromium 参数 | **已上机**（带窗口，桌面用户 `z`）：默认参数下 GPU 进程已经用的是硬件（打开 `card1`、`renderD128`，Mesa 的 `libgallium`），但要先失败一次再退到 GLES；加 `--use-angle=gles` 后零报错。`glxgears` 在桌面上 79.5 FPS。**网页视频解码仍是软件的** |
| 5.10 下 | 五个服务带了 `>=7` 的条件，**没有回到 5.10 验证过它们确实没跑**。`/etc/default/cpufrequtils` 是共用的，5.10 下也会变成 performance；原文件备份在设备的 `/root/tyc4a-before-tuning-20261226/` |
