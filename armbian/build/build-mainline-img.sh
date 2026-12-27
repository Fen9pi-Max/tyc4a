#!/bin/bash
# Assemble the image of the mainline system of the TYC4A: Linux 7.3, the
# XFCE desktop, and the desktop tuning package, under the boot chain of
# the board (loader at LBA 0x40, FIT at LBA 0x4000).
#
# Usage:
#   build-mainline-img.sh <out.img> <size-mib> <loader@0x40.bin> <fit.itb> \
#        <staged kernel dir> <variant> <rootfs-tarball> <tuning.deb> <assets-dir>
#
#   <staged kernel dir>   out/<release>/ of kernel-7.3 (Image, dtb/, lib/modules, initrd)
#   <variant>             tyc4a, tyc4a-ser, tyc4a-kvm, tyc4a-kvm-ser, tyc4a-oc, tyc4a-ser-oc
#   <assets-dir>          holds rime-ice.tar.gz and maple-nf-cn.zip
#
# Run on an arm64 host (native chroot, no qemu).
#
# Layout:
#   0x40    sector : loader (the stock MiniLoader: DDR init + Boot1)
#   0x4000  sector : FIT (U-Boot proper + bl31 + control device tree)
#   16 MiB  onward : GPT
#     p1  FAT32 "TYC4ABOOT"  extlinux.conf, Image, dtb, initramfs
#     p2  ext4  "armbian_root"
set -euo pipefail

OUT=$1; SIZE=$2; LOADER=$3; FIT=$4; STAGE=$5; VARIANT=$6; ROOTFS_TAR=$7; TUNING_DEB=$8; ASSETS=$9
HERE=$(dirname "$(readlink -f "$0")")
DESKTOP_USER=tyc4a
REL=$(cat "$STAGE/VERSION")

[ -f "$STAGE/Image-$REL" ] && [ -d "$STAGE/lib/modules/$REL" ] && [ -f "$STAGE/initrd-$REL.gz" ] || {
	echo "the staged kernel in $STAGE is incomplete (Image, modules, initrd-$REL.gz)" >&2; exit 1; }
[ -f "$STAGE/dtb/rockchip/rk3566-$VARIANT.dtb" ] || { echo "no dtb for variant $VARIANT" >&2; exit 1; }
[ -s "$FIT" ] && [ -s "$LOADER" ] || { echo "loader or FIT missing" >&2; exit 1; }
[ "$(stat -c %s "$LOADER")" -le $(( (16384 - 64) * 512 )) ] || { echo "loader is longer than the room up to LBA 0x4000" >&2; exit 1; }
[ "$(stat -c %s "$FIT")" -le $((16384 * 512)) ] || { echo "FIT is longer than the 8 MiB up to the partition table" >&2; exit 1; }
[ "$(head -c 4 "$FIT" | od -An -tx1 | tr -d ' \n')" = d00dfeed ] || { echo "$FIT is not a FIT" >&2; exit 1; }
for f in rime-ice.tar.gz maple-nf-cn.zip; do [ -s "$ASSETS/$f" ] || { echo "missing in the assets directory: $f" >&2; exit 1; }; done

echo "== A. partitions and boot chain =="
[ -e "$OUT" ] && { echo "$OUT already exists, move it away" >&2; exit 1; }
rm -f "$OUT"
truncate -s "${SIZE}M" "$OUT"
sgdisk --zap-all "$OUT" >/dev/null
sgdisk -n 1:32768:+512M -t 1:0700 -c 1:TYC4ABOOT "$OUT" >/dev/null
sgdisk -n 2:0:0 -t 2:8300 -c 2:armbian_root "$OUT" >/dev/null
dd if="$LOADER" of="$OUT" bs=512 seek=64 conv=notrunc status=none
dd if="$FIT" of="$OUT" bs=512 seek=16384 conv=notrunc status=none
cmp -s <(dd if="$OUT" bs=512 skip=64 count=$(($(stat -c %s "$LOADER") / 512)) status=none) "$LOADER" || { echo "loader read back differs" >&2; exit 1; }
cmp -s <(dd if="$OUT" bs=512 skip=16384 count=$(($(stat -c %s "$FIT") / 512)) status=none) "$FIT" || { echo "FIT read back differs" >&2; exit 1; }

