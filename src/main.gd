extends Control


# ============================================================================
# Test UI — buttons, pattern visualizer, modulation sliders
# ============================================================================

const BORDER := 20
const ROW_HEIGHT := 60
const BEAT_HEADER := 44
const LABEL_WIDTH := 240
const SLIDER_WIDTH := 360


func _ready() -> void:
	randomize()
	_build_ui()
	_init_soundtrack()
	_restart()


# ============================================================================
# UI construction
# ============================================================================

func _build_ui() -> void:
	# Root — fill window with margin
	var root := MarginContainer.new()
	root.name = "Root"
	root.anchor_right = 1.0
	root.anchor_bottom = 1.0
	root.add_theme_constant_override("margin_left", BORDER)
	root.add_theme_constant_override("margin_top", BORDER)
	root.add_theme_constant_override("margin_right", BORDER)
	root.add_theme_constant_override("margin_bottom", BORDER)
	add_child(root)

	var main_vbox := VBoxContainer.new()
	main_vbox.name = "MainVBox"
	main_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(main_vbox)

	# --- Buttons ---
	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 10)
	main_vbox.add_child(btn_row)

	var restart_btn := Button.new()
	restart_btn.text = "Restart"
	restart_btn.custom_minimum_size = Vector2(200, 56)
	restart_btn.add_theme_font_size_override("font_size", 22)
	restart_btn.pressed.connect(_on_restart_pressed)
	btn_row.add_child(restart_btn)

	var level_btn := Button.new()
	level_btn.text = "Next Level"
	level_btn.custom_minimum_size = Vector2(200, 56)
	level_btn.add_theme_font_size_override("font_size", 22)
	level_btn.pressed.connect(_on_next_level_pressed)
	btn_row.add_child(level_btn)

	# --- Status label ---
	var status := Label.new()
	status.name = "StatusLabel"
	status.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	status.add_theme_font_size_override("font_size", 24)
	main_vbox.add_child(status)

	# --- Modulation sliders ---
	var mod_label := Label.new()
	mod_label.text = "Modulation Parameters"
	mod_label.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	mod_label.add_theme_font_size_override("font_size", 20)
	main_vbox.add_child(mod_label)

	_slider_p1 = _make_slider("p1:", -1.0, 1.0, 0.0)
	_slider_p2 = _make_slider("p2:", -1.0, 1.0, 0.0)
	_slider_vol = _make_slider("Vol:", -24.0, 6.0, 0.0)
	_slider_vol.value_label.text = "0.0 dB"
	main_vbox.add_child(_slider_p1.row)
	main_vbox.add_child(_slider_p2.row)
	main_vbox.add_child(_slider_vol.row)

	# --- Pattern grid label ---
	var grid_label := Label.new()
	grid_label.text = "Pattern"
	grid_label.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	grid_label.add_theme_font_size_override("font_size", 20)
	main_vbox.add_child(grid_label)

	# --- Pattern visualizer scroll area ---
	var scroll := ScrollContainer.new()
	scroll.name = "PatternScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main_vbox.add_child(scroll)

	_pattern_container = VBoxContainer.new()
	_pattern_container.name = "PatternContainer"
	_pattern_container.add_theme_constant_override("separation", 2)
	scroll.add_child(_pattern_container)

	# --- Scooter indicator (below the pattern grid) ---
	var scooter_row := Control.new()
	scooter_row.name = "ScooterRow"
	scooter_row.custom_minimum_size = Vector2(0, 72)
	main_vbox.add_child(scooter_row)

	_scooter = TextureRect.new()
	_scooter.texture = load("res://scooter.svg")
	_scooter.expand_mode = TextureRect.EXPAND_FIT_WIDTH_PROPORTIONAL
	_scooter.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_scooter.anchor_top = 0.0
	_scooter.anchor_bottom = 1.0
	_scooter.anchor_left = 0.0
	_scooter.anchor_right = 0.0
	scooter_row.add_child(_scooter)


