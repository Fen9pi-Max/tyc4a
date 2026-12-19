# KVM MSD 虚拟盘与 LS1046(RDB/Hazel5310) USB 枚举死结 — 排障文档

> 实测环境: KVM 侧 tyc4a(Rockchip RK356x, One-KVM/Rockchip-kvm, dwc3 OTG `fcc00000.dwc3`) ↔ 被控机 LS1046A RDB/Hazel5310(NXP xHCI, U-Boot 2021.04 / kernel 5.10.35)。
> **2026-10-27 晚更新：死结已解** — `max_speed=high-speed` 是开关（详见 §9 实测矩阵）。原"确定性死结、远程无解"结论作废；实体优盘方案保留为备选。
> 定位: Hazel5310 优盘装机与mSATA部署（内部 wiki 页面，未收录）(规避方案)。

---

## 1. 现象(两侧视角)

### 1.1 被控机(LS1046 U-Boot)侧 — 两种形态

**形态 A(USB3/super-speed 模式, 默认)**: `usb start` 后永久卡死, 串口刷 `T` 重试字符无休止, Ctrl+C 无法中断, 只能物理断电:

```
=> usb start
starting USB...
Bus usb@2f00000 ... USB XHCI 1.00
scanning bus usb@2f00000 for devices...
T T T T T T ... (无限)
```

**形态 B(强制 max_speed=high-speed 后)**: 不再卡死, 但 gadget 永不出现在设备列表:

```
scanning bus usb@3000000 for devices... cannot reset port 1!?
scanning bus usb@3100000 for devices... cannot reset port 1!?
2 USB Device(s) found          ← 只有物理优盘/桥盘, gadget 缺席
scanning usb for storage devices... 2 Storage Device(s) found   ← 无 File-Stor Gadget
```

### 1.2 KVM 盒(tyc4a)侧 — 死结的"心电图"

`dmesg` 每 **~3.8 秒**重复一条主机侧 SCSI 探测记录——被控机在无限循环地"发现→复位→再发现" gadget:

```
[46609.610701] scsi 0:0:0:0: Direct-Access Linux File-Stor Gadget 0510 PQ: 0 ANSI: 2
[46613.323010] scsi 0:0:0:0: Direct-Access Linux File-Stor Gadget 0510 ...
(每 3.77s 一条, 数百条)
```

同时 `/sys/class/udc/fcc00000.dwc3/state` 在 `configured` ↔ `not attached` 间震荡, 最终常驻 `not attached`(放弃)。

### 1.3 伴生故障: One-KVM 服务崩溃

每次调用 MSD API(connect/disconnect)触发 gadget 重新绑定时, 若 UDC 处于上述坏状态, **one-kvm 服务直接崩溃重启**(systemd 拉起), 表现为:
- Web/串口/所有 API 短暂 502/断连
- 串口连接状态卡 "Bad Request: Not connected"(需重启服务解锁)
- 服务日志: `Failed to bind gadget to UDC ... No such device` / `MSD function is not active in OtgService`

## 2. 根因分析

```
Rockchip dwc3(RK356x, gadget/peripheral 角色)
        ↕ USB 枚举握手(SET_ADDRESS/GET_DESCRIPTOR/配置选择/复位)
NXP LS1046 xHCI(host 角色, U-Boot 2021.04 自带栈)
```

- LS1046 的 xHCI 主机栈在枚举该 dwc3 gadget 时**无法走完枚举状态机**: 每次到配置阶段即对端口发 reset 重来(形态 A 的 T 风暴 = 传输层重试; tyc4a 侧 3.8s 周期的 SCSI 重探测 = 每次 reset 后 host 重新 INQUIRY)。
- 降速到 high-speed(改 `max_speed`)改变了失败模式(形态 B: `cannot reset port 1!?` 端口复位直接失败), 说明**不是单纯 USB3 协商问题**, 低速下主机侧复位时序仍不兼容。
- 同一 KVM 盒的 gadget 对**其它被控机**(如 x86 PC)枚举正常(UDC 能到 configured), 同一被控机的 xHCI 对**普通 U 盘/USB-SATA 桥**(ADI/ASMT 等)枚举正常——问题只出现在 **Rockchip dwc3 gadget ↔ NXP LS1046 xHCI** 这一对组合上, 属双侧驱动时序兼容性死结。

