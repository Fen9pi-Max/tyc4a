# tyc4a dwc3 偶发整机崩溃 — 故障报告（供系统/内核层修复）

> 编写：2026-10-27 ｜ 状态：**未定位到具体内核代码路径（现场丢失，见 §5），但触发条件已明确、可复现**
> 严重度：**Critical**（整机内核崩溃，panic=15 自动重启；KVM 装机流程中被动触发概率高）
> 报告人排障上下文：见 wiki《复盘-MSD死结从无解到彻底解决》

---

## 1. 摘要

tyc4a（RK3566）的 dwc3 USB 控制器（`fcc00000.dwc3`）在**运行时角色/UDC 状态机变更与 USB 总线活动并发**的场景下偶发内核级整机崩溃（已确认 3 次）。崩溃无 printk 前兆、重启后现场不可恢复（采集设施失效，§5）。最常见的被动触发场景是 KVM 装机流程中"gadget 重绑 + 被控机端口复位"并发。

## 2. 环境

| 项 | 值 |
|---|---|
| 板 | TYC4A 云笔记本（Rockchip RK3566，4×A55） |
| 内核 | `5.10.160+` #10，基于 unifreq linux-5.10.y-rk35xx（Android GKI 树定制），**gcc 15.2.0** 编译 |
| 内核树 | GitHub `Fen9pi-Max/tyc4a-kernel`（HEAD=80a4794），板级 dts 4 变体 |
| dwc3 节点 | `usbdrd/dwc3@fcc00000`；原 `dr_mode=otg + usb-role-switch + extcon=usb2phy0`；**现 ser 变体已改 `dr_mode=peripheral` 并删除 role-switch 耦合**（提交 80a4794） |
| PHY | `u2phy0_otg`（**USB2-only**，无 combphy，链路最高 high-speed） |
| Type-C | HUSB311 芯片走 `rt1711h` 驱动（tcpm， VID 放宽），CC 双角色 |
| 崩溃时负载 | gadget = configfs mass_storage（libcomposite，f_mass_storage 后端 loop 文件） |
| cmdline 关键项 | `panic=15`（崩溃 15 秒后自动重启，**掩盖现场**）；`sdlog.dev=mmcblk1`（**死链**，§5） |
| 用户态 | one-kvm（gadget 生命周期管理者）：UDC watcher 2s 轮询、connect/disconnect 触发 unbind/rebind |

## 3. 崩溃实例详录（三次确认）

### 实例 1 & 2（2026-10-26 深夜，确定性复现 100%）
- **操作**：`echo device > /sys/kernel/debug/usb/fcc00000.dwc3/mode`
- **前置状态**：Type-C 已接 Linux 主机（tcpm 在线、CC 活动）；dwc3 当时为 otg 模式
- **症状**：写操作**挂死 >100 秒**（SSH 会话无返回，非 shell 卡死——write() 不返回）；随后整机重启（回来 `up 0 min`）。两次操作两次崩溃，100% 复现
- **推断**：mode 写入路径（dwc3 drd set_mode）触发内核死锁 → hung task/hard lockup → panic → `panic=15` 重启。**>100 秒挂死**与 dwc3 内部某处同步等待（超时 100s 量级）特征吻合
- **当前状态**：ser 变体 dts 已固定 peripheral，**此路径已从产品上移除**（debugfs mode 文件在 peripheral-only 配置下不再改变角色），但内核代码缺陷仍在

### 实例 3（2026-10-27 18:5x，条件性复现）
- **操作序列**：
  1. one-kvm API 写 `otg_max_speed=high-speed` → 服务 reconcile：**unbind 旧 gadget → 删除 configfs → 重建 → rebind UDC**
  2. 数秒内被控机（LS1046 U-Boot）执行 `usb reset`——**线上端口复位风暴恰好打到半新不旧的 gadget 上**
- **症状**：tyc4a SSH 直接 Connection refused；串口（PL2303，挂另一 USB 总线）同时失联；重启后 `up 0 min`
- **无任何 printk 前兆**：重启前最后一次 journal 记录为正常服务日志

### 伴生非崩溃异常（同根？供参考）
- Type-C 无电缆/角色抖动期：`dwc3 fcc00000.dwc3: device reset` 每 3~4 秒无限刷，`udc-core: couldn't find an available UDC`，UDC state 在 `configured ↔ not attached` 震荡
- gadget 频繁重绑（每 2~3 秒一次，早期 udev 重启风暴期间）未单独崩溃——**崩溃需要"重绑"与"线上复位并发"**

## 4. 共同触发模式（供复现与防御）

```
内核竞态窗口 = UDC unbind/rebind（或 drd mode 切换）
              × 总线侧并发事件（host 端口复位 / CC 状态变化 / bulk IO 进行中）
```

**最可靠复现配方**（在 otg dr_mode + usb-role-switch 配置下）：
1. Type-C 接一台会周期性 reset 端口的主机（或 U-Boot `while true; do usb reset; done`）
2. 循环 `echo "" > .../UDC; sleep 1; echo fcc00000.dwc3 > .../UDC`
3. 数分钟内高概率崩溃

## 5. 证据现状与采集失效分析（修复前必读）

**三次崩溃的内核现场全部丢失**，原因链：

