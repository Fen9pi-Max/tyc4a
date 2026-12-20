-- TYC4A: a Bluetooth headset or speaker that is connected wins over the
-- speakers (priority.session 2000, see main.lua.d/51-tyc4a-rk809-stereo.lua),
-- so that audio follows it and falls back when it disconnects.
-- Added to bluez_monitor.rules, which must not be replaced.

bluez_monitor.rules = bluez_monitor.rules or {}

table.insert(bluez_monitor.rules, {
	matches = {
		{
			{ "node.name", "matches", "bluez_output.*" },
		},
	},
	apply_properties = {
		["priority.session"] = 3000,
		["priority.driver"] = 3000,
	},
})
