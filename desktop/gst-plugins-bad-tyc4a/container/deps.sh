#!/bin/bash
# Runs inside the Debian 13 container, once: install what it takes to
# build gst-plugins-bad1.0. The container is then saved as an image by
# ../build.sh, so this is not repeated on every build.
#
# Nothing here is specific to the TYC4A. "deb-src" is switched on in
# the sources because the package is built from Debian's own source.
set -eu
export DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8

sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/debian.sources
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
	build-essential devscripts quilt dpkg-dev fakeroot xz-utils \
	libdistro-info-perl	# dch checks the distribution name against it
apt-get build-dep -y -qq gst-plugins-bad1.0
# 450 MB of downloaded .deb files: installed already, only in the way
rm -f /var/cache/apt/archives/*.deb
echo "build dependencies installed"
