/*
 * SPDX-License-Identifier:     GPL-2.0+
 *
 * Copyright (C) Guangzhou FriendlyELEC Computer Tech. Co., Ltd.
 * (http://www.friendlyarm.com)
 *
 * Copyright (c) 2020 Rockchip Electronics Co., Ltd
 */

#ifndef __CONFIG_NANOPI5_H__
#define __CONFIG_NANOPI5_H__

#include <configs/rk3568_common.h>

/* Remove or override few declarations from rk3568-common.h */
#undef CONFIG_BOOTCOMMAND
#undef CONFIG_DISPLAY_BOARDINFO_LATE
#undef RKIMG_DET_BOOTDEV
#undef RKIMG_BOOTCOMMAND

#define CONFIG_SYS_MMC_ENV_DEV		0
#define CONFIG_SYS_MMC_MAX_BLK_COUNT	32768

#define CONFIG_MISC_INIT_R
#define CONFIG_SERIAL_TAG

#ifndef CONFIG_SPL_BUILD

#define ROCKCHIP_DEVICE_SETTINGS \
	"stdout=serial,vidconsole\0" \
	"stderr=serial,vidconsole\0"

#define RKIMG_DET_BOOTDEV \
	"rkimg_bootdev=" \
	"if mmc dev 1 && rkimgtest mmc 1; then " \
		"setenv devtype mmc; setenv devnum 1; echo Boot from SDcard;" \
	"elif mmc dev 0; then " \
		"setenv devtype mmc; setenv devnum 0;" \
	"elif rksfc dev 1; then " \
		"setenv devtype spinor; setenv devnum 1;" \
	"fi; \0"

/*
 * Boot order (ylboot-style per-device fallback): USB first, then TF/SD
 * (mmc 1), then eMMC (mmc 0). Overrides rockchip-common.h's compile-time
 * list (mmc1 mmc0 mtd usb pxe dhcp) with the same late-redefinition idiom
 * as RKIMG_DET_BOOTDEV above — BOOTENV expands lazily, so this order wins
 * for the default boot_targets and the bootcmd_usb0/mmc1/mmc0 scripts.
 */
#undef BOOT_TARGET_DEVICES
#define BOOT_TARGET_DEVICES(func) \
	func(USB, usb, 0) \
	func(MMC, mmc, 1) \
	func(MMC, mmc, 0)

/*
 * TYC4A blind-boot traces: no serial port, HDMI may not come up.
 *  - beacons: single-sector markers so a card read-back tells how deep
 *    U-Boot got. NOTE: hush parses numbers as HEX — LBAs are hex.
 *      0x5800 'TYC4'=0x54594334  bootcmd reached
 *      0x5802 'USBC'=0x43425355  USB stage (distro scan on usb 0)
 *      0x5803 'TFSD'=0x44534654  TF stage (rockchain + distro on mmc 1)
 *      0x5804 'EMMC'=0x434D4D45  eMMC stage (rockchain + distro on mmc 0)
 *      0x5801 'RSDI'=0x49534452  all stages failed, distro fallback next
 *  - ublog 0x5900: full console record buffer dumped to raw SD sectors
 *    at bootcmd start (CONFIG_CONSOLE_RECORD captures everything);
 *    cmd/booti.c dumps a second, cumulative snapshot at 0x5F00.
 *  Host tools: check-beacon.sh / ublog-dump.sh.
 */
#define RKIMG_BOOTCOMMAND \
	"mmc dev 1; mw.l 0x0c000000 0x54594334 8; mmc write 0x0c000000 0x5800 1; " \
	"ublog 0x5900; " \
	"usb start; " \
	"mw.l 0x0c000000 0x43425355 8; mmc write 0x0c000000 0x5802 1; " \
	"run bootcmd_usb0; " \
	"mw.l 0x0c000000 0x44534654 8; mmc write 0x0c000000 0x5803 1; " \
	"setenv devtype mmc; setenv devnum 1; " \
	"boot_fit;" \
	"boot_android mmc 1;" \
	"bootrkp;" \
	"run bootcmd_mmc1;" \
	"mw.l 0x0c000000 0x434D4D45 8; mmc write 0x0c000000 0x5804 1; " \
	"setenv devtype mmc; setenv devnum 0; " \
	"boot_fit;" \
	"boot_android mmc 0;" \
	"bootrkp;" \
	"run bootcmd_mmc0;" \
	"mw.l 0x0c000000 0x49534452 8; mmc write 0x0c000000 0x5801 1; " \
	"run distro_bootcmd;"

#define CONFIG_BOOTCOMMAND		RKIMG_BOOTCOMMAND

#endif

#endif /* __CONFIG_NANOPI5_H__ */
