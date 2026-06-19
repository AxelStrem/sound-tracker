class_name STInstrumentData
extends RefCounted

# ---------------------------------------------------------------------------
# SnippetDef — definition of one snippet within an instrument
# ---------------------------------------------------------------------------
class SnippetDef:
	var id: String = ""
	var beats: int = 1              ## Duration in beats
	var pulse: Array = []            ## Pulse intensity per beat (0-9)
	var notes: Dictionary = {}       ## beat(int) -> Array[int] (MIDI note numbers)
	var offsets: Array = [0]        ## Available pitch offsets (semitones)
	var levels: Array = [1]         ## Available levels
	var silence_levels: Array = []  ## Levels that are explicitly silent (empty)
	var probability: float = 1.0    ## Weight for random selection (0 = disabled)

	## Return note dict with notes shifted by `offset` semitones.
	func get_notes_for_offset(offset: int) -> Dictionary:
		if offset == 0:
			return notes
		var shifted := {}
		for beat in notes:
			shifted[beat] = []
			for n in notes[beat]:
				shifted[beat].append(n + offset)
		return shifted

	## Check if a given level should be silent.
	func is_silence_level(level: int) -> bool:
		return level in silence_levels


# ---------------------------------------------------------------------------
# InstrumentData
# ---------------------------------------------------------------------------

## Base path for audio files. Defaults to "res://audio/" but is automatically
## inferred from the first instrument JSON path (works correctly when the
## project is used as a submodule at e.g. "res://addons/sound-tracker/").
static var audio_base_path := "res://audio/"

var id: String = ""
var name: String = ""
var allowed_tracks: Array = []        ## Track indices this instrument may use
var incompatible: Array = []           ## Instrument ids incompatible with this one
var snippets: Array = []

## Weight for random instrument selection (0 = never chosen, higher = more likely).
var probability: float = 1.0

## Audio manifest built from disk scan.
## Structure: snippet_id -> offset -> level -> { "main": path, "drop_out": path, "drop_in": path }
## Only entries whose files exist on disk are included.
var audio_manifest: Dictionary = {}

## Raw effects data from JSON.
## Each entry: { "type": "eq6", "params": { "band_0_db": [mean,std,p1,p2], ... } }
var effects: Array = []


# ---------------------------------------------------------------------------
# Static helpers
# ---------------------------------------------------------------------------

static func _parse_int_array(raw) -> Array:
	var out: Array = []
	if raw is Array:
		for v in raw:
			out.append(int(v))
	return out


static func _parse_pulse(raw: String) -> Array:
	var out: Array = []
	for ch in raw:
		if ch >= "0" and ch <= "9":
			out.append(ch.to_int())
	return out


static func _parse_notes(raw: String) -> Dictionary:
	## Format: "beat:note1,note2|beat:note3"
	var out := {}
	if raw.is_empty():
		return out
	for part in raw.split("|"):
		var colon := part.find(":")
		if colon == -1:
			continue
		var beat := int(part.substr(0, colon))
		var note_strs := part.substr(colon + 1).split(",")
		var notes: Array = []
		for ns in note_strs:
			var stripped := ns.strip_edges()
			if not stripped.is_empty():
				notes.append(int(stripped))
		out[beat] = notes
	return out


# ---------------------------------------------------------------------------
# Loading
# ---------------------------------------------------------------------------

