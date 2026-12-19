#!/bin/sh
# charge-led v3 — drives the three charge LEDs from the CHARGER CHIP's live
# register state (i2cget on reg 0x20), bypassing the bq25700 psy whose regmap
# cache goes stale (0x20 is not marked volatile in this driver).
#   bit15 AC_STAT (adapter present)   bit10 IN_FCHRG (fast charging active)
# Self-heal: on replug the charge-enable path zeroes ICHG (reg 0x02) and never
# rewrites it — rewrite 2.5A (0x09c0) whenever adapter is present but ICHG==0.
#   charge-led-l (red,   GPIO4_C3) : low battery (<15%) while discharging
#   charge-led-g (green, GPIO4_C4) : fast charging
#   charge-led-w (white, GPIO4_C2) : adapter present, not charging (full)
BAT=/sys/class/power_supply/cw2015-battery
L=/sys/class/leds/charge-led-l/brightness
G=/sys/class/leds/charge-led-g/brightness
W=/sys/class/leds/charge-led-w/brightness

set3() { echo "$1" > "$L" 2>/dev/null; echo "$2" > "$G" 2>/dev/null; echo "$3" > "$W" 2>/dev/null; }

hex() { printf '%d' "0x$1"; }

while :; do
	s=$(i2cget -y -f 5 0x6b 0x20 w 2>/dev/null)   # e.g. 0x8c00
	s=${s#0x}
	st=$(hex "${s:-0}")
	ac=$(( st >> 15 & 1 ))
	fchrg=$(( st >> 10 & 1 ))

	if [ "$ac" = 1 ] && [ "$fchrg" = 0 ]; then
		# adapter present but not charging: repair a zeroed ICHG setpoint
		ichg=$(i2cget -y -f 5 0x6b 0x02 w 2>/dev/null)
		if [ "$ichg" = "0x0000" ]; then
			i2cset -y -f 5 0x6b 0x02 0x09c0 w 2>/dev/null
		fi
	fi

	# Input current guard: the driver re-writes 3.2A on every attach event.
	# On a plain USB host port (SDP: DCP=0, ~500-900mA) that browns the bus
	# out and cycles the link; re-assert a safe 500mA input limit each poll.
	if [ "$ac" = 1 ]; then
		dcp=$(grep -c "DCP=1" /sys/class/extcon/extcon0/state 2>/dev/null)
		if [ "${dcp:-0}" = "0" ]; then
			i2cset -y -f 5 0x6b 0x3f 0x0a00 w 2>/dev/null
		fi
	fi

	if [ "$ac" = 1 ] && [ "$fchrg" = 1 ]; then
		set3 0 255 0
	elif [ "$ac" = 1 ]; then
		set3 0 0 255
	else
		cap=$(cat $BAT/capacity 2>/dev/null)
		if [ -n "$cap" ] && [ "$cap" -lt 15 ] 2>/dev/null; then
			set3 255 0 0
		else
			set3 0 0 0
		fi
	fi
	sleep 3
done
