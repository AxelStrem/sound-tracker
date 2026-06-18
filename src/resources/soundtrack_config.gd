class_name STSoundtrackConfig
extends RefCounted

## Loop length in beats (same throughout the soundtrack lifetime)
var loop_beats: int = 32

## Tempo in beats per minute
var bpm: int = 120

## Number of audio tracks available
var track_count: int = 8

## Which bus the Soundtrack bus sends its output to.
## Set to "Music" or similar to route through your game's mix bus.
var soundtrack_target_bus: String = "Master"

## RNG seed — same seed always produces the same arrangement
var rng_seed: int = 0

## Tracks that MUST have an instrument assigned (0-indexed)
var required_tracks: Array[int] = [0]

## Soundtrack bus effects — same format as instrument "effects" array.
## Parsed from soundtrack_config.json, applied to the Soundtrack submix bus.
var effects: Array = []

## Multiband compressor settings (OTT-style pipeline between Mix and Soundtrack).
## Dict with keys: enabled (bool), crossover_low_mid_hz (float),
## crossover_mid_high_hz (float), output_gain_db (float),
## low/mid/high (each a dict of per-band compressor params).
var multiband: Dictionary = {}


static func load_from_json(path: String) -> STSoundtrackConfig:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("SoundtrackConfig: cannot open file: %s" % path)
		return null

	var json = JSON.parse_string(file.get_as_text())
	file.close()

	if json == null:
		push_error("SoundtrackConfig: invalid JSON in: %s" % path)
		return null

	var cfg := STSoundtrackConfig.new()
	cfg.loop_beats = int(json.get("loop_beats", 32))
	cfg.bpm = int(json.get("bpm", 120))
	cfg.track_count = int(json.get("track_count", 8))
	cfg.soundtrack_target_bus = str(json.get("soundtrack_target_bus", "Master"))
	cfg.rng_seed = int(json.get("seed", 0))

	cfg.required_tracks.clear()
	for t in json.get("required_tracks", [0]):
		cfg.required_tracks.append(int(t))

	# Parse Soundtrack bus effects
	for eff_json in json.get("effects", []):
		var entry := {
			"type": str(eff_json.get("type", "")),
			"params": {}
		}
		var params_json = eff_json.get("params", {})
		for param_name in params_json:
			var arr = params_json[param_name]
			if arr is Array and arr.size() >= 4:
				var values: Array[float] = []
				for i in range(4):
					values.append(float(arr[i]))
				entry["params"][str(param_name)] = values
		cfg.effects.append(entry)

	# Parse multiband compressor config
	var mb_json = json.get("multiband", {})
	if mb_json is Dictionary:
		cfg.multiband["enabled"] = bool(mb_json.get("enabled", false))
		cfg.multiband["crossover_low_mid_hz"] = float(mb_json.get("crossover_low_mid_hz", 300.0))
		cfg.multiband["crossover_mid_high_hz"] = float(mb_json.get("crossover_mid_high_hz", 3000.0))
		cfg.multiband["output_gain_db"] = float(mb_json.get("output_gain_db", 0.0))
		cfg.multiband["amount"] = float(mb_json.get("amount", 1.0))
		for band_key in ["low", "mid", "high"]:
			var bdata = mb_json.get(band_key, {})
			if bdata is Dictionary:
				cfg.multiband[band_key] = bdata.duplicate()

	return cfg