# ============================================================================
# Slider helpers
# ============================================================================

class SliderGroup:
	var row: HBoxContainer
	var slider: HSlider
	var value_label: Label
	var label: Label


func _make_slider(lbl: String, min_v: float, max_v: float, default_v: float) -> SliderGroup:
	var sg := SliderGroup.new()
	sg.row = HBoxContainer.new()

	sg.label = Label.new()
	sg.label.text = lbl
	sg.label.custom_minimum_size = Vector2(56, 0)
	sg.label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sg.label.add_theme_font_size_override("font_size", 20)
	sg.row.add_child(sg.label)

	sg.slider = HSlider.new()
	sg.slider.min_value = min_v
	sg.slider.max_value = max_v
	sg.slider.step = 0.01
	sg.slider.value = default_v
	sg.slider.custom_minimum_size = Vector2(SLIDER_WIDTH, 0)
	sg.slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sg.slider.value_changed.connect(_on_slider_changed)
	sg.row.add_child(sg.slider)

	sg.value_label = Label.new()
	sg.value_label.text = "%.2f" % default_v
	sg.value_label.custom_minimum_size = Vector2(80, 0)
	sg.value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sg.value_label.add_theme_font_size_override("font_size", 20)
	sg.row.add_child(sg.value_label)

	return sg


func _on_slider_changed(_value: float) -> void:
	# Modulation sliders
	if _slider_p1 and _slider_p2:
		var p1 := _slider_p1.slider.value
		var p2 := _slider_p2.slider.value
		_slider_p1.value_label.text = "%.2f" % p1
		_slider_p2.value_label.text = "%.2f" % p2
		Soundtrack.set_modulation(p1, p2)

	# Volume slider (independent of p1/p2 being ready)
	if _slider_vol:
		var vol := _slider_vol.slider.value
		_slider_vol.value_label.text = "%.1f dB" % vol
		var st_idx := STTrackBusSetup.soundtrack_bus_index()
		if st_idx >= 0:
			AudioServer.set_bus_volume_db(st_idx, vol)


func _process(_delta: float) -> void:
	var state := Soundtrack.get_state()
	var beat: int = state.get("current_beat", 0)
	var frac: float = state.get("beat_fraction", 0.0)
	var loop_beats: int = state.get("loop_beats", 16)

	# Highlight current beat in the beat header
	if beat != _last_highlighted_beat:
		# Dim previous
		if _last_highlighted_beat >= 0 and _last_highlighted_beat < _beat_labels.size():
			_beat_labels[_last_highlighted_beat].add_theme_color_override("font_color", Color(0.5, 0.5, 0.5))
		# Highlight current
		if beat >= 0 and beat < _beat_labels.size():
			_beat_labels[beat].add_theme_color_override("font_color", Color(1.0, 0.85, 0.2))
		_last_highlighted_beat = beat

	# Animate scooter
	if _scooter:
		var parent_width = _scooter.get_parent().size.x
		if parent_width > 0:
			_scooter_area_width = parent_width
		if _scooter_area_width > 0:
			var progress := (float(beat) + frac) / float(loop_beats)
			var label_space := float(LABEL_WIDTH) + 4.0
			var scooter_w := 64.0
			var travel := _scooter_area_width - label_space - scooter_w
			var x := label_space + progress * travel
			_scooter.position = Vector2(x, 0)
			_scooter.size = Vector2(scooter_w, _scooter.get_parent().size.y)


# ============================================================================
# Init
# ============================================================================

var _instruments_loaded := false

# Snip beats lookup: "inst_id/snip_id" → beats (for drawing widths)
var _snip_beats: Dictionary = {}

# Slider state
var _slider_p1: SliderGroup
var _slider_p2: SliderGroup
var _slider_vol: SliderGroup

# Pattern rows
var _pattern_container: VBoxContainer

