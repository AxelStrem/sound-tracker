class_name TrackBusSetup
extends RefCounted

# ---------------------------------------------------------------------------
# TrackBusSetup — creates per-track audio buses, applies effect chains
# from instrument definitions, and supports runtime modulation via two
# global parameters (p1, p2).
#
# Bus topology after setup (track_count=8):
#   0: Master
#   1: Soundtrack → Master
#   2: Mix        → Soundtrack
#   3: track_0    → Mix
#   4: track_1    → Mix
#   ...
#  10: track_7    → Mix
# (Indices are sequential based on AudioServer.bus_count at creation time;
#  all routing is by bus name so the exact indices don't matter.)
# ---------------------------------------------------------------------------

const SOUNDTRACK_BUS := &"Soundtrack"
const MIX_BUS := &"Mix"
const TRACK_BUS_PREFIX := "track_"

# Per-track effect chains (populated by setup, read by update_modulation)
static var _chains: Array = []  # Array[PerTrackEffects]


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

## Create per-track buses and build effect chains based on the arrangement's
## instrument assignments.  Safe to call multiple times (stale buses are
## cleaned up first).
static func setup(track_count: int, arrangement, instruments: Array, seed: int, config = null) -> void:
	_remove_existing_buses()
	_chains.clear()

	# Deterministic RNG for parameter sampling
	var rng := RandomNumberGenerator.new()
	rng.seed = seed

	# Build lookups: track_index → instrument_id  AND  id → InstrumentData
	var track_to_inst: Dictionary = {}
	if arrangement:
		for t in arrangement.tracks:
			track_to_inst[t.track_index] = t.instrument_id

	var inst_map: Dictionary = {}
	for inst in instruments:
		inst_map[inst.id] = inst

	# === Soundtrack bus (outputs to Master) — create FIRST so sends can target it ===
	var st_idx := AudioServer.bus_count
	AudioServer.add_bus(st_idx)
	AudioServer.set_bus_name(st_idx, SOUNDTRACK_BUS)
	AudioServer.set_bus_send(st_idx, &"Master")

	# === Mix bus (intermediate, sits between track buses and Soundtrack) ===
	var mix_idx := AudioServer.bus_count
	AudioServer.add_bus(mix_idx)
	AudioServer.set_bus_name(mix_idx, MIX_BUS)
	AudioServer.set_bus_send(mix_idx, SOUNDTRACK_BUS)

	# Create track buses → send to Mix (both Mix and Soundtrack now exist)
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
		if name.begins_with(TRACK_BUS_PREFIX) or name == MIX_BUS or name == SOUNDTRACK_BUS:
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
