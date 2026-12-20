#!/bin/bash
# Put a boot loader FIT on the eMMC of a TYC4A. Run it on the device.
#
#   install-fit.sh check <u-boot.itb>      look at the FIT, touch nothing
#   install-fit.sh dump  [<file>]          save what is at LBA 0x4000 now
#   install-fit.sh write <u-boot.itb>      dump, then write and read back
#
# The FIT sits at LBA 0x4000 (16384, 8 MiB) of the eMMC and has 8 MiB of
# room up to the partition table at 16 MiB. The first stage loader at
# LBA 0x40 is not touched.
#
# Before writing, the current content is saved next to this script as
# fit-before-<date>.itb. To go back to it: dd it to LBA 0x4000.
#
# A FIT that does not start leaves the board without a boot loader, and
# getting out of that needs the Maskrom mode, i.e. opening the case. So
# "write" refuses to run unless the environment says FIT_WRITE_ACK=yes,
# and it does not reboot: look at the result first.
set -euo pipefail

DISK=${DISK:-/dev/mmcblk0}
START=16384			# LBA 0x4000
COUNT=16384			# 8 MiB, up to the partition table at 16 MiB
HERE=$(cd "$(dirname "$0")" && pwd)
FITINFO=$HERE/fit-info.py		# next to it when staged, in ../scripts otherwise
[ -f "$FITINFO" ] || FITINFO=$HERE/../scripts/fit-info.py

die() { echo "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run as root"

# check_disk: the eMMC, and not some other disk
check_disk() {
	[ -b "$DISK" ] || die "$DISK is not a block device"
	[ -b "${DISK}boot0" ] || die "$DISK does not look like an eMMC (no ${DISK}boot0)"
}

# check <fit>: the structure the first stage loader of the board needs.
check() {
	python3 -I - "$FITINFO" "$1" "$((COUNT * 512))" <<'EOF'
import importlib.util, struct, sys

spec = importlib.util.spec_from_file_location('fi', sys.argv[1])
fi = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fi)
path, room = sys.argv[2], int(sys.argv[3])
try:
    with open(path, 'rb') as f:
        d = f.read()
except OSError as e:
    sys.exit('cannot read %s: %s' % (path, e))
problems = []
if len(d) > room:
    problems.append('%d bytes, more than the %d bytes of room' % (len(d), room))
if len(d) < 32 or struct.unpack('>I', d[:4])[0] != 0xD00DFEED:
    problems.append('not a FIT image (no 0xd00dfeed at the start)')
else:
    total, = struct.unpack('>I', d[4:8])
    nodes = dict(fi.walk(d[:total]))
    conf = nodes.get('/configurations/config-1', {})
    images = {p.rsplit('/', 1)[1]: props for p, props in nodes.items()
              if p.startswith('/images/') and p.count('/') == 2}
    want = 'sunniwell,z96a-rk3568-laptop-v2'
    if want.encode() not in conf.get('compatible', b''):
        problems.append('the configuration is not compatible with "%s", '
                        'which the first stage loader looks for' % want)
    load = images.get('u-boot', {}).get('load', b'')
    if len(load) == 8:
        load = struct.unpack('>Q', load)[0]
    elif len(load) == 4:
        load = struct.unpack('>I', load)[0]
    if load != 0x800000:
        problems.append('u-boot loads at %#x, the stock FIT has 0x800000' % load)
    for name in ('u-boot', 'atf-1', 'fdt-1'):
        if name not in images:
            problems.append('no image "%s"' % name)
    end = total
    for props in images.values():
        if 'data-offset' in props:
            offset, size = struct.unpack('>2I', props['data-offset'] + props['data-size'])
            end = max(end, total + offset + size)
    if end > len(d):
        problems.append('payloads reach to %#x, the file ends at %#x' % (end, len(d)))
if problems:
    sys.exit('not a FIT for this board: ' + '; '.join(problems))
print('  a FIT the first stage loader of the board can take')
EOF
	python3 -I "$FITINFO" "$1" | sed 's/^/  /'
}

dump() {
	local out=${1:-$HERE/fit-before-$(date +%Y%m%d-%H%M%S).itb}
	check_disk
	[ -e "$out" ] && die "$out already exists"
	dd if="$DISK" of="$out.part" bs=512 skip=$START count=$COUNT status=none
	sync
	mv "$out.part" "$out"
	echo "saved the current content of LBA $START..$((START + COUNT - 1)) to $out"
	python3 -I "$FITINFO" "$out" | sed 's/^/  /'
}

write() {
	local fit=$1 size padded
	[ -s "$fit" ] || die "FIT not found: $fit"
	[ "${FIT_WRITE_ACK:-}" = yes ] || die "refusing to write: set FIT_WRITE_ACK=yes to confirm it (the content that is there now is saved first)"
	check "$fit"
	size=$(stat -c %s "$fit")
	dump
	# The whole area: the FIT, zeros behind it, so that nothing of the
	# previous one is left.
	padded=$(mktemp "$HERE/.fit-to-write-XXXXXX")
	trap 'rm -f "$padded"' EXIT
	cat "$fit" >"$padded"
	truncate -s $((COUNT * 512)) "$padded"

	echo "writing $size bytes of FIT and zeros up to $((COUNT * 512)) bytes at LBA $START of $DISK"
	dd if="$padded" of="$DISK" bs=512 seek=$START conv=fsync status=none
	sync

	echo "reading back"
	if dd if="$DISK" bs=512 skip=$START count=$COUNT status=none | cmp -s - "$padded"; then
		echo "read back: identical"
	else
		die "read back differs from what was written: put the saved FIT back"
	fi
}

case "${1:-}" in
	check) [ -n "${2:-}" ] || die "usage: $0 check <u-boot.itb>"; check "$2" ;;
	dump)  dump "${2:-}" ;;
	write) [ -n "${2:-}" ] || die "usage: $0 write <u-boot.itb>"; write "$2" ;;
	*) sed -n '/^# /p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
