#!/bin/sh
# Boot a kernel with kexec and leave the boot loader alone.
#
#   ./kexec-boot.sh <Image> <dtb>
#
# Only from a kernel with kexec support: the 6.18 one has it, the 5.10 one
# has not. Nothing on the boot partition is changed, so a kernel that
# panics comes back up with the installed kernel through panic=15. One
# that hangs needs a power cycle, and then starts the installed kernel
# as well.
#
# <dtb> has to be the tree the new kernel expects, completed with the
# memory size and the reserved regions of the running system: see
# scripts/make-kexec-dtb.py on the build host. If the new kernel brings
# its own modules, run install-kernel.sh first so that they are on disk.
set -eu

IMAGE=${1:-}
DTB=${2:-}

[ -f "$IMAGE" ] && [ -f "$DTB" ] || { echo "usage: $0 <Image> <dtb>" >&2; exit 2; }
[ -e /proc/sys/kernel/kexec_loaded ] || {
	echo "this kernel ($(uname -r)) has no kexec support" >&2; exit 1; }
command -v kexec >/dev/null 2>&1 || {
	echo "kexec is missing: apt-get install kexec-tools" >&2; exit 1; }
case "$(cat /proc/cmdline)" in
*panic=*) ;;
*) echo "no panic= argument on this kernel: a panic would not reboot" >&2 ;;
esac

echo "running kernel:  $(uname -r)"
echo "modules on disk: $(ls /lib/modules | tr '\n' ' ')"
echo "the new kernel takes over after a clean shutdown; reconnect afterwards"

kexec -l "$IMAGE" --dtb="$DTB" --reuse-cmdline
sync
# systemd shuts the system down and then starts the kernel loaded above
systemctl kexec
