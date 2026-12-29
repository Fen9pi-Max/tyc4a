# tyc4a-tuning：桌面适配包

记录时间 2026-12-21，2026-12-26、12-28 更新；作者 ZCode（GLM），执行端 user。

把 Z96A 镜像里那一组 `z96a-*` 桌面适配，按 TYC4A 的硬件和 XFCE 桌面重做成一个 deb 包。
**2026-12-26 晚装到了设备上**（主线 7.3 内核，现在是版本 1.10）：性能策略、GPU 最低频、温度守卫、合盖息屏、声音默认设备、亮度键在跑；
等级实测的见下面"上机结果"，没验证的也列在那里。亮度键和合盖这一晚上查出来的问题、连同我自己的错，记在
[`reports/brightness-7.3-20261226/`](../../reports/brightness-7.3-20261226/README.md)。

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
| `zz-z96a-perf` | `zz-tyc4a-perf` | Chromium：留用 `/dev/shm`，缓存放到内存里，ANGLE 走 GLES；V4L2 硬解的开关（默认关，见下面"Chromium 硬解"） |
| `90-z96a-xdg-cache` | `90-tyc4a-xdg-cache` | 会话的缓存目录放到内存 |
| `20-z96a-runtime-dir.conf` | `20-tyc4a-runtime-dir.conf` | `/run/user` 放宽到 1 GB |

### 和 Z96A 不一样的地方

- **温度上限放开时取内核给出的最高频**，不写死。原厂频率的设备树和带超频覆盖层的设备树都直接可用；要不超频，在
  `/etc/default/cpufrequtils` 里写 `MAX_SPEED=1992000`，或者在 `/etc/default/tyc4a-thermal-guard` 里写 `CPU_MAX_COOL=1992000`。
- **没有 `align_trips`**。Z96A 的守卫会去改内核的被动温控触发点，但它的内核配置没开可写触发点，写了也不生效。
- **没有 `z96a-pwrkey-filter`**。那是给 RK817 机器"插直流电源时电源键抖动"准备的，这块板子有没有这个问题没有记录。
- **多了亮度键服务**。Z96A 不需要：TYC4A 的两个亮度键是 ADC 按键，设备树里一直写成 F10/F11（内核补丁 `0006` 改成亮度键），
  改对之后 xfce4-power-manager 在这台机器上也调不了背光，所以由系统级的 `tyc4a-brightness-keys` 来管。
- **没能绕开“亮屏时键盘和触摸板断 1.5 秒”**。这块板子上内屏面板一上电，键盘的 USB Hub 就掉线；1.5 试过让面板熄屏时
  不断电，结果内屏亮屏时不出图，1.6 撤回。见 [`reports/hub-drop-20261226/`](../../reports/hub-drop-20261226/README.md)。

### Chromium 硬解：试过，默认关着

Z96A 镜像的硬件解码是这样一条链：内核里带着**厂商的 MPP 驱动**（镜像的模块目录里有 `drivers/video/rockchip/mpp`，主线内核之外另编的），
用户态是 `librockchip-mpp` 和 `libv4l-rkmpp`（Ubuntu PPA 的 noble 包），再加一个打了 `+rkmpp` 补丁的 Chromium（132）。
TYC4A 上三样都没有：主线内核没有 MPP 驱动，Debian trixie 没有那两个包，Chromium 也没有那个构建。那条路没有走。

**12-28 试了另一条**：Debian 的 Chromium（156）自己带着无状态 V4L2 解码器，不需要 MPP。加
`--enable-features=PreferV4L2VideoAcceleration` 之后，GPU 进程确实把 `/dev/video1`（主线的 Hantro，H.264）建起来、设成 NV12 输出，
**但帧交不出去**：这个 GL 栈上 Chromium 不把 NV12 当可直接渲染的格式，要挂一个转换器，而它的两个转换器都失败
（GL 的导入不了 NV12；CPU 的 LibYUV 拿到的帧布局比缓冲区大）。于是回落软解，视频照常放，CPU 和不加参数一样。
换 ANGLE 后端也不行。经过、源码位置和证据在 [`reports/video-fix-20261228/`](../../reports/video-fix-20261228/README.md)。

