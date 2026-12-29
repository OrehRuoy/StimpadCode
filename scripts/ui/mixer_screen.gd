extends Control

const ICON_PLAY := "res://assets/ui/icon_play.png"
const ICON_STOP := "res://assets/ui/icon_stop.png"
const ICON_CLOSE := "res://assets/ui/icon_close_x.png"
const ICON_PLUS_BADGE := "res://assets/ui/icon_plus_badge.png"
const EQ_FRAMES: Array[String] = [
	"res://assets/ui/eq_1.png",
	"res://assets/ui/eq_2.png",
	"res://assets/ui/eq_3.png",
	"res://assets/ui/eq_4.png",
]
const _ROUNDED_THUMB := preload("res://assets/ui/rounded_thumb.gdshader")

@onready var _margin: MarginContainer = $Margin
@onready var _vbox: VBoxContainer = $Margin/VBox

var _title_label: Label
var _title_eq: TextureRect
var _eq_frames: Array[Texture2D] = []
var _eq_idx := 0
var _back_btn: Button
var _save_btn: Button
var _status_label: Label
var _layers_scroll: ScrollContainer
var _layers_box: VBoxContainer
var _play_stop_btn: Button
var _head_floss_btn: Button
var _dim_btn: Button
var _timer_row: HFlowContainer
var _timer_buttons: Dictionary = {}
var _timer_countdown_label: Label
var _controls_panel: PanelContainer
var _dim_overlay: ColorRect
var _dim_title: Label
var _dim_status: Label
var _dimmed := false
var _picker_modal: Control
var _picker_search: LineEdit
var _picker_list: VBoxContainer
var _picker_timer: Timer
var _save_modal: Control
var _save_name_edit: LineEdit
var _clock_timer: Timer
var _staged_layers: Array[Dictionary] = [] ## [{sound_id, volume}]
var _staged_name := ""
var _staged_id := ""
var _shared_thumb_mat: ShaderMaterial


func _ready() -> void:
	for path in EQ_FRAMES:
		var tex := UiLook.load_tex(path)
		if tex != null:
			_eq_frames.append(tex)
	_build_ui()
	_build_dim_overlay()
	_build_picker_modal()
	_build_save_modal()
	_clock_timer = Timer.new()
	_clock_timer.wait_time = 0.25
	_clock_timer.one_shot = false
	_clock_timer.timeout.connect(_on_clock_tick)
	add_child(_clock_timer)
	AudioController.playback_started.connect(_on_audio_state_changed)
	AudioController.playback_stopped.connect(_on_audio_state_changed)
	AudioController.playback_finished.connect(_on_audio_state_changed)
	AudioController.mix_changed.connect(_on_mix_changed)
	AudioController.session_duration_changed.connect(func(_s: int) -> void: _refresh_timer_chips())
	HeadFlossService.head_floss_changed.connect(func(_on: bool) -> void: _refresh_head_floss_btn())
	Entitlements.plus_changed.connect(func(_p: bool) -> void: _refresh_all())
	Entitlements.temp_unlocks_changed.connect(_refresh_all)
	visibility_changed.connect(_on_visibility_changed)
	resized.connect(_apply_responsive_layout)
	_apply_responsive_layout()
	_refresh_all()


func open_mixer(initial_layers: Array = [], mix_name: String = "", mix_id: String = "", auto_play: bool = false) -> void:
	close_open_modal()
	exit_dim_mode()
	if auto_play and not initial_layers.is_empty():
		AudioController.start_mix(initial_layers, mix_name, mix_id)
		_sync_from_audio()
	elif not initial_layers.is_empty():
		_staged_layers.clear()
		for item in initial_layers:
			if typeof(item) == TYPE_DICTIONARY:
				var d: Dictionary = item
				_staged_layers.append({
					"sound_id": str(d.get("sound_id", "")),
					"volume": clampf(float(d.get("volume", 0.75)), 0.0, 1.0),
				})
		_staged_name = mix_name
		_staged_id = mix_id
	elif AudioController.is_mix_active():
		_sync_from_audio()
	_refresh_all()
	_sync_clock_timer()


func has_open_modal() -> bool:
	return (
		(_picker_modal != null and _picker_modal.visible)
		or (_save_modal != null and _save_modal.visible)
	)


func close_open_modal() -> void:
	if _picker_modal != null:
		_picker_modal.visible = false
	if _save_modal != null:
		_save_modal.visible = false


func is_dimmed() -> bool:
	return _dimmed


func exit_dim_mode() -> void:
	if not _dimmed:
		return
	_dimmed = false
	if _dim_overlay != null:
		_dim_overlay.visible = false


func _on_visibility_changed() -> void:
	if not visible:
		exit_dim_mode()
		close_open_modal()
	else:
		if AudioController.is_mix_active():
			_sync_from_audio()
		_refresh_all()
	_sync_clock_timer()


