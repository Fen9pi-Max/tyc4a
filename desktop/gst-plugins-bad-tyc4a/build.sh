#!/bin/bash
# Rebuild Debian 13's gstreamer1.0-plugins-bad with one upstream fix, on
# the build host, in a native arm64 Debian 13 container.
#
#   build.sh              # result in out/*.deb, log in out/build.log
#
# Why: Debian 13 ships GStreamer 1.26.2, whose v4l2codecs decoders
# (H.264, H.265) copy every frame of a 1080p stream in software. The fix
# is upstream (commit 4360044a32f3), but only from 1.28.9 on. See README.md.
#
# The build dependencies (about 700 packages, a quarter of an hour) are
# installed once and kept as the docker image tyc4a/gst-plugins-bad-deps:trixie.
# Delete that image to start over:
#
#   docker rmi tyc4a/gst-plugins-bad-deps:trixie
#
# What goes out to the network: Debian's package mirrors (deb.debian.org),
# nothing else.
set -euo pipefail

DIR=$(cd "$(dirname "$0")" && pwd)
IMAGE=tyc4a/gst-plugins-bad-deps:trixie
JOBS=${JOBS:-10}
export JOBS

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
	echo "== first run: installing the build dependencies into $IMAGE"
	cid=$(docker run -d -v "$DIR:/tyc4a:ro" debian:trixie-slim sleep infinity)
	trap 'docker rm -f "$cid" >/dev/null 2>&1 || true' EXIT
	docker exec "$cid" bash /tyc4a/container/deps.sh
	docker commit "$cid" "$IMAGE" >/dev/null
	docker rm -f "$cid" >/dev/null
	trap - EXIT
fi

mkdir -p "$DIR/out"
docker run --rm -v "$DIR:/tyc4a:ro" -v "$DIR/out:/work/out" \
	-e JOBS "$IMAGE" bash /tyc4a/container/build.sh