所以 1.9 加的开关 `TYC4A_CHROMIUM_HWDEC` **默认 `off`**。开关只在存在主线内核的无状态解码器时才加参数，逻辑在
`tests/chromium-flags.sh` 里验过。以后 Chromium 修了，改成 `on` 就行，下次启动 Chromium 生效。
可能走得通的下一步没有了：Vulkan 路线当天也试了两种（为实验装过 `mesa-vulkan-drivers`，试完卸掉）——ANGLE 走 Vulkan 要 Vulkan 1.1 以上，
PanVK 在 G52 上不到；合成走 Vulkan 时 NV12 可渲染了，但 GL 这边建不出这帧的共享图像，GPU 进程崩溃。要等 Chromium 或 Mesa/ANGLE 的代码有变化。

## 版本

- **1.10**（2026-12-29）：串口登录服务的波特率钉在 1500000（`serial-getty@ttyS2.service.d/10-baud.conf`）。
  系统自带的启动参数是“只在 115200…9600 这几个速率里保留现有速率，否则回到 9600”：开机第一次能保住控制台的 1500000，
  登录失败一次、服务重启之后就变成 9600，和串口网页终端（1500000）对不上，全是乱码。**上机已验证**（见下面"串口"）。
- **1.9**（2026-12-28）：`zz-tyc4a-perf` 加 Chromium 经 V4L2 硬解的开关，`/etc/default/tyc4a-tuning` 里的 `TYC4A_CHROMIUM_HWDEC`。
  **默认关**：在设备上量过，加了参数解码器建得起来、帧交不出去，回落软解，和没加一样（见上面"Chromium 硬解"）。
  开关留着，是为了 Chromium 修好之后改一个字就能用。
- **1.8**（2026-12-28）：`tyc4a-geoip-timezone` 改到 `multi-user.target` 之后运行。它联网查时区要 13 秒，之前排在目标之前，
  开机“结束”和温度守卫的启动都被它拖到 28 秒；改完预计 15 秒上下，**要在下次启动时量**。
- **1.7**（2026-12-27）：ADB 默认关闭（需求 D09、AP-21）。开关是 `/etc/default/tyc4a-tuning` 里的 `TYC4A_ADB`，默认 `off`：
  单元不再自启，udev 拉起它时脚本在开关不是 `on` 的情况下什么都不做。要用 ADB：`apt install adbd`，把开关设成 `on`，
  `systemctl restart tyc4a-adb`。之前它开机自启又一直失败（系统里没有 `adbd`）。
- **1.6**（2026-12-27）：**撤回 1.5**。1.5 让面板在接着 HDMI 时熄屏也不断电，是为了不让键盘的 USB Hub 在亮屏时掉线。
  用户看到的是内屏亮屏后不出图（软件读数全正常）；1.5 的验收只核对了读数，没有人看屏幕。另外它的 udev 规则在真实
  热插拔时不触发（内核的事件发在 `card1` 上，不在连接器上）。1.6 删掉规则、脚本和配置文件，postinst 把 1.5 留下的
  文件清掉、把面板设回 `auto`。
- **1.5**（2026-12-26，已撤回）：接 HDMI 显示器时熄屏不断面板的电。~~ 起因：内屏面板上电时键盘和触摸板的 USB Hub
  掉线半秒。面板保持供电时 Hub 不掉（0/8），但内屏不出图。实验和更正见 [`reports/hub-drop-20261226/`](../../reports/hub-drop-20261226/README.md)。
- **1.4**（2026-12-26）：修 1.3 和更早的几个错，都是本包自己的。
  - 两个 Python 脚本里 ioctl 请求号的编码写反了（`_IOC` 是 `dir | size << 16 | type << 8 | nr`），所有 ioctl 都返回 `EINVAL` 又被吞掉。
    **`tyc4a-lid-blank` 从 12-21 起从来没找到过盖子**；它找设备还用错了 ioctl（开关的状态而不是能力），一并改了。
  - `tyc4a-brightness-keys` 在被监视的键盘拔掉后空转，占一个核的 87%（键盘的 USB Hub 自己断开时暴露出来的）。
    改成设备消失就重扫、每 5 秒补扫；真机上用 USB 的 `authorized` 开关做断开重连验证，测试在 `tests/brightness-keys-loop.py`。
  - 背光的 udev 规则换成 `91-tyc4a-backlight.rules`（`video` 组可写）。1.3 那条 `uaccess` 只对 `/dev` 下的设备节点有用，
    背光是 sysfs 属性，不起作用。
