# TYC4A (China Telecom cloud laptop, RK3566) Linux port

[中文版本](README.md)

This repository holds the Linux board-level port of the TYC4A cloud laptop: the board device trees
and code for three kernels, the Rockchip 5.10.160 BSP, Linux 6.18 and the mainline Linux 7.3; the
board files for two U-Boots; the root filesystem customisation layer; and the troubleshooting
records. Hardware facts are taken from the dtb in the device's own Android firmware and are kept
separately for each kernel. The mainline 7.3 line is the one being worked on.

- How to use this repository: [docs/USAGE.md](docs/USAGE.md) (Chinese)
- Where things stand: [docs/STATUS.md](docs/STATUS.md) (Chinese)
- The full troubleshooting history: [docs/PORTING-HISTORY.md](docs/PORTING-HISTORY.md) (Chinese)
- The adaptation to the level of the Sunniwell Z96A (mainline 7.3 kernel, U-Boot 2026.07, desktop): [docs/ADAPTATION.md](docs/ADAPTATION.md) (Chinese)
- How this repository was put together: [docs/CURATION.md](docs/CURATION.md) (Chinese)

The documents beyond this overview are written in Chinese.

## Directories

| Directory | Contents |
| --- | --- |
| `dts-5.10-bsp/` | Board device trees for the Rockchip 5.10.160 BSP kernel. This is the set the device runs |
| `dts-6.18-linux/` | Board device trees for Linux 6.18, four variants |
| `kernel-5.10/` | Board code inside the 5.10 kernel: the `sdlog` driver, the dwc3 fix, the kernel configuration |
| `kernel-6.18/` | The complete 6.18 port: the baseline patch, 11 port patches, configuration, build and deploy scripts, the diagnostic initramfs |
| `dts-7.3-linux/` | Board device trees for Linux 7.3, four variants and an overclock overlay |
| `kernel-7.3/` | The mainline 7.3 port: two patches, a two-layer configuration, build scripts |
| `u-boot-mainline/` | Mainline U-Boot 2026.07 and TF-A 2.14 for the FIT of the TYC4A: patches, build scripts, the script that puts the FIT on the eMMC |
| `build-mainline.sh` | Builds the XFCE image of the mainline system in one command: Linux 7.3, U-Boot 2026.07, the desktop tuning package |
| `u-boot/` | The board port on FriendlyElec v2017.09: two device trees, two defconfigs, the `ublog` command, FIT skeletons |
| `armbian/` | Root filesystem customisation layer, self-diagnosing initramfs, image assembly scripts |
| `desktop/` | Sources of the XFCE desktop package; `desktop/tyc4a-tuning/` is the desktop tuning package modelled on the Z96A (thermal guard, performance, lid, adb, time zone, audio) |
| `vpu/` | GStreamer plugin for RKVDEC hardware video decoding (5.10 only) |
| `scripts/ch9329-hid/` | Test scripts for the CH9329 serial-to-HID cable |
| `build-desktop.sh` | Builds the image with the KDE Plasma 6 desktop from source in one command |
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
| Linux 7.3 (mainline) | Built on 2026-12-21; the boot entry of the kernel is on the device with the boot default unchanged, and **the kernel has not been started on the device yet**. The U-Boot FIT and the desktop tuning package are build output only. See [docs/ADAPTATION.md](docs/ADAPTATION.md) |
| Desktop image from source | Works with one command. Built on 2026-12-20 on the build host and the image contents were checked; not boot-tested on a device |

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

The device runs with the loader and U-Boot that came with its firmware. The BootROM only accepts a
MiniLoader with the universal header and rejects a self-built idbloader; the U-Boot in `u-boot/` was built
as a replacement during troubleshooting. These binaries are not distributed with the repository.
Where they come from and how to extract them is in [`u-boot/BOOT-ASSETS.md`](u-boot/BOOT-ASSETS.md) (Chinese).

## Getting started

- To use the machine: build an image with the desktop from source with `./build-desktop.sh`, then flash it
  as described in [docs/flash-guide.md](docs/flash-guide.md) (Chinese). Images are not distributed;
  the only thing you have to supply is the boot chain the device ships with.
- To continue the port: read [docs/STATUS.md](docs/STATUS.md) first. The work in progress is the
  adaptation to the Z96A, see [docs/ADAPTATION.md](docs/ADAPTATION.md); its code is in
  [`kernel-7.3/`](kernel-7.3/README.md), [`u-boot-mainline/`](u-boot-mainline/README.md) and
  [`desktop/tyc4a-tuning/`](desktop/tyc4a-tuning/README.md), none of it tried on a device yet.
  The 6.18 line is kept as a record ([`kernel-6.18/README.md`](kernel-6.18/README.md)); that kernel
  does not boot, do not install it on a device without a rescue card at hand.

## Not in this repository

The full kernel and U-Boot source trees, build output, base images, vendor binaries and a few
operations documents with internal information. The complete list and the reasons are in
[docs/CURATION.md](docs/CURATION.md).

Both kernel source trees can be rebuilt exactly from public sources with their own
`scripts/prepare-tree.sh`; the result matches the trees the port was developed on, file for file.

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
