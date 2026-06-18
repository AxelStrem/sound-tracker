class_name Arranger
extends RefCounted

const _Arr = preload("res://src/resources/arrangement.gd")
const _SC = preload("res://src/resources/soundtrack_config.gd")
const _ID = preload("res://src/resources/instrument_data.gd")

# ---------------------------------------------------------------------------
# Arranger — generates arrangements from instruments using seed-based RNG,
# then scores them for pulse alignment and note harmony.
# ---------------------------------------------------------------------------

var _instruments: Array = []
var _config  ## SoundtrackConfig
var _rng: RandomNumberGenerator

# Lookup cache built during scoring
var _inst_map: Dictionary = {}     # instrument_id -> InstrumentData
var _snippet_map: Dictionary = {}  # "inst_id/snip_id" -> SnippetDef
var _snip_beats: Dictionary = {}   # "inst_id/snip_id" -> beats


func _rng_pick(arr: Array):
	if arr.is_empty():
		return null
	return arr[_rng.randi() % arr.size()]


## Pick from `arr` weighted by each element's `.probability` property.
## Elements with probability ≤ 0 are excluded. Returns null if none eligible.
func _rng_pick_weighted(arr: Array):
	var total: float = 0.0
	var eligible: Array = []
	for elem in arr:
		var w: float = elem.get("probability") if "probability" in elem else 1.0
		if w > 0.0:
			eligible.append(elem)
			total += w
	if eligible.is_empty():
		return null
	if total <= 0.0:
		return eligible[_rng.randi() % eligible.size()]

	var r := _rng.randf() * total
	var accum: float = 0.0
	for elem in eligible:
		var w: float = elem.get("probability") if "probability" in elem else 1.0
		accum += w
		if r <= accum:
			return elem
	return eligible[eligible.size() - 1]  # float rounding safety


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

func setup(instruments: Array, cfg) -> void:
	_instruments = instruments
	_config = cfg
	_build_lookups()


func generate_candidates(count: int, rng_seed: int) -> Array:
	"""Generate `count` arrangement candidates from the given seed.
	Returns array sorted by total_score descending."""
	_rng = RandomNumberGenerator.new()
	_rng.seed = rng_seed

	var results: Array = []
	for _i in range(count):
		var candidate = _generate_one()
		if candidate != null:
			results.append(candidate)

	results.sort_custom(func(a, b): return a.total_score() > b.total_score())
	return results


func score_arrangement(arrangement) -> Dictionary:
	"""Score an existing arrangement. Returns {pulse: float, harmony: float}."""
	var pulse := _score_pulse(arrangement)
	var harmony := _score_harmony(arrangement)
	return {"pulse": pulse, "harmony": harmony}


# ---------------------------------------------------------------------------
# Phase 1 — Instrument → Track assignment
# ---------------------------------------------------------------------------

func _generate_one():
	var assigned_ids: Array = []
	var track_inst: Dictionary = {}  # track_index -> InstrumentData

	# --- Required tracks first (in random order) ---
	var required = _config.required_tracks.duplicate()
	# Fisher-Yates shuffle using our seeded RNG (not global)
	for i in range(required.size() - 1, 0, -1):
		var j := _rng.randi() % (i + 1)
		var tmp = required[i]
		required[i] = required[j]
		required[j] = tmp
	for track in required:
		if track < 0 or track >= _config.track_count:
			continue
		var candidates := _get_instrument_candidates(track, assigned_ids)
		if candidates.is_empty():
			return null  # impossible config, discard candidate
		var req_inst = _rng_pick_weighted(candidates)
		if req_inst == null:
			return null
		track_inst[track] = req_inst
		assigned_ids.append(req_inst.id)

	# --- Optional tracks (50% chance each) ---
	for track in range(_config.track_count):
		if track in track_inst:
			continue
		if _rng.randf() > 0.5:
			continue
		var candidates := _get_instrument_candidates(track, assigned_ids)
		if candidates.is_empty():
			continue
		var opt_inst = _rng_pick_weighted(candidates)
		if opt_inst == null:
			continue
		track_inst[track] = opt_inst
		assigned_ids.append(opt_inst.id)

	if track_inst.is_empty():
		return null

	# --- Build TrackArrangement with snippet slots ---
	var arrangement = _Arr.new()
	arrangement.loop_beats = _config.loop_beats
	arrangement.bpm = _config.bpm

	for track in track_inst:
		var instrument = track_inst[track]
		var slots = _fill_track(instrument)
		if slots == null:
			return null  # couldn't fill, discard this candidate

		var ta = _Arr.TrackArrangement.new()
		ta.track_index = track
		ta.instrument_id = instrument.id
		ta.slots = slots
		arrangement.tracks.append(ta)

	# --- Score ---
	var scores := score_arrangement(arrangement)

	var cand := _Arr.ArrangementCandidate.new()
	cand.arrangement = arrangement
	cand.pulse_score = scores["pulse"]
	cand.harmony_score = scores["harmony"]
	return cand


