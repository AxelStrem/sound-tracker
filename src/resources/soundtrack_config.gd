class_name SoundtrackConfig
extends RefCounted

## Loop length in beats (same throughout the soundtrack lifetime)
var loop_beats: int = 32

## Tempo in beats per minute
var bpm: int = 120

## Number of audio tracks available
var track_count: int = 8

## RNG seed — same seed always produces the same arrangement
var seed: int = 0

## Tracks that MUST have an instrument assigned (0-indexed)
var required_tracks: Array[int] = [0]

## Soundtrack bus effects — same format as instrument "effects" array.
## Parsed from soundtrack_config.json, applied to the Soundtrack submix bus.
var effects: Array = []


static func load_from_json(path: String) -> SoundtrackConfig:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("SoundtrackConfig: cannot open file: %s" % path)
		return null

	var json = JSON.parse_string(file.get_as_text())
	file.close()

	if json == null:
		push_error("SoundtrackConfig: invalid JSON in: %s" % path)
		return null

	var cfg := SoundtrackConfig.new()
	cfg.loop_beats = int(json.get("loop_beats", 32))
	cfg.bpm = int(json.get("bpm", 120))
	cfg.track_count = int(json.get("track_count", 8))
	cfg.seed = int(json.get("seed", 0))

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

	return cfg
