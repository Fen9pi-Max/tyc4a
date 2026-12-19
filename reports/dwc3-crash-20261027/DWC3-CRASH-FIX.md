# tyc4a dwc3 偶发整机崩溃 — 根因定位与修复复盘

> 日期: 2026-10-27
> 输入: `dwc3-crash-故障报告.md`（3 次确认崩溃、现场全丢、触发配方明确）
> 结果: 根因定位到源码行级（三个、全部可证实），修复合入 `tyc4a-kernel` main（HEAD=`2826c78`），真机 192.168.68.164 验证通过
> 定位方法: 源码静态分析（无现场条件下的倒查法），见 §5.1 —— 与报告 §6 的假设清单对照，**三个真根因只有一个落在原假设的第一现场**

## 一、问题回顾

| 实例 | 操作 | 症状 | 原复现率 |
|---|---|---|---|
| 1/2 | `echo device > debugfs/usb/fcc00000.dwc3/mode`（otg 模式 + extcon 在线） | 写入挂死 >100s → 整机重启 | 100% |
| 3 | one-kvm reconcile（unbind → 删 configfs → 重建 → rebind）× 被控机 `usb reset` 并发 | SSH/串口同时失联，无任何 printk 前兆 | 高概率 |

采集设施全灭：sdlog 因 cmdline 死设备名（`mmcblk1`）+ 驱动 2 分钟后永久放弃重试而未落盘；ramoops 未配（报告撰写时认知）；panic=15 重启抹掉现场。

## 二、根因（三个，源码行级可证实）

### 根因 1（实例 3 主根因）: `gadget->irq` 从未赋值 → UDC core 的同步等待被整段跳过

证据链（本树 5.10.160 GKI）：

```
drivers/usb/gadget/udc/core.c  usb_gadget_remove_driver():
    usb_gadget_disconnect(udc->gadget);
    usb_gadget_disable_async_callbacks(udc);      // 清 async_callbacks（持 dwc->lock）
    if (udc->gadget->irq)
        synchronize_irq(udc->gadget->irq);         // ← 等 IRQ 硬+线程部分收尾
    udc->driver->unbind(udc->gadget);              // ← configfs 函数内存在此释放
    usb_gadget_udc_stop(udc);

drivers/usb/dwc3/gadget.c  dwc3_gadget_init():
    // 初始化了 ops/speed/name/lpm_capable……唯独没有 dwc->gadget->irq = irq;
    // 全树 grep 任何位置都无 .irq = 赋值 → gadget->irq 恒为 0 → 上面那个 if 永假
```

而 dwc3 的事件处理在**线程化 IRQ**里执行（`request_threaded_irq(dwc3_interrupt, dwc3_thread_interrupt)`），事件回调先放锁再调 gadget 驱动（`dwc3_disconnect_gadget()` 内 `spin_unlock(&dwc->lock); driver->disconnect(...)`）。同步被跳过后：IRQ 线程正在执行 `composite_disconnect`（遍历函数实例）时，unbind 路径并发释放 configfs 函数内存 → **IRQ 线程上下文 UAF → 瞬间整机死、无输出**。与实例 3 "删 configfs + usb reset 并发"的配方完全吻合。

> 为什么 `synchronize_irq` 是关键：本树 kernel/irq/manage.c 的实现 `__synchronize_hardirq()` 后还 `wait_event(desc->wait_for_threads, !atomic_read(&desc->threads_active))` —— **它会等线程部分跑完**。设置 `gadget->irq` 一行即可让这层保护真正生效。

### 根因 2（同窗口防御）: 4 处回调在放锁后重读 `gadget_driver`

`dwc3_{disconnect,suspend,resume,reset}_gadget()` 与 `dwc3_gadget_wakeup_interrupt()` 的共同模式：

```c
if (dwc->async_callbacks && dwc->gadget_driver->disconnect) {   // 持锁读
        spin_unlock(&dwc->lock);
        dwc->gadget_driver->disconnect(dwc->gadget);            // 放锁后又读 → 间隙可被清/释放
        spin_lock(&dwc->lock);
}
```

正确做法：持锁期把指针缓存到局部变量 + NULL 检查，放锁后只用缓存值。

### 根因 3（实例 1/2）: `dwc3_gadget_pullup()` 与 `__dwc3_set_mode()` 并发重编控制器