func _sync_from_audio() -> void:
	_staged_layers = AudioController.get_mix_layers()
	_staged_name = AudioController.get_mix_name()
	_staged_id = AudioController.get_mix_id()


func _on_mix_changed() -> void:
	if AudioController.is_mix_active():
		_sync_from_audio()
	if visible:
		_refresh_all()
	_sync_clock_timer()


func _on_audio_state_changed(_sound_id: String = "") -> void:
	if not AudioController.is_playing() and _dimmed:
		exit_dim_mode()
	if visible:
		_refresh_play_button()
		_refresh_timer_countdown()
		if _title_eq != null:
			_title_eq.visible = AudioController.is_mix_playing()
	_sync_clock_timer()


func _build_ui() -> void:
	# Polished Top Bar: Back pill · Title (+ live EQ) · Glass-mint Save pill
	var top := HBoxContainer.new()
	top.name = "TopBar"
	top.add_theme_constant_override("separation", 8)
	_vbox.add_child(top)

	_back_btn = Button.new()
	_back_btn.name = "BackBtn"
	UiLook.style_back(_back_btn)
	_back_btn.custom_minimum_size = Vector2(92, 42)
	_back_btn.pressed.connect(_on_back)
	top.add_child(_back_btn)

	var title_wrap := HBoxContainer.new()
	title_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_wrap.alignment = BoxContainer.ALIGNMENT_CENTER
	title_wrap.add_theme_constant_override("separation", 8)
	top.add_child(title_wrap)

	_title_eq = TextureRect.new()
	_title_eq.custom_minimum_size = Vector2(20, 20)
	_title_eq.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_title_eq.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_title_eq.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_title_eq.visible = false
	if not _eq_frames.is_empty():
		_title_eq.texture = _eq_frames[0]
	title_wrap.add_child(_title_eq)

	_title_label = Label.new()
	_title_label.text = tr("Sound Mixer")
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title_label.clip_text = false
	_title_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_title_label.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_title_label.add_theme_font_size_override("font_size", 21)
	_title_label.add_theme_color_override("font_color", Color(0.96, 0.95, 0.92, 1))
	title_wrap.add_child(_title_label)

	_save_btn = Button.new()
	_save_btn.name = "SaveMixBtn"
	_save_btn.text = tr("Save")
	_save_btn.focus_mode = Control.FOCUS_NONE
	_save_btn.custom_minimum_size = Vector2(76, 40)
	_style_glass_mint_button(_save_btn, 18.0)
	_save_btn.add_theme_font_size_override("font_size", 15)
	_save_btn.pressed.connect(_on_save_pressed)
	top.add_child(_save_btn)

	# Subtle rounded status pill below TopBar
	var status_wrap := CenterContainer.new()
	_vbox.add_child(status_wrap)
	var status_pill := PanelContainer.new()
	var sp_st := UiLook.round_flat(Color(0.09, 0.13, 0.19, 0.80), 14.0, 6.0)
	sp_st.border_color = Color(0.37, 0.81, 0.69, 0.28)
	sp_st.set_border_width_all(1)
	sp_st.content_margin_left = 14
	sp_st.content_margin_right = 14
	sp_st.content_margin_top = 4
	sp_st.content_margin_bottom = 4
	status_pill.add_theme_stylebox_override("panel", sp_st)
	status_wrap.add_child(status_pill)

	_status_label = Label.new()
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.add_theme_color_override("font_color", Color(0.68, 0.9, 0.84, 0.96))
	status_pill.add_child(_status_label)

	# Scrollable active layers stack
	_layers_scroll = ScrollContainer.new()
	_layers_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_layers_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_layers_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_layers_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_layers_scroll.scroll_deadzone = 24
	var vbar := _layers_scroll.get_v_scroll_bar()
	if vbar:
		vbar.modulate.a = 0.0
		vbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vbox.add_child(_layers_scroll)

	_layers_box = VBoxContainer.new()
	_layers_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_layers_box.add_theme_constant_override("separation", 8)
	_layers_scroll.add_child(_layers_box)

	# Bottom Controls panel (consistent with PlayerScreen)
	_controls_panel = PanelContainer.new()
	var cp_st := UiLook.round_flat(Color(0.09, 0.13, 0.18, 0.38), 26.0, 12.0)
	cp_st.border_color = Color(0.37, 0.81, 0.69, 0.18)
	cp_st.set_border_width_all(1)
	_controls_panel.add_theme_stylebox_override("panel", cp_st)
	_vbox.add_child(_controls_panel)

	var ctrl_col := VBoxContainer.new()
	ctrl_col.add_theme_constant_override("separation", 8)
	ctrl_col.alignment = BoxContainer.ALIGNMENT_CENTER
	_controls_panel.add_child(ctrl_col)

	_play_stop_btn = Button.new()
	_play_stop_btn.focus_mode = Control.FOCUS_NONE
	_play_stop_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	UiLook.style_icon_button(_play_stop_btn, ICON_PLAY, true)
	_play_stop_btn.pressed.connect(_on_play_stop)
	ctrl_col.add_child(_play_stop_btn)

	var q_row := HFlowContainer.new()
	q_row.alignment = FlowContainer.ALIGNMENT_CENTER
	q_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	q_row.add_theme_constant_override("h_separation", 8)
	q_row.add_theme_constant_override("v_separation", 6)
	ctrl_col.add_child(q_row)

	_head_floss_btn = Button.new()
	_head_floss_btn.focus_mode = Control.FOCUS_NONE
	_head_floss_btn.custom_minimum_size = Vector2(124, 38)
	_head_floss_btn.add_theme_font_size_override("font_size", 13)
	_head_floss_btn.pressed.connect(_on_head_floss_toggle)
	q_row.add_child(_head_floss_btn)

	_dim_btn = Button.new()
	_dim_btn.text = tr("Dim Screen")
	_dim_btn.focus_mode = Control.FOCUS_NONE
	_dim_btn.custom_minimum_size = Vector2(104, 38)
	_dim_btn.add_theme_font_size_override("font_size", 13)
	UiLook.style_chip(_dim_btn, false)
	_dim_btn.pressed.connect(_enter_dim_mode)
	q_row.add_child(_dim_btn)

	_timer_row = HFlowContainer.new()
	_timer_row.alignment = FlowContainer.ALIGNMENT_CENTER
	_timer_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_timer_row.add_theme_constant_override("h_separation", 6)
	_timer_row.add_theme_constant_override("v_separation", 6)
	ctrl_col.add_child(_timer_row)

	var specs: Array[Dictionary] = [
		{"sec": AudioController.DURATION_UNTIL_STOP, "label": tr("Until I stop")},
		{"sec": 15 * 60, "label": tr("15 min")},
		{"sec": 30 * 60, "label": tr("30 min")},
		{"sec": 60 * 60, "label": tr("60 min")},
	]
	for spec in specs:
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.text = str(spec["label"])
		btn.custom_minimum_size = Vector2(0, 38)
		btn.add_theme_font_size_override("font_size", 13)
		var seconds: int = int(spec["sec"])
		btn.pressed.connect(_on_timer_chip.bind(seconds))
		_timer_row.add_child(btn)
		_timer_buttons[seconds] = btn

	_timer_countdown_label = Label.new()
	_timer_countdown_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_timer_countdown_label.add_theme_font_size_override("font_size", 14)
	_timer_countdown_label.add_theme_color_override("font_color", Color(0.55, 0.92, 0.82, 1))
	_timer_countdown_label.visible = false
	ctrl_col.add_child(_timer_countdown_label)


