#!/bin/bash
# Make a complete initramfs for the new kernel: out/<kernel release>/initrd-<release>.gz
#
#   scripts/make-initrd.sh
#
# It is the init of deploy/initramfs/ on top of a static busybox with
# links for its applets. install-kernel.sh does not need this file: on
# the board it appends the init to the initramfs that is already there.
# The image build uses it, and so does the smoke test of a machine
# without that initramfs.
#
# Needs a static busybox (the package busybox-static) on the host.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
REL=${REL:-$(for d in "$TOP"/out/*/; do [ -f "$d/VERSION" ] && basename "$d"; done | sort -V | tail -1)}
STAGE=$TOP/out/$REL
BUSYBOX=${BUSYBOX:-$(command -v busybox || true)}

[ -f "$STAGE/init-addon-$REL.cpio.gz" ] || { echo "no staged kernel for $REL, run scripts/build.sh stage first" >&2; exit 1; }
file -b "$BUSYBOX" 2>/dev/null | grep -q 'statically linked' || { echo "needs a static busybox (busybox-static)" >&2; exit 1; }

WORK=$(mktemp -d "$TOP/.initrd-XXXXXX")
trap 'rm -rf "$WORK"' EXIT
BASE=$WORK/base
mkdir -p "$BASE/bin" "$BASE/sbin" "$BASE/proc" "$BASE/sys" "$BASE/dev" "$BASE/tmp" "$BASE/run" "$BASE/etc"
cp "$BUSYBOX" "$BASE/bin/busybox"
for applet in $("$BUSYBOX" --list); do
	[ "$applet" = busybox ] || ln -sf busybox "$BASE/bin/$applet"
done

{
	(cd "$BASE" && find . | cpio -o -H newc --owner=+0:+0 2>/dev/null | gzip -9)
	# the next archive starts on a four byte boundary
	head -c 4 /dev/zero
	cat "$STAGE/init-addon-$REL.cpio.gz"
} >"$STAGE/initrd-$REL.gz"

echo "initrd-$REL.gz: $(du -h "$STAGE/initrd-$REL.gz" | cut -f1), $("$BUSYBOX" --list | wc -l) applets of $BUSYBOX and the init of deploy/initramfs/"
