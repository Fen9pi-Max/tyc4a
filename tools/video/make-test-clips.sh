#!/bin/bash
# Synthetic test clips for the video path of the TYC4A: testsrc2 moving
# patterns, H.264 and H.265, 1080p60 and 1080p30, and one 1920x1088 clip.
# The last is there because the GStreamer decoder elements copy every frame
# in software when the picture height is not a multiple of 16: 1080 and
# 1088 lines therefore show whether a path is limited by decoding or by
# that copy.
#
#   make-test-clips.sh [directory]        default /usr/local/share/tyc4a-test
#
# Needs ffmpeg. x265 encodes at about 5 frames per second on this board, so
# the two H.265 clips take six minutes.
set -eu
out=${1:-/usr/local/share/tyc4a-test}
mkdir -p "$out"
gen() {	# name codec size rate seconds
	local name=$1.mp4
	[ -s "$out/$name" ] && { echo "have $name"; return; }
	printf '%-20s ' "$name"
	ffmpeg -nostdin -loglevel error -y -f lavfi -i "testsrc2=size=$3:rate=$4" \
		-f lavfi -i "sine=frequency=440:sample_rate=48000" -t "$5" \
		-c:v "$2" -preset veryfast -pix_fmt yuv420p -c:a aac -b:a 96k -shortest "$out/$name"
	ffprobe -v error -select_streams v:0 -show_entries stream=codec_name,width,height,r_frame_rate -of csv=p=0 "$out/$name"
}
gen h264-1080p60 libx264 1920x1080 60 20
gen h264-1080p30 libx264 1920x1080 30 20
gen h264-1088p60 libx264 1920x1088 60 20
gen h265-1080p60 libx265 1920x1080 60 20
gen h265-1080p30 libx265 1920x1080 30 20
