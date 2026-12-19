# cankao/loader 目录分析：MiniLoader 家族与 U-Boot 的关系

> 分析日期：2026-10-18 · 方法：头部 hex 解析 + strings 版本取证 + 与 32M 原厂 dump 逐块比对
> 结论速览：**这些文件全部不是 U-Boot，而是 U-Boot 的"前置加载器"（私有 SPL 链）**——
> 它们是 BootROM 从存储 0x40 扇区加载的第一级固件，内含 **DDR 初始化（TPL 角色）+ 私有 Boot1（SPL 角色）**，
> 任务只有一个：初始化内存，然后到 **0x4000 扇区加载 uboot（FIT：uboot+ATF+OP-TEE）跳到 0x00a00000**。
> 开源世界（主线 U-Boot）的对应物叫 idbloader（TPL+SPL）；本机实验证明我方自产 idbloader 被 BootROM 拒收，
> 所以必须"借"这批 MiniLoader 之一当第一级，U-Boot 才有机会上场。

---

## 1. 启动链中的位置

```
┌──────────┐  从0x40扇区   ┌─────────────────────────────┐  从0x4000扇区  ┌──────────────────┐
│ BootROM  │ ───────────▶ │ 本目录的 MiniLoaderAll.*.bin │ ─────────────▶ │ uboot (FIT镜像)   │
│ (SoC内)  │              │  = DDR init + 私有Boot1(SPL) │   加载到       │  uboot+ATF+OP-TEE │
└──────────┘              └─────────────────────────────┘  0x00a00000    └────────┬─────────┘
                          ↑ 借来的"TPL+SPL"                              boot_android/distro
                          （我方 binman idbloader 被拒）                    ▼
                                                                      Linux 内核
```

- **loader 与 uboot 是两级，不是一体的**：换 loader 不用重编 uboot，反之亦然——两者只通过"0x40 扇区 / 0x4000 扇区"两个存储位置约定耦合。
- **loader 决定 uboot 的生死**（v6 轮实证的三重闸门全部发生在 loader 的 Boot1 段）：
  1. FIT config 必须带 `compatible = "sunniwell,z96a-rk3568-laptop-v2","rockchip,rk3568"`（evb 的被拒）；
  2. 紧密打包（binman 的 0x800 对齐布局被拒，`mkimage -E -p 0x1000` 可过）；
  3. uboot 段必须落在 vendor 世界标准地址 **0x00a00000**（0x00800000 从未成功）。
- Boot1 二进制里 strings 找不到 "uboot/FIT/trust" 字样（代码压缩/查表方式实现），上述行为结论来自 v2–v6 轮实验，不是静态分析。

## 2. 容器格式：LDR / BOOT / RKNS 三种

| 魔数 | 含义 | 出现于 | 说明 |
|---|---|---|---|
| `LDR `（0x20444C4C） | boot_merger 产的标准 MiniLoader 容器 | 本目录 24 个 + 根目录 universal | 头部含构建时间戳与分区表（`0x39` 标签的段描述 + UTF-16 "UsbHead" 段名） |
| `BOOT`（0x424F4F54） | 同族容器的另一 image type | All4 / All5（2020-11 老件） | 结构与 LDR 完全同构（66 00 01 01 版本串 + 时间戳 + 段表） |
| `RKNS`（0x524B4E53） | 新格式容器 | **本机原厂 eMMC loader** + 新版 binman | 我方被拒 idbloader 也是此魔数——格式被接受，内容/字段不过关 |

**LDR/BOOT 头部字段解读**（以 universal 为例，全族通用）：

```
+0x00  4B  魔数 "LDR "
+0x04  u16 版本 0x0066
+0x06  u16 子类型 0x0101
+0x0c  u16 标志
+0x0e  u16 年份(BCD进位自然数, 如 0x07e5=2021)
+0x10  …  月/日/时/分/秒 各 1B     ← 容器构建时间（可精确到秒）
+0x15  4B  ASCII 序列号 "8653"     ← 出厂产线批次号
+0x1c…     段表：0x39 标签 + 段号 + 扇区数（DDR 固件段≈216 扇区、Boot1 段、UsbHead 段…）
```

