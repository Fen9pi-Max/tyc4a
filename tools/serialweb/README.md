# 串口网页终端 tyc4a-serialweb

把设备的串口控制台做成一个网页终端：浏览器里看输出、敲键盘，多人可同时连。
2026-12-26 靠它抓到了主线内核起不来的原因（I2C0 中断风暴）和守卫把启动卡住的那一次。

改自 `/data/ruili/tools/serialweb`（TVI2340R 那套），纯 Python 标准库。不同处只有：
日志位置、默认端口 **8091**（8090 留给原来那个）、标题，以及**启动时不开"拦截"**——
原版一启动就往串口连续灌 Ctrl+C 去打断 U-Boot 自动启动，那边的规矩是不许开；这里默认关，页面上按"拦截开火"才灌。

## 设备这头的串口

UART2 引在 SD 卡槽的数据焊盘上，1500000 波特：

| 板子焊盘 | 信号 | 接适配器 |
| --- | --- | --- |
| SD DAT0（GPIO1_D5） | 板子的 TX | RX |
| SD DAT1（GPIO1_D6） | 板子的 RX | TX |
| GND | 地 | GND |

3.3 V TTL，适配器的 VCC 不接。要内核把控制台打到这里，设备树得用 `tyc4a-ser` 变体（代价是 SD 卡槽不能用）。
**原厂 U-Boot 的控制台不在这两根线上**，从串口打断不了它；开机菜单只能靠键盘和屏幕。

## 装与用

```sh
mkdir -p /root/tyc4a/.opensrc-tools/serial /root/tyc4a/.opensrc-tools/serialweb
cp serialweb.py static -r /root/tyc4a/.opensrc-tools/serialweb/
cp tyc4a-serialweb.service /etc/systemd/system/
systemctl daemon-reload && systemctl start tyc4a-serialweb
```

打开 `http://<构建机地址>:8091/`。服务是串口**唯一的读者**：它跑着的时候别再让别的进程读串口
（往串口写是允许的）。所有字节落在 `/root/tyc4a/.opensrc-tools/serial/serial.log`。
没有设开机自启；要的话 `systemctl enable tyc4a-serialweb`。

## 设备不联网时的两个把手

- **登录**：`tyc4a-ser` 变体会在串口上开登录服务。页面里回车就有提示符，root 的密码和 SSH 的一样。
- **SysRq**：这版内核 `CONFIG_MAGIC_SYSRQ=y`、`CONFIG_MAGIC_SYSRQ_SERIAL=y`，全部功能默认开启。串口上先 BREAK 再发一个字符：
  `h` 帮助、`w` 被阻塞的任务、`t` 全部任务、`b` 立刻重启。页面上的 Ctrl+C 按钮发的是字符不是 BREAK，
  要 SysRq 得自己发 BREAK，见 `serial-sysrq-reboot-to-5.10.sh`。

```sh
tools/serialweb/serial-sysrq-reboot-to-5.10.sh
```

**适配器重插之后，端口必须重新设置。** 2026-12-29：适配器被拔掉再插上，内核给新设备的是默认设置（9600 波特，熟模式：回显、
行缓冲、XON/XOFF 流控），而程序沿用原来的设备名、没有再设一次。于是收到的是另一个波特率下的乱码；板子发来的登录横幅
被原样回显回板子，登录名成了“Armbian 26.8.3 Trixie ttyS2”；流控还把输出挂起，页面上敲什么都发不出去。
现在每次打开串口（包括重开同一个设备）都先设端口，并解除被挂起的输出；`serialweb-port-test.py` 不用硬件就能验这段逻辑
（旧程序和去掉修复的副本都不通过）。改完要重启服务才生效。

**发送方向要先验证。** 这根线只有收是通的时候，看起来一切正常（日志在走），但登录和 SysRq 都到不了板子。
2026-12-28 就是这样：kexec 试启动的会话起来了，日志全收到了，可回车发下去没有回显，登录和三次 SysRq
都没有反应，设备失联到第二天。当时我把它写成“适配器的 TX 没接到板子”，那是猜的；12-29 查到的一个原因是上面
那条（端口设置丢了），12-28 那次是不是它，没法回头证实。用之前往串口发一个回车，在日志里找登录提示符的回显，
两秒钟的事。

**板子那头的登录服务也有一个坑**（`tyc4a-tuning` 1.10 修掉）：`serial-getty@ttyS2` 自带的启动参数只在
115200…9600 这几个速率里保留现有速率，否则回到 9600。开机第一次能保住控制台的 1500000，登录失败一次、服务重启之后
就变成 9600，和这里的 1500000 对不上，全是乱码。表现是“刚才还好好的，输错一次密码之后全乱了”。
在设备上看：`stty -F /dev/ttyS2 -a | head -1`，应当是 `speed 1500000 baud`。

试启动卡住、设备又联系不上时用它回 5.10：每次 SysRq `b` 重启，initramfs 的守卫数一次启动，
数到第三次没确认就把默认项改回去并重启进 5.10。2026-12-26 19:26 在设备上试过：两次 SysRq，44 秒。
只在有试启动待回退时有用（启动分区上有标记）；内核没走到 initramfs 的那一种它数不了。

 SysRq 在中断风暴的那次启动里（17:39）发 `h` 没有回应，在启动走到用户空间的那次（19:20）有回应；风暴里能不能用没有定论。