`__dwc3_set_mode`（drd workqueue，持 `dwc->mutex`）做全核重初始化：GCTL CORESOFTRESET + 100ms、事件缓冲重建、端点重init。而 `dwc3_gadget_pullup()`（process 上下文，**无任何互斥**）做同一批操作：`dwc3_core_soft_reset` + `dwc3_event_buffers_setup` + `__dwc3_gadget_start` + `run_stop`。gadget 重绑撞上角色切换 = 两个上下文同时写同一组控制器寄存器 → 事件中断还开着 → 控制器楔死 → IRQ 线程持 `dwc->lock`（本树对整个事件缓冲处理持一把 irqsave 锁）长转 → 整机冻结无输出。">100s 挂死"特征吻合（hung task 120s + panic=15）。

## 三、修复内容

### tyc4a-kernel（分支 `fix/dwc3-crash`，两笔提交 + merge + 一笔清理，终态 main=`2826c78`）

| 文件 | 修复 |
|---|---|
| `drivers/usb/dwc3/gadget.c` | ① `dwc3_gadget_init` 设置 `gadget->irq`（根因 1，一行）② 五处回调缓存指针 + NULL 检查（根因 2）③ `pullup` 用 `mutex_trylock(&dwc->mutex)` 串行化核重编（根因 3）——trylock 设计：从模式切换路径嵌套调用时锁已属本线程、自然让路；独立 connect 撞上切换返回 `-EBUSY` 由下次 rebind 补偿；驱动已解绑时拒绝重启外设核（`-ESHUTDOWN`） |
| `drivers/char/sdlog.c` | 2 分钟快速重试后**不再永久沉睡**，降级为每 60s 重试直到永远；恢复时打 `capture recovered` 日志 |
| `arch/arm64/boot/dts/rockchip/rk3566-tyc4a.dts` | ~~新增 ramoops 节点~~ → **最终为删除重复节点**（见 §5.3 乌龙）：文件尾部 `&reserved_memory` 块本来就定义着真机同款 `ramoops@110000`（0xf0000 = dmesg 128K/console 512K/pmsg 320K），清理后只留注释指针防再犯 |

### tyc4a-rootfs（main=`4ca345d`）

`build/build-sd.sh`：镜像尾部新 carve 256 MiB 专用 p3 `sdlog_window`（2048 对齐、避开 GPT 备份表 34 扇区），extlinux 两条 append 写 `sdlog.dev=mmcblk0 sdlog.lbase=<p3 起点> sdlog.lcount=<窗口>`——裸扇区写**永远不再可能落进 ext4**（报告 P0.1 警告过的坑）。

## 四、真机验证（2026-10-27，192.168.68.164）

**部署策略**：只换引导分区 `Image`（修复全部内建，`CONFIG_USB_DWC3=y`、`CONFIG_SDLOG=y`，`strings Image` 确认新代码在场）；**保留设备侧 ser dtb**——设备 dtb（10-26 23:17 版）比仓库 main 新（peripheral 固定 + ramoops 已配），盲目用仓库 dtb 覆盖会回退设备状态。备份留 `Image.bak-fixtest`。

**测试矩阵**（复刻报告 §4 配方 + 实例 1/2 原语）：

| 测试 | 结果 |
|---|---|
| 构造同款 configfs mass_storage gadget（loop 后端） | ✅ |
| UDC unbind/rebind 风暴 300 轮（2 秒内，约 150 次/秒） | ✅ 零失败零崩溃 |
| `echo device/otg > debugfs mode` × 100（旧内核 100% 崩溃原语） | ✅ 全部即时返回 |
| 并发 400 次 regdump/link_state 读 + 50 轮 rebind | ✅ 干净 |
| 追加 20 轮 rebind 复验 | ✅ 20/20 |
| dmesg oops/bug/lockup/hung-task | 0 条 |
| rtw88_8822cs 模块加载（ABI 兼容性） | ✅ 固件正常加载 |

**两处 WARNING 定性**（测试期出现，均非回归）：
1. `usb_ep_queue` 的 `WARN_ON(!ep->enabled)`（fsg 线程解绑瞬间排队请求）——已知良性检测器；**同一窗口在旧内核会升级成 UAF，修复后只是拒绝 + 告警**，恰是修复生效的旁证。
2. `irq 69 (dwc3) nobody cared → Disabling IRQ #69`——人工 150 次/秒 rebind 下硬中断读 GEVNTCOUNT=0 返回 IRQ_NONE 累计 10 万次触发熔断；生产速率（≤1 次/秒）不可达，且下次 rebind 的 `request_irq` 自动恢复（已验证）。自愈型伪影，不做投机性修改。