# ---------------------------------------------------------------------------
# Phase 2 — Snippet layout filler
# ---------------------------------------------------------------------------

func _fill_track(inst):
	"""Try to fill the track with snippets summing to loop_beats.
	Uses random backtracking; returns null if no fill found after attempts."""
	const MAX_ATTEMPTS := 200

	for _attempt in range(MAX_ATTEMPTS):
		var slots: Array = []
		var beat := 0
		var ok := true

		while beat < _config.loop_beats:
			var remaining = _config.loop_beats - beat
			var candidates: Array = []
			for snip in inst.snippets:
				if snip.beats <= remaining:
					candidates.append(snip)

			if candidates.is_empty():
				ok = false
				break

			var snip = _rng_pick_weighted(candidates)
			if snip == null:
				ok = false
				break
			var offset = snip.offsets[_rng.randi() % snip.offsets.size()]

			var slot := _Arr.SnippetSlot.new()
			slot.snippet_id = snip.id
			slot.offset = offset
			slot.start_beat = beat
			slots.append(slot)

			beat += snip.beats

		if ok and beat == _config.loop_beats:
			return slots

	return null


# ---------------------------------------------------------------------------
# Instrument candidate filtering
# ---------------------------------------------------------------------------

func _get_instrument_candidates(track: int, assigned_ids: Array) -> Array:
	var candidates: Array = []
	for inst in _instruments:
		if inst.id in assigned_ids:
			continue
		if not track in inst.allowed_tracks:
			continue

		# Check incompatibility (both directions)
		var blocked := false
		for assigned_id in assigned_ids:
			if assigned_id in inst.incompatible:
				blocked = true
				break
			var assigned_inst = _inst_map.get(assigned_id)
			if assigned_inst and inst.id in assigned_inst.incompatible:
				blocked = true
				break
		if blocked:
			continue

		candidates.append(inst)
	return candidates


# ---------------------------------------------------------------------------
# Scoring — Pulse alignment
# ---------------------------------------------------------------------------

func _score_pulse(arrangement) -> float:
	var loop_beats = arrangement.loop_beats
	var total_penalty := 0.0
	var conflict_beats := 0

	for beat in range(loop_beats):
		var pulses: Array = []
		for track in arrangement.tracks:
			for slot in track.slots:
				if _is_slot_active_at(slot, track.instrument_id, beat):
					var snip = _get_snippet(track.instrument_id, slot.snippet_id)
					if snip == null:
						continue
					var rel = beat - slot.start_beat
					if rel < snip.pulse.size():
						pulses.append(snip.pulse[rel])

		if pulses.size() <= 1:
			continue

		conflict_beats += 1
		var mean := 0.0
		for p in pulses:
			mean += float(p)
		mean /= float(pulses.size())

		var variance := 0.0
		for p in pulses:
			var d := float(p) - mean
			variance += d * d
		variance /= float(pulses.size())

		const MAX_VARIANCE := 20.25  # theoretical max for [0,9] range
		total_penalty += variance / MAX_VARIANCE

	if conflict_beats == 0:
		return 1.0
	return maxf(0.0, 1.0 - total_penalty / float(conflict_beats))


# ---------------------------------------------------------------------------
# Scoring — Note harmony
# ---------------------------------------------------------------------------