func _style_glass_mint_button(btn: Button, radius: float) -> void:
	var st := UiLook.round_flat(Color(0.14, 0.28, 0.26, 0.90), radius, 8.0)
	st.border_color = Color(0.45, 0.88, 0.76, 0.85)
	st.set_border_width_all(1)
	st.content_margin_left = 14
	st.content_margin_right = 14
	st.content_margin_top = 6
	st.content_margin_bottom = 6
	var hover := st.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.19, 0.36, 0.33, 0.96)
	var pressed := st.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.12, 0.22, 0.20, 0.96)
	btn.add_theme_stylebox_override("normal", st)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("disabled", st)
	btn.add_theme_color_override("font_color", Color(0.84, 0.98, 0.94, 1))
	btn.add_theme_color_override("font_hover_color", Color(0.96, 1.0, 0.98, 1))
	btn.add_theme_color_override("font_pressed_color", Color(0.75, 0.94, 0.88, 1))
	btn.add_theme_color_override("font_disabled_color", Color(0.55, 0.65, 0.65, 0.6))


func _make_circle_close_button(tooltip: String) -> Button:
	var btn := Button.new()
	btn.text = ""
	btn.tooltip_text = tooltip
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(34, 34)
	btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.16, 0.20, 0.27, 0.92)
	st.border_color = Color(0.75, 0.82, 0.88, 0.26)
	st.set_border_width_all(1)
	st.set_corner_radius_all(17)
	st.set_content_margin_all(0)
	var hover := st.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.45, 0.20, 0.20, 0.85)
	hover.border_color = Color(1.0, 0.55, 0.48, 0.65)
	var pressed := hover.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.38, 0.16, 0.16, 0.95)
	btn.add_theme_stylebox_override("normal", st)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("focus", st)
	var tex := UiLook.load_tex(ICON_CLOSE)
	if tex != null:
		btn.icon = tex
		btn.expand_icon = true
		btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		btn.add_theme_constant_override("icon_max_width", 14)
	else:
		btn.text = "×"
	return btn


func _thumb_material() -> ShaderMaterial:
	if _shared_thumb_mat == null:
		_shared_thumb_mat = ShaderMaterial.new()
		_shared_thumb_mat.shader = _ROUNDED_THUMB
		_shared_thumb_mat.set_shader_parameter("radius", 0.22)
		_shared_thumb_mat.set_shader_parameter("zoom", 1.1)
		_shared_thumb_mat.set_shader_parameter("icon_tint", Color.WHITE)
	return _shared_thumb_mat


