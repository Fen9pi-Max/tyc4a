# 设备树覆盖：不启动第二次，把解码器的三个节点加进正在跑的系统

2026-12-29 23:40 起笔；**2026-12-30 00:35 更新：上机做了一半——试启动成了，长期做法（开机服务）让设备起不来，正在处理，见最上面一节。**

## ⚠ 2026-12-30 00:20：装了开机服务之后，设备 ping 通、SSH 不通

- 00:19 `vdec-trial.sh --install`：`/lib/modules/7.3.7-tyc4a/extra/dt-apply.ko`、`/lib/firmware/tyc4a/rk356x-vdec.dtbo`、
  原来的 `rockchip-vdec.ko` 换成新的（旧的在 `/root/tyc4a-before-vdec-20261230-0019/`）、开机服务 `tyc4a-vdec.service`。
- 00:20:03 `systemctl reboot`。约 25 秒后设备重新应答 ping，之后 **12 分钟以上 22 端口不开**（nmap 没有任何开放端口）。
  00:26 的设备还能 ping 通，串口线上没有这次启动的任何字节（线没接），内屏没看。
- **原因不知道。** 按纪律先怀疑我刚做的改动（这个服务）。猜测（没有证据）：开机时加覆盖和别的启动活动撞上，
  内核卡在设备树的那把锁上，1 号进程跟着卡住，后面的服务都起不来。运行中加覆盖两次都没事，开机时是第一次。
- 这台机器现在没有救援卡（[`../sd-card-boot-20261229/`](../sd-card-boot-20261229/README.md)），
  引导程序的控制台也够不着。能进屋的路：串口线接回 SD 焊盘（内核的消息会出来，不受用户空间影响），或者 Maskrom。
- `vdec-trial.sh --install` 已经改成直接拒绝，查清之前不要用。`--remove` 还能用。

## 试启动做成的部分（2026-12-29 23:43 – 2026-12-30 00:10）

证据：[`evidence-build-host.txt`](evidence-build-host.txt)，
输入是设备正在跑的那棵设备树 [`board-running-20261229-2232.dtb`](board-running-20261229-2232.dtb)
（12-29 22:32 从 `/sys/firmware/fdt` 取的，sha256 `7a6e629f…`）。

## 为什么要换这条路

H.265 硬解要靠补丁 `0007`–`0011`，它们只改三个设备树节点和一个模块文件（`rockchip-vdec.ko`），内核 Image 是同一个文件。
问题是怎么让设备带上这三个节点：

- 从 TF 卡启动：**不成立**。eMMC 上的 U-Boot 读不到只放内核文件的卡，[`../sd-card-boot-20261229/`](../sd-card-boot-20261229/README.md)。
- kexec：**三次都没做成**，复位后板子还不启动，[`../kexec-trial-20261228/`](../kexec-trial-20261228/README.md)。
- 改 eMMC 上的默认启动项：现在没有救援卡，内核起不来只能拆机进 Maskrom。

第四条路：**既然内核不变，就不用再启动一次**——系统运行的时候，把三个节点作为设备树覆盖加进正在跑的那棵树，
再从文件加载新的解码器模块。内核配置里有 `CONFIG_OF_OVERLAY=y`、`CONFIG_OF_DYNAMIC=y`，但没有 `CONFIG_OF_CONFIGFS`
（configfs 那种“往目录里 cat 一个文件就加上”的接口），所以配了一个很小的辅助模块。

**不动什么**：引导区、启动分区、`/lib/modules`、任何系统配置。文件只在 `/root/tyc4a-vdec-trial/`，覆盖在内存里。
**怎么回来**：`vdec-trial.sh --takeback`，或者重启。

## 做了什么

| 文件 | 作用 |
| --- | --- |
| `kernel-7.3/dts/rk356x-vdec-overlay.dts` | `sram@fdcc0000`、`video-codec@fdf80100`、`iommu@fdf80800` 三个节点，和补丁 0010、0011 逐字一致；引用 `cru`、`power` 两个符号 |
| `kernel-7.3/deploy/dt-apply/dt-apply.c` | `insmod dt-apply.ko dtbo=<文件>` 读文件、调 `of_overlay_fdt_apply()`；`rmmod` 时撤掉 |
| `kernel-7.3/scripts/make-vdec-overlay.sh` | 编译 + 核对，产物在 `kernel-7.3/out/vdec-overlay/` |
| `kernel-7.3/scripts/check-dtbo.py`、`dtlib.py` | 核对逻辑 |
| `kernel-7.3/scripts/smoke-test-dt-apply.sh` | QEMU 里试辅助模块 |
| `kernel-7.3/deploy/vdec-trial.sh` | 打包、上机（检查 / 加 / 量 / 撤） |

