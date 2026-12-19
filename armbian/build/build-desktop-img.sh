#!/bin/bash
# Build the complete KDE-Plasma-6-X11 desktop image (对标《TYC4A Armbian 刷机后
# KDE Plasma 6 通用配置指南》—— 把 SOP 全部阶段预装进镜像).
#
# Usage: build-desktop-img.sh <out.img> <size-mib> <loader> <fit.itb> <Image> <dtb> \
#          <rootfs-tarball> <modules-dir> <assets-dir>
#   <assets-dir> needs: rime-ice.tar.gz, maple-nf-cn.zip (see fetch notes in README)
# Run on an arm64 host (native chroot, no qemu). Stages:
#   A. build-sd.sh base (p1 extlinux / p2 rootfs / p3 sdlog window) + overlay + DHCP net
#   B. chroot: USTC sources, KDE X11 stack + fonts/fcitx5 + zram generator
#   C. SOP configuration: locale/user/SDDM-X11-lock/NM-wlan0/IME/lowfx/rime-ice/maple
#   D. cleanup + close
set -euo pipefail
OUT=$1; SIZE=$2; LOADER=$3; FIT=$4; KIMAGE=$5; DTB=$6; ROOTFS_TAR=$7; MODDIR=$8; ASSETS=$9
HERE=$(dirname "$(readlink -f "$0")")
DESKTOP_USER=tyc4a

echo "== A. base =="
bash "$HERE/build-sd.sh" "$OUT" "$SIZE" "$LOADER" "$FIT" "$KIMAGE" "$DTB" "$ROOTFS_TAR" "$MODDIR"
DEV=$(losetup --find --show -P "$OUT")
R=/mnt/imgbuild$$; M=/mnt/imgboot$$
mkdir -p "$R" "$M"
mount "${DEV}p1" "$M"; mount "${DEV}p2" "$R"
trap 'umount -l "$M" "$R" >/dev/null 2>&1; losetup -d "$DEV" >/dev/null 2>&1' EXIT

cp -a "$HERE/../overlay/." "$R/"
# SOP: 路由器自动分配 —— 有线改 DHCP（覆盖 overlay 的静态 .180）
cat > "$R/etc/systemd/network/01-wired.network" <<'EOF'
[Match]
Name=en* eth*

[Network]
DHCP=yes

[DHCP]
RouteMetric=100
EOF
echo "UUID=$(blkid -s UUID -o value "${DEV}p2") / ext4 defaults,noatime,errors=remount-mounted 0 1" > "$R/etc/fstab"
rm -rf "$R/lib/modules/6.18."* "$R/lib/modules/5.10.160-g"*
# 内核的版本串不带 "+"、模块目录带 "+" 时，要有一个不带 "+" 的名字指向它。
# 内核和模块出自同一次构建时目录名本来就相同，不需要也不能再建这个软链。
if [ -d "$R/lib/modules/5.10.160+" ] && [ ! -e "$R/lib/modules/5.10.160" ]; then
	rm -f "$R/lib/modules/5.10.160+"/{build,source}
	ln -sfn 5.10.160+ "$R/lib/modules/5.10.160"
fi

echo "== B. chroot install =="
mount --bind /dev "$R/dev"; mount --bind /dev/pts "$R/dev/pts"
mount -t proc proc "$R/proc"; mount -t sysfs sys "$R/sys"
rm -f "$R/etc/resolv.conf"; printf 'nameserver 223.5.5.5\n' > "$R/etc/resolv.conf"
sed -i 's|http://apt.armbian.com|https://mirrors.ustc.edu.cn/armbian|; s|http://deb.debian.org/debian|https://mirrors.ustc.edu.cn/debian|' "$R/etc/apt/sources.list.d/"*.sources
CH="chroot $R env DEBIAN_FRONTEND=noninteractive DEBIAN_PRIORITY=critical"
$CH apt-get update
$CH apt-get install -y --no-install-recommends systemd-zram-generator sudo locales mesa-utils git unzip
$CH apt-get install -y --no-install-recommends \
  kde-plasma-desktop sddm sddm-theme-breeze kwin-x11 kwin-wayland \
  konsole dolphin ark kate gwenview okular bluedevil kscreen plasma-pa \
  systemsettings kinfocenter plasma-systemmonitor \
  xserver-xorg xserver-xorg-video-fbdev dbus-x11 xdg-user-dirs \
  wireplumber pipewire-alsa pulseaudio-utils powerdevil plasma-nm chromium chromium-l10n
$CH apt-get install -y --no-install-recommends \
  fonts-noto-cjk fonts-noto-cjk-extra fonts-noto-color-emoji \
  fcitx5 fcitx5-rime fcitx5-config-qt kde-config-fcitx5 \
  fcitx5-frontend-gtk3 fcitx5-frontend-qt6

