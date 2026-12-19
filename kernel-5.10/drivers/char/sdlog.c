// SPDX-License-Identifier: GPL-2.0
/*
 * sdlog — raw-sector kernel console logger to a block device (SD card)
 *
 * Purpose: the TYC4A board has no debug serial port. This driver persists
 * the kernel console stream to a raw LBA window on the SD card so a failed
 * boot can be diagnosed by reading the card on any host.
 *
 * A console registered with CON_PRINTBUFFER receives a replay of the whole
 * printk buffer at registration time, so early-boot messages produced before
 * this driver's init are captured too.
 *
 * On-card sector format (512 bytes each, plain, no filesystem):
 *   +0   u32 magic 'SDLG' (0x474c4453 LE)
 *   +4   u32 sequence number (monotonic; window wraps and overwrites oldest)
 *   +8   u16 payload length (<= 496)
 *   +10  u16 reserved
 *   +12  payload bytes of console text
 *
 * Host side: read the window, keep sectors with valid magic, sort by seq,
 * concatenate payloads (tools/sdlog-dump.sh).
 *
 * Limits: writes go through the normal block layer from a kthread, so the
 * log lags real time by at most one flush cycle; a hard panic loses the
 * last sub-second of output despite the best-effort panic notifier.
 */

#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/console.h>
#include <linux/kthread.h>
#include <linux/blkdev.h>
#include <linux/bio.h>
#include <linux/vmalloc.h>
#include <linux/delay.h>
#include <linux/notifier.h>
#include <linux/sched/signal.h>
#include <linux/mm.h>
#include <linux/init.h>

#define SDLOG_MAGIC		0x474c4453	/* "SDLG" */
#define SDLOG_HDR		12
#define SDLOG_CHUNK		(512 - SDLOG_HDR)
#define SDLOG_RING_SZ		(4 * 1024 * 1024)
#define SDLOG_OPEN_RETRY_MS	500
#define SDLOG_OPEN_RETRY_MAX	240		/* fast phase: 2 min @ 500 ms */
#define SDLOG_OPEN_SLOW_MS	60000		/* degraded phase: retry forever */

static char *sdlog_dev = "mmcblk1";
static ulong sdlog_lbase = 9715712;	/* p3 start of the tyc4a image */
static ulong sdlog_lcount = 524288;	/* 256 MiB window */

module_param(sdlog_dev, charp, 0444);
MODULE_PARM_DESC(sdlog_dev, "block device name, e.g. mmcblk1");
module_param(sdlog_lbase, ulong, 0444);
MODULE_PARM_DESC(sdlog_lbase, "first LBA of the raw log window");
module_param(sdlog_lcount, ulong, 0444);
MODULE_PARM_DESC(sdlog_lcount, "window size in sectors");

static u8 *ring;
static size_t r_head, r_tail, r_count;
static DEFINE_SPINLOCK(ring_lock);
static DECLARE_WAIT_QUEUE_HEAD(flush_wq);

static struct block_device *log_bdev;
static int open_retries;
static struct page *sec_page;
static u32 seqno;
static struct task_struct *flusher;

static void sdlog_write(struct console *c, const char *buf, unsigned int len)
{
	unsigned long flags;

	if (!ring)
		return;

	spin_lock_irqsave(&ring_lock, flags);
	/* full ring: drop the oldest to keep the newest (debug value) */
	if (len > SDLOG_RING_SZ - r_count) {
		size_t drop = len - (SDLOG_RING_SZ - r_count);

		r_tail = (r_tail + drop) % SDLOG_RING_SZ;
		r_count -= drop;
	}
	while (len) {
		size_t n = min(len, (unsigned int)(SDLOG_RING_SZ - r_head));

		memcpy(ring + r_head, buf, n);
		r_head = (r_head + n) % SDLOG_RING_SZ;
		if (r_count < SDLOG_RING_SZ)
			r_count += n;
		buf += n;
		len -= n;
	}
	spin_unlock_irqrestore(&ring_lock, flags);

	wake_up(&flush_wq);
}

static struct console sdlog_console = {
	.name	= "sdlog",
	.write	= sdlog_write,
	.flags	= CON_PRINTBUFFER | CON_ENABLED | CON_ANYTIME,
	.index	= -1,
};

static int sdlog_open_bdev(void)
{
	log_bdev = blkdev_get_by_path(sdlog_dev, FMODE_READ | FMODE_WRITE,
				      NULL);
	if (IS_ERR(log_bdev)) {
		log_bdev = NULL;
		return PTR_ERR(log_bdev) ?: -ENODEV;
	}
	pr_info("sdlog: logging %s sectors %lu+%lu\n", sdlog_dev,
		sdlog_lbase, sdlog_lcount);
	return 0;
}

