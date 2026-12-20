# tyc4a-tuning：桌面适配包

记录时间 2026-12-21；作者 ZCode（GLM），执行端 user。

把 Z96A 镜像里那一组 `z96a-*` 桌面适配，按 TYC4A 的硬件和 XFCE 桌面重做成一个 deb 包。**只有构建产物，没有装到设备上过**，等级是产物。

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

## 构建

```sh
./build.sh                 # out/tyc4a-tuning_1.0_all.deb
```

只有脚本和配置，任何 Debian/Ubuntu 机器上都能打包。打包前每个脚本都过一遍语法检查。

## 安装

```sh
apt install adbd                       # 可选，ADB 用
dpkg -i --force-confnew tyc4a-tuning_1.0_all.deb   # 系统里已有 /etc/default/cpufrequtils 时要带 --force-confnew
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

| 项目 | 为什么 |
| --- | --- |
| wireplumber 规则里的节点名 | 写的是 `alsa_output.platform-rk809-*`，是从设备树里的声卡节点名推出来的，实际的 PipeWire 节点名要上机看 |
| 扬声器是否出声 | 内核 codec 的改动没有跑过；`Playback Mux` 的初值由内核按耳机检测脚决定 |
| 合盖的极性 | 霍尔开关的方向沿用 5.10 设备树；反了就设 `TYC4A_LID_INVERT=1` |
| ADB | 依赖 Type-C 口谈成设备角色。板子当 KVM 用（HID gadget）和 ADB 抢同一个控制器，那套脚本启动前要先 `systemctl stop tyc4a-adb` |
| 温度阈值 | 照抄 Z96A。两台机器的散热不一样，上机看温度曲线再调 |