func _make_thumb(art_path: String, sz: float) -> TextureRect:
	var tr := TextureRect.new()
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.custom_minimum_size = Vector2(sz, sz)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tr.texture = UiLook.load_tex(art_path)
	tr.material = _thumb_material()
	return tr


func _apply_responsive_layout() -> void:
	var vs := get_viewport_rect().size
	var margins := Responsive.safe_outer_margins(Responsive.content_margins(vs))
	var tablet := Responsive.is_tablet(vs)
	var top := maxf(margins.y, 36.0 if tablet else 44.0)
	_margin.add_theme_constant_override("margin_left", int(margins.x))
	_margin.add_theme_constant_override("margin_top", int(top))
	_margin.add_theme_constant_override("margin_right", int(margins.z))
	_margin.add_theme_constant_override("margin_bottom", int(margins.w))
	_title_label.add_theme_font_size_override("font_size", 26 if tablet else 21)
	var play_s := 108.0 if tablet else 92.0
	_play_stop_btn.custom_minimum_size = Vector2(play_s, play_s)
	_play_stop_btn.add_theme_constant_override("icon_max_width", int(play_s))


func _refresh_all() -> void:
	var cap: int = AudioController.max_mix_layers()
	var count: int = _staged_layers.size()
	var has_full: bool = Entitlements.has_plus() or Entitlements.is_library_unlocked()
	if not _staged_name.is_empty():
		_title_label.text = tr(_staged_name)
	else:
		_title_label.text = tr("Sound Mixer")
	if _title_eq != null:
		_title_eq.visible = AudioController.is_mix_playing()
	if has_full:
		_status_label.text = tr("%d / %d layers") % [count, cap]
	else:
		_status_label.text = tr("%d / %d free layers · Plus unlocks 4") % [count, cap]
	_save_btn.disabled = count == 0
	_rebuild_layer_cards()
	_refresh_play_button()
	_refresh_head_floss_btn()
	_refresh_timer_chips()
	_refresh_timer_countdown()


func _rebuild_layer_cards() -> void:
	for ch in _layers_box.get_children():
		_layers_box.remove_child(ch)
		ch.queue_free()
	if _staged_layers.is_empty():
		var empty_card := PanelContainer.new()
		var ec_st := UiLook.round_flat(Color(0.10, 0.14, 0.20, 0.72), 18.0, 20.0)
		ec_st.border_color = Color(0.37, 0.81, 0.69, 0.24)
		ec_st.set_border_width_all(1)
		empty_card.add_theme_stylebox_override("panel", ec_st)
		var elbl := Label.new()
		elbl.text = tr("Tap + Add sound to build your mix.")
		elbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		elbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		elbl.add_theme_font_size_override("font_size", 15)
		elbl.add_theme_color_override("font_color", Color(0.72, 0.82, 0.88, 1))
		empty_card.add_child(elbl)
		_layers_box.add_child(empty_card)
	else:
		for layer in _staged_layers:
			var sid: String = str(layer.get("sound_id", ""))
			var vol: float = clampf(float(layer.get("volume", 0.75)), 0.0, 1.0)
			var sound: Dictionary = SoundCatalog.get_sound_by_id(sid)
			if sound.is_empty():
				continue
			_layers_box.add_child(_make_layer_card(sound, vol))

	var cap: int = AudioController.max_mix_layers()
	var at_free_cap: bool = (
		_staged_layers.size() >= cap
		and not Entitlements.has_plus()
		and not Entitlements.is_library_unlocked()
	)
	if _staged_layers.size() < AudioController.MAX_MIX_LAYERS_PLUS:
		var add_btn := Button.new()
		add_btn.custom_minimum_size = Vector2(0, 50)
		add_btn.focus_mode = Control.FOCUS_NONE
		if at_free_cap:
			add_btn.text = tr("Add more layers with Plus")
			var plus_tex := UiLook.load_tex(ICON_PLUS_BADGE)
			if plus_tex != null:
				add_btn.icon = plus_tex
				add_btn.expand_icon = true
				add_btn.add_theme_constant_override("icon_max_width", 20)
			UiLook.style_secondary_slate(add_btn)
			add_btn.pressed.connect(_open_paywall_for_layers)
		else:
			add_btn.text = tr("+ Add sound")
			_style_glass_mint_button(add_btn, 18.0)
			add_btn.pressed.connect(_open_picker)
		add_btn.add_theme_font_size_override("font_size", 16)
		_layers_box.add_child(add_btn)
	var bottom_pad := Control.new()
	bottom_pad.custom_minimum_size = Vector2(0, 6)
	bottom_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layers_box.add_child(bottom_pad)