例：universal = 2021-09-24 10:14:40 构建；MiniLoaderAll14 = 2024-08-01 15:50:55 构建。

## 3. 全量清单（按容器构建时间排序）

| 文件 | 格式 | 容器构建 | DDR 训练固件 | Boot1 编译 | 大小 |
|---|---|---|---|---|---|
| MiniLoaderAll4.bin | BOOT | 2020-11-09 | （老格式串未匹配） | Nov 08 2020 | 225K |
| MiniLoaderAll5.bin | BOOT | 2020-11-11 | （同上） | Nov 08 2020 | 264K |
| MiniLoaderAll16.bin | LDR | 2020-12-02 | （老格式串未匹配） | Dec 02 2020 | 315K |
| rk356x_spl_loader_v1.03.106.bin | LDR | 2021-01-08 | V1.03 20201224 | Dec 03 2020 | 405K |
| ddr1056/1333/1560-rk356x_spl_loader_v1.04.107.bin ×3 | LDR | 2021-01-30 | V1.04 20210120 | Jan 07 2021 | 418K |
| MiniLoaderAl17l.bin | LDR | 2021-04-23 | V1.06 20210326 | Apr 09 2021 | 440K |
| MiniLoaderAll3.bin | LDR | 2021-05-11 | V1.06 20210326 | Apr 16 2021 | 440K |
| MiniLoaderAlltb.bin | LDR | 2021-06-16 | V1.08 20210520 | Jun 01 2021 | 444K |
| MiniLoaderAll15.bin | LDR | 2022-01-18 | V1.09 20210630 | Oct 16 2021 | 278K |
| MiniLoaderAll18.bin | LDR | 2022-04-02 | V1.09 20210630 | Oct 16 2021 | 455K |
| MiniLoaderAll7.bin | LDR | 2022-04-20 | V1.13 20220218 | Dec 09 2021 | 465K |
| MiniLoaderAll9.bin | LDR | 2022-06-02 | V1.13 20220218 | Mar 05 2021 | 461K |
| MiniLoaderAll10.bin | LDR | 2022-11-22 | V1.15 ec2fae0c96 | Nov 02 2022 | 469K |
| MiniLoaderAll优1.bin / Alb13l.bin | LDR | 2023-06 | V1.16 6f71c736ce | Nov 02 2022 | 461K |
| **MiniLoaderAll8.bin / Al12l.bin / 优.bin** | LDR | 2023-07→2025-11 | **V1.18 f366f69a7d 23/07/17（与原厂同版！）** | Apr 14 2023 | 457K |
| MiniLoaderAll6/11/2/13/6.1/14/19/.1.bin | LDR | 2023-10→2026-07 | 新格式串（v1.19~v1.22，如 All14="DDR f8ac117e9c typ 24/06/21, fwver v1.22"） | Apr 14 2023 | 470–481K |

- **三胞胎（ddr1056/1333/1560 × v1.04.107）**：整文件仅 149 字节差异——同一 Boot1，只改 DDR 频率参数（1056/1333/1560MHz 三档时序）。文件名里的"ddrXXXX"即强制频率档。
- **容器构建时间 ≠ 固件年代**：优.bin 容器 2025-11 打包却内嵌 2023-07 的 V1.18 DDR 固件；All19/.1 是 2026-07 的重打包——这批目录是别人（刷机工具包）反复重打包的弹药库，同一固件版本可能出现在多个容器里。
- rkbin 仓库最新 rk356x ddrbin 的内部固件是 **2021-05（kwin.chen 5c7dbc4d49）**——比本目录一半的文件都老。

## 4. 与本机原厂的比对（关键发现）

