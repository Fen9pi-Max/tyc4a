#!/bin/sh
# Pack pkg/ into a .deb. Works on any Debian or Ubuntu machine, the
# package holds scripts and configuration only.
#
#   ./build.sh [output.deb]
#
# Default output: out/tyc4a-tuning_<version>_all.deb
cd "$(dirname "$0")" || exit 1
VERSION=$(sed -n 's/^Version: *//p' pkg/DEBIAN/control)
OUT=${1:-out/tyc4a-tuning_${VERSION}_all.deb}
mkdir -p "$(dirname "$OUT")"
# every script has to parse before it goes into the package (and a test
# may have left bytecode caches next to the scripts: drop them first)
find pkg -name __pycache__ -type d -exec rm -rf {} +
for script in pkg/usr/local/bin/* pkg/usr/lib/systemd/user-environment-generators/* \
		pkg/etc/chromium.d/* pkg/DEBIAN/postinst pkg/DEBIAN/postrm; do
	case "$(head -n 1 "$script")" in
	*python*) python3 -I -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$script" || exit 1 ;;
	*) bash -n "$script" || exit 1 ;;
	esac
done
dpkg-deb --root-owner-group --build pkg "$OUT"
dpkg-deb --info "$OUT" | sed -n 's/^ *Version: */  version /p'
dpkg-deb --contents "$OUT" | awk '{print "  " $NF}' | grep -v ' /$\|/$' | sed 's#^\./##'