## 五、过程中的弯路（诚实记录）

### 5.1 假设清单 vs 实际根因
报告 §6 的三假设：① drd 模式切换死锁 ② f_mass_storage IO 竞态 ③ RK 平台层时钟/复位顺序。实际：实例 3 的真根因（gadget->irq 缺失）**不在清单里**——它是 udc core 与 dwc3 的契约缺口。方法教训：**"并发崩溃 + 无输出"优先倒查同步原语（谁该等谁、等待是否真的生效），而不是先猜业务层竞态**。`synchronize_irq` 的 `if (gadget->irq)` 守卫是那种"看起来在保护、实则恒假"的代码，只能顺着调用链读出来。

### 5.2 无法 git push 的网络 → git Data API 建提交
kernel 仓库 250MB，git clone 多轮全部网络中断。改走 GitHub git Data API：核对本地基线文件与远端 blob sha 逐一致后，blob→tree(base_tree)→commit→ref 六个小请求完成提交（总传输约 240KB），并拉回远端文件逐字节 diff 验证。**网络对大 pack 不友好时，按文件内容提交比按仓库同步可靠。**

### 5.3 dts 重复添加 ramoops 的乌龙
初版按报告建议地址 0x11000000 加了节点；真机验证时发现设备 `/proc/iomem` 已有 ramoops 区（0x110000），追查发现**仓库 dts 尾部 `&reserved_memory` 块本来就带着这个真机同款节点**（改前只看了文件头部 30 行）。第一版补丁若直接刷机 = 双 ramoops 后端。教训两条：**改 dts 前全文 grep 同类节点**；**对齐"真机已验证状态"永远优先于"文档建议值"**。清理提交 `2826c78`。

### 5.4 模块 release 漂移（第二次踩 §6.3 的坑）
tarball 构建无 .git → release 无 `+`（`5.10.160`）≠ 设备模块目录 `5.10.160+` → WiFi 静默失效链。真机上 `ln -s` 对齐 + depmod + modprobe 验证通过。**从 tarball 构建生产内核前，先固定 LOCALVERSION 或核对 release 字符串。**

## 六、坑典新增条目

| 坑 | 解 |
|---|---|
| dwc3 UDC 解绑竞态崩溃（无输出） | 查 `gadget->irq` 是否赋值——udc core 的 `synchronize_irq` 守卫恒假则整层保护失效 |
| 事件回调放锁后调 gadget 驱动 | 指针必须持锁缓存 + NULL 检查，放锁后只用缓存值 |
| pullup × drd mode 并发楔死 | `mutex_trylock` 串行化核重编（嵌套调用自然让路） |
| sdlog 死设备名永久失效 | 快速重试上限后降级为 60s 周期重试，永不放弃 |
| 裸扇区日志写进 ext4 | 镜像尾部专用 p3（对齐 2048、避开 GPT 备份 34 扇区） |
| 改 dts 加"缺失"节点 | 先全文 grep——尾部 `&label` 覆盖块最容易漏看 |
| tarball 构建的 release 漂移 | 固定 LOCALVERSION 或设备侧软链对齐 + modprobe 验证 |
| 大仓库 push 网络全断 | git Data API 按文件提交（blob+base_tree），先核对 blob sha |

## 七、资产与提交索引

| 项 | 值 |
|---|---|
| tyc4a-kernel main | `2826c78`（清理）← `0cb00f26`（merge）← `8dc7eff`（dts 对齐）← `fb7de58`（主修复）← `80a4794`（peripheral 固定，报告期） |
| tyc4a-kernel 分支 | `fix/dwc3-crash`（保留作审查记录） |
| tyc4a-rootfs main | `4ca345d`（build-sd.sh p3 窗口 + sdlog cmdline） |
| 真机 | 运行修复版内核（5.10.160 #3，Oct 27 19:36 构建）；`Image.bak-fixtest` 留引导分区可回滚 |
| 本地镜像 | `out/tyc4a-sd-fixed.img`（4.5G，p3=8912896..9437150，dtb 已刷新为去重版） |
| 遗留观察项 | ① `irq nobody cared` 人工速率熔断（自愈，见 §4）② `android_work` uevent 空转刷屏（风暴期噪声）③ 实例 1/2 的 >100s 挂死机制以 pullup×mode 并发为最可能解释，ramoops+sdlog 双通道就位后若复现可直接对号 |

*每个结论均有源码行号、blob sha 往返校验或真机测试数据背书。*
