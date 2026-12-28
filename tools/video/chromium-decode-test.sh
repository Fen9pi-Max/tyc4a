#!/bin/sh
# Chromium playing a clip, on the device, measured without anyone at the
# screen: is the video playing, which decoder did it take (from its log),
# how many frames a second it goes through, and how much CPU time the
# browser processes use while it plays.
#
#   chromium-decode-test.sh [clip] [extra flags for Chromium]
#
# Default clip: /home/z/Videos/tyc4a-test/h264-1080p30.mp4.
#
# Chromium is started the way the desktop starts it: /usr/bin/chromium,
# which reads /etc/chromium.d, so what tyc4a-tuning puts there is in
# effect. To measure the other way round, give Chromium a flag that
# forces it, for example:
#
#   chromium-decode-test.sh "" --disable-accelerated-video-decode
#
# The clip plays in an app window in a looping <video> element (the way
# a web page plays it). The page writes the state of the video into the
# window title: position, paused, frames it has been through, frames
# dropped, and an error code if there is one. The title is read here at
# two moments ten seconds apart.
#
# The desktop may be locked and the screensaver may cover the window:
# Chromium is told not to slow down covered windows, so the video plays
# on. The screen shows nothing of it: what this says is about the decoder
# and the CPU, not about the picture. And when nothing is drawn, the
# video is not decoded at full rate: the frames a second reported here
# are a lower bound of what the decoder can do.
#
# The CPU time is the sum over all processes of the browser (user and
# system time) between the two moments, in percent of one core; then the
# four processes that take the most.
#
# Sound is muted on the way out (--mute-audio); the page itself does not
# mute the video, because a muted video that is not seen is not decoded.
#
# Runs as root, in a running X desktop session of the user z. Needs
# xdotool and xprop. Writes only to /run/user/1000 (the profile, the
# log) and leaves nothing running.
set -u
USER_NAME=z
UID_Z=$(id -u "$USER_NAME")
CLIP=${1:-/home/z/Videos/tyc4a-test/h264-1080p30.mp4}
[ $# -gt 0 ] && shift
[ -r "$CLIP" ] || { echo "clip not readable: $CLIP" >&2; exit 1; }
for tool in xdotool xprop; do
	command -v "$tool" >/dev/null || { echo "needs $tool (apt install $tool)" >&2; exit 1; }
done

# the display of the running desktop session
SESSION_PID=$(pgrep -u "$USER_NAME" -x xfce4-session | head -1)
[ -n "$SESSION_PID" ] || { echo "no desktop session of $USER_NAME running" >&2; exit 1; }
getenv() { tr '\0' '\n' </proc/$SESSION_PID/environ | sed -n "s/^$1=//p" | head -1; }
DISPLAY=$(getenv DISPLAY); XAUTHORITY=$(getenv XAUTHORITY)
RUNTIME=$(getenv XDG_RUNTIME_DIR); DBUS=$(getenv DBUS_SESSION_BUS_ADDRESS)
export DISPLAY XAUTHORITY
[ -n "$DISPLAY" ] || { echo "the session is not on X (no DISPLAY)" >&2; exit 1; }

W=$(mktemp -d "$RUNTIME/tyc4a-chromium-XXXXXX")
PROFILE=$W/profile
cat >"$W/page.html" <<EOF
<!doctype html><meta charset="utf-8"><title>tyc4a decode test</title>
<style>body{margin:0;background:#000}video{width:100vw;height:100vh}</style>
<video id="v" src="file://$CLIP" autoplay loop></video>
<script>
const v = document.getElementById("v");
function show() {
  const q = v.getVideoPlaybackQuality();
  const err = v.error ? " ERR=" + v.error.code + ":" + v.error.message : "";
  document.title = "T pos=" + v.currentTime.toFixed(1) + "s paused=" + v.paused +
    " frames=" + q.totalVideoFrames + " dropped=" + q.droppedVideoFrames +
    " " + v.videoWidth + "x" + v.videoHeight + " vis=" + document.visibilityState + err;
}
setInterval(show, 250); show();
v.addEventListener("error", show);
</script>
EOF
chown -R "$USER_NAME" "$W"
LOG=$W/chromium.log

# the processes of this browser instance, each with its CPU time so far
# (user + system, in clock ticks) and what it is
browser_ticks() {
	for p in /proc/[0-9]*; do
		[ "$(stat -c %u "$p" 2>/dev/null)" = "$UID_Z" ] || continue
		cmd=$(tr '\0' ' ' <"$p/cmdline" 2>/dev/null) || continue
		case "$cmd" in
		*"$PROFILE"*) ;;
		*) continue ;;
		esac
		case "$cmd" in
		*--type=gpu-process*) what=gpu ;;
		*--type=renderer*) what=renderer ;;
		*--type=utility*) what=utility ;;
		*--type=*) what=helper ;;
		*) what=browser ;;
		esac
		# /proc/<pid>/stat: pid (comm) state ppid pgrp session tty tpgid
		# flags minflt cminflt majflt cmajflt utime stime ...
		set -- $(sed 's/^.*) //' "$p/stat" 2>/dev/null)
		[ $# -ge 13 ] || continue
		echo "${p#/proc/} $(( ${12} + ${13} )) $what"
	done | sort
}
page_state() {
	for win in $(xdotool search --name '^T pos=' 2>/dev/null); do
		xprop -id "$win" WM_NAME 2>/dev/null | sed -E 's/^WM_NAME\([^)]*\) = "(.*)"/\1/'
	done | head -1
}
kill_browser() {
	kill $LAUNCHER 2>/dev/null
	for p in /proc/[0-9]*; do
		[ "$(stat -c %u "$p" 2>/dev/null)" = "$UID_Z" ] || continue
		grep -a -q -- "$PROFILE" "$p/cmdline" 2>/dev/null && kill "${p#/proc/}" 2>/dev/null
	done
}

