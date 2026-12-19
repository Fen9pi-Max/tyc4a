# reports：带日期的排障记录

这里的每一份都是当时的现场记录，正文保持原貌。它们写于不同的时间，里面提到的仓库名、
路径和设备地址对应当时的环境，和本仓库目录的对应关系见 [`CURATION.md`](../docs/CURATION.md)。
这些报告里的结论后来有没有被推翻，以 [`docs/STATUS.md`](../docs/STATUS.md) 为准。

| 目录 | 日期 | 内容 |
| --- | --- | --- |
| [`loader-analysis-20261018/`](loader-analysis-20261018/README.md) | 2026-10-18 | 收集到的 24 个 MiniLoader 变体的分析：它们是什么、和原厂 loader 的差别、BootROM 为什么拒掉自研的 loader |
| [`emmc-fix-20261020/`](emmc-fix-20261020/EMMC-FIX.md) | 2026-10-20 | eMMC 在 Linux 里不枚举的三层根因（dtsi 没有引脚组、SFC 抢脚、GPIO bank 换算错）和 v13 到 v17 的修复过程 |
| [`dts-audit-20261020/`](dts-audit-20261020/DTS-AUDIT.md) | 2026-10-20 | 自编设备树对照原厂 dump 的逐项审计，以及当天的全硬件终审 |
| [`tasks-20261020/`](tasks-20261020/TASKS.md) | 2026-10-20 | 那个阶段的收尾任务清单，按轮次记了每轮让哪个外设点亮 |
| [`dwc3-crash-20261027/`](dwc3-crash-20261027/DWC3-CRASH-FIX.md) | 2026-10-27 | 整机偶发崩溃：[故障报告](dwc3-crash-20261027/fault-report.md)（触发条件、现场丢失的原因）和修复复盘（三个根因、真机验证、四条弯路） |
| [`kvm-msd-20261027/`](kvm-msd-20261027/README.md) | 2026-10-27 | 虚拟 U 盘与被控机 U-Boot 之间 USB 枚举死结的排障，含 gadget 侧的源码级发现 |
| [`ch9329-hid-20261029/`](ch9329-hid-20261029/README.md) | 2026-10-29 | CH9329 串口转键鼠线的故障复盘。配套的测试脚本在 [`scripts/ch9329-hid/`](../scripts/ch9329-hid/) |
| [`device-snapshot-5.10-20261128/`](device-snapshot-5.10-20261128/) | 2026-11-28 | 从运行 5.10 系统的设备上取的快照：内核版本、启动分区、启动菜单、存储、运行中的设备树（dtb 和反编译的 dts）。不是一份报告，是做 6.18 移植时的对照物 |
