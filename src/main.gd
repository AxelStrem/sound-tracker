extends Control


func _ready() -> void:
	# --- Build minimal UI ---
	var vbox := VBoxContainer.new()
	vbox.set_anchors_preset(Control.PRESET_CENTER)
	add_child(vbox)

	var restart_btn := Button.new()
	restart_btn.text = "Restart"
	restart_btn.custom_minimum_size = Vector2(200, 40)
	restart_btn.pressed.connect(_on_restart_pressed)
	vbox.add_child(restart_btn)

	var level_btn := Button.new()
	level_btn.text = "Next Level"
	level_btn.custom_minimum_size = Vector2(200, 40)
	level_btn.pressed.connect(_on_next_level_pressed)
	vbox.add_child(level_btn)

	var label := Label.new()
	label.name = "StatusLabel"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_color_override("font_color", Color.WHITE)
	vbox.add_child(label)

	# --- Kick off initial arrangement ---
	_init_soundtrack()
	_restart()


# ---------------------------------------------------------------------------
# Init — load config + instruments once
# ---------------------------------------------------------------------------
var _instruments_loaded := false

func _init_soundtrack() -> void:
	if _instruments_loaded:
		return

	Soundtrack.configure("res://config/soundtrack_config.json")
	if Soundtrack.config == null:
		printerr("FAILED: config not loaded")
		return
	print("Config: BPM=%d, loop_beats=%d, tracks=%d, seed=%d" % [
		Soundtrack.config.bpm,
		Soundtrack.config.loop_beats,
		Soundtrack.config.track_count,
		Soundtrack.config.seed
	])

	var paths := [
		"res://instruments/acid.json",
		"res://instruments/aug-bounce.json",
		"res://instruments/bleeps.json",
		"res://instruments/kit-909.json",
		"res://instruments/kit-909-bad.json",
		"res://instruments/pad-kal.json",
		"res://instruments/phat-amen.json",
		"res://instruments/phat-bass.json",
		"res://instruments/pigments.json",
		"res://instruments/scary-piano.json",
	]
	Soundtrack.load_instruments(paths)
	print("Loaded %d instruments" % Soundtrack.instruments.size())
	for inst in Soundtrack.instruments:
		var snip_names: Array = []
		for s in inst.snippets:
			snip_names.append(s.id)
		var manifest_keys = inst.audio_manifest.keys()
		print("  %s: snippets=%s, audio=%s" % [inst.id, snip_names, manifest_keys])

	_instruments_loaded = true


# ---------------------------------------------------------------------------
# Restart — re-generate a fresh arrangement
# ---------------------------------------------------------------------------
func _restart() -> void:
	if Soundtrack.config == null or Soundtrack.instruments.is_empty():
		_init_soundtrack()

	var candidates = Soundtrack.generate_candidates(20)
	if candidates.is_empty():
		printerr("FAILED: no candidates")
		_update_status("No candidates generated")
		return

	print("Generated %d candidates" % candidates.size())
	for i in range(mini(3, candidates.size())):
		var c = candidates[i]
		print("  #%d: pulse=%.3f harmony=%.3f total=%.3f" % [
			i + 1, c.pulse_score, c.harmony_score, c.total_score()
		])

	var best = candidates[0]
	Soundtrack.set_arrangement(best)
	Soundtrack.play()

	print("Playing! best candidate (pulse=%.3f harmony=%.3f)" % [best.pulse_score, best.harmony_score])

	var arr = best.arrangement
	var details := ""
	for track in arr.tracks:
		var slots_str := ""
		for slot in track.slots:
			slots_str += "%s@%d " % [slot.snippet_id, slot.start_beat]
		print("  track %d: %s → %s" % [track.track_index, track.instrument_id, slots_str])
		details += "track %d: %s → %s\n" % [track.track_index, track.instrument_id, slots_str]

	_update_status("Playing  |  pulse=%.3f  harmony=%.3f  level=1\n%s" % [best.pulse_score, best.harmony_score, details])


func _update_status(text: String) -> void:
	var label := get_node_or_null("VBoxContainer/StatusLabel")
	if label:
		label.text = text


# ---------------------------------------------------------------------------
# Button handlers
# ---------------------------------------------------------------------------
func _on_restart_pressed() -> void:
	_restart()


func _on_next_level_pressed() -> void:
	Soundtrack.next_level()
	var state := Soundtrack.get_state()
	print("Level → %d" % state["current_level"])