func _make_layer_card(sound: Dictionary, vol: float) -> PanelContainer:
	var sid: String = str(sound.get("id", ""))
	var card := PanelContainer.new()
	var st := UiLook.round_flat(Color(0.11, 0.15, 0.21, 0.93), 18.0, 12.0)
	st.border_color = Color(0.37, 0.81, 0.69, 0.55)
	st.border_width_left = 4
	st.border_width_top = 1
	st.border_width_right = 1
	st.border_width_bottom = 1
	st.shadow_color = Color(0.02, 0.03, 0.06, 0.34)
	st.shadow_size = 8
	st.shadow_offset = Vector2(0, 3)
	st.content_margin_left = 14
	st.content_margin_right = 12
	st.content_margin_top = 8
	st.content_margin_bottom = 8
	card.add_theme_stylebox_override("panel", st)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	card.add_child(vbox)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	vbox.add_child(top)
	top.add_child(_make_thumb(str(sound.get("art", "")), 48.0))

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	info.add_theme_constant_override("separation", 1)
	top.add_child(info)

	var lbl := Label.new()
	lbl.text = tr(str(sound.get("name", "Sound")))
	lbl.clip_text = true
	lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	lbl.add_theme_font_size_override("font_size", 16)
	lbl.add_theme_color_override("font_color", Color(0.96, 0.95, 0.92, 1))
	info.add_child(lbl)

	var sub := Label.new()
	var is_loop: bool = str(sound.get("mode", "oneshot")) == "loop"
	sub.text = tr("Looping") if is_loop else tr("Repeating")
	sub.add_theme_font_size_override("font_size", 12)
	sub.add_theme_color_override("font_color", Color(0.52, 0.86, 0.78, 0.88))
	info.add_child(sub)

	var rm := _make_circle_close_button(tr("Close"))
	rm.pressed.connect(_on_remove_layer.bind(sid))
	top.add_child(rm)

	var sl_row := HBoxContainer.new()
	sl_row.add_theme_constant_override("separation", 10)
	vbox.add_child(sl_row)

	var sl := HSlider.new()
	sl.min_value = 0.0
	sl.max_value = 100.0
	sl.step = 1.0
	sl.value = roundf(vol * 100.0)
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.custom_minimum_size = Vector2(0, 30)
	UiLook.style_hslider(sl)
	sl_row.add_child(sl)

	var pct_pill := PanelContainer.new()
	var pp_st := UiLook.round_flat(Color(0.08, 0.12, 0.17, 0.9), 10.0, 4.0)
	pp_st.content_margin_left = 8
	pp_st.content_margin_right = 8
	pct_pill.add_theme_stylebox_override("panel", pp_st)
	var pct := Label.new()
	pct.text = "%d%%" % int(roundf(vol * 100.0))
	pct.custom_minimum_size = Vector2(36, 0)
	pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pct.add_theme_font_size_override("font_size", 13)
	pct.add_theme_color_override("font_color", Color(0.75, 0.93, 0.88, 1))
	pct_pill.add_child(pct)
	sl_row.add_child(pct_pill)

	sl.value_changed.connect(func(v: float) -> void:
		var lin := clampf(v / 100.0, 0.0, 1.0)
		pct.text = "%d%%" % int(roundf(v))
		_set_staged_volume(sid, lin)
		if AudioController.is_mix_active():
			AudioController.set_mix_layer_volume(sid, lin)
	)
	return card


func _set_staged_volume(sid: String, lin: float) -> void:
	for i in range(_staged_layers.size()):
		if str(_staged_layers[i].get("sound_id", "")) == sid:
			_staged_layers[i]["volume"] = lin
			return


func _on_remove_layer(sid: String) -> void:
	HapticsService.tap()
	for i in range(_staged_layers.size() - 1, -1, -1):
		if str(_staged_layers[i].get("sound_id", "")) == sid:
			_staged_layers.remove_at(i)
			break
	_staged_name = ""
	_staged_id = ""
	if AudioController.is_mix_active():
		AudioController.remove_mix_layer(sid)
	_refresh_all()


func _on_play_stop() -> void:
	if AudioController.is_mix_playing():
		HapticsService.tap()
		var keep_layers := _staged_layers.duplicate(true)
		var keep_name := _staged_name
		var keep_id := _staged_id
		AudioController.stop()
		_staged_layers = keep_layers
		_staged_name = keep_name
		_staged_id = keep_id
		_refresh_all()
	elif not _staged_layers.is_empty():
		HapticsService.play()
		AudioController.start_mix(_staged_layers, _staged_name, _staged_id)
		_refresh_all()
	else:
		_open_picker()


func _refresh_play_button() -> void:
	var playing: bool = AudioController.is_mix_playing()
	var path := ICON_STOP if playing else ICON_PLAY
	var tex := UiLook.load_tex(path)
	if tex != null:
		_play_stop_btn.icon = tex
		_play_stop_btn.expand_icon = true
	_play_stop_btn.tooltip_text = tr("Stop") if playing else tr("Play")
	_dim_btn.visible = playing