## 3. 排障流程(决策树)

```
MSD 虚拟盘被控机不可见?
│
├─ 1. KVM 侧查 UDC: cat /sys/class/udc/*/state
│     ├─ 无 UDC 条目 → Type-C 角色在 host: 查 §4.2(角色修复)
│     └─ not attached/configured 震荡 → 查 dmesg:
│          grep "File-Stor Gadget" | tail
│          ├─ 3~4s 周期重复 → 本死结(§1.2), 走 §5 规避
│          └─ 无记录 → gadget 未绑定, 重启 one-kvm 再 connect
│
├─ 2. 被控机侧(U-Boot): usb start
│     ├─ T 风暴卡死 → 形态 A, 确认死结
│     └─ cannot reset port / storage 无 gadget → 形态 B, 确认死结
│
└─ 3. 交叉验证(区分单侧故障)
      ├─ KVM → 换一台 x86 被控机: 枚举正常? → KVM 侧 OK
      └─ 被控机 → 插实体优盘: 枚举正常? → 被控机 xHCI OK
      两项都正常而死结仍在 → 双侧组合兼容性问题, 无远程解
```

## 4. 已尝试的手段与结果(勿重复尝试)

| # | 手段 | 命令/操作 | 结果 |
|---|------|-----------|------|
| 1 | 重绑 gadget | MSD API disconnect→connect; 重启 one-kvm | 无效; 且服务崩溃(§1.3) |
| 2 | 强制 USB2 高速 | `echo high-speed > /sys/kernel/config/usb_gadget/one-kvm/max_speed` 再绑 UDC | 形态 A→B, 仍不枚举 |
| 3 | Type-C 数据角色切换 | `echo device > /sys/class/typec/port0/data_role` | 写入无错但角色不变(需 CC 协商) |
| 4 | CC 角色重掷脚本 | `sh /usr/local/bin/typec-sink-ensure.sh`(unbind/rebind husb311) | 角色仍 source/host; `usb_role` switch 卡 `waiting_for_supplier` |
| 5 | dwc3 外设模式强制 | `echo device > .../usb_role/.../role` | Permission denied(role 文件未注册) |
| 6 | U-Boot 侧反复 usb reset | `usb reset` / 多次 `usb start` | T 风暴重现或 port reset 失败 |
| 7 | 换被控机 USB 口 | RDB 三个 xHCI 控制器都扫过 | 同现象 |

## 5. 规避方案(已验证)

**远程灌装一律实体优盘**: KVM 侧(或内网机器)把镜像 dd 到优盘 → 人工插到被控机 → 优盘 FAT 上放 `/boot/extlinux/extlinux.conf` 实现 U-Boot 全自动引导。实测优盘+USB-SATA 桥盘在 LS1046 上枚举稳定(@39.6MiB/s), 完整流程见 Hazel5310 优盘装机与mSATA部署（内部 wiki 页面，未收录）。

## 6. 后续排查方向(如需根治)

1. **双侧版本对照**: 换更高版本 U-Boot(主线 2023+)的 LS1046 测试——NXP 2021.04 xHCI 栈较老, 对 dwc3 的 LPM/belbk 特性处理可能有 bug; 反之升级 tyc4a 内核(7.0)的 dwc3 也值得换 LTS 对照。
2. **描述符层对比**: `lsusb -v`(在正常 x86 主机上)导出 gadget 完整描述符, 重点看 MS OS 描述符/BOS/超速端点 companion 描述; 尝试去掉 composite 里的 HID 只留 mass_storage(改 configfs functions 链接)排除复合设备因素。
3. **协议分析仪**: USB 协议仪抓枚举全程, 看卡在哪个标准请求(经验: 卡在 SET_CONFIGURATION 后的第一次 bulk IN 或端口 reset 时序)。
4. **厂商路径**: Rockchip dwc3 与 NXP Layerscape SDK 各自的已知 issue 库检索 "port reset" + "dwc3 gadget"。