从 32M 引导头 dump（`cankao/head32m/`）0x40 扇区提取出**原厂自己的 loader**（已固化保存为 `cankao/head32m/factory-loader-rkns.bin`，294.6KB / 589 扇区，md5 f61231b10795cbf599e7586048d03126）：

| 维度 | 原厂 loader | 根目录 universal | 我方被拒 idbloader |
|---|---|---|---|
| 容器格式 | **RKNS**（新格式） | LDR（2021-09-24 构建） | RKNS（binman 产） |
| DDR 固件 | **V1.18 f366f69a7d typ 2023-07-17** | V1.10 20210810（2021-08） | rkbin 2021-05 老固件 |
| Boot1 内嵌日期 | Dec 03 2021 | （V1.10 同代） | 主线 SPL（非 Boot1） |
| 大小 | 294.6KB | 444.4KB | ~500KB |

三个推论：

1. **原厂走的是 RKNS 新格式，我方 idbloader 格式同族仍被拒** → 拒收原因不在魔数，而在字段/固件内容层（rkbin 2021-05 老 DDR 固件 vs 原厂 2023-07；或 binman 头部字段差异——头部 0x90 后的摘要区 67 字节不同）；
2. **目录里与原厂 DDR 固件同版本的是 优/8/Al12l 三件**（V1.18 f366f69a7d，连源码 git 短哈希都一致）——但与原厂 RKNS 做块级比对零重合（打包方式/编译选项不同），**没有任何一个文件就是原厂 loader 本尊**；
3. **已验证可用的第一级有两个**：universal LDR（v2–v9 轮实证，SPL 闸门行为已知）和原厂 RKNS（终极卡轮实证可从 SD 启动——"原厂头 32MB 原样"卡走通了 SSKR 写入）。

## 5. 战术价值：什么时候动用这批文件

当前引导实验的固定搭配是 `loader@0x40 + FIT@0x4000`，可组合矩阵：

| 场景 | 动作 |
|---|---|
| 现状（universal LDR + 我方 z96a FIT）不通、怀疑 DDR 训练不稳 | 换 **MiniLoaderAll8/优/Al12l**（DDR V1.18 与原厂同代，对新批次 DDR 颗粒兼容性最好）写 0x40 |
| 怀疑 universal 的 SPL 闸门太挑 | 换 **原厂 RKNS loader**（`cankao/head32m/factory-loader-rkns.bin`）写 0x40——原厂 Boot1 对本机必然放行（需重验其对 z96a compatible 的要求，预期同族同闸门） |
| 老 2020-2021 件（v1.03~v1.08） | 仅作年代对照；DDR 固件太老，兼容新颗粒差，不主动用 |
| BOOT 格式两件 | 同族异类，无额外价值，存档即可 |
| 想让主线 idbloader 复活 | 难点=搞到 V1.18 时代的**独立 ddrbin**（rkbin 没有；LDR 段内固件是打包态，无法直接喂给 `ROCKCHIP_TPL`）——性价比低于直接借 MiniLoader |

注意：无论换哪个 loader，**uboot FIT 侧的三重闸门（z96a compatible / 紧密打包 / 0x00a00000）预计都要重新满足**——这是 Boot1 家族（vendor 2017.09 血统）的共同行为，v6 轮已在 universal 上实测过。

## 6. 复现命令

```bash
cd /opt/sda6/tyc4a/cankao/loader
# 头部时间戳：偏移 0x0e=u16 年份，随后月/日/时/分/秒、ASCII "8653"
xxd -l 64 MiniLoaderAll优.bin
# DDR 固件版本串（新老两种格式）
strings -n 6 MiniLoaderAll8.bin | grep -a 'DDR'
# 原厂 loader 提取（从 32M dump 的 0x40 扇区起，到 0x4000 扇区 FIT 之前）
python3 -c "
d=open('../head32m/tyc4a_bootloader_head32M.bin','rb').read()
r=d[0x8000:0x800000]; n=len(r)
while r[n-1]==0: n-=1
open('/tmp/fac.bin','wb').write(r[:(n+511)//512*512])"
```
