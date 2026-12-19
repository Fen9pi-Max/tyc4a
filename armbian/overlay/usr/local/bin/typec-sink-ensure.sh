#!/bin/sh
# Ensure Type-C lands in sink role at boot. The husb311 CC evaluation
# mis-declares [source] roughly half the time; a fresh rebind re-rolls it.
# Stop conditions: role == sink, OR source is real OTG (vbus5v0_typec1 enabled).
VREG=$(grep -l vbus5v0_typec1 /sys/class/regulator/*/name 2>/dev/null | head -1 | xargs -r dirname)
i=0
while [ $i -lt 8 ]; do
	role=$(cat /sys/class/typec/port0/power_role 2>/dev/null)
	case "$role" in
		"[sink]"*)
			exit 0
			;;
		"[source]"*)
			state=$(cat "$VREG/state" 2>/dev/null)
			[ "$state" = "enabled" ] && exit 0   # real OTG source, leave it
			;;
	esac
	i=$((i+1))
	echo 5-004e > /sys/bus/i2c/drivers/husb311/unbind 2>/dev/null
	sleep 2
	echo 5-004e > /sys/bus/i2c/drivers/husb311/bind 2>/dev/null
	sleep 4
done