echo "== C. SOP configuration =="
cat > "$R/etc/systemd/zram-generator.conf" <<'EOF'
[zram0]
zram-size = ram
compression-algorithm = lzo-rle
swap-priority = 100
EOF
cat > "$R/etc/sysctl.d/99-zram.conf" <<'EOF'
vm.swappiness = 120
vm.page-cluster = 0
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
EOF
sed -i 's/^# *\(zh_CN.UTF-8 UTF-8\)/\1/; s/^# *\(en_US.UTF-8 UTF-8\)/\1/' "$R/etc/locale.gen"
$CH locale-gen
chroot "$R" useradd -m -s /bin/bash -G sudo,video,render,audio,input,plugdev,netdev "$DESKTOP_USER" 2>/dev/null || true
echo "$DESKTOP_USER:tyc4a123" | chroot "$R" chpasswd
mkdir -p "$R/etc/sddm.conf.d" "$R/var/lib/sddm"
cat > "$R/etc/sddm.conf.d/10-x11.conf" <<'EOF'
[General]
DisplayServer=x11

[X11]
SessionDir=/usr/share/xsessions
EOF
cat > "$R/var/lib/sddm/state.conf" <<EOF
[Last]
Session=/usr/share/xsessions/plasmax11.desktop
User=$DESKTOP_USER
EOF
chroot "$R" chown -R sddm:sddm /var/lib/sddm
$CH systemctl enable sddm
$CH systemctl mask proc-sys-fs-binfmt_misc.automount
cat > "$R/etc/environment" <<'EOF'
GTK_IM_MODULE=fcitx
QT_IM_MODULE=fcitx
XMODIFIERS=@im=fcitx
SDL_IM_MODULE=fcitx
EOF
U="$R/home/$DESKTOP_USER"
mkdir -p "$U/.local/share/fcitx5" "$U/.config/fcitx5" "$U/.config/autostart"
tar xzf "$ASSETS/rime-ice.tar.gz" -C "$U/.local/share/fcitx5" --strip-components=1 -C "$U/.local/share/fcitx5/rime" 2>/dev/null || \
  { mkdir -p "$U/.local/share/fcitx5/rime"; tar xzf "$ASSETS/rime-ice.tar.gz" -C "$U/.local/share/fcitx5/rime" --strip-components=1; }
cp "$R/usr/share/applications/org.fcitx.Fcitx5.desktop" "$U/.config/autostart/"
cat > "$U/.config/fcitx5/profile" <<'EOF'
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
cat > "$U/.config/plasma-localerc" <<'EOF'
[Formats]
LANG=zh_CN.UTF-8

[Translations]
LANGUAGE=zh_CN:en_US
EOF
cat > "$U/.config/ksplashrc" <<'EOF'
[KSplash]
Engine=none
Theme=None
EOF
cat > "$U/.config/kwinrc" <<'EOF'
[Compositing]
Enabled=false

[Plugins]
blurEnabled=false
EOF
cat > "$U/.config/kdeglobals" <<'EOF'
[KDE]
AnimationDurationFactor=0

[General]
font=Noto Sans CJK SC,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1
fixed=Maple Mono NF CN,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1
EOF
if [ -f "$ASSETS/maple-nf-cn.zip" ]; then
  mkdir -p "$R/usr/local/share/fonts/MapleMono-NF-CN"
  unzip -oq "$ASSETS/maple-nf-cn.zip" -d "$R/usr/local/share/fonts/MapleMono-NF-CN/"
  $CH fc-cache -f >/dev/null 2>&1 || true
fi
# 音频默认路由（移植文档 §12 坑：PipeWire 默认抓 HDMI → 无声）
mkdir -p "$R/etc/wireplumber/wireplumber.conf.d"
cat > "$R/etc/wireplumber/wireplumber.conf.d/51-tyc4a-audio.conf" <<'WPEOF'
monitor.alsa.rules = [
  {
    matches = [ { node.name = "~alsa_output.platform-rk809-sound.*" } ]
    actions = { update-props = {
      node.description = "RK809 扬声器"
      priority.driver = 2000
      priority.session = 2000
    } }
  }
  {
    matches = [ { node.name = "~alsa_output.platform-hdmi-sound.*" } ]
    actions = { update-props = {
      node.description = "HDMI 输出"
      priority.driver = 100
      priority.session = 100
    } }
  }
]
WPEOF

chroot "$R" chown -R "$DESKTOP_USER:$DESKTOP_USER" "/home/$DESKTOP_USER"

echo "== D. cleanup & close =="
: > "$R/etc/machine-id"
rm -f "$R/var/lib/dbus/machine-id"; ln -s /etc/machine-id "$R/var/lib/dbus/machine-id" || true
$CH apt-get clean; rm -rf "$R/var/lib/apt/lists/"* "$R/tmp/"*
sync
umount "$R/dev/pts" "$R/dev" "$R/proc" "$R/sys"
umount "$M" "$R"; rmdir "$M" "$R"; losetup -d "$DEV"; trap - EXIT
echo "DONE: $OUT (flash: rkdeveloptool db loader && wl 0 $OUT && reset)"