| 采集设施 | 状态 | 失效原因 |
|---|---|---|
| sdlog（裸扇区 console+panic notifier，drivers/char/sdlog.c） | **未落盘** | cmdline `sdlog.dev=mmcblk1` 是调试期（SD 卡启动时代）设备名；**eMMC 启动后该设备不存在**（现为 mmcblk0）。驱动 open 重试达上限后**永不再试**（sdlog.c L180：`open_retries >= MAX` 后进入永久 wait 循环），console 仅注册（`console [sdlog-1] enabled`）但 flush 线程无设备 → printk 只进内存 ring，重启即丢 |
| pstore/ramoops | **未配置** | dts 无 reserved-memory/pstore 节点，/sys/fs/pstore 为空 |
| persistent journal | 有，但崩溃不经过 systemd | 内核 panic 直接重启，journal 只有崩溃前正常日志 |
| 串口 console | 物理在场但记录无人值守 | ttyFIQ0 1500000 有完整 console 输出（含可能的 panic trace！），但依赖人工/serial-server 在线；崩溃时 serial-server 同总线失联 |

**次要异常**：journal `--list-boots` 出现每小时整点 ±6 分的 1 秒重叠 boot 段（10:24/16:00/17:00/18:00...），时间戳互相重叠——疑似 sdlog/journald 交互或时钟回跳产生的 boot-id 边界假象，**待排查**（勿与真实崩溃重启混淆；真实重启见 §3 时间点）。

## 6. 代码层分析（5.10 dwc3 已知问题类别，供定位方向）

> 免责：以下为基于公开上游修复历史的**假设清单**，非结论；需拿到 panic trace 后对号入座。

1. **drd mode 切换死锁**（实例 1/2）：`dwc3_set_mode()` 在 gadget 运行中切换会 `dwc3_core_exit/init`；5.10 与 extcon/tcpm 通知器并发时存在已知竞态（上游 5.12~6.1 期间多笔修复：`dwc3: core: leave default DRD`、soft disconnect 与 mode 切换互斥、`wait_event_lock_irq` 类等待 100s 超时特征与实例 1 的 >100s 挂死吻合）
2. **UDC unbind 与 f_mass_storage IO 竞态**（实例 3）：`usb_gadget_unregister_driver`/configfs UDC 清写期间 fsg 线程 bulk 传输仍在排队；host 端口复位触发 ep0/ep 重启 → dwc3 endpoint bank 状态机与 gadget driver 回调并发（上游 `dwc3: gadget: Prevent MSM reset during...`、`gadget: f_mass_storage: fix race on ums` 系列多在 5.15+ 修复）
3. **RK 平台层**：`usb2phy` 的时钟/复位与 dwc3 core soft reset 的顺序问题（unifreq 树 RK 移植补丁集历史问题区）

**候选修复来源**：stable 5.10.y 后期的 dwc3 回移补丁、Android common 5.10（GKI）dwc3 修复集、mainline 5.15/6.1 dwc3 drd/gadget 竞态修复回移。

## 7. 修复路线图（建议优先级）

### P0 — 采集修复（先行，否则永远盲修）
1. **修正 sdlog 设备名**：cmdline 改 `sdlog.dev=mmcblk0`（或驱动改为 PARTUUID 寻找 + open 失败永久重试降级为每 60s 重试）。**注意 mmcblk0 是系统盘，裸写区域 9715712+524288 扇区必须确认落在 p2 分区内未被文件系统使用的预留区**（移植期布局如此设计，改前核对）。
2. **加 ramoops/pstore**（更稳，不依赖块设备）：
```dts
reserved-memory {
    ramoops@110000 { reg = <0x0 0x11000000 0x0 0x100000>; };
};
&reserved-memory { /* console-log-level=8 ecc */ };
```
配 `pmsg-size`/`console-size`，`/sys/fs/pstore/console-ramoops-*` 重启后可读 panic 现场。RK3566 DDR 起 0x11000000 区域为惯例预留位，**具体地址需与 ATF/OP-TEE 内存映射核对**。
3. 临时增强：串口侧 serial-server 开启录制（已有 buffer API），崩溃窗口的 console 输出可回捞。

### P1 — 规避（用户态/配置，立即可做）
- 保持 ser 变体 `dr_mode=peripheral`（已上线）：**删除了 drd mode 切换整条路径**（实例 1/2 不再可达）
- one-kvm gadget reconcile 加**总线静默检测**：rebind 前等待 UDC state 稳定（无 reset 事件 N 秒）；重绑退避（指数回退）——降低实例 3 概率
- 装机 SOP：避免被控机 `usb reset` 循环期间做 connect/disconnect

### P2 — 内核补丁（拿到 trace 后）
- 按 §6 清单比对 5.10.y/6.1 回移 dwc3 修复集，重点 drd 与 gadget unbind 竞态类

### P3 — 结构性
- 评估切 6.x LTS（设备上已有 6.18.45-current-rockchip64 可启动，但缺 fcc00000 定制节点）→ 移植 ser dts 后对照验证崩溃是否消失（dwc3 6.x 重写了大量 drd 逻辑）

## 8. 附录

- 相关提交：peripheral 固定 = tyc4a-kernel `80a4794`；one-kvm UDC watcher/otg_max_speed = Rockchip-kvm `d32a5cd`/`3d5965c`；矩阵工具 `2596bda`
- 崩溃时间锚点（journalctl --list-boots 可查）：2026-10-26 ~23:15、2026-10-26 ~23:3x、2026-10-27 ~18:5x
- 快速复现脚本：见 §4；gadget 切换用 `/usr/local/bin/msd-probe.sh`（tyc4a）
- 本报告：`/root/tyc4a/dwc3-crash-故障报告.md` + GitLab wiki
