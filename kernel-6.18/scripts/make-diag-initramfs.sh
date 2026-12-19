#!/bin/bash
# Pack the diagnostic initramfs: a static busybox and deploy/diag/init.
# The result goes to out/diag/diag.cpio.gz for scripts/make-diag-sd.sh.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
OUT=$TOP/out/diag
BB=$(command -v busybox || true)

[ -n "$BB" ] || { echo "busybox is missing" >&2; exit 1; }
if ldd "$BB" >/dev/null 2>&1; then
	echo "the busybox on this host is dynamically linked, the initramfs needs a static one" >&2
	exit 1
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/proc" "$WORK/sys" "$WORK/dev" "$WORK/run"
cp "$BB" "$WORK/bin/busybox"
# init is a shell script: the kernel has to find its interpreter before
# anything else exists
ln -s busybox "$WORK/bin/sh"
install -m 755 "$TOP/deploy/diag/init" "$WORK/init"

mkdir -p "$OUT"
(cd "$WORK" && find . | cpio -o -H newc --quiet | gzip -9) > "$OUT/diag.cpio.gz"
echo "diag initramfs: $OUT/diag.cpio.gz ($(stat -c %s "$OUT/diag.cpio.gz") bytes, $($BB | head -1 | cut -d' ' -f1,2))"
