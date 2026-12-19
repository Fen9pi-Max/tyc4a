#!/bin/bash
# Assemble the tyc4a Armbian SD card image.
#
# Layout (matches the proven tyc4a-sd*.img recipe from previous rounds):
#   0x40    sector : vendor MiniLoader (DDR init + private Boot1/SPL)
#   0x4000  sector : FIT image (our U-Boot + ATF segments) — Boot1 loads
#                    from here, uboot linked at 0x00a00000
#   16 MiB  onward : GPT
#     p1  FAT32 "TYC4ABOOT" — extlinux.conf + Image + dtb (+ optional initrd)
#     p2  ext4         — Armbian rootfs (our kernel modules installed)
#     p3  none "sdlog_window" — raw 256 MiB tail for the sdlog console
#          logger (drivers/char/sdlog.c). Never mkfs'd: sdlog writes bare
#          sectors there, so the crash evidence survives the panic that
#          killed the box, and the filesystems stay intact.
#
# Usage: build-sd.sh <out.img> <size-mib> <loader.bin> <fit.itb> <Image> <dtb> <rootfs-tarball> [modules-dir]
set -euo pipefail

OUT=$1; SIZE=$2; LOADER=$3; FIT=$4; IMAGE=$5; DTB=$6; ROOTFS_TAR=$7; MODDIR=${8:-}

MKFS_VARIANT=""
for v in mkfs.vfat.fat32 mkfs.vfat; do command -v $v >/dev/null && MKFS_VARIANT=$v && break; done
[ -n "$MKFS_VARIANT" ] || { echo "mkfs.vfat missing"; exit 1; }

TOTAL_SEC=$((SIZE * 2048))
LOG_SEC=524288			# 256 MiB raw sdlog window
GPT_TAIL=34			# secondary GPT header+table at disk end
# sgdisk aligns partition starts to 2048 sectors: round up so the cmdline
# LBA matches the partition actually created, exactly.
P3_START=$(( (TOTAL_SEC - LOG_SEC - GPT_TAIL + 2047) / 2048 * 2048 ))
LOG_CNT=$((LOG_SEC - GPT_TAIL))	# usable sectors inside the window

rm -f "$OUT"
truncate -s "${SIZE}M" "$OUT"
sgdisk --zap-all "$OUT" >/dev/null
sgdisk -n 1:32768:+512M -t 1:0700 -c 1:TYC4ABOOT "$OUT" >/dev/null
sgdisk -n 2:0:$((P3_START - 1)) -t 2:8300 -c 2:armbian_root "$OUT" >/dev/null
sgdisk -n 3:${P3_START}:0 -t 3:8300 -c 3:sdlog_window "$OUT" >/dev/null
sgdisk -p "$OUT"

# boot chain in the gap before partition 1
dd if="$LOADER" of="$OUT" bs=512 seek=64 conv=notrunc status=none
dd if="$FIT"    of="$OUT" bs=512 seek=16384 conv=notrunc status=none

P1=$(ls /dev/disk/by-partlabel/ 2>/dev/null | grep -i tyc4a || true)
DEV=$(losetup --find --show -P "$OUT")
trap 'losetup -d "$DEV"' EXIT
echo "loop: $DEV"
mkfs.vfat -F 32 -n TYC4ABOOT "${DEV}p1" >/dev/null
mkfs.ext4 -q -L armbian_root -O ^metadata_csum_seed "${DEV}p2"

M=$(mktemp -d); R=$(mktemp -d)
mount "${DEV}p1" "$M"; mount "${DEV}p2" "$R"

# boot partition
mkdir -p "$M/extlinux"
cp "$IMAGE" "$M/Image"
cp "$DTB" "$M/rk3566-tyc4a.dtb"
ROOTUUID=$(blkid -s PARTUUID -o value "${DEV}p2")
# sdlog capture: eMMC is mmcblk0 on this box; the raw window lives in p3.
# panic=15 reboots a crashed box before anyone can read the console — keep
# sdlog + pstore/ramoops as the surviving witnesses.
SDLOG_ARGS="sdlog.dev=mmcblk0 sdlog.lbase=${P3_START} sdlog.lcount=${LOG_CNT}"
cat > "$M/extlinux/extlinux.conf" <<EOF
menu title TYC4A Armbian boot menu
timeout 30
default tyc4a-hdmi

label tyc4a-hdmi
	menu label Armbian (HDMI+eDP console)
	linux /Image
	fdt /rk3566-tyc4a.dtb
	append root=PARTUUID=${ROOTUUID} rootwait console=tty0 ro panic=15 ${SDLOG_ARGS}

label tyc4a-verbose
	menu label Armbian verbose (earlycon on JTP1 UART2)
	linux /Image
	fdt /rk3566-tyc4a.dtb
	append root=PARTUUID=${ROOTUUID} rootwait console=tty0 console=ttyFIQ0,1500000 ignore_loglevel earlycon=uart8250,mmio32,0xfe660000 loglevel=8 debug panic=15 ${SDLOG_ARGS}
EOF

# rootfs
tar -xzf "$ROOTFS_TAR" -C "$R" --numeric-owner
if [ -n "$MODDIR" ] && [ -d "$MODDIR" ]; then
	mkdir -p "$R/lib/modules"
	cp -a "$MODDIR"/* "$R/lib/modules/"
fi

# Armbian first-boot housekeeping for a foreign board
rm -f "$R/boot/.next" || true
echo "rk3566-tyc4a" > "$R/etc/hostname" || true

sync
umount "$M" "$R"
rmdir "$M" "$R"
losetup -d "$DEV"; trap - EXIT
echo "DONE: $OUT"