- **1.3**（2026-12-26）：亮度键。`tyc4a-brightness-keys` 服务读 ADC 按键里的亮度键（`KEY_BRIGHTNESSDOWN/UP`），直接写面板背光；
  配置 `/etc/default/tyc4a-brightness-keys`（步长 6%，最低 6%）。
  起因：设备树里这两个键一直写成 F10/F11（内核补丁 `0006` 改成亮度键），而 xfce4-power-manager 只会经 X 输出的
  `BACKLIGHT` 属性调背光，modesetting 驱动在这套系统上不提供这个属性，所以亮度键从来没人管。
- **1.2**（2026-12-26）：`zz-tyc4a-perf` 加 `--use-angle=gles`。Chromium 默认先试 ANGLE 的桌面 GL 后端，
  在 Panfrost 上失败（Mesa 给的是 OpenGL 3.1，那个后端要更高）再退到 GLES，能用但多一次失败的尝试；
  加了之后第一次就走硬件。设备上实测：GPU 进程打开 `card1`、`renderD128`，映射 Mesa，GL 初始化零报错。
- **1.1**（2026-12-26）：五个服务加 `ConditionKernelVersion=>=7`，只在主线内核下运行。设备的 5.10 和 7.3 共用一个根文件系统，
  5.10 那边有自己的音频、合盖服务（`install-kernel.sh` 给它们加了 `<7` 的条件），两边各管各的。只给 7.3 镜像用的话这一条没有影响。
- 1.0（2026-12-21）：初版。

## 构建

```sh
./build.sh                 # out/tyc4a-tuning_1.10_all.deb
python3 tests/brightness-keys-loop.py     # 不用设备：用假设备跑亮度键服务的主循环
sh tests/chromium-flags.sh                # 不用设备：Chromium 的开关和判断逻辑，7 种情况
```

只有脚本和配置，任何 Debian/Ubuntu 机器上都能打包。打包前每个脚本都过一遍语法检查。

## 安装

```sh
apt install adbd                       # 可选，ADB 用；默认是关的，见下面“ADB”
dpkg -i --force-confnew tyc4a-tuning_1.9_all.deb   # 系统里已有的配置文件被改过时要带 --force-confnew，否则 dpkg 停在提问上
systemctl restart tyc4a-thermal-guard tyc4a-lid-blank tyc4a-audio tyc4a-brightness-keys
```

升级安装后已经起来的服务不会自己重启，要带上 `restart` 那一行（或重启）。

### ADB

默认关闭。要用：

```sh
apt install adbd
sed -i 's/^TYC4A_ADB=.*/TYC4A_ADB=on/' /etc/default/tyc4a-tuning
systemctl restart tyc4a-adb      # 或者把 Type-C 口重新插一次，udev 会拉起它
```

关掉：把开关改回 `off`，再 `systemctl stop tyc4a-adb`。

六个服务，五个开机自启，ADB 默认关闭：

| 服务 | 作用 |
| --- | --- |
| `tyc4a-thermal-guard` | 温度限频 |
| `tyc4a-lid-blank` | 合盖关背光 |
| `tyc4a-adb` | ADB gadget，默认关闭；打开后 USB 设备控制器出现时由 udev 拉起 |
| `tyc4a-geoip-timezone` | 联网后按时区服务器设时区；`/etc/default/tyc4a-tuning` 里 `TYC4A_GEOIP=off` 关掉 |
| `tyc4a-audio` | ALSA 默认设备指向 RK809 |
| `tyc4a-brightness-keys` | 亮度键调面板背光（不依赖桌面） |

## 上机要确认的

2026-12-26 晚在设备上（7.3 内核）的状态：

