# 内屏、HDMI、声卡在 7.3 下点亮；一次重启卡死的排查

2026-12-26 晚。依据是串口日志 [`serial-7.3-display-boot-20261226-1957.txt`](serial-7.3-display-boot-20261226-1957.txt)
和之后在设备上跑的 `check-kernel.sh`。

## 第五次启动（19:57，冷启动）：显示全好

设备树带补丁 `0005`（去掉 eDP 面板的 `panel-timing`，开 I2S0），内核是 17:46 编的那份（补丁 `0001`–`0004`）。
串口日志里没有 Oops：

```
[    8.612537] panel-simple-dp-aux aux-fe0c0000.edp: Unknown panel BOE 0x07c9, using conservative timings
[    8.615620] rockchip-drm display-subsystem: bound fe0c0000.edp (ops …)
[    8.623407] dwhdmi-rockchip fe0a0000.hdmi: Detected HDMI TX controller v2.11a with HDCP (DWC HDMI 2.0 TX PHY)
[    8.625698] rockchip-drm display-subsystem: bound fe0a0000.hdmi (ops …)
```

| | 19:31 启动（没有 `0005`） | 19:57 启动（有 `0005`） |
| --- | --- | --- |
| 面板驱动 | `panel_edp` 空指针 Oops | 面板 BOE 0x07c9 经 AUX 通道认出；一条驱动故意发的 WARNING |
| 显示子系统 | 组件都绑上了，没有组装出 DRM 设备 | `card1`，连接器 `eDP-1`（connected，1920x1080，enabled）、`HDMI-A-1`（disconnected） |
| 声卡 | 只有 USB 摄像头和 rk809 | 多了 `HDMI`（`RK3566 HDMI`） |
| 桌面 | lightdm 反复启动失败 | lightdm 在跑；Xorg：`glamor X acceleration enabled on Mali-G52 r1 (Panfrost)` |
| `check-kernel.sh` | 55 ok，8 项失败，3 项留意 | **63 ok，0 项失败，6 项留意** |

19:31 那 8 项失败里，真正的毛病是面板的 `panel-timing` 和没开的 I2S0 两个；HDMI 连接器、eDP 连接器没出来是面板驱动崩掉的连锁反应；
Hantro VPU、CPU 最高频率、蓝牙 RFCOMM 三项是体检脚本查的路径还是 5.10 的，功能一直在，脚本改了。

6 项留意都是信息：没插 SD 卡（`tyc4a-ser` 变体本来就关着卡槽）、没接 HDMI 显示器、面板驱动不单独提供原始 EDID、
USB 设备控制器不在设备角色、看门狗没上弦。

**没验证的**：HDMI 接显示器后的输出、内屏亮度调节、扬声器/耳机/麦克风的实际声音、休眠与唤醒。

## 串口登录

`tyc4a-ser` 变体在串口上开了登录服务。19:57 这次启动之后串口上出现 `tyc4a login:`，root 登录（和 SSH 同一个密码）拿到命令行。
之前两次走到用户空间的启动都没有它：19:20 那次守卫把启动卡在了登录服务之前，19:31 那次桌面反复起不来。

## 19:46 那次重启卡死

**现象（实测）**：从 19:31 那次启动（内屏驱动崩过的那一次）用 SSH `systemctl reboot`。串口上关机流程走到
`[  931.456153] systemd-shutdown[1]: Rebooting.`，之后只有回车换行，再无输出。十几分钟里没有新内核、SysRq 没有回应、设备离线。
最后是用户断电重启的。原厂 U-Boot 和 ATF 不在这根串口线上，停在哪一步看不到。

**修复之后**（19:57 启动，显示子系统正常），从串口登录、命令行 `reboot`：

| 时间 | 看门狗 | 结果 |
| --- | --- | --- |
| 20:04 | 没上弦（`watchdog0` inactive） | 15 秒后新内核启动，正常登录提示符 |
| 20:06 | 上弦（`RuntimeWatchdogSec=60s` + `daemon-reexec`，systemd 在喂，硬件超时 89 秒） | 15 秒后新内核启动 |

**排除掉的猜测**：

- 空闲时 CPU 电压低、热重启时 BootROM 起不来。原厂内核关机时有 `fan53555-regulator 0-0040: reset: force fan53555_reset ok!`，
  主线没有这一步，所以这样怀疑过。但实测设备空闲时 `vdd_cpu` 是 1.15 V、频率停在最高一档（ondemand 的采样在 CPU 空闲时不跑）。
- 看门狗上弦影响复位。19:31 那次启动的试启动期间 systemd 给看门狗上了弦，关机日志里有 `watchdog0: watchdog did not stop!`。
  上弦后重启照样 15 秒起来。

**剩下的解释（没有单独验证）**：那一次启动里内屏驱动崩过、显示子系统停在半初始化的状态，关机钩子跑在这种状态上出了问题。
修复之后两次正常重启都通了，但没有回去重现一遍来证明。

试验用的看门狗配置已经删掉。