DEV=$(losetup --find --show -P "$OUT")
R=/mnt/imgbuild$$; M=/mnt/imgboot$$
mkdir -p "$R" "$M"
cleanup() {
	umount "$R/dev/pts" "$R/dev" "$R/proc" "$R/sys" 2>/dev/null || true
	umount "$M" "$R" 2>/dev/null || true
	rmdir "$M" "$R" 2>/dev/null || true
	losetup -d "$DEV" 2>/dev/null || true
}
trap cleanup EXIT
mkfs.vfat -n TYC4ABOOT "${DEV}p1" >/dev/null
mkfs.ext4 -q -L armbian_root "${DEV}p2"
mount "${DEV}p1" "$M"; mount "${DEV}p2" "$R"

cp "$STAGE/Image-$REL" "$M/Image-$REL"
cp "$STAGE/dtb/rockchip/rk3566-$VARIANT.dtb" "$M/rk3566-$VARIANT-$REL.dtb"
cp "$STAGE/initrd-$REL.gz" "$M/initrd-$REL.gz"
cp "$STAGE/config-$REL" "$M/config-$REL"
ROOTUUID=$(blkid -s PARTUUID -o value "${DEV}p2")
CONSOLE="console=tty1"
case "$VARIANT" in *-ser|*-ser-oc) CONSOLE="console=ttyS2,1500000 $CONSOLE" ;; esac
mkdir -p "$M/extlinux"
cat >"$M/extlinux/extlinux.conf" <<EOF
menu title TYC4A Armbian (Linux $REL)
timeout 5
default linux-$REL

label linux-$REL
	menu label Linux $REL ($VARIANT)
	linux /Image-$REL
	initrd /initrd-$REL.gz
	fdt /rk3566-$VARIANT-$REL.dtb
	append root=PARTUUID=$ROOTUUID rootwait rw panic=15 $CONSOLE
EOF