# Scooter icon that rides along the beat progress
var _scooter: TextureRect
var _scooter_area_width: float = 400.0

# Beat header labels (indexed by beat number) for highlighting
var _beat_labels: Array[Label] = []
var _last_highlighted_beat: int = -1

# Cached status parts for live level updates
var _status_seed: int = 0
var _status_pulse: float = 0.0
var _status_harmony: float = 0.0
var _status_details: String = ""


func _init_soundtrack() -> void:
	if _instruments_loaded:
		return

	if not Soundtrack.level_changed.is_connected(_on_level_changed):
		Soundtrack.level_changed.connect(_on_level_changed)

	Soundtrack.configure("res://config/soundtrack_config.json")
	if Soundtrack.config == null:
		printerr("FAILED: config not loaded")
		return
	print("Config: BPM=%d, loop_beats=%d, tracks=%d, seed=%d" % [
		Soundtrack.config.bpm,
		Soundtrack.config.loop_beats,
		Soundtrack.config.track_count,
		Soundtrack.config.rng_seed
	])

	var paths: Array[String] = []
	var dir := DirAccess.open("res://instruments/")
	if dir:
		dir.list_dir_begin()
		var fname := dir.get_next()
		while fname != "":
			if not dir.current_is_dir() and fname.get_extension() == "json":
				paths.append("res://instruments/" + fname)
			fname = dir.get_next()
		dir.list_dir_end()
	Soundtrack.load_instruments(paths)
	print("Loaded %d instruments" % Soundtrack.instruments.size())
	for inst in Soundtrack.instruments:
		# Build snippet beat lookup
		for snip in inst.snippets:
			_snip_beats["%s/%s" % [inst.id, snip.id]] = snip.beats

		var snip_names: Array = []
		for s in inst.snippets:
			snip_names.append(s.id)
		var manifest_keys = inst.audio_manifest.keys()
		var offset_list: Array = []
		var level_list: Array = []
		for s in inst.snippets:
			offset_list.append(s.offsets)
			level_list.append(s.levels)
		print("  %s: snippets=%s, offsets=%s, levels=%s, audio=%s" % [
			inst.id, snip_names,
			offset_list,
			level_list,
			manifest_keys
		])

	_instruments_loaded = true


# ============================================================================
# Restart
# ============================================================================

func _restart() -> void:
	if Soundtrack.config == null or Soundtrack.instruments.is_empty():
		_init_soundtrack()

	# Randomize seed so each restart gives a different pattern
	Soundtrack.config.rng_seed = randi()

	var candidates = Soundtrack.generate_candidates(20)
	if candidates.is_empty():
		printerr("FAILED: no candidates")
		_update_status("No candidates generated")
		return

	print("Generated %d candidates (seed=%d)" % [candidates.size(), Soundtrack.config.rng_seed])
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

	# Cache for live level updates
	_status_seed = Soundtrack.config.rng_seed
	_status_pulse = best.pulse_score
	_status_harmony = best.harmony_score
	_status_details = details

	_refresh_status(Soundtrack.get_state().get("current_level", 1))

	_rebuild_pattern_view(arr)


# ============================================================================
# Pattern visualizer
# ============================================================================

