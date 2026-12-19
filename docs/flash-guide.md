# TYC4A（RK3566 天翼云笔记本）Linux 刷机教程

> 收录说明：本文从原私有仓库 `tyc4a-rootfs/docs/flash-guide.md` 收录，写于 2026-10-20；除了指向本仓库其它文档的链接，正文没有改。正文里的旧仓库名与路径对应当时的环境，与本仓库目录的对应关系见 [CURATION.md](CURATION.md)；两条内核线的现状见 [STATUS.md](STATUS.md)。

> 实战总结版：以下每条规则都来自 2026-10 期间 27 个镜像版本的真实排障记录。
> 适用于从 MaskRom 给 eMMC 刷入完整 Armbian 系统。

---

## 0. 你需要什么

### 硬件
| 物品 | 用途 | 备注 |
|---|---|---|
| 一台 Linux 主机 | 运行 rkdeveloptool | 任何发行版均可 |
| **USB-A 转 USB-C 数据线** | 主机 ↔ tyc4a 通讯 | 插 tyc4a 的 **USB-C 口**（USB-A 口是 host-only，刷机无效） |
| 镊子/短导线 | 短接 MaskRom 焊盘 | 见 §2 |
| **强供电 USB-C 充电器**（≥24W PD） | 刷完首次开机 | ⚠️ 弱供电会在负载尖峰（HDMI 点亮/USB 枚举）处随机冻结 |
| SD 卡槽转串口小板（可选） | 救砖/深度调试 | tyc4a 的 UART2 复用在 SD 卡槽 DAT0/DAT1，1500000 波特 |
| HDMI 显示器 + USB 键盘（可选） | 本地观察启动 | |

### 软件（Linux 主机上）
```bash
# Debian/Ubuntu
sudo apt install rkdeveloptool
# Arch: pacman -S rkdeveloptool
# 或源码编译: https://github.com/rockchip-linux/rkdeveloptool
```

### 文件（三选一）
1. **现成镜像** `tyc4a-emmc-vXX.img`（约 2.4GB，含引导链+内核+rootfs）
2. **MaskRom 下载引导** `rk356x_spl_loader_verified.bin`（463KB，rk356x_spl_loader_ddr1056_v1.12.109；
   原始来源 hqnicolas/Rockchip-Library）
3. 想自己组装镜像 → 见 [USAGE.md](USAGE.md)（内核编译 + overlay + `armbian/build/build-sd.sh`）

---

## 1. 认识启动链（为什么必须这么刷）

```
BootROM → 0x40扇区 MiniLoader(universal头) → 0x4000扇区 FIT(U-Boot+ATF) → FAT32 引导分区(extlinux) → 内核
```

三个事实决定了刷法：
- BootROM **只认 universal 原厂头**的自研内容（自研 idbloader 全被拒）
- MaskRom 模式下**必须先 `db` 下载引导**，否则一切读写命令被拒
- 整镜像从 LBA 0 写入即包含全部四层，无需分区操作

---

## 2. 进入 MaskRom 模式

**方法 A（标准）**：拆后盖 → 找到 JTP1 焊盘区（eMMC CLK/ED 测试点）→ **短接的同时上电** → 松开。
**方法 B（已清头设备）**：如果 eMMC 头部 16MB 已清零（之前刷坏/主动清过），直接上电即自动进 MaskRom。

验证（USB-C 连电脑）：
```bash
$ rkdeveloptool ld
DevNo=1   Vid=0x2207,Pid=0x350a,LocationID=301   Maskrom
```
> `Maskrom` 字样必须出现。`Loader` 表示设备里已有可执行引导（也能刷，同样流程）。

---

## 3. 刷写（完整序列，逐条是铁律）

```bash
# 1. 确认设备在位（同上）
rkdeveloptool ld

# 2. 下载引导到设备 RAM —— 必需！没有这步 wl 必失败
rkdeveloptool db rk356x_spl_loader_verified.bin
#    期望: Downloading bootloader succeeded.

sleep 5                       # 给握手时间，急不得

# 3. （可选但推荐）再确认一次
rkdeveloptool ld

# 4. 写入整镜像到 LBA 0（约 3-6 分钟）
rkdeveloptool wl 0 tyc4a-emmc-vXX.img
#    期望进度到 100%

# 5. 复位启动
rkdeveloptool reset
```

