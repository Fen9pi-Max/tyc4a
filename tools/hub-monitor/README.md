# tyc4a-hub-monitor：记录“隔一会儿出一次”的毛病周围的上下文

2026-12-26 晚，键盘和触摸板共用的 USB Hub（`1a40:0101`，Terminus Technology；总线和设备号会变，12-26 是 `usb 4-1`，重启后是 `usb 3-1`；键盘 `6080:8060` 在它的 2 号口）
自己从总线上掉了四次，原因一时看不出来。于是写了这个记录器，把下一次断开前后的上下文都记下来。
它记下的那一次（23:05:46）指向“屏幕唤醒”，再往下查到内屏面板每次上电 Hub 都掉线；
还没解决。见 [`reports/hub-drop-20261226/`](../../reports/hub-drop-20261226/README.md)。

留着它，是因为这类“隔一会儿出一次”的毛病下次还会有：先记完整上下文，再做只变一个变量的实验。
这个脚本只读，不修任何东西。

## 记什么

`/root/tyc4a-hub-monitor.log`，每行带时间戳：

- `usb`、`input`、`hid`、`leds`、`power_supply`、`backlight`、`sound` 的 uevent，内核的和 udev 处理完的各一份
  （Hub 断开、键盘重新枚举、充电状态变化、声卡和背光的增删都在这里）。
- 盖子开关（`switch`）和键盘 LED（`led`）的变化，逐条。
- 每台输入设备每秒的按键、指针事件**个数**（`input event1 …: keys=12`）。**不记按键内容**：在键盘上敲的字不会进日志。
- 每 10 秒一行：SoC 和 PMIC 温度、背光的亮度和电源状态、负载、充电器和电池、Hub 在不在。

## 用

```sh
cp tyc4a-hub-monitor.sh /root/
systemd-run --unit=tyc4a-hub-monitor --property=RuntimeMaxSec=8h /root/tyc4a-hub-monitor.sh
tail -f /root/tyc4a-hub-monitor.log
```

`systemd-run` 起的是一个临时服务：登录断了它还在，重启之后不会自己再起来；`RuntimeMaxSec` 到了自动停。
提前停：`systemctl stop tyc4a-hub-monitor`。

## 下一次断开时怎么读

```sh
grep -n -E 'usb [0-9]-[0-9](\.[0-9])?: USB disconnect' /root/tyc4a-hub-monitor.log   # Hub 的掉线，带时间戳
journalctl -k -b <启动编号> | grep -c 'USB disconnect'          # 数某一次启动里的次数；不带 -b 只给当前这次启动
```

往上翻断开前那 3–5 秒：有没有人碰键盘或触摸板（`keys=` / `pointer=` 的计数）、盖子有没有动（`switch`）、
键盘 LED 有没有变（`led`，这是 X 或控制台往键盘写输出报告的时候）、充电器和电源有没有变化（`power_supply` 的 uevent）、
温度是多少。四样里哪一样每次都出现，就对哪一个做只变它的实验。
