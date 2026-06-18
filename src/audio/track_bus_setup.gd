class_name TrackBusSetup
extends RefCounted

# ---------------------------------------------------------------------------
# TrackBusSetup — creates per-track audio buses, applies effect chains
# from instrument definitions, and supports runtime modulation via two
# global parameters (p1, p2).
#
# Bus topology (multiband disabled):
#   0: Master              ← (your game buses may precede this)
#   N: Soundtrack → [target_bus, default: Master]
#   M: Mix        → Soundtrack
#   K: track_0    → Mix
#   ...
#   K+7: track_7  → Mix
#
# Bus topology (multiband enabled):
#   0: Master
#   N: Soundtrack → [target_bus, default: Master]
#   2: BandLow    → Soundtrack
#   3: BandMid    → Soundtrack
#   4: BandHigh   → Soundtrack
#   5: Mix        → [AudioEffectSend splits to BandLow/Mid/High; no direct send to Soundtrack]
#   6: track_0    → Mix
#   ...
#  13: track_7    → Mix
# (Indices are sequential based on AudioServer.bus_count at creation time;
#  all routing is by bus name so the exact indices don't matter.)
# ---------------------------------------------------------------------------

const SOUNDTRACK_BUS := &"Soundtrack"
const MIX_BUS := &"Mix"
const TRACK_BUS_PREFIX := "track_"
const BAND_LOW_BUS := &"BandLow"
const BAND_MID_BUS := &"BandMid"
const BAND_HIGH_BUS := &"BandHigh"

# Per-track effect chains (populated by setup, read by update_modulation)
static var _chains: Array = []  # Array[PerTrackEffects]

# Band bus indices (set by setup, used by volume control etc.)
static var _band_low_idx: int = -1
static var _band_mid_idx: int = -1
static var _band_high_idx: int = -1


# =========================================================================
# Inner classes
# =========================================================================

## One track's complete effect chain.
class PerTrackEffects extends RefCounted:
	var bus_idx: int
	var bus_name: StringName
	var entries: Array = []  # Array[AppliedEffect]


## One effect in the chain + its parameter bindings.
class AppliedEffect extends RefCounted:
	var audio_effect  ## AudioEffect (null for volume)
	var bindings: Dictionary = {}  ## param_name → ParamBinding
	var bus_idx: int = -1  ## needed for volume (which has no audio_effect)


## How one parameter value is computed.
##   runtime_value = clamp(base + p1*p1_coef + p2*p2_coef, min, max)
class ParamBinding extends RefCounted:
	var base_value: float
	var p1_coef: float
	var p2_coef: float
	var min_val: float
	var max_val: float
	var property_name: String = ""  ## direct property on the AudioEffect
	var band_index: int = -1        ## ≥0 for EQ band parameters


# =========================================================================
# Public API
# =========================================================================

static var _layout_change_count: int = 0

