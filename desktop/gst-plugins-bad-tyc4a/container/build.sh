#!/bin/bash
# Runs inside the Debian 13 container: take Debian's own source package
# of gst-plugins-bad, add the one upstream fix, build the binary
# packages. Output in /work/out (the host's out/).
#
# The fix is recorded the way Debian records changes to a source package:
# a new entry in debian/changelog and a quilt patch in debian/patches/,
# so the resulting package says where it comes from:
#
#   apt changelog gstreamer1.0-plugins-bad
#   /usr/share/doc/gstreamer1.0-plugins-bad/changelog.Debian.gz
#
# The paths in the fix have the prefix of the upstream repository
# ("subprojects/gst-plugins-bad/"), the source package has the plugin at
# "sys/v4l2codecs/": hence -p3.
set -eu -o pipefail
export DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8
export DEBFULLNAME="tyc4a-build" DEBEMAIL="tyc4a-build@localhost"
JOBS=${JOBS:-10}
FIX=/tyc4a/fix-v4l2codecs-negotiate.patch
# dpkg-source takes the name as it is: with the suffix, or there is none
QUILT_PATCH=90-tyc4a-v4l2codecs-negotiate-with-first-picture.patch

# The version this was made against. A newer Debian revision (a security
# upload, say) is built too, but the result is then not the one that was
# measured on the device.
TESTED_WITH=1.26.2-3+deb13u4

cd /work/out
rm -rf src
mkdir src
cd src
apt-get update -qq
apt-get source -qq gst-plugins-bad1.0
SRC=$(ls -d gst-plugins-bad1.0-*/ | grep -v -E 'orig|debian' | head -1)
cd "$SRC"

VER=$(dpkg-parsechangelog -S Version)
case "$VER" in
*+tyc4a*) echo "the source package is already a tyc4a build ($VER)" >&2; exit 1 ;;
esac
[ "$VER" = "$TESTED_WITH" ] ||
	echo "NOTE: Debian's source package is $VER, the fix was measured with $TESTED_WITH" >&2

# --batch: a file not found is an error, not a question
patch --batch -p3 --dry-run <"$FIX"
patch --batch -p3 <"$FIX"

# The changelog entry is written by hand: with dch, a second call for the
# second bullet would bump the version again (that is how a first build
# ended up as +tyc4a2).
{
	printf '%s (%s+tyc4a1) trixie; urgency=medium\n\n' "$(dpkg-parsechangelog -S Source)" "$VER"
	cat <<'EOT'
  * v4l2codecs: h264, h265: negotiate with the first picture. Upstream
    commit 4360044a32f3 (merge request 12940), first released in 1.28.9.
  * Rebuilt for the Sunniwell TYC4A with this one fix added; built by
    desktop/gst-plugins-bad-tyc4a of the tyc4a-opensource repository.

EOT
	printf ' -- %s <%s>  %s\n\n' "$DEBFULLNAME" "$DEBEMAIL" "$(date -R)"
	cat debian/changelog
} >debian/changelog.new
mv debian/changelog.new debian/changelog
dpkg-source --commit . "$QUILT_PATCH" </dev/null >/dev/null
echo "source package: $(dpkg-parsechangelog -S Version), quilt patch $QUILT_PATCH"

# nice: the build takes all the cores it gets, for a few minutes
nice -n 5 dpkg-buildpackage -b -uc -us -j"$JOBS" 2>&1 | tee /work/out/build.log | tail -20
# dpkg-buildpackage puts its results next to the source; they belong in out/
mv ../*.deb ../*.buildinfo ../*.changes /work/out/
echo "== packages"
ls -l /work/out/*.deb