static func load_from_json(path: String) -> STInstrumentData:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("InstrumentData: cannot open: %s" % path)
		return null

	var json = JSON.parse_string(file.get_as_text())
	file.close()

	if json == null:
		push_error("InstrumentData: invalid JSON in: %s" % path)
		return null

	# Infer audio base path from the instrument JSON location.
	# E.g. "res://addons/sound-tracker/instruments/acid.json" → "res://addons/sound-tracker/audio/"
	# E.g. "res://instruments/acid.json" → "res://audio/"
	var up_two := path.get_base_dir().get_base_dir()
	audio_base_path = up_two.path_join("audio") + "/"

	var inst := STInstrumentData.new()
	inst.id = str(json.get("id", ""))
	inst.name = str(json.get("name", inst.id))
	inst.allowed_tracks = _parse_int_array(json.get("allowed_tracks", []))
	inst.probability = maxf(0.0, float(json.get("probability", 1.0)))

	for s in json.get("incompatible", []):
		inst.incompatible.append(str(s))

	for snip_json in json.get("snippets", []):
		var snip := SnippetDef.new()
		snip.id = str(snip_json.get("id", ""))
		snip.pulse = _parse_pulse(str(snip_json.get("pulse", "")))
		snip.beats = int(snip_json.get("beats", 0))
		# Auto-derive beats from pulse length if not explicitly provided
		if snip.beats <= 0 and snip.pulse.size() > 0:
			snip.beats = snip.pulse.size()
		snip.notes = _parse_notes(str(snip_json.get("notes", "")))
		snip.offsets = _parse_int_array(snip_json.get("offsets", [0]))
		snip.levels = _parse_int_array(snip_json.get("levels", [1]))
		snip.silence_levels = _parse_int_array(snip_json.get("silence_levels", []))
		snip.probability = maxf(0.0, float(snip_json.get("probability", 1.0)))
		inst.snippets.append(snip)

	# Parse effects (if present)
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
		inst.effects.append(entry)

	inst._build_audio_manifest()
	return inst


# ---------------------------------------------------------------------------
# Audio manifest builder — scans disk for audio files.
# Discovers offsets and levels from folder structure automatically.
# After building, populates snip.offsets and snip.levels from discovered data
# if they were not explicitly provided in the JSON.
# ---------------------------------------------------------------------------

const AUDIO_EXTENSIONS := ["ogg", "wav", "mp3"]

func _build_audio_manifest() -> void:
	audio_manifest.clear()
	var base := audio_base_path.path_join(id) + "/"

	for snip in snippets:
		var snip_manifest := {}
		var discovered_offsets: Array[int] = []
		var discovered_levels: Array[int] = []

		# Scan offset directories under audio/{inst_id}/{snip_id}/
		var snip_dir := "%s%s/" % [base, snip.id]
		var offsets := _list_subdirs(snip_dir)
		if offsets.is_empty():
			continue

		for offset_str in offsets:
			if not offset_str.is_valid_int():
				continue
			var offset := int(offset_str)
			var offset_dir := "%s%s/%d/" % [base, snip.id, offset]
			var offset_manifest := {}

			# Scan level files: l{level}.ogg, l{level}_drop_out.ogg, l{level}_drop_in.ogg
			var files := _list_files(offset_dir)
			var levels_for_offset: Array[int] = []

			# Collect all level numbers from filenames
			for fname in files:
				# Match l<num> or l<num>_drop_out or l<num>_drop_in
				if not fname.begins_with("l"):
					continue
				var rest := fname.substr(1)  # strip 'l'
				var num_str := ""
				for ch in rest:
					if ch >= "0" and ch <= "9":
						num_str += ch
					else:
						break
				if num_str.is_empty():
					continue
				var level := int(num_str)
				if level <= 0:
					continue
				if level not in levels_for_offset:
					levels_for_offset.append(level)

			levels_for_offset.sort()

			for level in levels_for_offset:
				var entry := {}

				var main_path = _find_file(offset_dir + "l%d." % level)
				if not main_path.is_empty():
					entry["main"] = main_path

				var drop_out_path = _find_file(offset_dir + "l%d_drop_out." % level)
				if not drop_out_path.is_empty():
					entry["drop_out"] = drop_out_path

				var drop_in_path = _find_file(offset_dir + "l%d_drop_in." % level)
				if not drop_in_path.is_empty():
					entry["drop_in"] = drop_in_path

				if not entry.is_empty():
					offset_manifest[level] = entry

			if not offset_manifest.is_empty():
				snip_manifest[offset] = offset_manifest
				if offset not in discovered_offsets:
					discovered_offsets.append(offset)
				for lvl in levels_for_offset:
					if lvl not in discovered_levels:
						discovered_levels.append(lvl)

		if not snip_manifest.is_empty():
			audio_manifest[snip.id] = snip_manifest

		# Populate snippet offsets/levels from discovered data if not user-provided
		discovered_offsets.sort()
		discovered_levels.sort()

		if snip.offsets.is_empty() or snip.offsets == [0]:
			snip.offsets = discovered_offsets
		if snip.levels.is_empty() or snip.levels == [1]:
			snip.levels = discovered_levels


