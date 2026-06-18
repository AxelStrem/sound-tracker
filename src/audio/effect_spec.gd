class_name STEffectSpec
extends RefCounted

# ---------------------------------------------------------------------------
# EffectSpec — central registry of supported audio effect types.
#
# Maps effect type names (as written in instrument JSON) to their
# Godot class and parameter definitions (names, defaults, ranges).
# ---------------------------------------------------------------------------

## Returns the spec Dictionary for a given effect type name, or null.
static func get_spec(effect_type: String):
	return _SPECS.get(effect_type, null)


# ---------------------------------------------------------------------------
# Private registry
# ---------------------------------------------------------------------------

# Each entry:
#   "class"   : Godot class name (String). Empty string = bus-volume special case.
#   "params"  : param_name -> { "default": float, "min": float, "max": float,
#                               "property": String (optional), "band": int (optional) }
#
# "property" means it's a direct property set on the AudioEffect.
# "band"     means it's an EQ band, set via set_band_gain_db(band, value).
# Neither    means it's a special handler (e.g. bus volume).

const _SPECS := {
	# ------------------------------------------------------------------
	# Volume — simple gain control (handled via bus volume, not an AudioEffect)
	# ------------------------------------------------------------------
	"volume": {
		"class": "",
		"params": {
			"gain": { "default": 0.0, "min": -80.0, "max": 24.0 }
		}
	},

	# ------------------------------------------------------------------
	# Compressor — dynamics control
	# ------------------------------------------------------------------
	"compressor": {
		"class": "AudioEffectCompressor",
		"params": {
			"threshold":   { "default": 0.0,  "min": -60.0, "max": 0.0,   "property": "threshold" },
			"ratio":       { "default": 4.0,  "min": 1.0,   "max": 30.0,  "property": "ratio" },
			"attack_us":   { "default": 20.0, "min": 1.0,   "max": 2000.0, "property": "attack_us" },
			"release_ms":  { "default": 250.0,"min": 1.0,   "max": 5000.0, "property": "release_ms" },
			"gain":        { "default": 0.0,  "min": -60.0, "max": 60.0,  "property": "gain" },
			"mix":         { "default": 1.0,  "min": 0.0,   "max": 1.0,   "property": "mix" }
		}
	},

	# ------------------------------------------------------------------
	# Reverb — room/hall simulation
	# ------------------------------------------------------------------
	"reverb": {
		"class": "AudioEffectReverb",
		"params": {
			"room_size":      { "default": 0.8,  "min": 0.0, "max": 1.0,   "property": "room_size" },
			"damping":        { "default": 0.5,  "min": 0.0, "max": 1.0,   "property": "damping" },
			"wet":            { "default": 0.5,  "min": 0.0, "max": 1.0,   "property": "wet" },
			"dry":            { "default": 1.0,  "min": 0.0, "max": 1.0,   "property": "dry" },
			"predelay_msec":  { "default": 150.0,"min": 0.0, "max": 500.0, "property": "predelay_msec" },
			"spread":         { "default": 1.0,  "min": 0.0, "max": 1.0,   "property": "spread" }
		}
	},

	# ------------------------------------------------------------------
	# EQ6 — 6-band equaliser
	# ------------------------------------------------------------------
	"eq6": {
		"class": "AudioEffectEQ6",
		"params": {
			"band_0_db": { "default": 0.0, "min": -24.0, "max": 24.0, "band": 0 },
			"band_1_db": { "default": 0.0, "min": -24.0, "max": 24.0, "band": 1 },
			"band_2_db": { "default": 0.0, "min": -24.0, "max": 24.0, "band": 2 },
			"band_3_db": { "default": 0.0, "min": -24.0, "max": 24.0, "band": 3 },
			"band_4_db": { "default": 0.0, "min": -24.0, "max": 24.0, "band": 4 },
			"band_5_db": { "default": 0.0, "min": -24.0, "max": 24.0, "band": 5 }
		}
	}
}
