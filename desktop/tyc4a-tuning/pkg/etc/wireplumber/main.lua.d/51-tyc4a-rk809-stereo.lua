-- TYC4A: the RK809 codec is the sound card of the laptop. Its I2S link
-- offers up to 8 channels while the analog path has 2; without the
-- channel count PipeWire opens aux0..aux7 and the analog output stays
-- silent. It also has to win against HDMI as the default sink.
-- These are added to alsa_monitor.rules; the table must not be replaced,
-- that would drop the defaults of WirePlumber.

alsa_monitor.rules = alsa_monitor.rules or {}

table.insert(alsa_monitor.rules, {
	matches = {
		{
			{ "node.name", "matches", "alsa_output.platform-rk809-*" },
		},
	},
	apply_properties = {
		["audio.channels"] = 2,
		["audio.position"] = "FL,FR",
		["api.alsa.pcm.channels"] = 2,
		["channelmix.upmix"] = false,
		["priority.session"] = 2000,
		["priority.driver"] = 2000,
		["node.description"] = "Speakers and headphones",
	},
})

table.insert(alsa_monitor.rules, {
	matches = {
		{
			{ "node.name", "matches", "alsa_input.platform-rk809-*" },
		},
	},
	apply_properties = {
		["audio.channels"] = 2,
		["audio.position"] = "FL,FR",
		["api.alsa.pcm.channels"] = 2,
		["node.description"] = "Microphone",
	},
})

table.insert(alsa_monitor.rules, {
	matches = {
		{
			{ "node.name", "matches", "alsa_output.*hdmi*" },
		},
	},
	apply_properties = {
		["priority.session"] = 100,
		["priority.driver"] = 100,
	},
})
