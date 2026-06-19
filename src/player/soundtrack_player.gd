class_name STSoundtrackPlayer
extends Node

# ---------------------------------------------------------------------------
# SoundtrackPlayer — runtime playback of an arrangement.
#
# Manages a pool of AudioStreamPlayer nodes per track, handles level
# switching with drop-in/drop-out support.
# ---------------------------------------------------------------------------

signal level_changed(new_level: int)

## Maximum concurrent AudioStreamPlayer instances per track (for overlapping tails).
const PLAYER_POOL_SIZE := 4

var arrangement  ## STArrangement

var config  ## STSoundtrackConfig
var instruments: Array = []

var current_level: int = 1
var playing: bool = false

# Internal state
var _beat_clock  ## STBeatClock
var _inst_map: Dictionary = {}       # instrument_id -> STInstrumentData
var _snippet_map: Dictionary = {}    # "inst_id/snip_id" -> SnippetDef
var _snip_beats: Dictionary = {}     # "inst_id/snip_id" -> beats

# Pool: track_index -> Array[AudioStreamPlayer]
var _player_pools: Array[Array] = []
# Busy tracking: player -> slot info (for debug)
var _busy_players: Dictionary = {}

# Preloaded audio cache: path -> AudioStream
var _audio_cache: Dictionary = {}

# Level switching state
var _pending_level: int = -1
var _pending_since_beat: int = -1  ## Beat when next_level() was called

# Per-track mute (track_index -> bool). Muted tracks don't produce audio.
var _track_muted: Dictionary = {}

# ---------------------------------------------------------------------------
# Global modulation parameters — set these from outside to animate effects.
# p1, p2 are piped into every effect parameter as:  value = base + p1*p1_coef + p2*p2_coef
# ---------------------------------------------------------------------------
var modulation_p1: float = 0.0
var modulation_p2: float = 0.0

var _last_p1: float = 0.0
var _last_p2: float = 0.0


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

func setup(_arrangement, _config, _instruments: Array) -> void:
	arrangement = _arrangement
	config = _config
	instruments = _instruments

	STTrackBusSetup.setup(config.track_count, arrangement, instruments, config.rng_seed, config)
	_build_lookups()
	_create_player_pools()
	_create_beat_clock()


func _process(_delta: float) -> void:
	if modulation_p1 != _last_p1 or modulation_p2 != _last_p2:
		_last_p1 = modulation_p1
		_last_p2 = modulation_p2
		STTrackBusSetup.update_modulation(modulation_p1, modulation_p2)


func _build_lookups() -> void:
	_inst_map.clear()
	_snippet_map.clear()
	_snip_beats.clear()
	for inst in instruments:
		_inst_map[inst.id] = inst
		for snip in inst.snippets:
			var key := "%s/%s" % [inst.id, snip.id]
			_snippet_map[key] = snip
			_snip_beats[key] = snip.beats


func _create_player_pools() -> void:
	# Remove any existing player children
	for child in get_children():
		if child is AudioStreamPlayer:
			child.queue_free()

	_player_pools.clear()
	_player_pools.resize(config.track_count)

	for track in range(config.track_count):
		var pool: Array[AudioStreamPlayer] = []
		for _i in range(PLAYER_POOL_SIZE):
			var player := AudioStreamPlayer.new()
			player.bus = STTrackBusSetup.track_bus_name(track)
			player.finished.connect(_on_player_finished.bind(player, track))
			add_child(player)
			pool.append(player)
		_player_pools[track] = pool


func _create_beat_clock() -> void:
	if _beat_clock:
		_beat_clock.queue_free()

	_beat_clock = STBeatClock.new()
	_beat_clock.bpm = config.bpm
	_beat_clock.loop_beats = config.loop_beats
	_beat_clock.beat.connect(_on_beat)
	_beat_clock.loop_finished.connect(_on_loop_finished)
	add_child(_beat_clock)


# ---------------------------------------------------------------------------
# Playback control
# ---------------------------------------------------------------------------

func play() -> void:
	playing = true
	_beat_clock.start()


func stop() -> void:
	playing = false
	_beat_clock.stop()
	_stop_all_players()


func next_level() -> void:
	if _pending_level >= 0:
		return  # already pending
	_pending_level = current_level + 1
	_pending_since_beat = _beat_clock.current_beat if _beat_clock else 0


## Mute or unmute a single track by index. Muted tracks produce no audio.
func set_track_muted(track_index: int, muted: bool) -> void:
	_track_muted[track_index] = muted


## Returns true if the given track is currently muted.
func is_track_muted(track_index: int) -> bool:
	return _track_muted.get(track_index, false)


## Mute or unmute ALL tracks at once.
func set_all_tracks_muted(muted: bool) -> void:
	for t in arrangement.tracks:
		_track_muted[t.track_index] = muted


# ---------------------------------------------------------------------------
# Beat handling
# ---------------------------------------------------------------------------