## Create per-track buses and build effect chains based on the arrangement's
## instrument assignments.  Safe to call multiple times (stale buses are
## cleaned up first).
static func setup(track_count: int, arrangement, instruments: Array, rng_seed: int, config = null) -> void:
	# Monitor bus_layout_changed to diagnose editor Audio tab sync issues
	if not AudioServer.bus_layout_changed.is_connected(_on_bus_layout_changed):
		AudioServer.bus_layout_changed.connect(_on_bus_layout_changed)
	_layout_change_count = 0
	print("TrackBusSetup: starting bus setup, AudioServer has %d buses" % AudioServer.bus_count)

	_remove_existing_buses()
	_chains.clear()
	_band_low_idx = -1
	_band_mid_idx = -1
	_band_high_idx = -1

	# Deterministic RNG for parameter sampling
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed

	# Build lookups: track_index → instrument_id  AND  id → InstrumentData
	var track_to_inst: Dictionary = {}
	if arrangement:
		for t in arrangement.tracks:
			track_to_inst[t.track_index] = t.instrument_id

	var inst_map: Dictionary = {}
	for inst in instruments:
		inst_map[inst.id] = inst

	# === Soundtrack bus — create FIRST so sends can target it ===
	var target_bus := _get_target_bus(config)
	var st_idx := AudioServer.bus_count
	AudioServer.add_bus(st_idx)
	AudioServer.set_bus_name(st_idx, SOUNDTRACK_BUS)
	AudioServer.set_bus_send(st_idx, target_bus)

	# === Multiband compressor band buses (between Mix and Soundtrack) ===
	var mb_cfg := _get_multiband_config(config)
	_setup_multiband_bands(mb_cfg)

	# === Mix bus (intermediate, collects tracks) ===
	var mix_idx := AudioServer.bus_count
	AudioServer.add_bus(mix_idx)
	AudioServer.set_bus_name(mix_idx, MIX_BUS)
	if mb_cfg.enabled:
		# Mix splits to band buses via AudioEffectSend.
		# Also keep a quiet dry send as safety — the band sends do the heavy lifting,
		# but if AudioEffectSend fails silently we'd hear nothing at all.
		AudioServer.set_bus_send(mix_idx, SOUNDTRACK_BUS)
		AudioServer.set_bus_volume_db(mix_idx, -48.0)  # barely audible dry fallback
		_setup_multiband_sends(mix_idx, mb_cfg)
	else:
		# Legacy: Mix sends directly to Soundtrack
		AudioServer.set_bus_send(mix_idx, SOUNDTRACK_BUS)

	# Create track buses → send to Mix
	for i in range(track_count):
		var bus_idx := AudioServer.bus_count
		AudioServer.add_bus(bus_idx)
		var bus_name := _track_bus_name(i)
		AudioServer.set_bus_name(bus_idx, bus_name)
		AudioServer.set_bus_send(bus_idx, MIX_BUS)

		var chain := PerTrackEffects.new()
		chain.bus_idx = bus_idx
		chain.bus_name = bus_name

		# Find the instrument assigned to this track
		var inst_id: String = track_to_inst.get(i, "")
		if not inst_id.is_empty():
			var inst = inst_map.get(inst_id)
			if inst and inst.effects.size() > 0:
				for eff_data in inst.effects:
					var applied = _build_effect(bus_idx, eff_data, rng)
					if applied:
						chain.entries.append(applied)

		_chains.append(chain)

	# === Soundtrack bus effects (from soundtrack_config.json) ===
	if config and config.effects.size() > 0:
		var st_bus_idx := _find_bus_index_by_name(SOUNDTRACK_BUS)
		if st_bus_idx >= 0:
			var master_chain := PerTrackEffects.new()
			master_chain.bus_idx = st_bus_idx
			master_chain.bus_name = SOUNDTRACK_BUS
			for eff_data in config.effects:
				var applied = _build_effect(st_bus_idx, eff_data, rng)
				if applied:
					master_chain.entries.append(applied)
			_chains.append(master_chain)

	# === Multiband output gain (applied as final effect on Soundtrack bus) ===
	if mb_cfg.enabled and mb_cfg.output_gain_db != 0.0:
		var st_bus_idx := _find_bus_index_by_name(SOUNDTRACK_BUS)
		if st_bus_idx >= 0:
			_apply_compressor_settings(st_bus_idx, {
				"threshold_db": 0.0,
				"ratio": 1.0,            # gain-only, no compression
				"attack_us": 1.0,
				"release_ms": 1.0,
				"gain_db": mb_cfg.output_gain_db,
				"upward_threshold_db": -80.0,  # disabled
				"upward_ratio": 1.0,
				"upward_attack_us": 5000.0,
				"upward_release_ms": 300.0,
			})

	_dump_bus_topology()


## Push modulation parameters to every bound parameter.
## Call this every frame (or whenever p1/p2 change).
static func update_modulation(p1: float, p2: float) -> void:
	for chain in _chains:
		for applied in chain.entries:
			for binding in applied.bindings.values():
				var value = binding.base_value + p1 * binding.p1_coef + p2 * binding.p2_coef
				value = clamp(value, binding.min_val, binding.max_val)
				_apply_binding(applied, chain.bus_idx, binding, value)


## Returns the bus name for a given track index.
static func track_bus_name(track_index: int) -> StringName:
	return _track_bus_name(track_index)


# =========================================================================
# Private — bus management
# =========================================================================

static func _track_bus_name(track_index: int) -> StringName:
	return "%s%d" % [TRACK_BUS_PREFIX, track_index]


static func _remove_existing_buses() -> void:
	var i := AudioServer.bus_count - 1
	while i >= 0:
		var name := AudioServer.get_bus_name(i)
		if name.begins_with(TRACK_BUS_PREFIX) or name == MIX_BUS or name == SOUNDTRACK_BUS \
			or name == BAND_LOW_BUS or name == BAND_MID_BUS or name == BAND_HIGH_BUS:
			AudioServer.remove_bus(i)
		i -= 1