## 构建机上验证到的

| 检查 | 结果 |
| --- | --- |
| 设备那棵树有没有覆盖要的符号 | 有：`cru = "/clock-controller@fdd20000"`，`power = "/power-management@fdd90000/power-controller"`；三个节点原来都不在 |
| 覆盖编译 | 和内核编自己的设备树同一套参数（cpp + `dtc -@`），2711 字节；`__fixups__` 里正好是 `cru`、`power` |
| 并到设备那棵树的副本上（`fdtoverlay`，内核里也是这份 libfdt） | 并得上。其余顶层节点一字不变；三个节点和内核构建产物（`build/.../rk3566-tyc4a-ser.dtb`）的一样——按引用**指向的节点**比，不比 phandle 的编号和属性的顺序；新增的符号正好是 `vdec`、`vdec_mmu`、`vdec_sram` |
| `dt-validate`（并以后的树） | 告警和设备那棵树相同：21 行，都是已知的（LED 的 trigger、内存节点） |
| **核对能不能失败**（对照） | 故意把一处时钟频率 400 MHz 改成 300 MHz → 核对报 `differs … video-codec@fdf80100`；故意把 `&cru` 改成不存在的符号 → 合并失败 `FDT_ERR_NOTFOUND`。两个都抓住了 |
| `dt-apply.ko` | 对着 `build/` 编，vermagic `7.3.7-tyc4a SMP preempt mod_unload aarch64` |
| QEMU 冒烟（`out/7.3.7-tyc4a/Image`，和设备上的是同一个文件，sha256 `60fb92c6…`） | 通过：加得上；节点出现在 `/proc/device-tree`，平台设备出现，modalias 对；`rmmod` 后都没了。引用不存在的符号 → `insmod` 失败（`-EINVAL`），不留东西；不带 `dtbo=` 参数 → 失败 |
| 打包 | `trial.tar.gz` 55,704 字节：脚本、`decrate.py`、覆盖、辅助模块、新的 `rockchip-vdec.ko`（sha256 `d36da7bb…`，别名里有 `rockchip,rk3568-vdec`）、设备树的 sha256 |

顺手修的一个坑：`out/` 下多了一个目录之后，`smoke-test.sh` 里找 `out/<版本>` 的那一句因为 `pipefail` 直接退出。
`graft-dtb.py` 的读设备树代码挪到了 `dtlib.py`，挪之前挪之后生成的 `trial.dtb` 逐字节相同（`7416b992…`）。

## 没有做、没有验证的

- **上机。** `vdec-trial.sh` 在设备上一步都没跑过（构建机上试过：它会因为内核版本不对而拒绝，这是对的）。
  原因很平常：这一轮我这边没有设备的登录密码了（不写进任何文件，上一个上下文里有过），设备上也没授权构建机的 SSH 密钥。
- 内核里的 `of_overlay_fdt_apply()` 和 libfdt 的合并不完全是一回事（内核自己解析符号），所以“并得上”是构建机上的证据，
  真正加得上要上了机才知道。加不上的结果就是 `insmod` 失败，不留东西。
- **解码器驱动 probe 的时候会不会出事，不知道。** 已知的上游问题还在：解码出错可能以 IOMMU 页错误和 oops 收场
  （见 `kernel-7.3/README.md`）。最坏的情况是内核卡死，要人断电；断电重启之后一切如常，这次的改动一样都不留。
- 这只是“试”。要让每次开机都带着，还得定一个长期的做法（开机服务加载覆盖和模块，或者把新设备树装到启动分区——
  后者要一条验证过的退路），要用户定。

## 上机的步骤（等有了登录凭据）

```sh
# 构建机上
TYC4A_PW=… /root/tyc4a/.opensrc-tools/dev.sh 'cat /sys/firmware/fdt' > /tmp/board-now.dtb   # 现在这次启动的树
sha256sum /tmp/board-now.dtb          # 应该是 7a6e629f…；不是的话先用它重跑一遍 make-vdec-overlay.sh
kernel-7.3/scripts/make-vdec-overlay.sh /tmp/board-now.dtb && kernel-7.3/deploy/vdec-trial.sh --pack /tmp/board-now.dtb
TYC4A_PW=… /root/tyc4a/.opensrc-tools/dev-put.sh kernel-7.3/out/vdec-overlay/trial.tar.gz
TYC4A_PW=… /root/tyc4a/.opensrc-tools/dev.sh 'mkdir -p /root/tyc4a-vdec-trial && tar -xzf /root/trial.tar.gz -C /root/tyc4a-vdec-trial && /root/tyc4a-vdec-trial/vdec-trial.sh --check'
# 然后 --apply、--measure；量完 --takeback
```