func _refresh_head_floss_btn() -> void:
	var on := HeadFlossService.is_enabled()
	_head_floss_btn.text = tr("Head Floss  On") if on else tr("Head Floss  Off")
	UiLook.style_chip(_head_floss_btn, on)


func _on_head_floss_toggle() -> void:
	var next := not HeadFlossService.is_enabled()
	HeadFlossService.set_enabled(next)
	if next:
		FeatureTipService.notify_feature_used("head_floss")
	HapticsService.tap()
	_refresh_head_floss_btn()


func _on_timer_chip(seconds: int) -> void:
	AudioController.set_session_duration(seconds)
	HapticsService.tap()
	_refresh_timer_chips()
	_sync_clock_timer()


func _refresh_timer_chips() -> void:
	var selected := AudioController.get_session_duration()
	for seconds in _timer_buttons:
		var chip: Button = _timer_buttons[seconds]
		UiLook.style_chip(chip, int(seconds) == selected)


func _sync_clock_timer() -> void:
	_on_clock_tick()
	if _clock_timer == null:
		return
	var active := visible and (AudioController.is_mix_playing() or AudioController.get_stop_seconds_left() >= 0)
	if active:
		if _clock_timer.is_stopped():
			_clock_timer.start()
	elif not _clock_timer.is_stopped():
		_clock_timer.stop()


func _on_clock_tick() -> void:
	if AudioController.is_mix_playing() and _title_eq != null and _eq_frames.size() > 1:
		if LocalPrefs.reduced_motion:
			_title_eq.texture = _eq_frames[1]
		else:
			_eq_idx = (_eq_idx + 1) % _eq_frames.size()
			_title_eq.texture = _eq_frames[_eq_idx]
		_title_eq.visible = true
	_refresh_timer_countdown()


func _refresh_timer_countdown() -> void:
	var left := AudioController.get_stop_seconds_left()
	var show := left >= 0 and AudioController.is_mix_playing()
	_timer_countdown_label.visible = show
	if show:
		var text := tr("%s left") % ("%d:%02d" % [int(left / 60), left % 60])
		if _timer_countdown_label.text != text:
			_timer_countdown_label.text = text
		if _dimmed and _dim_status != null:
			_dim_status.text = text
	elif _dimmed and _dim_status != null:
		_dim_status.text = tr("Playing")


func _on_save_pressed() -> void:
	if _staged_layers.is_empty():
		return
	if not Entitlements.has_plus():
		var nav := get_tree().get_first_node_in_group("main_nav")
		if nav != null and nav.has_method("show_paywall"):
			nav.call("show_paywall", {}, "mixer_save")
		return
	_save_name_edit.text = _staged_name if not _staged_name.is_empty() else AudioController.get_mix_display_title()
	_save_modal.visible = true
	_save_name_edit.grab_focus()


func _open_paywall_for_layers() -> void:
	var nav := get_tree().get_first_node_in_group("main_nav")
	if nav != null and nav.has_method("show_paywall"):
		nav.call("show_paywall", {}, "mixer_layers")


func _on_back() -> void:
	var nav := get_tree().get_first_node_in_group("main_nav")
	if nav != null and nav.has_method("show_home"):
		nav.call("show_home")


# --- OLED Dim Overlay ---
func _build_dim_overlay() -> void:
	_dim_overlay = ColorRect.new()
	_dim_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim_overlay.color = Color(0, 0, 0, 0.96)
	_dim_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_dim_overlay.z_index = 90
	_dim_overlay.visible = false
	_dim_overlay.gui_input.connect(_on_dim_input)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dim_overlay.add_child(center)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 12)
	center.add_child(col)
	_dim_title = Label.new()
	_dim_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dim_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_dim_title.add_theme_font_size_override("font_size", 22)
	_dim_title.add_theme_color_override("font_color", Color(0.75, 0.88, 0.84, 0.34))
	col.add_child(_dim_title)
	_dim_status = Label.new()
	_dim_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dim_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_dim_status.add_theme_font_size_override("font_size", 18)
	_dim_status.add_theme_color_override("font_color", Color(0.45, 0.86, 0.74, 0.42))
	col.add_child(_dim_status)
	var wake := Label.new()
	wake.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wake.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wake.text = tr("Tap anywhere to wake")
	wake.add_theme_font_size_override("font_size", 14)
	wake.add_theme_color_override("font_color", Color(0.8, 0.85, 0.9, 0.28))
	col.add_child(wake)
	add_child(_dim_overlay)


func _enter_dim_mode() -> void:
	if not AudioController.is_mix_playing():
		return
	HapticsService.tap()
	_dimmed = true
	_dim_title.text = AudioController.get_mix_display_title()
	var left := AudioController.get_stop_seconds_left()
	_dim_status.text = tr("%s left") % ("%d:%02d" % [int(left / 60), left % 60]) if left >= 0 else tr("Playing")
	_dim_overlay.visible = true
	if LocalPrefs.reduced_motion:
		_dim_overlay.modulate.a = 1.0
		return
	_dim_overlay.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(_dim_overlay, "modulate:a", 1.0, 0.25)