static func _find_bus_index_by_name(bus_name: StringName) -> int:
	for i in range(AudioServer.bus_count):
		if AudioServer.get_bus_name(i) == bus_name:
			return i
	return -1


## Public: find the Soundtrack bus index (useful for volume control).
static func soundtrack_bus_index() -> int:
	return _find_bus_index_by_name(SOUNDTRACK_BUS)


## Public: find the Mix bus index.
static func mix_bus_index() -> int:
	return _find_bus_index_by_name(MIX_BUS)


## Resolve the target bus from config, defaulting to &"Master".
## If the target bus doesn't exist at runtime, it is created and routed to Master.
## Refuses to return SOUNDTRACK_BUS (would create a self-loop).
static func _get_target_bus(config) -> StringName:
	var target: StringName = &"Master"
	if config and "soundtrack_target_bus" in config:
		var t = config.soundtrack_target_bus
		if t is String and not t.is_empty():
			target = StringName(t)
	# Guard against self-loop: Soundtrack → Soundtrack would cause
	# the audio engine to detect a cycle and mute the bus.
	if target == SOUNDTRACK_BUS:
		push_warning("TrackBusSetup: soundtrack_target_bus cannot be '%s' (self-loop). Falling back to 'Master'." % [SOUNDTRACK_BUS])
		return &"Master"
	# If the target bus doesn't exist at runtime, create it.
	# (Godot's buses/default_bus_layout is editor-only; runtime only has Master
	#  unless the game project explicitly loads a .tres at startup.)
	if _find_bus_index_by_name(target) < 0:
		var idx := AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, target)
		AudioServer.set_bus_send(idx, &"Master")
		print("TrackBusSetup: created output bus '%s' at index %d" % [target, idx])
	return target


## Diagnostic: print the full bus topology to the console.
static func _dump_bus_topology() -> void:
	print("=== Audio Bus Topology ===")
	for i in range(AudioServer.bus_count):
		var bname := AudioServer.get_bus_name(i)
		var send := AudioServer.get_bus_send(i)
		var vol := AudioServer.get_bus_volume_db(i)
		var fx_count := AudioServer.get_bus_effect_count(i)
		var active := AudioServer.is_bus_channel_active(i, 0)
		var peak_l := AudioServer.get_bus_peak_volume_left_db(i, 0)
		var peak_r := AudioServer.get_bus_peak_volume_right_db(i, 0)
		var fx_names: Array[String] = []
		for fi in range(fx_count):
			var efx := AudioServer.get_bus_effect(i, fi)
			fx_names.append(efx.get_class() if efx else "null")
		print("  [%d] %-12s → %-12s  vol=%+.1f dB  active=%s  peak=[%+.1f, %+.1f]  fx=%s" % [i, bname, send, vol, active, peak_l, peak_r, ",".join(fx_names)])
	# Also print the bus count the editor should see
	print("  Total buses: %d (editor Audio tab should show this many)" % AudioServer.bus_count)


## Connected to AudioServer.bus_layout_changed for diagnostics.
static func _on_bus_layout_changed() -> void:
	_layout_change_count += 1
	if _layout_change_count <= 4 or _layout_change_count % 5 == 0:
		print("  [bus_layout_changed #%d] AudioServer now has %d buses" % [_layout_change_count, AudioServer.bus_count])
	print("  AudioEffectSend registered: %s" % ClassDB.class_exists("AudioEffectSend"))
	print("===========================")


# =========================================================================
# Multiband compressor pipeline (OTT-style, Mix → BandLow/Mid/High → Soundtrack)
# =========================================================================

