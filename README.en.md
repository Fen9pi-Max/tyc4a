# TYC4A (China Telecom cloud laptop, RK3566) Linux port

[中文版本](README.md)

This repository holds the Linux board-level port of the TYC4A cloud laptop: the board device trees
and code for two kernels, the Rockchip 5.10.160 BSP and Linux 6.18; the board files for U-Boot;
the root filesystem customisation layer; and the troubleshooting records. Hardware facts are taken
from the dtb in the device's own Android firmware and are kept separately for each kernel.

- How to use this repository: [docs/USAGE.md](docs/USAGE.md) (Chinese)
- Where things stand: [docs/STATUS.md](docs/STATUS.md) (Chinese)
- The full troubleshooting history: [docs/PORTING-HISTORY.md](docs/PORTING-HISTORY.md) (Chinese)
- How this repository was put together: [docs/CURATION.md](docs/CURATION.md) (Chinese)

The documents beyond this overview are written in Chinese.

## Directories

| Directory | Contents |
| --- | --- |
| `dts-5.10-bsp/` | Board device trees for the Rockchip 5.10.160 BSP kernel. This is the set the device runs |
| `dts-6.18-linux/` | Board device trees for Linux 6.18, four variants |
| `kernel-5.10/` | Board code inside the 5.10 kernel: the `sdlog` driver, the dwc3 fix, the kernel configuration |
| `kernel-6.18/` | The complete 6.18 port: the baseline patch, 11 port patches, configuration, build and deploy scripts, the diagnostic initramfs |
| `u-boot/` | The board port on FriendlyElec v2017.09: two device trees, two defconfigs, the `ublog` command, FIT skeletons |
| `armbian/` | Root filesystem customisation layer, self-diagnosing initramfs, image assembly scripts |
| `desktop/` | Sources of the XFCE desktop package |
| `vpu/` | GStreamer plugin for RKVDEC hardware video decoding (5.10 only) |
| `scripts/ch9329-hid/` | Test scripts for the CH9329 serial-to-HID cable |
| `docs/` | Usage guide, current status, porting history, flashing guide, U-Boot design document |
| `reports/` | Dated troubleshooting records and snapshots taken from the device |

## Board hardware

| Item | Configuration |
| --- | --- |
| Model | TYC4A, China Telecom cloud laptop, made by Sunniwell |
| SoC | Rockchip RK3566, quad Cortex-A55, Mali-G52 |
| Memory | 4 GB DDR3L |
| Storage | 29.1 GB eMMC (AK411G), HS200 |
| Display | 14 inch 1920×1080 eDP |
| Wireless | Realtek RTL8822CS, 802.11ac plus Bluetooth 4.2 (SDIO plus UART) |
| PMIC | RK809, including the audio codec |
| Charging | SouthChip SC8886 (a TI BQ25700 compatible part) with a CW2015 fuel gauge |
| Type-C | Hynetek HUSB311 (pin-compatible with the Richtek RT1711H); charging, OTG and USB mass storage gadget on one port |
| Also | HDMI output, one USB 2.0 and one USB 3.0 host port, a 720P UVC camera, USB keyboard and touchpad, lid hall sensor, tri-colour charge LED |
| Not present | Ethernet port, a debug UART on a header |

A debug console can be brought out on the SD card slot pads (the M1 pin group of UART2) at the cost
of the SD card slot.

## Current state

| Kernel | State |
| --- | --- |
| 5.10.160 BSP | In daily use. Nearly every peripheral passed the full hardware review of 2026-10-20, and this is what the device runs |
| Linux 6.18 | Port complete, offline checks pass. **The first boot on the device on 2026-12-01 failed and the cause is not known** |

Per-item status, the evidence behind it and the next steps are in [docs/STATUS.md](docs/STATUS.md).

## Boot chain and storage layout

```text
BootROM → sector 0x40    MiniLoader (the vendor's binary, DRAM init)
        → sector 0x4000  FIT (U-Boot + ATF)
        → 16 MiB onward  GPT
                           p1  FAT32 "TYC4ABOOT"  extlinux menu, kernel, device tree
                           p2  ext4  "armbian_root"
                           p3  optional: raw sector window without a file system, for sdlog
```

The BootROM only accepts a MiniLoader with the universal header and rejects a self-built idbloader;
the U-Boot inside the FIT is built from source. These binaries are not distributed with the repository.
Where they come from and how to extract them is in [`u-boot/BOOT-ASSETS.md`](u-boot/BOOT-ASSETS.md) (Chinese).

## Getting started

- To use the machine: flash the 5.10 system, see [docs/flash-guide.md](docs/flash-guide.md) (Chinese).
  Images are not distributed; assemble one or read it from a device that is already set up.
- To continue the port: read [docs/STATUS.md](docs/STATUS.md) first, then prepare a rescue card as
  described in [`kernel-6.18/README.md`](kernel-6.18/README.md). The 6.18 kernel does not boot at the
  moment; do not install it on a device without a rescue card at hand.

## Not in this repository

The full kernel and U-Boot source trees, build output, base images, vendor binaries and a few
operations documents with internal information. The complete list and the reasons are in
[docs/CURATION.md](docs/CURATION.md).

The 6.18 kernel source tree can be rebuilt exactly from the kernel.org tarball with
`kernel-6.18/scripts/prepare-tree.sh`. The 5.10 tree cannot: it has no git history, so a number of
early changes cannot be separated from the baseline.

## License

This repository as a whole is used under **GPL-2.0**; the full text is in [LICENSE](LICENSE).
The notice inside each file takes precedence over this sentence:

| Notice in the file | Found in |
| --- | --- |
| `GPL-2.0-only`, `GPL-2.0` | Drivers ported from the Rockchip 5.10 BSP (inside `kernel-6.18/patches/`), the files in `kernel-5.10/`, and some files of the Armbian patch set |
| `GPL-2.0-or-later`, `GPL-2.0+` | The board files in `u-boot/` |
| `GPL-2.0+ OR MIT` | The device trees in both directories |
| `LGPL-2.0-or-later` | `vpu/gstmpp-noenc.c` |

Files without a notice (build, deploy and diagnostic scripts, documents, troubleshooting records)
are released under GPL-2.0-or-later.

`kernel-6.18/baseline/` is the Armbian patch set. `u-boot/cmd/Makefile`, `u-boot/cmd/booti.c`,
`u-boot/include/configs/nanopi5.h` and `vpu/gstmpp-noenc.c` come from upstream with modifications.
The copyright of these files stays with their original authors.
