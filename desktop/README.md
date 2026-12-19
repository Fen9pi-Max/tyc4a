# tyc4a-desktop v2.0 — 完整桌面环境（一键安装）

> 收录说明：本文从原私有仓库 `tyc4a-desktop` 收录，写于 2026-10-21；除了指向本仓库其它文档的链接，正文没有改。正文里的旧仓库名与路径对应当时的环境，与本仓库目录的对应关系见 [CURATION.md](../docs/CURATION.md)；两条内核线的现状见 [STATUS.md](../docs/STATUS.md)。

RK3566 云笔电全功能桌面 deb 包，包含硬件加速、音频、网络、温度守卫。

## 一键安装
```bash
dpkg -i tyc4a-desktop_2.0.1_arm64.deb && apt-get -f install -y
systemctl start lightdm
```

## v2.0 新增
| 功能 | 实现 |
|---|---|
| **Chromium 浏览器** | Skia GPU 光栅化 + VPU 硬件视频解码（依赖 rockchipmpp 插件） |
| **PipeWire 音频** | 扬声器/耳机自动路由，Chromium/WebKit 兼容 |
| **温度守卫** | >70°C GPU 降频 → >80°C CPU+GPU 降频 → <65°C 自动恢复 |
| **CPU 性能模式** | cpufrequtils 持久化，常驻 1.99GHz（温度守卫自动保护） |
| **DNS 缓存** | dnsmasq 本地缓存（223.5.5.5/119.29.29.29 上游） |
| **电量面板** | xfce4-battery-plugin（配合 CW2015 校准后电量计） |
| **网络 GUI** | NetworkManager + nm-applet（有线静态 + WiFi 配置） |

## 安装后体验
1. 重启 → LightDM 登录界面 → root/密码 → XFCE 桌面
2. 面板右侧：电池图标 + NM 网络图标
3. 菜单 → Chromium（GPU 加速浏览器）
4. 插耳机自动切换 / 拔出回扬声器
5. 全程温度监控（不用怕夏天过热）

## 前置条件
- tyc4a-kernel 编译安装（含 GPU panfrost + 音频 codec + PWM LED）
- 可选：rockchipmpp GStreamer 插件（VPU 硬件视频解码，见 [`vpu/`](../vpu/)）
- eMMC ≥ 2GB 空闲（Chromium ~350MB + XFCE ~300MB）

## 打包源码
`pkg/DEBIAN/`（control + postinst 完整安装脚本）
`pkg/etc/`（XFCE helpers + exo 配置）

改版本后 `./build.sh` 重打包。

License: GPL-2.0+（XFCE/Chromium/PipeWire 各自遵守其许可）