# Scan a directory for subdirectories (returns their names, not full paths).
func _list_subdirs(dir_path: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry_name := dir.get_next()
	while entry_name != "":
		if dir.current_is_dir() and not entry_name.begins_with("."):
			out.append(entry_name)
		entry_name = dir.get_next()
	dir.list_dir_end()
	return out


# Scan a directory for files (returns filenames only).
func _list_files(dir_path: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry_name := dir.get_next()
	while entry_name != "":
		if not dir.current_is_dir():
			out.append(entry_name)
		entry_name = dir.get_next()
	dir.list_dir_end()
	return out


func _find_file(path_no_ext: String) -> String:
	for ext in AUDIO_EXTENSIONS:
		var full = path_no_ext + ext
		if FileAccess.file_exists(full):
			return full
	return ""


## Resolve the best audio file for a given snippet/offset/level and drop mode.
## Returns empty string if nothing found.
func resolve_audio(snippet_id: String, offset: int, level: int,
		is_drop_out: bool = false, is_drop_in: bool = false) -> String:
	# Check silence levels first — if this exact level is silent, return empty
	var snip_def := get_snippet_def(snippet_id)
	if snip_def and snip_def.is_silence_level(level):
		return ""

	var snip_manifest: Dictionary = audio_manifest.get(snippet_id, {})
	var offset_manifest: Dictionary = snip_manifest.get(offset, {})

	if offset_manifest.is_empty():
		return ""

	var key := "drop_out" if is_drop_out else ("drop_in" if is_drop_in else "main")
	return _resolve_with_fallback(offset_manifest, level, key, snip_def)


func get_snippet_def(snippet_id: String) -> SnippetDef:
	for snip in snippets:
		if snip.id == snippet_id:
			return snip
	return null


func _resolve_with_fallback(offset_manifest: Dictionary, level: int, key: String,
		snip_def: SnippetDef = null) -> String:
	## Try key at specified level, then "main" at same level, then lower levels.
	## Skips silence_levels during fallback.
	# First pass: try the specific key
	for lvl in range(level, 0, -1):
		if snip_def and snip_def.is_silence_level(lvl):
			continue
		var entry: Dictionary = offset_manifest.get(lvl, {})
		var path: String = entry.get(key, "")
		if not path.is_empty():
			return path

	# Second pass: try "main" as fallback
	for lvl in range(level, 0, -1):
		if snip_def and snip_def.is_silence_level(lvl):
			continue
		var entry: Dictionary = offset_manifest.get(lvl, {})
		var path: String = entry.get("main", "")
		if not path.is_empty():
			return path

	return ""


## Check whether a snippet has any drop_out files.
func has_drop_out(snippet_id: String) -> bool:
	var snip_manifest: Dictionary = audio_manifest.get(snippet_id, {})
	for offset_manifest in snip_manifest.values():
		for entry in offset_manifest.values():
			if "drop_out" in entry:
				return true
	return false


## Check whether a snippet has any drop_in files.
func has_drop_in(snippet_id: String) -> bool:
	var snip_manifest: Dictionary = audio_manifest.get(snippet_id, {})
	for offset_manifest in snip_manifest.values():
		for entry in offset_manifest.values():
			if "drop_in" in entry:
				return true
	return false
