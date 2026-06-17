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

	return cfg
