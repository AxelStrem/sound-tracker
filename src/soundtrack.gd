# ---------------------------------------------------------------------------
# Soundtrack — global autoload singleton
#
# Public API:
#   Soundtrack.configure("res://config/soundtrack_config.json")
#   Soundtrack.load_instruments(["res://instruments/kick.json", ...])
#   Soundtrack.generate_candidates(count=20) -> Array[STArrangement.ArrangementCandidate]
#   Soundtrack.set_arrangement(candidate_or_arrangement)
#   Soundtrack.play()
#   Soundtrack.stop()
#   Soundtrack.next_level()
#   Soundtrack.get_state() -> Dictionary
# ---------------------------------------------------------------------------

extends Node

signal level_changed(new_level: int)



var config  ## STSoundtrackConfig
var instruments: Array = []
var current_arrangement  ## STArrangement
var current_candidates: Array = []

var _player  ## STSoundtrackPlayer
var _initialized: bool = false


# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

func configure(config_path: String) -> void:
	config = STSoundtrackConfig.load_from_json(config_path)
	if config == null:
		push_error("Soundtrack: failed to load config from: %s" % config_path)


func load_instruments(paths: Array) -> void:
	instruments.clear()
	for p in paths:
		var inst := STInstrumentData.load_from_json(p)
		if inst:
			instruments.append(inst)
		else:
			push_error("Soundtrack: failed to load instrument: %s" % p)


# ---------------------------------------------------------------------------
# Generation
# ---------------------------------------------------------------------------

func generate_candidates(count: int = 20) -> Array:
	_ensure_ready()
	if config == null or instruments.is_empty():
		push_error("Soundtrack: call configure() and load_instruments() first")
		return []

	var arranger := STArranger.new()
	arranger.setup(instruments, config)
	current_candidates = arranger.generate_candidates(count, config.rng_seed)
	return current_candidates


func generate_one():
	_ensure_ready()
	if config == null or instruments.is_empty():
		push_error("Soundtrack: call configure() and load_instruments() first")
		return null

	var arranger := STArranger.new()
	arranger.setup(instruments, config)
	var results := arranger.generate_candidates(1, config.rng_seed)
	if results.size() > 0:
		return results[0]
	return null


func score_arrangement(arr) -> Dictionary:
	_ensure_ready()
	if config == null or instruments.is_empty():
		return {"pulse": 0.0, "harmony": 0.0}

	var arranger := STArranger.new()
	arranger.setup(instruments, config)
	return arranger.score_arrangement(arr)


# ---------------------------------------------------------------------------
# Playback
# ---------------------------------------------------------------------------

func set_arrangement(arr) -> void:
	_set_arrangement_internal(arr.arrangement if arr else arr)


func play() -> void:
	if _player == null:
		push_error("Soundtrack: call set_arrangement() first")
		return
	_player.play()


func stop() -> void:
	if _player:
		_player.stop()


## Set the volume (dB) of the Soundtrack's output. This adjusts the
## game's target bus (e.g. "Music") — not Soundtrack's internal buses.
func set_volume_db(db: float) -> void:
	var target = config.soundtrack_target_bus if config else "Master"
	var idx := AudioServer.get_bus_index(target)
	if idx >= 0:
		AudioServer.set_bus_volume_db(idx, db)
		if OS.is_debug_build():
			print("Soundtrack: %s volume = %+.1f dB" % [target, db])


## Print the current volume (dB) of the output bus. Useful for verifying
## that runtime routing is correct when the Audio tab shows nothing.
func log_volume() -> void:
	var target = config.soundtrack_target_bus if config else "Master"
	var idx := AudioServer.get_bus_index(target)
	if idx >= 0:
		var db := AudioServer.get_bus_volume_db(idx)
		print("Soundtrack: output bus '%s' (index %d) is at %+.1f dB" % [target, idx, db])
		# Also show Master for sanity
		var m_idx := AudioServer.get_bus_index("Master")
		if m_idx >= 0 and m_idx != idx:
			print("Soundtrack: Master bus (index %d) is at %+.1f dB" % [m_idx, AudioServer.get_bus_volume_db(m_idx)])
	else:
		push_error("Soundtrack: output bus '%s' not found in AudioServer." % [target])


func next_level() -> void:
	if _player:
		_player.next_level()


# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

func get_state() -> Dictionary:
	return {
		"playing": _player.playing if _player else false,
		"current_level": _player.current_level if _player else 1,
		"current_beat": _player._beat_clock.current_beat if _player and _player._beat_clock else 0,
		"beat_fraction": _player._beat_clock.beat_fraction if _player and _player._beat_clock else 0.0,
		"loop_beats": config.loop_beats if config else 32,
		"bpm": config.bpm if config else 120,
	}


## Get the currently playing arrangement (read-only). Returns null if nothing is set.
func get_current_arrangement():
	return current_arrangement


## Set modulation parameters in real time (p1, p2 feed into effect chains).
func set_modulation(p1: float, p2: float) -> void:
	if _player:
		_player.modulation_p1 = p1
		_player.modulation_p2 = p2


## Mute or unmute a single track by index (0-based). Muted tracks produce no audio.
func set_track_muted(track_index: int, muted: bool) -> void:
	if _player:
		_player.set_track_muted(track_index, muted)


## Returns true if the given track is currently muted.
func is_track_muted(track_index: int) -> bool:
	if _player:
		return _player.is_track_muted(track_index)
	return false


## Mute or unmute ALL tracks at once.
func set_all_tracks_muted(muted: bool) -> void:
	if _player:
		_player.set_all_tracks_muted(muted)


## Get the best candidate from the last generation run.
func get_best_candidate():
	if current_candidates.size() > 0:
		return current_candidates[0]
	return null


## Get the Nth candidate (useful when caller wants to cycle through arrangements).
func get_candidate(index: int):
	if index >= 0 and index < current_candidates.size():
		return current_candidates[index]
	return null


# ---------------------------------------------------------------------------
# Internal
# ---------------------------------------------------------------------------

func _ensure_ready() -> void:
	if _initialized:
		return
	_initialized = true


func _set_arrangement_internal(arr) -> void:
	if arr == null:
		return

	current_arrangement = arr

	# Create or reset player
	if _player:
		_player.stop()
		_player.queue_free()

	_player = STSoundtrackPlayer.new()
	_player.setup(arr, config, instruments)
	_player.level_changed.connect(_on_level_changed)
	add_child(_player)


func _on_level_changed(new_level: int) -> void:
	print("Soundtrack: level changed to %d" % new_level)
	level_changed.emit(new_level)