| 项目 | 状态 |
| --- | --- |
| CPU 策略 `performance` | **已上机**。切换后空闲 21 °C。对照实验（4 轮一致）：空闲后第一次启动比 ondemand 快 10–12%，起终端 117–119 ms 对 129–130 ms；连续负载只差 3% |
| GPU 最低 400 MHz | **已上机**：`min_freq` 写进去了。`udevadm test` 显示规则命中（设备名 `fde60000.gpu`）；开机时实际触发**还没经历一次重启** |
| `tyc4a-thermal-guard` | 在跑。温度阈值照抄 Z96A（86.5 °C / 88 °C），**没有触发过**，这台的散热曲线没看 |
| `tyc4a-lid-blank` | 在跑。1.4 之前它**从来没找到过盖子**（ioctl 编码和找设备的写法都错）。现在：开盖时读数 0（极性对）；注入合盖/开盖：亮度归零、恢复到合盖前的值，10 毫秒内动作。和桌面叠加也对：屏幕被桌面空闲关掉后开盖，桌面会叫醒屏幕，亮度回到原值。**真实合盖没试**；反了就设 `TYC4A_LID_INVERT=1` |
| 亮度键 | 设备树里的键码改对了（补丁 `0006`），`adc-keys` 报 224/225。服务**注入验证通过**：按一下 ±15（255 级），下限停在 15、上限 255，按住每 100 毫秒一步；ADC 按键和键盘的 Consumer Control 两处都管；键盘拔掉后不空转、回来后 5 秒内重新盯上。**按真实按键的结果待用户确认**。背光底层实测正常：亮度 255 时 PWM 占空比 100%、120 时 47%、0 时关闭。屏幕在 5 分钟无操作后被桌面关掉（DPMS），不是故障；开盖会叫醒 |
| 背光的权限 | **已上机**：`91-tyc4a-backlight.rules` 让 `brightness` 对 `video` 组可写（`-rw-rw-r-- root video`），桌面用户 `z` 在这个组里，写成功 |
| 键盘的 USB Hub | **没解决**：内屏面板上电时键盘和触摸板的 USB Hub 掉线，半秒后回来，所以每次亮屏断 1.5 秒左右。和 HDMI 的关系没查清；1.5 的绕法让内屏不出图，1.6 撤回。见 [`reports/hub-drop-20261226/`](../../reports/hub-drop-20261226/README.md) |
| `tyc4a-audio` | 在跑，日志：`ALSA default is card 1 (rockchiprk809co)`。12-26 晚放了两段测试音（扬声器、耳机）并录了一段回放，**听到什么等用户说**；驱动的插孔开关报"没插耳机"；麦克风底噪正常，单麦在左声道。wireplumber 规则里的节点名（`alsa_output.platform-rk809-*`）没有单独对过 |
| `tyc4a-geoip-timezone` | 执行过一次；时区对不对没看 |
| 串口登录服务（`serial-getty@ttyS2`） | **1.10 已上机**：波特率钉在 1500000，服务重启两次后仍是 1500000；从构建机的串口网页服务发回车，板子应答登录提示符。之前登录失败一次后就变成 9600，全是乱码（12-29 用户在串口上登录失败时暴露） |
| `tyc4a-adb` | **默认关闭**（1.7，需求 D09）：单元不自启，开关不是 `on` 时脚本什么都不做（已在设备上看到）。打开它的那条路**没有上机试过**。板子当 KVM 用（HID gadget）和 ADB 抢同一个控制器，那套脚本启动前要先 `systemctl stop tyc4a-adb` |
| Chromium 参数 | **已上机**（带窗口，桌面用户 `z`）：默认参数下 GPU 进程已经用的是硬件（打开 `card1`、`renderD128`，Mesa 的 `libgallium`），但要先失败一次再退到 GLES；加 `--use-angle=gles` 后零报错。`glxgears` 在桌面上 79.5 FPS。**网页视频解码是软件的**。12-28 试过经 V4L2 硬解：解码器建得起来、帧交不出去、回落软解，`tools/video/chromium-decode-test.sh` 量到加不加开关 CPU 都一样（约 240% 对 237%，窗口被盖住时）。开关默认关（1.9，已在设备上） |
| 5.10 下 | 六个服务带了 `>=7` 的条件，**没有回到 5.10 验证过它们确实没跑**。`/etc/default/cpufrequtils` 是共用的，5.10 下也会变成 performance；原文件备份在设备的 `/root/tyc4a-before-tuning-20261226/` |
