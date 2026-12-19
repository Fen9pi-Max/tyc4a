#!/bin/sh
# Rebuild the deb from pkg/ (run on any Debian/Ubuntu arm64 box)
cd "$(dirname "$0")"
dpkg-deb --root-owner-group --build pkg tyc4a-desktop_1.0.5_arm64.deb
