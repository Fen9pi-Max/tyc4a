// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * dt-apply: apply a device tree overlay from a file to the tree the kernel
 * is running with. For a kernel without CONFIG_OF_CONFIGFS, which is what
 * the TYC4A has.
 *
 *   insmod dt-apply.ko dtbo=/path/to/overlay.dtbo
 *
 * insmod fails when the overlay cannot be applied (a symbol the tree of the
 * board does not have, a node that is there already...): the kernel says why
 * in its log, and nothing is left behind. Nothing is written anywhere.
 *
 * The overlay is not taken back: this module keeps a reference to itself, so
 * rmmod answers "in use", and a start of the machine takes the overlay away.
 * That is on purpose. Taking an overlay back that brought devices is not
 * sound on this kernel: on 2026-12-30, rmmod of this module with the vdpu346
 * decoder and its IOMMU in the overlay warned in pm_runtime_drop_link and
 * then oopsed in __device_link_del, both from rk_iommu_release_device while
 * the platform devices were unregistered (reports/vdec-overlay-20261229/).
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
	int ovcs_id;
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

	/* stays for good: see the top. Cannot fail here, the module is loading. */
	try_module_get(THIS_MODULE);
	return 0;
}

module_init(dt_apply_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Apply a device tree overlay from a file at run time");
