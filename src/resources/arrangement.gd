# ---------------------------------------------------------------------------
# Arrangement data model — all classes in one file (only one class_name allowed)
# ---------------------------------------------------------------------------
class_name STArrangement
extends RefCounted

# =========================================================================
# Inner class — SnippetSlot
# =========================================================================
class SnippetSlot extends RefCounted:

	var snippet_id: String = ""
	var offset: int = 0         ## Pitch offset in semitones (0-11)
	var start_beat: int = 0     ## Beat index within the loop where this snippet begins


# =========================================================================
# Inner class — TrackArrangement
# =========================================================================
class TrackArrangement extends RefCounted:

	var track_index: int = 0
	var instrument_id: String = ""
	var slots: Array = []

	## Total beats covered by all slots (should equal loop_beats for a filled track).
	func total_beats(snippet_map: Dictionary) -> int:
		var total := 0
		for slot in slots:
			var key := "%s/%s" % [instrument_id, slot.snippet_id]
			var snip = snippet_map.get(key)
			if snip:
				total += snip.beats
		return total


# =========================================================================
# Arrangement fields & methods
# =========================================================================

var tracks: Array = []
var loop_beats: int = 32
var bpm: int = 120

## Get track arrangement by index, or null.
func get_track(index: int):
	for t in tracks:
		if t.track_index == index:
			return t
	return null


# =========================================================================
# Inner class — ArrangementCandidate
# =========================================================================
class ArrangementCandidate extends RefCounted:

	var arrangement  ## STArrangement
	var pulse_score: float = 0.0      ## 0-1, higher = better pulse alignment
	var harmony_score: float = 0.0    ## 0-1, higher = better note harmony

	func total_score() -> float:
		return (pulse_score + harmony_score) / 2.0