runuser -u "$USER_NAME" -- env DISPLAY="$DISPLAY" XAUTHORITY="$XAUTHORITY" \
	XDG_RUNTIME_DIR="$RUNTIME" DBUS_SESSION_BUS_ADDRESS="$DBUS" \
	chromium --user-data-dir="$PROFILE" --no-first-run --no-default-browser-check \
	--enable-logging=stderr --v=0 \
	--vmodule='*v4l2*=2,*V4L2*=2,*vaapi*=1,*video_decoder*=1,*decoder_stream*=1,*gpu_video*=1,*image_processor*=2,*ImageProcessor*=2,*vda_helpers*=2,*frame_pool*=1,*fourcc*=1,*video_frame_mapper*=2,*dmabuf_video_frame_mapper*=2,*frame_resource*=1' \
	--disable-backgrounding-occluded-windows --disable-renderer-backgrounding \
	--autoplay-policy=no-user-gesture-required \
	--mute-audio --app="file://$W/page.html" "$@" >"$LOG" 2>&1 &
LAUNCHER=$!
trap 'kill_browser; rm -rf "$W"' EXIT

sleep 10
browser_ticks >"$W/t1"; s1=$(page_state)
sleep 10
browser_ticks >"$W/t2"; s2=$(page_state)

echo "== flags of the browser process: from /etc/chromium.d first, then the ones this test adds"
for p in /proc/[0-9]*; do
	cmd=$(tr '\0' ' ' <"$p/cmdline" 2>/dev/null) || continue
	case "$cmd" in
	runuser*) continue ;;	# the launcher of this test
	*"$PROFILE"*--app*)
		printf '%s\n' "${cmd#*chrome }" | fold -s -w 150
		break ;;
	esac
done

echo "== the video, from the window title"
echo "  10 s: ${s1:-no window with the state in its title found}"
echo "  20 s: ${s2:-no window with the state in its title found}"
frames() { printf '%s' "$1" | sed -n 's/.* frames=\([0-9]*\).*/\1/p'; }
if [ -n "$s1" ] && [ -n "$s2" ]; then
	f1=$(frames "$s1"); f2=$(frames "$s2")
	[ -n "$f1" ] && [ -n "$f2" ] &&
		echo "  frames a second between the two: $(( (f2 - f1) / 10 ))"
fi

echo "== decoder, from the log ($(grep -a -c 'ImageProcessor error' "$LOG") x 'ImageProcessor error')"
grep -a -i -E "v4l2|vaapi|/dev/video|video.?decoder|image.?processor|frame.?pool|fourcc" "$LOG" |
	sed -E 's/^\[[0-9]+:[0-9]+:[0-9]+[0-9\/:. ]*//' | cut -c1-190 | head -60

echo "== CPU time of the browser processes between the two moments"
CLK=$(getconf CLK_TCK)
join "$W/t1" "$W/t2" |
	awk -v clk="$CLK" '{ d = $4 - $2; printf "%7.1f%%  %-9s pid %s\n", d / clk / 10 * 100, $5, $1 }' |
	sort -rn >"$W/cpu"
awk '{ t += $1 } END { printf "%7.1f%%  total, %d processes (100%% is one core)\n", t, NR }' "$W/cpu"
	head -4 "$W/cpu"
KEEP=/run/user/1000/tyc4a-chromium-last.log
cp "$LOG" "$KEEP" && chmod 644 "$KEEP" && echo "log kept as $KEEP"