func _rebuild_pattern_view(arr) -> void:
	# Clear existing pattern rows (remove immediately so they don't affect layout)
	for child in _pattern_container.get_children():
		_pattern_container.remove_child(child)
		child.queue_free()

	var loop_beats: int = arr.loop_beats
	# Available drawing width (approximate — will be correct after first draw)
	var draw_width = max(400.0, _pattern_container.size.x - LABEL_WIDTH - 20)

	# Beat header row
	_beat_labels.clear()
	var header := HBoxContainer.new()
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(LABEL_WIDTH, BEAT_HEADER)
	header.add_child(spacer)
	for b in range(loop_beats):
		var b_label := Label.new()
		b_label.text = str(b)
		b_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b_label.custom_minimum_size = Vector2(draw_width / loop_beats, BEAT_HEADER)
		b_label.add_theme_font_size_override("font_size", 20)
		b_label.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5))
		header.add_child(b_label)
		_beat_labels.append(b_label)
	_pattern_container.add_child(header)

	# One row per track in the arrangement
	var colors := [
		Color(0.2, 0.6, 0.9, 0.8),  # blue
		Color(0.9, 0.4, 0.2, 0.8),  # orange
		Color(0.2, 0.8, 0.4, 0.8),  # green
		Color(0.8, 0.2, 0.6, 0.8),  # pink
		Color(0.6, 0.5, 0.2, 0.8),  # gold
		Color(0.4, 0.3, 0.9, 0.8),  # purple
		Color(0.2, 0.7, 0.7, 0.8),  # teal
		Color(0.8, 0.6, 0.3, 0.8),  # amber
	]

	var color_idx := 0
	for track in arr.tracks:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 0)

		# Mute checkbox
		var check := CheckBox.new()
		check.button_pressed = Soundtrack.is_track_muted(track.track_index)
		check.toggled.connect(func(on: bool): Soundtrack.set_track_muted(track.track_index, on))
		check.custom_minimum_size = Vector2(40, ROW_HEIGHT)
		row.add_child(check)

		# Track label
		var lbl := Label.new()
		lbl.text = "Track %d: %s" % [track.track_index, track.instrument_id]
		lbl.custom_minimum_size = Vector2(LABEL_WIDTH, ROW_HEIGHT)
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", 22)
		lbl.add_theme_color_override("font_color", Color(0.87, 0.87, 0.87))
		row.add_child(lbl)

		# Snippet slots — each is a small colored label inside a control
		# We use a Control as a container with a full-width HBox
		var slot_area := Control.new()
		slot_area.custom_minimum_size = Vector2(draw_width, ROW_HEIGHT)
		slot_area.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(slot_area)

		# Draw each slot as a positioned ColorRect + Label
		for slot in track.slots:
			var sx := float(slot.start_beat) / float(loop_beats)
			var key := "%s/%s" % [track.instrument_id, slot.snippet_id]
			var beats: int = _snip_beats.get(key, 1)
			var sw := float(beats) / float(loop_beats)

			# Anchor-based positioning on slot_area
			var rect := ColorRect.new()
			rect.anchor_left = sx
			rect.anchor_right = sx + sw
			rect.anchor_top = 0.15
			rect.anchor_bottom = 0.85
			rect.color = colors[color_idx % colors.size()]
			slot_area.add_child(rect)

			# Snippet name label
			var slot_label := Label.new()
			slot_label.text = slot.snippet_id
			slot_label.anchor_left = sx
			slot_label.anchor_right = sx + sw
			slot_label.anchor_top = 0.0
			slot_label.anchor_bottom = 1.0
			slot_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			slot_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			slot_label.add_theme_font_size_override("font_size", 16)
			slot_label.add_theme_color_override("font_color", Color.WHITE)
			slot_label.clip_text = true
			slot_area.add_child(slot_label)

		_pattern_container.add_child(row)
		color_idx += 1


# ============================================================================
# Status
# ============================================================================

func _update_status(text: String) -> void:
	var label := get_node_or_null("Root/MainVBox/StatusLabel")
	if label:
		label.text = text


func _refresh_status(level: int) -> void:
	_update_status("seed=%d | pulse=%.3f  harmony=%.3f  level=%d\n%s" % [
		_status_seed, _status_pulse, _status_harmony, level, _status_details
	])


func _on_level_changed(new_level: int) -> void:
	_refresh_status(new_level)


# ============================================================================
# Button handlers
# ============================================================================

func _on_restart_pressed() -> void:
	_restart()


func _on_next_level_pressed() -> void:
	Soundtrack.next_level()
	var state := Soundtrack.get_state()
	print("Level → %d" % state["current_level"])