func _on_dim_input(event: InputEvent) -> void:
	if event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		exit_dim_mode()
		_dim_overlay.accept_event()
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		exit_dim_mode()
		_dim_overlay.accept_event()


# --- Sound Picker Modal ---
func _build_picker_modal() -> void:
	_picker_timer = Timer.new()
	_picker_timer.wait_time = 0.1
	_picker_timer.one_shot = true
	_picker_timer.timeout.connect(_rebuild_picker_list)
	add_child(_picker_timer)

	_picker_modal = Control.new()
	_picker_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_picker_modal.z_index = 70
	_picker_modal.visible = false
	add_child(_picker_modal)

	var scrim := ColorRect.new()
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.color = Color(0.02, 0.04, 0.07, 0.78)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	_picker_modal.add_child(scrim)

	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	m.add_theme_constant_override("margin_left", 18)
	m.add_theme_constant_override("margin_top", 56)
	m.add_theme_constant_override("margin_right", 18)
	m.add_theme_constant_override("margin_bottom", 36)
	_picker_modal.add_child(m)

	var card := PanelContainer.new()
	var c_st := UiLook.round_flat(Color(0.09, 0.13, 0.19, 0.98), 22.0, 14.0)
	c_st.border_color = Color(0.37, 0.81, 0.69, 0.45)
	c_st.set_border_width_all(1)
	card.add_theme_stylebox_override("panel", c_st)
	m.add_child(card)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	card.add_child(col)

	var hdr := HBoxContainer.new()
	col.add_child(hdr)
	var title := Label.new()
	title.text = tr("Add a sound")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(0.96, 0.95, 0.92, 1))
	hdr.add_child(title)
	var close_btn := _make_circle_close_button(tr("Close"))
	close_btn.pressed.connect(func() -> void: _picker_modal.visible = false)
	hdr.add_child(close_btn)

	_picker_search = LineEdit.new()
	_picker_search.placeholder_text = tr("Search sounds…")
	_picker_search.custom_minimum_size = Vector2(0, 42)
	var s_st := UiLook.round_flat(Color(0.07, 0.10, 0.15, 0.95), 14.0, 10.0)
	s_st.border_color = Color(0.37, 0.81, 0.69, 0.35)
	s_st.set_border_width_all(1)
	_picker_search.add_theme_stylebox_override("normal", s_st)
	_picker_search.add_theme_stylebox_override("focus", s_st)
	_picker_search.text_changed.connect(func(_t: String) -> void: _picker_timer.start())
	col.add_child(_picker_search)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	var vb := scroll.get_v_scroll_bar()
	if vb:
		vb.modulate.a = 0.0
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(scroll)

	_picker_list = VBoxContainer.new()
	_picker_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_picker_list.add_theme_constant_override("separation", 6)
	scroll.add_child(_picker_list)


func _open_picker() -> void:
	_picker_search.text = ""
	_rebuild_picker_list()
	_picker_modal.visible = true


func _rebuild_picker_list() -> void:
	for ch in _picker_list.get_children():
		_picker_list.remove_child(ch)
		ch.queue_free()
	var q := _picker_search.text.strip_edges().to_lower()
	var used: Dictionary = {}
	for layer in _staged_layers:
		used[str(layer.get("sound_id", ""))] = true
	for sound in SoundCatalog.get_all_sounds():
		var sid: String = str(sound.get("id", ""))
		var raw_name: String = str(sound.get("name", ""))
		var raw_cat: String = str(sound.get("category", ""))
		if not q.is_empty():
			if (
				raw_name.to_lower().find(q) < 0
				and tr(raw_name).to_lower().find(q) < 0
				and raw_cat.to_lower().find(q) < 0
				and tr(raw_cat).to_lower().find(q) < 0
			):
				continue
		var unlocked: bool = SoundCatalog.is_sound_unlocked(sound)
		var already: bool = used.has(sid)
		var row_btn := Button.new()
		row_btn.custom_minimum_size = Vector2(0, 52)
		row_btn.focus_mode = Control.FOCUS_NONE
		row_btn.disabled = already
		var r_st := UiLook.round_flat(Color(0.12, 0.16, 0.23, 0.92), 14.0, 8.0)
		r_st.border_color = Color(0.37, 0.81, 0.69, 0.25 if unlocked else 0.12)
		r_st.set_border_width_all(1)
		row_btn.add_theme_stylebox_override("normal", r_st)
		row_btn.add_theme_stylebox_override("hover", r_st)
		row_btn.add_theme_stylebox_override("pressed", r_st)
		row_btn.add_theme_stylebox_override("disabled", r_st)

		var hbox := HBoxContainer.new()
		hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		hbox.offset_left = 8
		hbox.offset_right = -12
		hbox.add_theme_constant_override("separation", 10)
		hbox.alignment = BoxContainer.ALIGNMENT_CENTER
		hbox.add_child(_make_thumb(str(sound.get("art", "")), 36.0))
		var nm := Label.new()
		nm.text = tr(raw_name)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.clip_text = true
		nm.add_theme_font_size_override("font_size", 15)
		nm.add_theme_color_override("font_color", Color(0.95, 0.96, 0.98, 0.55 if already else 1.0))
		hbox.add_child(nm)
		if already:
			var tag := Label.new()
			tag.text = tr("Added")
			tag.add_theme_font_size_override("font_size", 12)
			tag.add_theme_color_override("font_color", Color(0.55, 0.88, 0.78, 0.9))
			hbox.add_child(tag)
		elif not unlocked:
			var lock_icon := TextureRect.new()
			lock_icon.custom_minimum_size = Vector2(18, 18)
			lock_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			lock_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			lock_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			lock_icon.texture = UiLook.load_tex(ICON_PLUS_BADGE)
			hbox.add_child(lock_icon)
		row_btn.add_child(hbox)
		row_btn.pressed.connect(_on_picker_sound_chosen.bind(sound))
		_picker_list.add_child(row_btn)