## Lightweight config holder for multiband settings.
class MultibandConfig extends RefCounted:
	var enabled: bool = false
	var crossover_low_mid: float = 300.0   # Hz
	var crossover_mid_high: float = 3000.0  # Hz
	var output_gain_db: float = 0.0
	var amount: float = 1.0  # 0.0 = dry, 1.0 = full OTT

	# Per-band compressor settings (all dB/ratio/µs/ms as floats).
	# These feed the single compressor with downward + upward compression.
	var band: Array[Dictionary] = [
		{"threshold_db": -24.0, "ratio": 8.0, "attack_us": 2000.0, "release_ms": 80.0,
		 "upward_threshold_db": -40.0, "upward_ratio": 3.0, "upward_attack_us": 8000.0, "upward_release_ms": 200.0,
		 "gain_db": 14.0},
		{"threshold_db": -24.0, "ratio": 6.0, "attack_us": 2000.0, "release_ms": 100.0,
		 "upward_threshold_db": -40.0, "upward_ratio": 2.5, "upward_attack_us": 8000.0, "upward_release_ms": 250.0,
		 "gain_db": 12.0},
		{"threshold_db": -28.0, "ratio": 10.0, "attack_us": 1000.0, "release_ms": 60.0,
		 "upward_threshold_db": -44.0, "upward_ratio": 3.5, "upward_attack_us": 5000.0, "upward_release_ms": 150.0,
		 "gain_db": 16.0},
	]


## Extract multiband config from the SoundtrackConfig or return a disabled default.
static func _get_multiband_config(config) -> MultibandConfig:
	var mb := MultibandConfig.new()
	if config == null:
		return mb
	# Access the 'multiband' property on the SoundtrackConfig object
	var data: Dictionary = {}
	if "multiband" in config:
		data = config.multiband
	if data.is_empty():
		return mb

	mb.enabled = bool(data.get("enabled", false))
	if not mb.enabled:
		return mb

	mb.crossover_low_mid = float(data.get("crossover_low_mid_hz", 300.0))
	mb.crossover_mid_high = float(data.get("crossover_mid_high_hz", 3000.0))
	mb.output_gain_db = float(data.get("output_gain_db", 0.0))
	mb.amount = float(data.get("amount", 1.0))

	# Inject amount into each band dict for use by _apply_compressor_settings
	for bi in range(3):
		var band_key = ["low", "mid", "high"][bi]
		var bdata = data.get(band_key, {})
		if bdata is Dictionary:
			mb.band[bi].merge(bdata, true)
		mb.band[bi]["amount"] = mb.amount

	return mb


## Create the three band buses (BandLow, BandMid, BandHigh) that sit between
## Mix and Soundtrack. Returns array of bus indices [low, mid, high].
static func _setup_multiband_bands(mb: MultibandConfig) -> void:
	if not mb.enabled:
		return

	# EQ6 band frequencies (Godot defaults, approximately):
	#   band 0: 32 Hz, band 1: 100 Hz, band 2: 320 Hz
	#   band 3: 1 kHz,  band 4: 3.2 kHz, band 5: 10 kHz
	#
	# Low band  ≈ bands 0-2 (32–320 Hz) pass, bands 3-5 cut
	# Mid band  ≈ bands 1-4 (100 Hz–3.2 kHz) pass, bands 0,5 cut
	# High band ≈ bands 3-5 (1 kHz–10 kHz) pass, bands 0-2 cut

	# Helper: create a band bus with EQ crossover + compressor
	var _create_band_bus = func(bus_name: StringName, eq_boost_bands: Array, eq_cut_bands: Array, comp_settings: Dictionary) -> int:
		var idx := AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, SOUNDTRACK_BUS)

		# 1. EQ6 crossover filter (first in chain)
		var eq := AudioEffectEQ6.new()
		for band in eq_boost_bands:
			eq.set_band_gain_db(band, 0.0)       # pass
		for band in eq_cut_bands:
			eq.set_band_gain_db(band, -48.0)     # deep cut
		var n := AudioServer.get_bus_effect_count(idx)
		AudioServer.add_bus_effect(idx, eq, n)

		# 2. Compressor with downward + upward compression
		_apply_compressor_settings(idx, comp_settings)

		return idx

	# --- Low band (bass) ---
	_band_low_idx = _create_band_bus.call(BAND_LOW_BUS,
		[0, 1, 2],           # pass 32–320 Hz
		[3, 4, 5],           # cut ≥1 kHz
		mb.band[0])

	# --- Mid band ---
	_band_mid_idx = _create_band_bus.call(BAND_MID_BUS,
		[1, 2, 3, 4],        # pass 100 Hz–3.2 kHz
		[0, 5],              # cut lowest and highest
		mb.band[1])

	# --- High band (treble) ---
	_band_high_idx = _create_band_bus.call(BAND_HIGH_BUS,
		[3, 4, 5],           # pass ≥1 kHz
		[0, 1, 2],           # cut ≤320 Hz
		mb.band[2])