## 7. 快速识别速查(一段话版)

> KVM 盒(tyc4a/RK356x)的 MSD 虚拟盘插到 LS1046(RDB/Hazel5310)后: U-Boot `usb start` 刷 T 卡死(USB3 模式)或 `cannot reset port` 且 storage 列表无 gadget(USB2 模式); KVM 侧 `dmesg` 每 3.8 秒重复 `scsi ... Linux File-Stor Gadget` 且 UDC state 震荡; 任何 MSD API 操作可能连带 one-kvm 服务崩溃。此为 Rockchip dwc3 gadget ↔ NXP LS1046 xHCI 枚举死结(双侧组合问题, 已排除单侧故障), **远程无解, 改用实体优盘灌装**。


---

## 8. 补充（2026-10-27 晚）：gadget 侧根治准备与源码级发现

### 8.1 现场矩阵验证工具（已部署 tyc4a）

`/usr/local/bin/msd-probe.sh`（usage 见脚本头）：

| 命令 | 形态 | 实测 |
|---|---|---|
| `msd-probe.sh hs` | configfs 纯净单功能 MSD @ high-speed | ✅ bound→configured |
| `msd-probe.sh fs` | configfs 纯净单功能 MSD @ full-speed | ✅ bound |
| `msd-probe.sh legacy` | 内核 g_mass_storage 模块（单功能 legacy 栈，最接近普通优盘；模块为 tyc4a 内核树补编部署） | ✅ loaded→configured |
| `msd-probe.sh clean` | 拆除一切 | ✅ |
| `msd-probe.sh status` | 显示形态/UDC state/dmesg 尾部 | ✅ |

对接 LS1046 时按 hs → fs → legacy 顺序切换，每步在 U-Boot 侧 `usb start; usb storage`，10 分钟跑完矩阵即可定位"哪种 gadget 形态该 xHCI 能接受"。

### 8.2 源码级发现（5.10 内核树，排除一批假设）

- composite 核心**无条件**在 BOS 的 USB 2.0 Extension 描述符里声明 `LPM_SUPPORT | BESL_SUPPORT`（`drivers/usb/gadget/composite.c` ~L700，硬编码，configfs 无法关闭）。LS1046 老栈若在 BOS/LPM 处理上有 bug，**只能靠降速规避**（full-speed 下 host 读取 BOS 的概率与依赖都最低）。
- tyc4a 硬件为 USB2-only phy（dts `phys=<&u2phy0_otg>`），gadget 的 BOS 本就不含 SS cap——"USB3 协商问题"假设进一步排除，矛盾聚焦在 HS 枚举时序/LPM。
- configfs `bcdUSB` 写入无内核限制（`configfs.c` 仅做 BCD 格式校验）。

### 8.3 one-kvm 已内置 OTG 速率上限配置（提交 3d5965c）

设置 → 虚拟媒体 → **OTG 速率上限**下拉（自动 / high-speed / full-speed），或 API：

```bash
curl -X PATCH $BASE/api/config/hid -H "$AUTH" -H "Content-Type: application/json" \
  -d '{"otg_max_speed":"full-speed"}'   # 被控机枚举异常时优先试这个
```

实测：设置后 configfs `one-kvm/max_speed` 实时变化（high-speed / full-speed / 清空回 super-speed-plus 默认），非法值返回 400。

### 8.4 待办（被控机可达时）

