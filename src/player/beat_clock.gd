class_name STBeatClock
extends Node

# ---------------------------------------------------------------------------
# BeatClock — emits beat-accurate signals based on BPM.
# ---------------------------------------------------------------------------

## Emitted on every beat boundary. `beat_number` is 0-indexed within the loop.
signal beat(beat_number: int)

## Emitted when a loop completes (right after the last beat, before beat 0).
signal loop_finished()

## Beats per minute. Changing this mid-playback takes effect next beat.
@export var bpm: int = 120:
	set(v):
		bpm = maxi(1, v)
		_seconds_per_beat = 60.0 / float(bpm)

## Number of beats in one loop.
@export var loop_beats: int = 32

## Current beat position within the loop (0-indexed).
var current_beat: int = 0

## Fractional position within the current beat (0.0 .. 1.0).
## Smoothly interpolates between beats for animation use.
var beat_fraction: float = 0.0

## Elapsed time in seconds since playback started.
var elapsed: float = 0.0

var _seconds_per_beat: float
var _accumulator: float = 0.0
var _playing: bool = false


func _ready() -> void:
	_seconds_per_beat = 60.0 / float(bpm)


func start() -> void:
	_playing = true
	_accumulator = 0.0
	current_beat = 0
	elapsed = 0.0


func stop() -> void:
	_playing = false


func reset() -> void:
	_accumulator = 0.0
	current_beat = 0
	elapsed = 0.0


func _process(delta: float) -> void:
	if not _playing:
		return

	elapsed += delta
	_accumulator += delta

	# Fire beats for each elapsed beat duration
	while _accumulator >= _seconds_per_beat:
		_accumulator -= _seconds_per_beat

		beat.emit(current_beat)

		current_beat += 1
		if current_beat >= loop_beats:
			current_beat = 0
			loop_finished.emit()

	beat_fraction = _accumulator / _seconds_per_beat
