// SPDX-License-Identifier: GPL-2.0+
/*
 * ublog — dump the U-Boot console record buffer to raw SD card sectors
 *
 * The TYC4A board has no debug serial port; HDMI may not come up. With
 * CONFIG_CONSOLE_RECORD enabled the whole console stream lands in
 * gd->console_out. This command linearizes that ring buffer and writes it
 * as raw sectors to mmc dev 1 (the SD card), so a host can read the boot
 * log back after a failed boot.
 *
 * Sector layout at the dump LBA:
 *   +0  u32 magic 'ULOG' (0x474f4c55)
 *   +4  u32 payload length (bytes of console text that follow)
 *   +8  u32 reserved
 *   +12 console text (linearized oldest -> newest)
 * Rest of the final sector is zero-padded.
 *
 * Snapshot points (see include/configs/nanopi5.h and cmd/booti.c):
 *   0x5900 — start of bootcmd
 *   0x5F00 — just before jumping into the kernel (do_booti)
 */

#include <common.h>
#include <mmc.h>
#include <blk.h>
#include <membuff.h>
#include <command.h>
#include <malloc.h>
#include <asm/global_data.h>

DECLARE_GLOBAL_DATA_PTR;

#define ULOG_MAGIC	0x474f4c55	/* "ULOG" */
#define ULOG_HDR	12

/* non-destructive linearized byte count of the console record ring */
static int ublog_avail(struct membuff *mb)
{
	if (!mb || !mb->start)
		return 0;
	if (mb->head >= mb->tail)
		return mb->head - mb->tail;
	return (mb->end - mb->tail) + (mb->head - mb->start);
}

int ublog_dump_to_mmc(ulong lba)
{
	struct mmc *mmc;
	struct blk_desc *desc;
	struct membuff *mb = (struct membuff *)&gd->console_out;
	int len, sects, n1;
	u8 *buf;
	u32 *p;

	mmc = find_mmc_device(1);
	if (!mmc) {
		puts("ublog: mmc dev 1 not found\n");
		return -ENODEV;
	}
	if (mmc_init(mmc)) {
		puts("ublog: mmc dev 1 init failed\n");
		return -EIO;
	}
	desc = mmc_get_blk_desc(mmc);
	if (!desc)
		return -ENODEV;

	len = ublog_avail(mb);
	sects = (ULOG_HDR + len + 511) / 512;
	buf = memalign(ARCH_DMA_MINALIGN, sects * 512);
	if (!buf)
		return -ENOMEM;
	memset(buf, 0, sects * 512);

	p = (u32 *)buf;
	p[0] = ULOG_MAGIC;
	p[1] = len;
	p[2] = 0;

	/* linearize ring: tail..end, then start..head */
	n1 = min_t(int, len, mb->end - mb->tail);
	memcpy(buf + ULOG_HDR, mb->tail, n1);
	if (len > n1)
		memcpy(buf + ULOG_HDR + n1, mb->start, len - n1);

	if (blk_dwrite(desc, lba, sects, buf) != sects) {
		free(buf);
		puts("ublog: block write failed\n");
		return -EIO;
	}
	free(buf);
	printf("ublog: %d bytes -> mmc1 LBA 0x%lx (%d sectors)\n",
	       len, lba, sects);
	return 0;
}

static int do_ublog(cmd_tbl_t *cmdtp, int flag, int argc,
		    char *const argv[])
{
	if (argc < 2)
		return CMD_RET_USAGE;

	return ublog_dump_to_mmc(simple_strtoul(argv[1], NULL, 16)) ?
	       CMD_RET_FAILURE : CMD_RET_SUCCESS;
}

U_BOOT_CMD(ublog, 2, 0, do_ublog,
	   "dump console record buffer to SD raw sectors",
	   "ublog <lba_hex>   - e.g. ublog 0x5900"
);