1. 物理接 LS1046（或远程重启 .214 进 U-Boot——**当前它在跑业务系统，不可擅动**；串口线当前静默需检查接线/上电）。
2. 跑 §8.1 矩阵；若 full-speed/legacy 能枚举，把结论固化到 one-kvm 配置（§8.3）并更新本节。
3. 若全部形态仍死结 → §6-3 协议分析仪为最后手段。


### 8.5 串口通道打通记录（2026-10-27 深夜）

- tyc4a 8000 端口跑着自建 serial-server（/opt/serial-server，xterm.js 网页 + Agent 友好 REST：`/api/ports/{id}/execute|send|output`）——**之前直读 /dev/ttyUSB0 静默就是它独占串口**。Agent 应走 8000 API 而非直接 open 串口。
- 通过它确认对端在线：`LS1046A Hazel5310`，SWOS Linux 5.10.35（root shell）。SWOS USB 树：`6-1` = ASMT105x USB-SATA 桥盘（5000Mbps）即实体规避盘。
- serial-server 有一个**自锁 bug**：execute 异常后锁文件残留（`/var/lock/LCK..*`，fd 已关但锁不清），后续 open 全报"被进程占用"——删锁文件即恢复。
- **遗留问题**：矩阵执行到 hs 绑定后串口变成持续乱码流（全波特率无效、静默重开无效）——物理层（线材/接触）或对端状态突变，需现场检查接线后再继续 §8.4 矩阵。测试后已恢复：串口 115200、gadget 已 clean、one-kvm 保持 stopped。


---

## 9. 死结已解（2026-10-27 深夜 U-Boot 实测矩阵）

串口通道 = tyc4a 的 serial-server（:8000，`/api/ports/{id}/execute`）；打断 autoboot 进 U-Boot 后逐形态实测：

| gadget 形态 | U-Boot 结果 | storage 列表 |
|---|---|---|
| 默认（max_speed 未写=super-speed-plus 声明） | **形态 A：T 风暴卡死** | — |
| legacy g_mass_storage @ high-speed | 形态 B：`usb@3100000: cannot reset port 1!?` | 1（无 gadget） |
| configfs @ full-speed | 静默失败（无报错但 gadget 缺席） | 1（无 gadget） |
| **configfs @ high-speed（`max_speed=high-speed`）** | **✅ 全部口扫描通过** | **✅ `Device 0: Linux File-Stor Gadget 1.0GB`** |

最终验证：`fatls usb 0` 直接读出虚拟盘内全部文件——**U-Boot 级 MSD 完整可用**。

### 根因定性
LS1046 U-Boot 2021.04 xHCI 栈对 dwc3 gadget 的**速度能力声明**敏感：默认（USB3 上限声明，BOS 含 SS 相关位）触发无限复位风暴；**显式锁定 high-speed 后完全正常**。legacy 模块与 full-speed 均不兼容（另两种失败模式）。Linux 5.10.35 xhci 栈不受影响（三形态全过）——问题仅在 U-Boot 老栈。

### 固化（已完成）
one-kvm 已内置 `hid.otg_max_speed` 配置（提交 3d5965c）：网页"设置→虚拟媒体→OTG 速率上限"选 **high-speed**，或 API：
```bash
curl -X PATCH $BASE/api/config/hid -H "$AUTH" -H "Content-Type: application/json" \
  -d '{"otg_max_speed":"high-speed"}'
```
tyc4a 配置已写入。注意 usbdisk.img 为裸 FAT 无分区表（U-Boot 用 `fatls usb 0` 读）；正式装机用 Ventoy drive 模式（自带 MBR 分区表）。

### 遗留风险
tyc4a 在"gadget 频繁重绑 + 线上复位"组合下仍偶发整机崩溃（本次又 1 次，dwc3 内核层不稳）——装机操作避免反复 connect/disconnect；崩溃后 UDC（peripheral 固定）与服务自愈正常。
