# tyc4a-hub-monitor：记录键盘那个 USB Hub 自己断开时周围发生了什么

2026-12-26 晚，键盘和触摸板共用的 USB Hub（`usb 4-1`，Terminus Technology，键盘 `6080:8060` 在它的 2 号口）
在 30 分钟里自己从总线上掉了四次，每次约 1.5 秒后回来。原因没找到：调亮度、USB 自动挂起都排除了，
重做断开前做过的动作也不复现。见 [`reports/brightness-7.3-20261226/`](../../reports/brightness-7.3-20261226/README.md)。

与其接着猜，不如把下一次断开前后的上下文都记下来。这个脚本只读，不修任何东西。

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
grep -n 'usb 4-1' /root/tyc4a-hub-monitor.log        # Hub 的 remove / add，带时间戳
```

往上翻断开前那 3–5 秒：有没有人碰键盘或触摸板（`keys=` / `pointer=` 的计数）、盖子有没有动（`switch`）、
键盘 LED 有没有变（`led`，这是 X 或控制台往键盘写输出报告的时候）、充电器和电源有没有变化（`power_supply` 的 uevent）、
温度是多少。四样里哪一样每次都出现，就对哪一个做只变它的实验。