### 刷写铁律（每条都是血泪）
1. **`db` 与 `wl` 之间不要插拔线**；`sleep 5` 不能省（握手需要）
2. **主机环境要干净**：任何遗留的 watch/循环/其他 rkdeveloptool 进程会抢占 USB 设备，`wl` 秒败——先 `pkill -f rkdeveloptool`
3. 复位命令是 **`reset`**（部分文档写 `rst`，本工具版本会报 command is invalid）
4. 刷写中途断电/拔线不会砖（MaskRom 是芯片固化能力，**清头不砖**），重来即可
5. 写完先接好**强供电**再 reset——第一次开机有 eMMC 上电、USB 枚举、HDMI 点亮三个负载尖峰

---

## 4. 首次启动（约 2 分钟）

时序参考：
```
0:00  U-Boot（extlinux 菜单 3 秒自动选默认项）
0:05  内核 + initramfs 起来，eMMC HS200 枚举（串口可见 mmc0: new HS200 MMC card）
0:15  switch_root → systemd → sshd 主机密钥生成（首启稍慢）
0:30~ 有线网卡 DHCP / 静态 192.168.1.180 就绪
```

### 拿到管理权限（两条路）

**A. SSH（推荐）**：插 USB 网卡（RTL8153 即插即用）或接好网络后：
```bash
ssh root@192.168.1.180        # 默认静态地址；若是 DHCP 版本，扫网段找新 MAC
# 密码: tyc4a123   ← 首次登录后立即 passwd 修改
```

**B. 串口（救砖级）**：SD 卡槽插入转接小板（TX↔DAT0、RX↔DAT1、GND↔GND）：
```bash
# 主机侧
stty -F /dev/ttyUSB0 1500000 raw -echo
screen /dev/ttyUSB0 1500000      # 或 minicom/picocom
# 登录: root / tyc4a123
```
> 注意：SD 槽插了串口小板就不能插 SD 卡（引脚复用）。

---

## 5. 首启后的基本配置

```bash
# 改密码
passwd

# 连 WiFi（填模板后启用）
cp /etc/wpa_supplicant/wpa_supplicant-wlan0.conf.example \
   /etc/wpa_supplicant/wpa_supplicant-wlan0.conf
vi /etc/wpa_supplicant/wpa_supplicant-wlan0.conf       # 填 SSID/密码
systemctl enable --now wpa_supplicant@wlan0
mv /etc/systemd/network/20-wlan.network.disabled \
   /etc/systemd/network/20-wlan.network
networkctl reconfigure wlan0

# U 盘模式（Type-C 插电脑即 1GB U 盘，默认已启用）
ls /sys/class/udc/                                        # 应见 configured
# 换后端镜像: echo /path/to.img > /sys/kernel/config/usb_gadget/g1/functions/mass_storage.0/lun.0/file
```

---

## 6. 故障排除

| 症状 | 原因与解法 |
|---|---|
| `wl` 报错/秒败 | 没做 `db`；或主机有进程抢 USB（pkill 后重来） |
| `db` 报 "Downloading bootloader failed" | USB 线是充电线（无数据）；换线 |
| 设备始终不出现 `ld` 列表 | 没进 MaskRom（短接手法：短接状态**保持上电**再松开）；换 USB 口 |
| 刷完开机又回 MaskRom | 镜像 0x40 处 loader 不被 BootROM 接受——必须用 universal 头的镜像 |
| 开机在 ~12 秒冻结/黑屏循环 | **供电不足**——换 ≥24W PD 头（三个负载尖峰叠加） |
| HDMI 有画面但键盘不能用 | 历史版本 USB VBUS 引脚 bug——用 v18+ 镜像已修 |
| 串口乱码 | 波特率必须是 1500000；线序可能 TX/RX 反了，交叉重接 |
| 串口有输出无法输入 | 1500000 下长输出丢码正常；输入用短命令；终端软件若被流控字符锁住按 Ctrl+Q |
| 彻底刷坏了想重来 | `rkdeveloptool db <loader> && rkdeveloptool wl 0 zero16m.bin && reset` 清头 → 回 MaskRom 重刷 |

---

## 7. 附录

- **本仓库对应目录**：`dts-5.10-bsp/`、`kernel-5.10/`（板级 dts 与内核配置）/ `armbian/`（overlay + 镜像装配）/ `u-boot/`（U-Boot 板级文件）
- **引导链备份**：从自己设备的 eMMC 备份出的 loader@0x40 与 FIT@0x4000 原始字节，可单独 `dd` 修复引导而不动系统。它们是厂商衍生二进制，不随仓库分发，来源见 [`u-boot/BOOT-ASSETS.md`](../u-boot/BOOT-ASSETS.md)
- **经验母本**：完整踩坑记录见 [PORTING-HISTORY.md](PORTING-HISTORY.md)（eMMC 十七轮、SD 卡调试法、Type-C 完结篇等）

*本教程对应 2026-10-20 的 v27 系统状态；之后的变化见 [STATUS.md](STATUS.md)。*