func _on_picker_sound_chosen(sound: Dictionary) -> void:
	_picker_modal.visible = false
	if not SoundCatalog.is_sound_unlocked(sound):
		var nav := get_tree().get_first_node_in_group("main_nav")
		if nav != null and nav.has_method("show_paywall"):
			nav.call("show_paywall", sound, "mixer_locked_sound")
		return
	var sid: String = str(sound.get("id", ""))
	if _staged_layers.size() >= AudioController.max_mix_layers():
		_open_paywall_for_layers()
		return
	HapticsService.tap()
	_staged_layers.append({"sound_id": sid, "volume": 0.75})
	_staged_name = ""
	_staged_id = ""
	if AudioController.is_mix_active():
		AudioController.add_mix_layer(sound, 0.75)
	else:
		AudioController.start_mix(_staged_layers, "", "")
	_refresh_all()


# --- Save Mix Modal ---
func _build_save_modal() -> void:
	_save_modal = Control.new()
	_save_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_save_modal.z_index = 75
	_save_modal.visible = false
	add_child(_save_modal)

	var scrim := ColorRect.new()
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.color = Color(0.02, 0.04, 0.07, 0.78)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	_save_modal.add_child(scrim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_save_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(310, 0)
	var c_st := UiLook.round_flat(Color(0.10, 0.14, 0.20, 0.98), 22.0, 20.0)
	c_st.border_color = Color(0.37, 0.81, 0.69, 0.5)
	c_st.set_border_width_all(1)
	card.add_theme_stylebox_override("panel", c_st)
	center.add_child(card)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	card.add_child(col)

	var hdr := HBoxContainer.new()
	col.add_child(hdr)
	var title := Label.new()
	title.text = tr("Save Mix")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(0.96, 0.95, 0.92, 1))
	hdr.add_child(title)
	var close_btn := _make_circle_close_button(tr("Close"))
	close_btn.pressed.connect(func() -> void: _save_modal.visible = false)
	hdr.add_child(close_btn)

	_save_name_edit = LineEdit.new()
	_save_name_edit.placeholder_text = tr("Mix name…")
	_save_name_edit.custom_minimum_size = Vector2(0, 44)
	var e_st := UiLook.round_flat(Color(0.07, 0.10, 0.15, 0.95), 12.0, 10.0)
	e_st.border_color = Color(0.37, 0.81, 0.69, 0.45)
	e_st.set_border_width_all(1)
	_save_name_edit.add_theme_stylebox_override("normal", e_st)
	_save_name_edit.add_theme_stylebox_override("focus", e_st)
	col.add_child(_save_name_edit)

	var save_confirm := Button.new()
	save_confirm.text = tr("Save")
	save_confirm.custom_minimum_size = Vector2(0, 46)
	UiLook.style_primary_mint(save_confirm)
	save_confirm.pressed.connect(_on_save_confirmed)
	col.add_child(save_confirm)

	var cancel_btn := Button.new()
	cancel_btn.text = tr("Cancel")
	cancel_btn.custom_minimum_size = Vector2(0, 42)
	UiLook.style_ghost(cancel_btn)
	cancel_btn.pressed.connect(func() -> void: _save_modal.visible = false)
	col.add_child(cancel_btn)


func _on_save_confirmed() -> void:
	var mix_name := _save_name_edit.text.strip_edges()
	if mix_name.is_empty():
		mix_name = AudioController.get_mix_display_title()
	var saved := LocalPrefs.save_mix(mix_name, _staged_layers, _staged_id)
	_save_modal.visible = false
	if not saved.is_empty():
		_staged_name = str(saved.get("name", mix_name))
		_staged_id = str(saved.get("id", ""))
		if AudioController.is_mix_active():
			AudioController.set_mix_meta(_staged_name, _staged_id)
		AnalyticsService.log_event("mix_saved", {"layer_count": _staged_layers.size()})
		HapticsService.tap()
		_refresh_all()