echo "== B. root filesystem =="
tar -xzf "$ROOTFS_TAR" -C "$R" --numeric-owner --xattrs
# the kernel that came with the base image has nothing to look for here
rm -rf "$R"/lib/modules/* "$R"/boot/*
mkdir -p "$R/lib/modules"
cp -a "$STAGE/lib/modules/$REL" "$R/lib/modules/"
# The boot files live on the first partition; /boot on the root
# filesystem stays empty, and with it whatever the base image put there.
rm -rf "$R/boot" && mkdir "$R/boot"

mount --bind /dev "$R/dev"; mount --bind /dev/pts "$R/dev/pts"
mount -t proc proc "$R/proc"; mount -t sysfs sys "$R/sys"
rm -f "$R/etc/resolv.conf"; printf 'nameserver 223.5.5.5\nnameserver 119.29.29.29\n' >"$R/etc/resolv.conf"
sed -i 's|http://apt.armbian.com|https://mirrors.ustc.edu.cn/armbian|; s|http://deb.debian.org/debian|https://mirrors.ustc.edu.cn/debian|; s|http://security.debian.org/|https://mirrors.ustc.edu.cn/debian-security|; s|http://deb.debian.org/debian-security|https://mirrors.ustc.edu.cn/debian-security|' "$R/etc/apt/sources.list.d/"*.sources
CH="chroot $R env DEBIAN_FRONTEND=noninteractive DEBIAN_PRIORITY=critical"

$CH apt-get update
$CH apt-get install -y --no-install-recommends systemd-zram-generator sudo locales git unzip \
	xfce4 xfce4-terminal xfce4-power-manager xfce4-pulseaudio-plugin xfce4-battery-plugin \
	xfce4-whiskermenu-plugin xfce4-taskmanager thunar xfce4-screenshooter mousepad ristretto \
	gvfs gvfs-backends gvfs-fuse \
	lightdm lightdm-gtk-greeter accountsservice polkitd pkexec \
	xserver-xorg xserver-xorg-input-libinput xdg-user-dirs dbus-x11 \
	pipewire pipewire-pulse pipewire-alsa wireplumber pulseaudio-utils upower \
	libgl1-mesa-dri libegl-mesa0 \
	network-manager network-manager-gnome chromium chromium-l10n mesa-utils bluez
$CH apt-get install -y --no-install-recommends \
	fonts-noto-cjk fonts-noto-color-emoji \
	fcitx5 fcitx5-rime fcitx5-config-qt fcitx5-frontend-gtk3 fcitx5-frontend-qt5 im-config
# Firmware of the WiFi and Bluetooth module, and the adb daemon: where the
# distribution has them; the image works without them for everything else.
$CH apt-get install -y --no-install-recommends firmware-realtek firmware-misc-nonfree || true
$CH apt-get install -y --no-install-recommends adbd || echo "no adbd package in this distribution: ADB needs it"
# --force-confnew: /etc/default/cpufrequtils is a conffile of the
# package, and the base image already has a file of that name.
cp "$TUNING_DEB" "$R/tmp/"
$CH dpkg -i --force-confnew "/tmp/$(basename "$TUNING_DEB")" || $CH apt-get install -f -y
rm -f "$R/tmp/$(basename "$TUNING_DEB")"

echo "== C. configuration =="
cat >"$R/etc/systemd/zram-generator.conf" <<'EOF'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
swap-priority = 100
EOF
sed -i 's/^# *\(zh_CN.UTF-8 UTF-8\)/\1/; s/^# *\(en_US.UTF-8 UTF-8\)/\1/' "$R/etc/locale.gen"
$CH locale-gen
chroot "$R" useradd -m -s /bin/bash -G sudo,video,render,audio,input,plugdev,netdev,adm "$DESKTOP_USER" 2>/dev/null || true
echo "$DESKTOP_USER:tyc4a123" | chroot "$R" chpasswd
echo "root:tyc4a123" | chroot "$R" chpasswd
mkdir -p "$R/etc/lightdm/lightdm.conf.d"
cat >"$R/etc/lightdm/lightdm.conf.d/60-tyc4a.conf" <<EOF
[Seat:*]
user-session=xfce
greeter-hide-users=false
allow-guest=false
autologin-user=$DESKTOP_USER
autologin-user-timeout=0
EOF
chroot "$R" systemctl enable lightdm
# The base image lets systemd-networkd do DHCP on Ethernet (through
# netplan). A laptop wants WiFi from the desktop: NetworkManager takes
# over, and networkd steps back, or the two fight over the interfaces.
printf 'network:\n  version: 2\n  renderer: NetworkManager\n' >"$R/etc/netplan/10-tyc4a-networkmanager.yaml"
rm -f "$R/etc/netplan/10-dhcp-all-interfaces.yaml"
chroot "$R" systemctl disable systemd-networkd.service systemd-networkd-wait-online.service 2>/dev/null || true
chroot "$R" systemctl enable NetworkManager 2>/dev/null || true
# Armbian's drop-in on apt-daily-upgrade.service waits with
# systemd-networkd-wait-online and fails the job when that fails; with
# networkd off that is every time. Wait with nm-online and do not fail,
# as Debian's own unit does.
mkdir -p "$R/etc/systemd/system/apt-daily-upgrade.service.d"
cat >"$R/etc/systemd/system/apt-daily-upgrade.service.d/zz-tyc4a-wait-online.conf" <<EOF
[Service]
ExecStartPre=
ExecStartPre=-/usr/bin/nm-online -q -x -t 30
EOF
# The kernel, device tree and U-Boot packages of the board the base image
# was made for must never be reinstalled: their U-Boot would be written
# into the eMMC at the wrong place. Held, not removed: removal runs their
# maintainer scripts.
chroot "$R" apt-mark hold linux-image-current-rockchip64 linux-dtb-current-rockchip64 \
	linux-u-boot-rock-5b-current armbian-bsp-cli-rock-5b-current 2>/dev/null || true
# The first login assistant of Armbian would want to create a user of
# its own and turn the autologin off; the image has its user.
rm -f "$R/root/.not_logged_yet" "$R"/etc/profile.d/armbian-check-first-login.sh* 2>/dev/null || true
chroot "$R" systemctl disable armbian-firstlogin.service 2>/dev/null || true
# /etc/hostname was that of the board the base image was made for
echo tyc4a >"$R/etc/hostname"
sed -i 's/rock-5b/tyc4a/' "$R/etc/hosts" 2>/dev/null || true

cat >"$R/etc/environment" <<'EOF'
GTK_IM_MODULE=fcitx
QT_IM_MODULE=fcitx
XMODIFIERS=@im=fcitx
SDL_IM_MODULE=fcitx
EOF
U="$R/home/$DESKTOP_USER"
mkdir -p "$U/.local/share/fcitx5" "$U/.config/fcitx5" "$U/.config/autostart"
mkdir -p "$U/.local/share/fcitx5/rime"
tar xzf "$ASSETS/rime-ice.tar.gz" -C "$U/.local/share/fcitx5/rime" --strip-components=1
cp "$R/usr/share/applications/org.fcitx.Fcitx5.desktop" "$U/.config/autostart/" 2>/dev/null ||
	cp "$R/usr/share/applications/fcitx5.desktop" "$U/.config/autostart/" 2>/dev/null || true
cat >"$U/.config/fcitx5/profile" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=rime

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=rime
Layout=

[GroupOrder]
0=Default
EOF
mkdir -p "$U/.config/xfce4/xfconf/xfce-perchannel-xml"
cat >"$U/.config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Net" type="empty">
    <property name="ThemeName" type="string" value="Adwaita"/>
    <property name="IconThemeName" type="string" value="Adwaita"/>
  </property>
  <property name="Xft" type="empty">
    <property name="DPI" type="int" value="120"/>
    <property name="Antialias" type="int" value="1"/>
  </property>
</channel>
EOF
if [ -s "$ASSETS/maple-nf-cn.zip" ]; then
	mkdir -p "$R/usr/local/share/fonts/MapleMono-NF-CN"
	unzip -oq "$ASSETS/maple-nf-cn.zip" -d "$R/usr/local/share/fonts/MapleMono-NF-CN/"
	$CH fc-cache -f >/dev/null 2>&1 || true
fi
chroot "$R" chown -R "$DESKTOP_USER:$DESKTOP_USER" "/home/$DESKTOP_USER"

echo "== D. cleanup =="
# Armbian resizes the root partition on the first start; that is kept.
: >"$R/etc/machine-id"
rm -f "$R/var/lib/dbus/machine-id"; ln -s /etc/machine-id "$R/var/lib/dbus/machine-id" || true
$CH apt-get clean; rm -rf "$R/var/lib/apt/lists/"* "$R/tmp/"*
rm -f "$R/etc/resolv.conf"; ln -s /run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf" 2>/dev/null || true
sync
umount "$R/dev/pts" "$R/dev" "$R/proc" "$R/sys"
# The report of what works on the board, to run after the first start.
if [ -f "$STAGE/check-kernel.sh" ]; then
	cp "$STAGE/check-kernel.sh" "$R/usr/local/bin/tyc4a-check-kernel"
	chmod 755 "$R/usr/local/bin/tyc4a-check-kernel"
fi

umount "$M" "$R"; rmdir "$M" "$R"; losetup -d "$DEV"; trap - EXIT
echo "DONE: $OUT"
echo "kernel $REL ($VARIANT), FIT $(basename "$FIT"), tuning $(basename "$TUNING_DEB")"
echo "flash: rkdeveloptool db <maskrom loader> && rkdeveloptool wl 0 $OUT && rkdeveloptool reset"
