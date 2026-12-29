// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * dt-apply: apply a device tree overlay from a file to the tree the kernel
 * is running with, and take it back when the module is removed. For a kernel
 * without CONFIG_OF_CONFIGFS, which is what the TYC4A has.
 *
 *   insmod dt-apply.ko dtbo=/path/to/overlay.dtbo
 *   rmmod dt-apply
 *
 * insmod fails when the overlay cannot be applied (a symbol the tree of the
 * board does not have, a node that is there already...): the kernel says why
 * in its log. What the overlay brought goes with rmmod, as long as nothing
 * is bound to it any more; a driver that is built into the kernel and is
 * bound to a device of the overlay keeps it applied, and rmmod says so. In
 * every case a reboot takes it back. Nothing is written anywhere.
 */
#include <linux/file.h>
#include <linux/fs.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/types.h>
#include <linux/vmalloc.h>

/* The device tree format allows 4 GiB; an overlay for a board is a few kB. */
#define OVERLAY_MAX_BYTES	(4 * 1024 * 1024)

static char *dtbo;
module_param(dtbo, charp, 0);
MODULE_PARM_DESC(dtbo, "the overlay to apply, a .dtbo file");

static int ovcs_id;

static void *read_overlay(const char *path, size_t *size)
{
	struct file *file;
	loff_t len;
	void *data;
	ssize_t n;

	file = filp_open(path, O_RDONLY, 0);
	if (IS_ERR(file)) {
		pr_err("dt-apply: cannot open %s: %pe\n", path, ERR_PTR(PTR_ERR(file)));
		return ERR_CAST(file);
	}

	len = i_size_read(file_inode(file));
	if (len <= 0 || len > OVERLAY_MAX_BYTES) {
		pr_err("dt-apply: %s is %lld bytes, not a device tree overlay\n", path, len);
		data = ERR_PTR(-EINVAL);
		goto out;
	}

	data = vmalloc(len);
	if (!data) {
		data = ERR_PTR(-ENOMEM);
		goto out;
	}
	n = kernel_read(file, data, len, NULL);
	if (n < 0) {
		pr_err("dt-apply: reading %s: %pe\n", path, ERR_PTR(n));
		vfree(data);
		data = ERR_PTR(n);
	} else {
		*size = n;
	}
out:
	filp_close(file, NULL);
	return data;
}

static int __init dt_apply_init(void)
{
	void *fdt;
	size_t size = 0;
	int ret;

	if (!dtbo || !*dtbo) {
		pr_err("dt-apply: no overlay given: insmod dt-apply.ko dtbo=<file.dtbo>\n");
		return -EINVAL;
	}

	fdt = read_overlay(dtbo, &size);
	if (IS_ERR(fdt))
		return PTR_ERR(fdt);

	/* the kernel keeps a copy of the overlay, this one can go */
	ret = of_overlay_fdt_apply(fdt, size, &ovcs_id, NULL);
	vfree(fdt);
	if (ret) {
		pr_err("dt-apply: %s was not applied: %pe\n", dtbo, ERR_PTR(ret));
		return ret;
	}
	pr_info("dt-apply: %s applied as overlay %d\n", dtbo, ovcs_id);
	return 0;
}

static void __exit dt_apply_exit(void)
{
	int ret;

	ret = of_overlay_remove(&ovcs_id);
	if (ret)
		pr_err("dt-apply: overlay %d stays (%pe): a driver is still bound to it, a reboot takes it back\n",
		       ovcs_id, ERR_PTR(ret));
	else
		pr_info("dt-apply: the overlay is taken back\n");
}

module_init(dt_apply_init);
module_exit(dt_apply_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Apply a device tree overlay from a file at run time");