/* copy up to one chunk out of the ring; returns payload length */
static size_t ring_take(char *dst)
{
	size_t n;
	unsigned long flags;

	spin_lock_irqsave(&ring_lock, flags);
	n = min_t(size_t, r_count, SDLOG_CHUNK);
	if (n) {
		size_t first = min(n, SDLOG_RING_SZ - r_tail);

		memcpy(dst, ring + r_tail, first);
		if (n > first)
			memcpy(dst + first, ring, n - first);
		r_tail = (r_tail + n) % SDLOG_RING_SZ;
		r_count -= n;
	}
	spin_unlock_irqrestore(&ring_lock, flags);
	return n;
}

static int sdlog_write_sector(const char *payload, size_t len)
{
	struct bio *bio;
	u32 *m;
	u16 *h;

	m = page_address(sec_page);
	m[0] = SDLOG_MAGIC;
	m[1] = ++seqno;
	h = (u16 *)(page_address(sec_page) + 8);
	h[0] = len;
	h[1] = 0;
	memcpy(page_address(sec_page) + SDLOG_HDR, payload, len);

	bio = bio_alloc(GFP_KERNEL, 1);
	if (!bio)
		return -ENOMEM;
	bio_set_dev(bio, log_bdev);
	bio->bi_iter.bi_sector = sdlog_lbase + (seqno % sdlog_lcount);
	bio->bi_opf = REQ_OP_WRITE | REQ_SYNC;
	bio_add_page(bio, sec_page, 512, 0);
	submit_bio_wait(bio);
	bio_put(bio);
	return 0;
}

static int sdlog_flusher(void *data)
{
	char *chunk;

	chunk = kmalloc(SDLOG_CHUNK, GFP_KERNEL);
	if (!chunk)
		return -ENOMEM;

	while (!kthread_should_stop()) {
		if (!log_bdev) {
			if (open_retries >= SDLOG_OPEN_RETRY_MAX) {
				/*
				 * Degraded phase: the configured device may
				 * simply be named for a boot medium we are
				 * not using (e.g. sdlog.dev=mmcblk1 left
				 * over from the SD-boot era while running
				 * from eMMC, or a late-enumerating device).
				 * Never give up for good — retry once a
				 * minute for the lifetime of the box so the
				 * capture facility comes back on its own.
				 */
				wait_event_interruptible_timeout(flush_wq,
					kthread_should_stop(),
					msecs_to_jiffies(SDLOG_OPEN_SLOW_MS));
				if (sdlog_open_bdev() == 0) {
					pr_info("sdlog: %s appeared after %d retries, capture recovered\n",
						sdlog_dev, open_retries);
				}
				continue;
			}
			if (sdlog_open_bdev() == 0)
				continue;
			open_retries++;
			msleep_interruptible(SDLOG_OPEN_RETRY_MS);
			continue;
		}
		if (!r_count) {
			wait_event_interruptible_timeout(flush_wq,
				kthread_should_stop() || r_count > 0, HZ);
			continue;
		}
		while (r_count && !kthread_should_stop() &&
		       !signal_pending(current)) {
			size_t n = ring_take(chunk);

			if (!n)
				break;
			if (sdlog_write_sector(chunk, n))
				msleep_interruptible(50);
		}
	}
	kfree(chunk);
	return 0;
}

static int sdlog_panic(struct notifier_block *nb, unsigned long code,
		       void *unused)
{
	/* best effort: wake the flusher and busy-wait a moment so the last
	 * buffered sectors reach the card before the box dies */
	wake_up(&flush_wq);
	mdelay(400);
	return NOTIFY_DONE;
}

static struct notifier_block sdlog_panic_nb = {
	.notifier_call = sdlog_panic,
	.priority = 1,
};

static int __init sdlog_init(void)
{
	int ret;

	ring = vmalloc(SDLOG_RING_SZ);
	sec_page = alloc_page(GFP_KERNEL);
	if (!ring || !sec_page) {
		ret = -ENOMEM;
		goto err;
	}

	register_console(&sdlog_console);
	atomic_notifier_chain_register(&panic_notifier_list, &sdlog_panic_nb);

	flusher = kthread_run(sdlog_flusher, NULL, "sdlog_flush");
	if (IS_ERR(flusher)) {
		flusher = NULL;
		ret = PTR_ERR(flusher);
		goto err;
	}
	return 0;
err:
	vfree(ring);
	ring = NULL;
	if (sec_page)
		__free_page(sec_page);
	return ret;
}

/* built-in only: no exit path — the console must live as long as printk */
module_init(sdlog_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Raw block-device console logger for boards without serial");
