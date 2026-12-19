# baseline：6.18 内核的 Armbian 补丁集

记录时间 2026-12-19；作者 ZCode（GLM），执行端 user。

`0001-armbian-rockchip64-6.18.patch` 是 kernel.org 的 Linux 6.18.65 打上 Armbian
`rockchip64-6.18` 补丁集之后的结果，以一个 diff 的形式从内核源码树的第二个提交里导出。

## 为什么是一个补丁

移植是在 Armbian 补丁集之上做的，依赖它带来的 VOP2、DW-HDMI、rkvdec2、Hantro 等驱动，
而且下面四个文件在补丁集里被改过、又被移植再次修改：

```text
arch/arm64/boot/dts/rockchip/Makefile
arch/arm64/boot/dts/rockchip/rk356x-base.dtsi
drivers/phy/rockchip/Kconfig
drivers/phy/rockchip/Makefile
```

所以移植必须叠在"当时那一版"补丁集上。217 个补丁的原始文件和它们来自 Armbian 的哪个提交，
当时的记录里没有留下来；能确定复现的就是这个 diff。

## 内容

| 项 | 值 |
| --- | --- |
| 相对原版源码的规模 | 505 个文件，+85833 / −3304 行（含补丁集额外带进的板级设备树和 overlay） |
| 大小 | 约 2.6 MB |

## 原版源码包

```text
https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.18.65.tar.xz
SHA256: c92606f956f09dc50b5a0e2af9e86763fce27ada1647de97f8d1ac8cfc95801d
```

这个值取自 kernel.org 的 `sha256sums.asc`。

## 怎么用

不需要手工打。把源码包的路径交给
[`scripts/prepare-tree.sh`](../scripts/prepare-tree.sh)，它会校验 SHA256、解包、
依次打上这个补丁和 [`patches/`](../patches/) 里的 11 个补丁，每一步留一个提交。

## 复现验证

2026-12-19 做过一次端到端验证：从上面那个源码包出发，只用本仓库里的 `baseline/` 和 `patches/`
重建内核树，得到的 git 树哈希与开发时那棵树完全一致：

```text
d464dee03b48924e17eb98a63569d0de17b6fbc5
```

也就是说本仓库里的补丁可以精确还原开发时的内核源码，没有漏掉任何文件。