func _on_beat(beat_number: int) -> void:
	if not playing:
		return

	var is_first_beat_of_new_level := false

	# Check if we just switched levels (loop_finished fires before beat 0)
	if beat_number == 0 and _pending_level < 0 and current_level > 1:
		# This is the first beat after a level switch that was processed in loop_finished
		# Actually, loop_finished sets _pending_level = -1 after advancing.
		# We track this differently.
		pass

	for track in arrangement.tracks:
		if _track_muted.get(track.track_index, false):
			continue

		for slot in track.slots:
			if slot.start_beat != beat_number:
				continue

			var inst = _inst_map.get(track.instrument_id)
			if inst == null:
				continue

			var snip_beats := _get_snippet_beats(track.instrument_id, slot.snippet_id)
			var is_end_aligned: bool = slot.start_beat + snip_beats == arrangement.loop_beats

			# Determine drop mode
			var is_drop_out: bool = false
			var is_drop_in: bool = false
			var level_for_audio: int = current_level

			# Drop-in: first beat of new level, snippet starts at loop start
			if beat_number == 0 and _level_just_switched:
				is_drop_in = true
				is_first_beat_of_new_level = true

			# Drop-out: snippet ends at loop boundary AND switch was requested
			# before or at the start of this snippet
			if is_end_aligned and _pending_level >= 0:
				if _pending_since_beat <= slot.start_beat:
					is_drop_out = true

			_play_slot(track.track_index, inst, slot, level_for_audio, is_drop_out, is_drop_in)

	if is_first_beat_of_new_level:
		_level_just_switched = false


var _level_just_switched: bool = false


func _on_loop_finished() -> void:
	if _pending_level >= 0:
		current_level = _pending_level
		_pending_level = -1
		_pending_since_beat = -1
		_level_just_switched = true
		level_changed.emit(current_level)


# ---------------------------------------------------------------------------
# Audio playback per slot
# ---------------------------------------------------------------------------

func _play_slot(track_index: int, inst, slot,
		level: int, is_drop_out: bool, is_drop_in: bool) -> void:
	var path = inst.resolve_audio(slot.snippet_id, slot.offset, level, is_drop_out, is_drop_in)
	if path.is_empty():
		return

	var player := _acquire_player(track_index)
	if player == null:
		push_warning("SoundtrackPlayer: no free player for track %d" % track_index)
		return

	var stream := _load_audio(path)
	if stream == null:
		_release_player(track_index, player)
		return

	player.stream = stream
	player.play()

	_busy_players[player] = {
		"track": track_index,
		"slot": slot,
		"inst_id": inst.id
	}


func _acquire_player(track_index: int) -> AudioStreamPlayer:
	if track_index >= _player_pools.size():
		return null
	var pool: Array = _player_pools[track_index]
	for player in pool:
		if not player.playing:
			return player
	return null  # all busy


func _release_player(_track_index: int, player: AudioStreamPlayer) -> void:
	player.stop()
	player.stream = null
	_busy_players.erase(player)


func _on_player_finished(player: AudioStreamPlayer, track_index: int) -> void:
	_release_player(track_index, player)


func _stop_all_players() -> void:
	for pool in _player_pools:
		for player in pool:
			player.stop()
			player.stream = null
	_busy_players.clear()


# ---------------------------------------------------------------------------
# Audio loading with cache
# ---------------------------------------------------------------------------

func _load_audio(path: String) -> AudioStream:
	if path in _audio_cache:
		return _audio_cache[path]

	# Try ResourceLoader first (works in editor and for imported resources in .pck)
	var stream: AudioStream = load(path)

	# Fallback: in exported builds, audio files live alongside the executable
	# and Godot's import pipeline isn't available. Load directly from the filesystem.
	if stream == null:
		stream = _load_audio_direct(path)

	if stream:
		_audio_cache[path] = stream
	else:
		push_warning("SoundtrackPlayer: failed to load audio: %s" % path)

	return stream


## Direct filesystem loading for exported builds where audio is outside the .pck.
## .ogg and .mp3 are loaded natively by ResourceLoader even at runtime;
## .wav requires raw PCM loading because Godot's import pipeline isn't available.
func _load_audio_direct(path: String) -> AudioStream:
	# res:// paths fall back to the filesystem automatically in exported builds.
	# FileAccess can read the raw file even when it's not in the .pck.
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null

	var ext := path.get_extension().to_lower()
	match ext:
		"wav":
			var bytes := file.get_buffer(file.get_length())
			file.close()
			var stream := AudioStreamWAV.new()
			stream.data = bytes
			return stream
		_:
			# .ogg and .mp3 should already succeed via load() above;
			# other formats aren't supported for direct loading.
			file.close()
			return null


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _get_snippet_beats(instrument_id: String, snippet_id: String) -> int:
	return _snip_beats.get("%s/%s" % [instrument_id, snippet_id], 0)


func clear_audio_cache() -> void:
	_audio_cache.clear()
