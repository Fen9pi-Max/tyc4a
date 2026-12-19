# VPU rockchipmpp — RKVDEC 硬件视频解码

> 收录说明：本文从原私有仓库 `tyc4a-rootfs/vpu` 收录，写于 2026-10-21；除了指向本仓库其它文档的链接，正文没有改。正文里的旧仓库名与路径对应当时的环境，与本仓库目录的对应关系见 [CURATION.md](../docs/CURATION.md)；两条内核线的现状见 [STATUS.md](../docs/STATUS.md)。

rk3566 的 rkvdec2 硬件解码器（H.264/H.265/MPEG4/VP8）通过 GStreamer rockchipmpp 插件暴露给应用层。

## 完整编译链（两步）

### 第一步：librockchip-mpp（在 RK3588 或其他 aarch64 Linux 上）
```bash
git clone --depth 1 https://github.com/rockchip-linux/mpp.git librockchip-mpp
cd librockchip-mpp && mkdir build && cd build
cmake .. -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr/local -DENABLE_TEST=OFF
make -j$(nproc) && make install
# 把产物传到 tyc4a:
#   /usr/local/lib/librockchip_mpp.so* → 设备同路径
#   /usr/local/include/rockchip/*.h   → 设备同路径
#   ldconfig
```

### 第二步：GStreamer 插件（必须在 tyc4a 设备上编译）
```bash
git clone --depth 1 -b release https://github.com/geekerlw/gstreamer-rockchip.git
cd gstreamer-rockchip
# 用本目录的 Makefile（绕过 autotools 的 common 子模块依赖）
cp /path/to/tyc4a-rootfs/vpu/Makefile .
# 注释 gstmpp.c 里的 mpph264enc 注册（编码器 MPP API 不兼容）
sed -i '/mpph264enc/,+2d' gst/rockchipmpp/gstmpp.c
make -j4 && make install
```

## 验证
```bash
gst-inspect-1.0 mppvideodec    # 应列出 H.264/H.265/MPEG4/VP8
```

## 已知坑
- geekerlw 分叉基于旧 MPP API，编码器编译报错 → 只编解码器
- 老的 autotools 需 freedesktop common 子模块（已挂）→ 手写 Makefile
- **必须设备原生编译**（跨机 GStreamer ABI 不兼容）
- Makefile 里 `-DVERSION="1.0"` 引号嵌套要用 `'-DVERSION="1.0"'` 格式