## Place AudioEffectSend effects on the Mix bus to split the full mix
## into the three band buses. Mix does NOT send to Soundtrack directly.
static func _setup_multiband_sends(mix_idx: int, _mb: MultibandConfig) -> void:
	var n := AudioServer.get_bus_effect_count(mix_idx)

	# Three band sends at -5 dB each — sums to roughly unity at Soundtrack.
	# (Three equal-power copies sum to ~+4.8 dB, then -5 dB keeps headroom.)
	var send_level := -5.0

	# Send to BandLow
	var send_low = ClassDB.instantiate("AudioEffectSend")
	if send_low:
		send_low.set("send_bus", BAND_LOW_BUS)
		send_low.set("send_amount_db", send_level)
		AudioServer.add_bus_effect(mix_idx, send_low, n)

	# Send to BandMid
	var send_mid = ClassDB.instantiate("AudioEffectSend")
	if send_mid:
		send_mid.set("send_bus", BAND_MID_BUS)
		send_mid.set("send_amount_db", send_level)
		AudioServer.add_bus_effect(mix_idx, send_mid, n + 1)

	# Send to BandHigh
	var send_high = ClassDB.instantiate("AudioEffectSend")
	if send_high:
		send_high.set("send_bus", BAND_HIGH_BUS)
		send_high.set("send_amount_db", send_level)
		AudioServer.add_bus_effect(mix_idx, send_high, n + 2)


## Push OTT-style compressor settings to a bus. Creates a single compressor
## with both downward and upward compression enabled.
static func _apply_compressor_settings(bus_idx: int, settings: Dictionary) -> void:
	var comp := AudioEffectCompressor.new()

	# Downward compression
	comp.threshold = settings.get("threshold_db", 0.0)
	comp.ratio = settings.get("ratio", 4.0)
	comp.attack_us = int(settings.get("attack_us", 20.0))
	comp.release_ms = int(settings.get("release_ms", 250.0))
	comp.gain = settings.get("gain_db", 0.0)
	comp.mix = settings.get("amount", 1.0)

	# Upward compression (new properties on our custom fork)
	if "upward_threshold_db" in comp:
		comp.set("upward_threshold_db", settings.get("upward_threshold_db", -80.0))
	if "upward_ratio" in comp:
		comp.set("upward_ratio", settings.get("upward_ratio", 1.0))
	if "upward_attack_us" in comp:
		comp.set("upward_attack_us", int(settings.get("upward_attack_us", 5000.0)))
	if "upward_release_ms" in comp:
		comp.set("upward_release_ms", int(settings.get("upward_release_ms", 300.0)))

	var n := AudioServer.get_bus_effect_count(bus_idx)
	AudioServer.add_bus_effect(bus_idx, comp, n)


## Build an OTT-style serial compressor chain on a band bus using only
## the proven stock downward compressor. Three stages:
##   1. Squash — heavy downward compression flattens peaks.
##   2. Lift  — ratio=1.0 (never triggers), pure makeup gain lifts
##              the flattened signal, effectively amplifying quiet tails.
##   3. Limit — high-ratio fast compressor catches any overshoot.
## This produces the same perceptual result as parallel upward compression
## without relying on the buggy upward properties.
static func _build_ott_band_chain(bus_idx: int, settings: Dictionary) -> void:
	var n := AudioServer.get_bus_effect_count(bus_idx)

	# Stage 1: Squash — crush everything above threshold
	var squash := AudioEffectCompressor.new()
	squash.threshold = settings.get("threshold_db", -24.0)
	squash.ratio = settings.get("ratio", 8.0)
	squash.attack_us = int(settings.get("attack_us", 2000.0))
	squash.release_ms = int(settings.get("release_ms", 80.0))
	squash.gain = 0.0  # no makeup here — lift stage handles that
	squash.mix = 1.0
	AudioServer.add_bus_effect(bus_idx, squash, n)
	n += 1

	# Stage 2: Lift — ratio=1.0 means the compressor never triggers.
	# Pure clean gain lifts the squashed signal, bringing quiet tails
	# (which are now at the same level as peaks) up to full volume.
	var lift := AudioEffectCompressor.new()
	lift.threshold = 0.0
	lift.ratio = 1.0
	lift.attack_us = 20   # irrelevant — never triggers
	lift.release_ms = 250  # irrelevant
	lift.gain = settings.get("gain_db", 10.0)
	lift.mix = 1.0
	AudioServer.add_bus_effect(bus_idx, lift, n)
	n += 1

	# Stage 3: Limit — catch any transients that punch through
	var limit := AudioEffectCompressor.new()
	limit.threshold = -0.5
	limit.ratio = 20.0
	limit.attack_us = 200
	limit.release_ms = 50
	limit.gain = 0.0
	limit.mix = 1.0
	AudioServer.add_bus_effect(bus_idx, limit, n)


