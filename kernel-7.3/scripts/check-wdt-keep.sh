#!/bin/bash
# Do the ioctl numbers of wdt-keep.py match the kernel's? Without a board
# and without touching a watchdog: a small C program prints them as the
# kernel headers of this tree define them, the script prints what it
# computed, and the two have to be the same.
#
#   scripts/check-wdt-keep.sh [<wdt-keep.py>]
#
# The argument is for trying the check itself on a changed copy.
#
# The first version of wdt-keep.py had them wrong (the direction bits were
# not shifted), and the check that should have caught it stopped with an
# error before printing its result. So: this here fails when it cannot say.
set -euo pipefail

TOP=$(cd "$(dirname "$0")/.." && pwd)
KEEPER=${1:-$TOP/deploy/wdt-keep.py}
SRC=$TOP/linux
UAPI=$SRC/include/uapi
[ -f "$UAPI/linux/watchdog.h" ] || { echo "no kernel source in $SRC, run scripts/prepare-tree.sh first" >&2; exit 1; }
command -v cc >/dev/null || { echo "needs a C compiler" >&2; exit 1; }
command -v python3 >/dev/null || { echo "needs python3" >&2; exit 1; }

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cat >"$W/real.c" <<'EOF'
#include <stdio.h>
#include <linux/watchdog.h>
int main(void)
{
	printf("WDIOC_SETTIMEOUT 0x%08X\n", (unsigned int)WDIOC_SETTIMEOUT);
	printf("WDIOC_KEEPALIVE 0x%08X\n", (unsigned int)WDIOC_KEEPALIVE);
	return 0;
}
EOF
# -Wno-cpp: the uapi headers warn against use from user space; that is what this does on purpose
cc -Wall -Werror -Wno-cpp -I"$UAPI/asm-generic" -I"$UAPI" -o "$W/real" "$W/real.c"
"$W/real" >"$W/real.txt"
python3 -I "$KEEPER" --ioctl-numbers >"$W/script.txt"

echo "kernel headers:"; sed 's/^/  /' "$W/real.txt"
echo "wdt-keep.py:";   sed 's/^/  /' "$W/script.txt"
if cmp -s "$W/real.txt" "$W/script.txt"; then
	echo "ok: the ioctl numbers of wdt-keep.py are those of the kernel headers"
else
	echo "FAIL: they differ" >&2
	exit 1
fi
