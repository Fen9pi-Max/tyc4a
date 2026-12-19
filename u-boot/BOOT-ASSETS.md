# BOOT-ASSETS：引导链里的二进制从哪来

记录时间 2026-12-19；作者 ZCode（GLM），执行端 user。改写自原私有仓库 `tyc4a-porting`
的 `boot-assets/README.md`。

TYC4A 的启动链是三段：

```text
BootROM → 0x40 扇区   MiniLoader（DDR 初始化 + 私有 Boot1）
        → 0x4000 扇区 FIT（U-Boot + ATF + OP-TEE 段）
        → 16 MiB 起   GPT：FAT32 启动分区（extlinux + Image + dtb）+ ext4 根分区
```

其中 MiniLoader 和 FIT 里的 ATF、OP-TEE 段是厂商的二进制。它们**不随本仓库分发**，
下面说明每一件的来源和获取方法。FIT 的骨架在 [`fit-assembly/`](.)，U-Boot 本体由
[`u-boot/`](.) 里的文件编译出来。

## 1. MaskRom 下载引导：`rk356x_spl_loader_verified.bin`

进入 MaskRom 后第一条命令 `rkdeveloptool db` 要用到的文件。

| 项 | 值 |
| --- | --- |
| 大小 | 463 KB |
| 对应的 Rockchip 文件 | `rk356x_spl_loader_ddr1056_v1.12.109` |
| 来源 | `hqnicolas/Rockchip-Library`（GitHub） |

当时验证过：没有这一步，MaskRom 下的 `wl`、`rl`、`rid` 全部被拒。

## 2. 原厂引导链：loader @0x40 和 FIT @0x4000

这是设备出厂自带的引导链，2026-10-20 从一台运行正常的设备的 eMMC 头部备份里提取。
设备上现在用的就是它，见文末。

| 资产 | 位置 | 内容 |
| --- | --- | --- |
| loader | 0x40 扇区起，到 0x4000 之前 | universal 头的 MiniLoader。BootROM 只接受这种形态，自研的 idbloader 连同型号的 DDR blob 一起被拒 |
| FIT | 0x4000 扇区起，8 MiB | U-Boot 加 ATF 段。U-Boot 是 `2026.01-armbian`，2026-09-25 由厂商用 Armbian 的 U-Boot 源码构建，里面的设备树是 `Sunniwell Z96A RK3568 Laptop V2` |

要拿到它们，从一台还能启动的 TYC4A 上读 eMMC：

```sh
# 在设备上运行
dd if=/dev/mmcblk0 bs=512 skip=64    count=16320 of=loader-0x40.bin    # 0x40 到 0x4000
dd if=/dev/mmcblk0 bs=512 skip=16384 count=16384 of=fit-0x4000.itb     # 0x4000 起 8 MiB
```

烧回时 `dd` 到对应的扇区，或者用 `rkdeveloptool wl` 整镜像写入。这两个文件可以单独用来
修复引导，而不动系统。

## 3. 组装自己的 FIT 需要的段

[`fit-assembly/tyc4a-uni.its`](fit-assembly/tyc4a-uni.its) 和
[`tyc4a-fac.its`](fit-assembly/tyc4a-fac.its) 引用的文件分两类：

| 类别 | 文件 | 来源 |
| --- | --- | --- |
| 自己编译的 | `fac/u-boot-nodtb.bin`、`fac/fdt.dtb` | 用 `u-boot/` 的文件编译 FriendlyElec U-Boot 树得到 |
| 厂商的 | `uni/u-atf-1.bin` … `u-atf-6.bin` | 从原厂 FIT 里逐段导出。原厂 FIT 的段结构当时是用 `fdtdump` 解码得到的 |

导出段的方法：`dumpimage -l fit-0x4000.itb` 列出各段，再用
`dumpimage -T flat_dt -p <序号> -o <文件>` 逐个取出，按 `.its` 里 `data = /incbin/(...)`
写的路径放好。ATF 六段的拆分必须保持原样。

组装的两条纪律（都是实测结论）：

- config 的 `compatible` 必须用原厂指纹（`sunniwell,z96a-rk3568-laptop-v2` 系）。SPL 按 compatible
  挑配置，写成 evb 的会被拒。
- 必须用本机的 `mkimage` 紧密打包：`mkimage -E -p 0x1000 -f tyc4a-uni.its tyc4a-uni.itb`。
  用 binman 打出来的 0x800 对齐填充布局会被拒。

## 4. 关于 BootROM 的一些结论

排障期收集过 24 个 MiniLoader 变体和几个 rk356x SPL loader，逐个试过的结论和分析在
[`reports/loader-analysis-20261018/`](../reports/loader-analysis-20261018/README.md)：
这些文件都不是 U-Boot，而是 U-Boot 的前置加载器（DDR 初始化 + 私有 Boot1）。排障期间做出过"universal 头 + 自研 FIT"的混合引导链；设备上最终保留的是原厂的那一套。

## 补充：设备上实际在跑的是哪一套

2026-11-28 从设备上取的快照（[`reports/device-snapshot-5.10-20261128/`](../reports/device-snapshot-5.10-20261128/)）里，
eMMC 上 0x4000 处的 8 MiB 与上面这份原厂 FIT 的校验值相同。也就是说，设备一直由原厂的 U-Boot 引导，
`u-boot/` 里自研的那套 FIT 没有在引导链里。0x40 处的 loader 没有核对出来，按常理也是原厂的那一份，
这一点没有验证。两套 U-Boot 的来历见 [`docs/STATUS.md`](../docs/STATUS.md)。
