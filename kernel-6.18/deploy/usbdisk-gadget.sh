#!/bin/sh
# Assemble a configfs USB Mass Storage gadget (U-disk with image backing)
# and bind it to the dwc3 UDC. Idempotent: safe at every boot.
# The name of the controller differs between kernels (fcc00000.dwc3 on the
# 5.10 BSP device tree, fcc00000.usb on the 6.18 one) and it only exists
# in device role, so take whatever the system has right now.
G=/sys/kernel/config/usb_gadget/g1
IMG=/root/usbdisk.img

mountpoint -q /sys/kernel/config || mount -t configfs configfs /sys/kernel/config

UDC=$(ls /sys/class/udc 2>/dev/null | head -1)
[ -n "$UDC" ] || exit 0

if [ ! -d "$G" ]; then
	mkdir "$G"
	echo 0x2207 > "$G/idVendor"     # Rockchip
	echo 0x0110 > "$G/idProduct"     # custom MSC
	echo 0x0100 > "$G/bcdDevice"
	echo 0x0200 > "$G/bcdUSB"

	mkdir "$G/strings/0x409"
	echo "tyc4a"        > "$G/strings/0x409/manufacturer"
	echo "tyc4a USB Disk" > "$G/strings/0x409/product"
	echo "000000000001" > "$G/strings/0x409/serialnumber"

	mkdir "$G/functions/mass_storage.0"
	echo 1   > "$G/functions/mass_storage.0/stall"
	echo 0   > "$G/functions/mass_storage.0/lun.0/cdrom"
	echo 0   > "$G/functions/mass_storage.0/lun.0/ro"
	echo "$IMG" > "$G/functions/mass_storage.0/lun.0/file"

	mkdir "$G/configs/b.1"
	echo 500 > "$G/configs/b.1/MaxPower"
	mkdir "$G/configs/b.1/strings/0x409"
	echo "MSC" > "$G/configs/b.1/strings/0x409/configuration"
	ln -sf "$G/functions/mass_storage.0" "$G/configs/b.1"
fi

# Bind (skip if already bound to us or another gadget owns the controller)
cur=$(cat "/sys/class/udc/$UDC/uevent" 2>/dev/null)
if [ "$(ls /sys/class/udc/$UDC/ 2>/dev/null | grep -c gadget)" = "0" ] && [ ! -e "$G/UDC" -o -z "$(cat $G/UDC 2>/dev/null)" ]; then
	echo "$UDC" > "$G/UDC" 2>/dev/null || true
fi
exit 0