# =========================================================================
# Private — effect construction
# =========================================================================

## Build one AppliedEffect from raw effect data (as parsed from instrument
## JSON).  Returns null if the type is unknown or creation fails.
static func _build_effect(bus_idx: int, eff_data: Dictionary, rng: RandomNumberGenerator):
	var eff_type: String = eff_data.get("type", "")
	if eff_type.is_empty():
		return null

	var spec = EffectSpec.get_spec(eff_type)
	if spec == null:
		push_warning("TrackBusSetup: unknown effect type '%s'" % eff_type)
		return null

	var applied := AppliedEffect.new()
	applied.bus_idx = bus_idx

	# Create AudioEffect instance (unless it's a special type like volume)
	var godot_class: String = spec.get("class", "")
	if not godot_class.is_empty():
		var fx = ClassDB.instantiate(godot_class)
		if fx == null:
			push_warning("TrackBusSetup: cannot instantiate '%s'" % godot_class)
			return null
		applied.audio_effect = fx
		# Append to the bus effect chain
		var count := AudioServer.get_bus_effect_count(bus_idx)
		AudioServer.add_bus_effect(bus_idx, applied.audio_effect, count)

	# Build parameter bindings
	var spec_params: Dictionary = spec.get("params", {})
	var user_params: Dictionary = eff_data.get("params", {})

	for param_name in spec_params:
		var param_spec: Dictionary = spec_params[param_name]
		var binding := ParamBinding.new()

		binding.min_val = float(param_spec.get("min", 0.0))
		binding.max_val = float(param_spec.get("max", 1.0))
		binding.property_name = str(param_spec.get("property", ""))
		binding.band_index = int(param_spec.get("band", -1))

		# Parse user-provided [mean, std, p1_coef, p2_coef]
		var user_arr: Array = user_params.get(param_name, [])
		var mean: float = float(param_spec.get("default", 0.0))
		var std: float = 0.0
		var p1c: float = 0.0
		var p2c: float = 0.0

		if user_arr is Array and user_arr.size() >= 4:
			mean = float(user_arr[0])
			std = max(float(user_arr[1]), 0.0)
			p1c = float(user_arr[2])
			p2c = float(user_arr[3])

		binding.p1_coef = p1c
		binding.p2_coef = p2c

		# Sample base value from normal distribution
		binding.base_value = _sample_normal(rng, mean, std)
		binding.base_value = clamp(binding.base_value, binding.min_val, binding.max_val)

		applied.bindings[param_name] = binding

		# Set initial value on the live effect
		_apply_binding(applied, bus_idx, binding, binding.base_value)

	return applied


# =========================================================================
# Private — value application
# =========================================================================

## Push a computed value to the live AudioEffect or bus volume.
static func _apply_binding(applied: AppliedEffect, bus_idx: int,
		binding: ParamBinding, value: float) -> void:
	# Volume special case — no AudioEffect, manipulate bus gain directly
	if applied.audio_effect == null:
		AudioServer.set_bus_volume_db(bus_idx, value)
		return

	# EQ band
	if binding.band_index >= 0:
		applied.audio_effect.set_band_gain_db(binding.band_index, value)
		return

	# Direct property on the AudioEffect
	if not binding.property_name.is_empty():
		applied.audio_effect.set(binding.property_name, value)


# =========================================================================
# Private — maths
# =========================================================================

## Box-Muller transform — sample from N(mean, std) using a seeded RNG.
static func _sample_normal(rng: RandomNumberGenerator, mean: float, std: float) -> float:
	if std <= 0.0:
		return mean
	var u1 = max(rng.randf(), 0.000001)
	var u2 := rng.randf()
	var z := sqrt(-2.0 * log(u1)) * cos(2.0 * PI * u2)
	return mean + z * std