# Circle-of-fifths distance penalty weights (distance 0 = unison, 6 = tritone)
const COF_PENALTY := [0.0, 0.05, 0.2, 0.4, 0.6, 0.85, 1.0]

func _score_harmony(arrangement) -> float:
	var loop_beats = arrangement.loop_beats
	var total_penalty := 0.0
	var pair_count := 0

	for beat in range(loop_beats):
		# Collect all sounding notes at this beat: [{midi, inst_id}]
		var all_notes: Array = []
		for track in arrangement.tracks:
			for slot in track.slots:
				if _is_slot_active_at(slot, track.instrument_id, beat):
					var snip = _get_snippet(track.instrument_id, slot.snippet_id)
					if snip == null:
						continue
					var rel = beat - slot.start_beat
					var notes_dict = snip.get_notes_for_offset(slot.offset)
					var notes: Array = notes_dict.get(rel, [])
					for n in notes:
						all_notes.append({"midi": int(n), "inst": track.instrument_id})

		# Score every cross-instrument pair at this beat
		for i in range(all_notes.size()):
			for j in range(i + 1, all_notes.size()):
				if all_notes[i]["inst"] == all_notes[j]["inst"]:
					continue  # same instrument — allow any combination

				pair_count += 1
				var n1: int = all_notes[i]["midi"]
				var n2: int = all_notes[j]["midi"]
				var semitones := absi(n1 - n2)
				if semitones == 0:
					continue  # unison / octave equivalence

				var pc1 := n1 % 12
				var pc2 := n2 % 12
				var cof_dist := _cof_distance(pc1, pc2)
				var max_oct := maxi(n1 / 12.0, n2 / 12.0)

				var penalty = COF_PENALTY[cof_dist]

				# Small intervals in low octaves are harsh
				if semitones <= 2:
					if max_oct <= 2:
						penalty *= 3.0
					elif max_oct <= 4:
						penalty *= 1.5

				# 1-semitone intervals always somewhat harsh
				if semitones == 1:
					penalty *= 1.5

				total_penalty += penalty

	if pair_count == 0:
		return 1.0
	return maxf(0.0, 1.0 - total_penalty / float(pair_count))


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _cof_distance(pc1: int, pc2: int) -> int:
	"""Distance on the circle of fifths (0-6)."""
	var pos1 := (pc1 * 7) % 12
	var pos2 := (pc2 * 7) % 12
	var dist := absi(pos1 - pos2)
	if dist > 6:
		dist = 12 - dist
	return dist


func _is_slot_active_at(slot, instrument_id: String, beat: int) -> bool:
	if beat < slot.start_beat:
		return false
	var b := _get_snippet_beats(instrument_id, slot.snippet_id)
	return beat < slot.start_beat + b


func _get_snippet(instrument_id: String, snippet_id: String):
	return _snippet_map.get("%s/%s" % [instrument_id, snippet_id])


func _get_snippet_beats(instrument_id: String, snippet_id: String) -> int:
	return _snip_beats.get("%s/%s" % [instrument_id, snippet_id], 0)


func _build_lookups() -> void:
	_inst_map.clear()
	_snippet_map.clear()
	_snip_beats.clear()
	for inst in _instruments:
		_inst_map[inst.id] = inst
		for snip in inst.snippets:
			var key := "%s/%s" % [inst.id, snip.id]
			_snippet_map[key] = snip
			_snip_beats[key] = snip.beats


# ---------------------------------------------------------------------------
# Convenience static — generate from paths
# ---------------------------------------------------------------------------

static func generate_from_paths(instrument_paths: Array, config_path: String,
		candidate_count: int = 20) -> Array:
	var config := _SC.load_from_json(config_path)
	if config == null:
		return []

	var instruments: Array = []
	for ip in instrument_paths:
		var inst := _ID.load_from_json(ip)
		if inst:
			instruments.append(inst)

	if instruments.is_empty():
		push_error("Arranger: no instruments loaded")
		return []

	var arranger = load("res://src/core/arranger.gd").new()
	arranger.setup(instruments, config)
	return arranger.generate_candidates(candidate_count, config.rng_seed)
