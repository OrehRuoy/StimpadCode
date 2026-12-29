extends Control

@onready var _title: Label = $Margin/VBox/Title
@onready var _art: TextureRect = $Margin/VBox/ArtFrame/Art
@onready var _fx_layer: ColorRect = $Margin/VBox/ArtFrame/FxLayer
@onready var _play_stop_btn: Button = $Margin/VBox/ControlsPanel/Controls/PlayStopBtn
@onready var _repeat_btn: Button = $Margin/VBox/ControlsPanel/Controls/RepeatBtn
@onready var _back_btn: Button = $Margin/VBox/Top/BackBtn
@onready var _favorite_btn: Button = $Margin/VBox/Top/FavoriteBtn
@onready var _rate_panel: VBoxContainer = $Margin/VBox/RatePanel
@onready var _rate_label: Label = $Margin/VBox/RatePanel/RateLabel
@onready var _rate_slider: HSlider = $Margin/VBox/RatePanel/RateSlider
@onready var _controls_panel: PanelContainer = $Margin/VBox/ControlsPanel
@onready var _art_frame: PanelContainer = $Margin/VBox/ArtFrame
@onready var _margin: MarginContainer = $Margin
@onready var _vbox: VBoxContainer = $Margin/VBox

const FAV_ON := "res://assets/ui/icon_favorite_on.png"
const FAV_OFF := "res://assets/ui/icon_favorite_off.png"
const ICON_PLAY := "res://assets/ui/icon_play.png"
const ICON_STOP := "res://assets/ui/icon_stop.png"

var _sound: Dictionary = {}
var _is_playing: bool = false
var _breathe_tween: Tween
var _press_tween: Tween
var _play_ripple_timer: Timer
var _timer_row: HFlowContainer
var _timer_buttons: Dictionary = {}
var _preview_mode := false
var _preview_label: Label
var _library_label: Label
var _quick_row: HFlowContainer
var _layer_btn: Button
var _head_floss_btn: Button
var _dim_btn: Button
var _timer_countdown_label: Label
var _rate_reset_btn: Button
var _dim_overlay: ColorRect
var _dim_title: Label
var _dim_status: Label
var _dimmed := false
var _clock_timer: Timer


func _ready() -> void:
	add_to_group("player_screen")
	_back_btn.pressed.connect(_on_back)
	_play_stop_btn.pressed.connect(_on_play_stop)
	_play_stop_btn.button_down.connect(_on_play_press_down)
	_play_stop_btn.button_up.connect(_on_play_press_up)
	_repeat_btn.pressed.connect(_on_repeat_toggle)
	_favorite_btn.pressed.connect(_on_favorite_toggle)
	_rate_slider.value_changed.connect(_on_rate_changed)
	AudioController.playback_started.connect(_on_playback_started)
	AudioController.playback_stopped.connect(_on_playback_stopped)
	AudioController.playback_finished.connect(_on_playback_stopped)
	AudioController.session_duration_changed.connect(func(_s: int) -> void: _sync_clock_timer())
	HeadFlossService.head_floss_changed.connect(func(_on: bool) -> void: _refresh_head_floss_btn())
	LocalPrefs.reduced_motion_changed.connect(_on_reduced_motion_changed)
	Entitlements.temp_unlocks_changed.connect(_sync_clock_timer)
	visibility_changed.connect(_on_visibility_changed)
	resized.connect(_apply_responsive_layout)
	get_viewport().size_changed.connect(_apply_responsive_layout)
	_fx_layer.visible = false
	_play_ripple_timer = Timer.new()
	_play_ripple_timer.wait_time = 1.15
	_play_ripple_timer.one_shot = false
	_play_ripple_timer.timeout.connect(_on_play_ripple_tick)
	add_child(_play_ripple_timer)
	_clock_timer = Timer.new()
	_clock_timer.wait_time = 0.5
	_clock_timer.one_shot = false
	_clock_timer.timeout.connect(_on_clock_tick)
	add_child(_clock_timer)
	_build_quick_row()
	_build_timer_chips()
	_build_rate_header()
	_build_dim_overlay()
	_style_controls()
	_apply_responsive_layout()
	_refresh_rate_controls()
	_refresh_repeat_btn()
	_refresh_head_floss_btn()
	_refresh_timer_chips()
	_set_play_stop_visual(false)
	_sync_clock_timer()


func _on_visibility_changed() -> void:
	if not visible and _dimmed:
		exit_dim_mode()
	if visible:
		_refresh_head_floss_btn()
		_refresh_rate_controls()
	_sync_clock_timer()


func _needs_clock() -> bool:
	if not visible:
		return false
	return _preview_mode or Entitlements.is_library_unlocked() or AudioController.get_stop_seconds_left() >= 0


func _sync_clock_timer() -> void:
	_on_clock_tick()
	if _clock_timer == null:
		return
	if _needs_clock():
		if _clock_timer.is_stopped():
			_clock_timer.start()
	elif not _clock_timer.is_stopped():
		_clock_timer.stop()


func _on_clock_tick() -> void:
	if _preview_mode and _preview_label != null:
		var left := AudioController.get_preview_seconds_left()
		var text := tr("Preview · %s") % ("%d:%02d" % [int(left / 60), left % 60])
		if _preview_label.text != text:
			_preview_label.text = text
	_refresh_player_library_label()
	_refresh_timer_countdown()


func _refresh_timer_countdown() -> void:
	if _timer_countdown_label == null:
		return
	var left := AudioController.get_stop_seconds_left()
	var show := left >= 0 and not _preview_mode
	_timer_countdown_label.visible = show
	if show:
		var clock := "%d:%02d" % [int(left / 60), left % 60]
		var text := tr("%s left") % clock
		if _timer_countdown_label.text != text:
			_timer_countdown_label.text = text
		if _dimmed and _dim_status != null:
			_dim_status.text = text
	elif _dimmed and _dim_status != null:
		_dim_status.text = tr("Playing")


func _refresh_player_library_label() -> void:
	_ensure_library_label()
	var on := Entitlements.is_library_unlocked()
	_library_label.visible = on and not _preview_mode
	if not _library_label.visible:
		return
	var left := Entitlements.library_unlock_seconds_left()
	var text := tr("Plus unlocked: %s left") % ("%d:%02d" % [int(left / 60), left % 60])
	if _library_label.text != text:
		_library_label.text = text


func _ensure_library_label() -> void:
	if _library_label != null:
		return
	_library_label = Label.new()
	_library_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_library_label.add_theme_font_size_override("font_size", 14)
	_library_label.add_theme_color_override("font_color", Color(0.55, 0.92, 0.82, 1))
	_vbox.add_child(_library_label)
	_vbox.move_child(_library_label, _title.get_index() + 1)


func open_preview(sound: Dictionary) -> void:
	close_preview()
	_preview_mode = true
	_sound = sound
	_title.text = tr(str(sound.get("name", "")))
	var art_path: String = str(sound.get("art", ""))
	if art_path != "" and ResourceLoader.exists(art_path):
		_art.texture = load(art_path)
	else:
		_art.texture = null
	_ensure_preview_label()
	_preview_label.visible = true
	_favorite_btn.visible = false
	_repeat_btn.visible = false
	if _layer_btn != null:
		_layer_btn.visible = false
	if _head_floss_btn != null:
		_head_floss_btn.visible = false
	if _dim_btn != null:
		_dim_btn.visible = false
	if _quick_row != null:
		_quick_row.visible = false
	if _timer_row != null:
		_timer_row.visible = false
	if _timer_countdown_label != null:
		_timer_countdown_label.visible = false
	_rate_panel.visible = false
	_set_play_stop_visual(true)
	_apply_art_frame(true)
	_start_breathe()
	_sync_clock_timer()


func close_preview() -> void:
	if _preview_label != null:
		_preview_label.visible = false
	var was_preview := _preview_mode
	_preview_mode = false
	if not was_preview:
		return
	_favorite_btn.visible = true
	if _quick_row != null:
		_quick_row.visible = true
	if _layer_btn != null:
		_layer_btn.visible = true
	if _head_floss_btn != null:
		_head_floss_btn.visible = true
	if _dim_btn != null:
		_dim_btn.visible = _is_playing
	if _timer_row != null:
		_timer_row.visible = true
	_refresh_timer_chips()
	_refresh_repeat_btn()
	_refresh_head_floss_btn()
	_refresh_rate_controls()
	_refresh_favorite_icon()
	_set_play_stop_visual(false)
	_apply_art_frame(false)
	_stop_breathe()
	_sync_clock_timer()


func _ensure_preview_label() -> void:
	if _preview_label != null:
		return
	_preview_label = Label.new()
	_preview_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_label.add_theme_font_size_override("font_size", 14)
	_preview_label.add_theme_color_override("font_color", Color(0.7, 0.78, 0.86, 1))
	_vbox.add_child(_preview_label)
	_vbox.move_child(_preview_label, _title.get_index() + 1)


func _style_controls() -> void:
	UiLook.style_back(_back_btn)
	UiLook.style_icon_button(_favorite_btn, FAV_OFF, true)
	UiLook.style_icon_button(_play_stop_btn, ICON_PLAY, true)
	_style_controls_panel_quiet()
	_rate_label.add_theme_color_override("font_color", Color(0.75, 0.82, 0.88, 1))
	_rate_slider.min_value = 0.5
	_rate_slider.max_value = 1.5
	_rate_slider.step = 0.05
	_rate_slider.custom_minimum_size = Vector2(0, 36)
	UiLook.style_hslider(_rate_slider)
	_title.add_theme_color_override("font_color", Color(0.86, 0.9, 0.94, 0.92))


func _style_controls_panel_quiet() -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.13, 0.18, 0.28)
	style.corner_radius_top_left = 32
	style.corner_radius_top_right = 32
	style.corner_radius_bottom_right = 32
	style.corner_radius_bottom_left = 32
	style.set_content_margin_all(12)
	style.border_color = Color(0.37, 0.81, 0.69, 0.12)
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	_controls_panel.add_theme_stylebox_override("panel", style)


func _apply_responsive_layout() -> void:
	var vs := get_viewport_rect().size
	var margins := Responsive.safe_outer_margins(Responsive.content_margins(vs))
	var tablet := Responsive.is_tablet(vs)
	## Extra top inset so Back never clips under the status bar / notch.
	var top := maxf(margins.y, 36.0 if tablet else 44.0)
	_margin.add_theme_constant_override("margin_left", int(margins.x))
	_margin.add_theme_constant_override("margin_top", int(top))
	_margin.add_theme_constant_override("margin_right", int(margins.z))
	## Extra floor when pitch is on so the slider is not sitting on the banner.
	var bottom := margins.w
	if LocalPrefs.show_pitch_speed:
		bottom += 16.0 if tablet else 20.0
	_margin.add_theme_constant_override("margin_bottom", int(bottom))
	_vbox.add_theme_constant_override("separation", 14 if tablet else 10)
	_title.add_theme_font_size_override("font_size", Responsive.title_font_size(vs))
	## Art expands into leftover space. A tall minimum pushes the timer chips
	## out of the screen and under the banner.
	var controls_h := 300.0 if LocalPrefs.show_pitch_speed else 230.0
	if tablet:
		controls_h += 48.0
	var art_room := vs.y - top - bottom - controls_h - 96.0
	var art_h := clampf(art_room, 120.0 if tablet else 88.0, Responsive.player_art_min_height(vs))
	_art_frame.custom_minimum_size = Vector2(0, art_h)
	var btn_h := Responsive.top_button_min_height(vs)
	_back_btn.custom_minimum_size = Vector2(100, btn_h)
	_favorite_btn.custom_minimum_size = Vector2(btn_h + 8.0, btn_h + 8.0)
	var play_s := 132.0 if tablet else 116.0
	_play_stop_btn.custom_minimum_size = Vector2(play_s, play_s)
	_play_stop_btn.add_theme_constant_override("icon_max_width", int(play_s))
	_favorite_btn.add_theme_constant_override("icon_max_width", int(btn_h + 4.0))
	_repeat_btn.custom_minimum_size = Vector2(124 if tablet else 108, 42 if tablet else 38)
	_repeat_btn.add_theme_font_size_override("font_size", 14 if tablet else 13)
	if _layer_btn != null:
		_layer_btn.custom_minimum_size = Vector2(106 if tablet else 92, 42 if tablet else 38)
		_layer_btn.add_theme_font_size_override("font_size", 14 if tablet else 13)
	if _head_floss_btn != null:
		_head_floss_btn.custom_minimum_size = Vector2(138 if tablet else 120, 42 if tablet else 38)
		_head_floss_btn.add_theme_font_size_override("font_size", 14 if tablet else 13)
	if _dim_btn != null:
		_dim_btn.custom_minimum_size = Vector2(118 if tablet else 100, 42 if tablet else 38)
		_dim_btn.add_theme_font_size_override("font_size", 14 if tablet else 13)
	for seconds in _timer_buttons:
		var chip: Button = _timer_buttons[seconds]
		chip.add_theme_font_size_override("font_size", 14 if tablet else 13)


func open_sound(sound: Dictionary) -> void:
	if _preview_mode:
		close_preview()
	_sound = sound
	_title.text = tr(str(sound.get("name", "")))
	var art_path: String = str(sound.get("art", ""))
	if art_path != "" and ResourceLoader.exists(art_path):
		_art.texture = load(art_path)
	else:
		_art.texture = null
	_refresh_favorite_icon()
	_refresh_rate_controls()
	_refresh_repeat_btn()
	_refresh_head_floss_btn()
	_refresh_timer_chips()
	_sync_clock_timer()
	_art.rotation_degrees = 0
	_art.scale = Vector2.ONE
	_art.position = Vector2.ZERO
	_art.modulate = Color.WHITE
	_play_stop_btn.scale = Vector2.ONE
	var already := (
		AudioController.is_playing()
		and AudioController.get_current_sound_id() == str(sound.get("id", ""))
	)
	if already:
		_set_play_stop_visual(true)
		_apply_art_frame(true)
		_start_breathe()
		if LocalPrefs.tap_ripples_enabled and not LocalPrefs.reduced_motion and _play_ripple_timer:
			_play_ripple_timer.start()
		return
	_fx_layer.visible = false
	_stop_breathe()
	_set_play_stop_visual(false)
	_apply_art_frame(false)
	## Soundboard UX: start playback as soon as the player opens.
	call_deferred("_autoplay_opened_sound")


func _autoplay_opened_sound() -> void:
	if _sound.is_empty() or not visible:
		return
	if AudioController.is_playing() and AudioController.get_current_sound_id() == str(_sound.get("id", "")):
		return
	HapticsService.play()
	_spawn_ripple_on_control(_play_stop_btn)
	AudioController.play_sound(_sound)


func _refresh_rate_controls() -> void:
	_rate_panel.visible = LocalPrefs.show_pitch_speed
	var rate := AudioController.get_playback_rate()
	_rate_slider.set_value_no_signal(rate)
	_update_rate_label(rate)
	_apply_responsive_layout()


func _update_rate_label(rate: float) -> void:
	_rate_label.text = tr("Pitch & Speed  ·  %.0f%%") % (rate * 100.0)
	if _rate_reset_btn != null:
		_rate_reset_btn.visible = absf(rate - 1.0) > 0.005


func _on_rate_changed(value: float) -> void:
	AudioController.set_playback_rate(value)
	LocalPrefs.save_prefs()
	_update_rate_label(value)


func _build_rate_header() -> void:
	var header := HBoxContainer.new()
	header.name = "RateHeader"
	header.alignment = BoxContainer.ALIGNMENT_CENTER
	header.add_theme_constant_override("separation", 10)
	_rate_panel.add_child(header)
	_rate_panel.move_child(header, 0)
	_rate_label.reparent(header)
	_rate_label.mouse_filter = Control.MOUSE_FILTER_STOP
	_rate_label.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_on_rate_reset()
	)
	_rate_reset_btn = Button.new()
	_rate_reset_btn.name = "RateResetBtn"
	_rate_reset_btn.text = tr("Reset")
	_rate_reset_btn.focus_mode = Control.FOCUS_NONE
	_rate_reset_btn.custom_minimum_size = Vector2(0, 30)
	_rate_reset_btn.add_theme_font_size_override("font_size", 12)
	UiLook.style_ghost(_rate_reset_btn)
	_rate_reset_btn.pressed.connect(_on_rate_reset)
	header.add_child(_rate_reset_btn)


func _on_rate_reset() -> void:
	if absf(AudioController.get_playback_rate() - 1.0) <= 0.005:
		return
	HapticsService.tap()
	AudioController.set_playback_rate(1.0)
	LocalPrefs.save_prefs()
	_rate_slider.set_value_no_signal(1.0)
	_update_rate_label(1.0)


func _build_quick_row() -> void:
	var controls := $Margin/VBox/ControlsPanel/Controls as VBoxContainer
	_quick_row = HFlowContainer.new()
	_quick_row.name = "QuickRow"
	_quick_row.alignment = FlowContainer.ALIGNMENT_CENTER
	_quick_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_quick_row.add_theme_constant_override("h_separation", 8)
	_quick_row.add_theme_constant_override("v_separation", 6)
	controls.add_child(_quick_row)
	controls.move_child(_quick_row, _repeat_btn.get_index())
	_layer_btn = Button.new()
	_layer_btn.name = "LayerQuickBtn"
	_layer_btn.text = tr("+ Layer")
	_layer_btn.focus_mode = Control.FOCUS_NONE
	_layer_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	UiLook.style_chip(_layer_btn, true)
	_layer_btn.pressed.connect(_on_layer_pressed)
	_quick_row.add_child(_layer_btn)
	_repeat_btn.reparent(_quick_row)
	_head_floss_btn = Button.new()
	_head_floss_btn.name = "HeadFlossQuickBtn"
	_head_floss_btn.focus_mode = Control.FOCUS_NONE
	_head_floss_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_head_floss_btn.pressed.connect(_on_head_floss_quick_toggle)
	_quick_row.add_child(_head_floss_btn)
	_dim_btn = Button.new()
	_dim_btn.name = "DimScreenBtn"
	_dim_btn.text = tr("Dim Screen")
	_dim_btn.focus_mode = Control.FOCUS_NONE
	_dim_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_dim_btn.visible = false
	UiLook.style_chip(_dim_btn, false)
	_dim_btn.pressed.connect(_enter_dim_mode)
	_quick_row.add_child(_dim_btn)


func _refresh_head_floss_btn() -> void:
	if _head_floss_btn == null:
		return
	var on := HeadFlossService.is_enabled()
	_head_floss_btn.text = tr("Head Floss  On") if on else tr("Head Floss  Off")
	UiLook.style_chip(_head_floss_btn, on)


func _on_layer_pressed() -> void:
	if _preview_mode or _sound.is_empty():
		return
	HapticsService.tap()
	var nav := get_tree().get_first_node_in_group("main_nav")
	if nav != null and nav.has_method("open_mixer_from_sound"):
		nav.call("open_mixer_from_sound", _sound)


func _on_head_floss_quick_toggle() -> void:
	var next := not HeadFlossService.is_enabled()
	HeadFlossService.set_enabled(next)
	if next:
		FeatureTipService.notify_feature_used("head_floss")
	HapticsService.tap()
	_spawn_ripple_on_control(_head_floss_btn)
	_refresh_head_floss_btn()


func _refresh_repeat_btn() -> void:
	var is_loop := str(_sound.get("mode", "oneshot")) == "loop"
	_repeat_btn.visible = not _preview_mode and not is_loop
	var on := LocalPrefs.repeat_oneshots
	_repeat_btn.text = tr("Repeat  On") if on else tr("Repeat  Off")
	UiLook.style_chip(_repeat_btn, on)
	_repeat_btn.tooltip_text = (
		tr("Short sounds keep replaying until you stop")
		if on
		else tr("Turn on to replay short sounds automatically")
	)


func _build_dim_overlay() -> void:
	_dim_overlay = ColorRect.new()
	_dim_overlay.name = "DimOverlay"
	_dim_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim_overlay.color = Color(0.0, 0.0, 0.0, 0.96)
	_dim_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_dim_overlay.z_index = 90
	_dim_overlay.visible = false
	_dim_overlay.gui_input.connect(_on_dim_overlay_input)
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
	if _dim_overlay == null or _preview_mode or not _is_playing:
		return
	HapticsService.tap()
	_dimmed = true
	_dim_title.text = _title.text
	var left := AudioController.get_stop_seconds_left()
	_dim_status.text = tr("%s left") % ("%d:%02d" % [int(left / 60), left % 60]) if left >= 0 else tr("Playing")
	_dim_overlay.visible = true
	if LocalPrefs.reduced_motion:
		_dim_overlay.modulate.a = 1.0
		return
	_dim_overlay.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(_dim_overlay, "modulate:a", 1.0, 0.25)


func exit_dim_mode() -> void:
	if not _dimmed:
		return
	_dimmed = false
	if _dim_overlay != null:
		_dim_overlay.visible = false


func is_dimmed() -> bool:
	return _dimmed


func _on_dim_overlay_input(event: InputEvent) -> void:
	if event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		exit_dim_mode()
		_dim_overlay.accept_event()
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		exit_dim_mode()
		_dim_overlay.accept_event()


func _build_timer_chips() -> void:
	_timer_row = HFlowContainer.new()
	_timer_row.name = "TimerRow"
	_timer_row.alignment = FlowContainer.ALIGNMENT_CENTER
	_timer_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_timer_row.add_theme_constant_override("h_separation", 6)
	_timer_row.add_theme_constant_override("v_separation", 6)
	var specs: Array[Dictionary] = [
		{"sec": AudioController.DURATION_UNTIL_STOP, "label": tr("Until I stop")},
		{"sec": 15 * 60, "label": tr("15 min")},
		{"sec": 30 * 60, "label": tr("30 min")},
		{"sec": 60 * 60, "label": tr("60 min")},
	]
	for spec in specs:
		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.text = str(spec["label"])
		btn.custom_minimum_size = Vector2(0, 40)
		var seconds: int = int(spec["sec"])
		btn.pressed.connect(_on_timer_chip.bind(seconds))
		_timer_row.add_child(btn)
		_timer_buttons[seconds] = btn
	var controls := $Margin/VBox/ControlsPanel/Controls as VBoxContainer
	controls.add_child(_timer_row)
	controls.move_child(_timer_row, _quick_row.get_index() + 1)
	_timer_countdown_label = Label.new()
	_timer_countdown_label.name = "TimerCountdown"
	_timer_countdown_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_timer_countdown_label.add_theme_font_size_override("font_size", 14)
	_timer_countdown_label.add_theme_color_override("font_color", Color(0.55, 0.92, 0.82, 1))
	_timer_countdown_label.visible = false
	controls.add_child(_timer_countdown_label)
	controls.move_child(_timer_countdown_label, _timer_row.get_index() + 1)


func _refresh_timer_chips() -> void:
	var selected := AudioController.get_session_duration()
	for seconds in _timer_buttons:
		var chip: Button = _timer_buttons[seconds]
		var on := int(seconds) == selected
		UiLook.style_chip(chip, on)
		chip.custom_minimum_size = Vector2(0, 40)


func _on_timer_chip(seconds: int) -> void:
	AudioController.set_session_duration(seconds)
	HapticsService.tap()
	_spawn_ripple_on_control(_timer_buttons[seconds])
	_refresh_timer_chips()


func _on_repeat_toggle() -> void:
	LocalPrefs.repeat_oneshots = not LocalPrefs.repeat_oneshots
	LocalPrefs.save_prefs()
	HapticsService.tap()
	_spawn_ripple_on_control(_repeat_btn)
	_refresh_repeat_btn()
	## If already playing a oneshot, restart so loop flags apply.
	if _is_playing and not _sound.is_empty():
		AudioController.play_sound(_sound)


func get_current_ambient_color() -> Color:
	return _ambient_accent_for_sound(_sound)


func _ambient_accent_for_sound(sound: Dictionary) -> Color:
	var tag: String = str(sound.get("animation", "")).to_lower()
	if tag == "note_rainbow":
		return Color(0.68, 0.58, 0.96, 1.0)
	if tag == "static_soft":
		return Color(0.58, 0.72, 0.92, 1.0)
	if tag.ends_with("_orange"):
		return Color(0.98, 0.56, 0.26, 1.0)
	if tag.ends_with("_amber"):
		return Color(0.95, 0.70, 0.28, 1.0)
	if tag.ends_with("_gold"):
		return Color(0.96, 0.80, 0.36, 1.0)
	if tag.ends_with("_yellow"):
		return Color(0.95, 0.84, 0.42, 1.0)
	if tag.ends_with("_red"):
		return Color(0.94, 0.40, 0.42, 1.0)
	if tag.ends_with("_purple"):
		return Color(0.68, 0.48, 0.96, 1.0)
	if tag.ends_with("_blue"):
		return Color(0.36, 0.70, 0.96, 1.0)
	if tag.ends_with("_cyan"):
		return Color(0.32, 0.84, 0.92, 1.0)
	if tag.ends_with("_teal"):
		return Color(0.37, 0.81, 0.69, 1.0)
	if tag.ends_with("_wood"):
		return Color(0.84, 0.60, 0.38, 1.0)
	if tag.ends_with("_cream"):
		return Color(0.92, 0.86, 0.74, 1.0)
	if tag.ends_with("_silver"):
		return Color(0.74, 0.82, 0.90, 1.0)
	if tag.ends_with("_white"):
		return Color(0.84, 0.91, 0.96, 1.0)
	if tag.ends_with("_gray"):
		return Color(0.60, 0.70, 0.80, 1.0)
	return Color(0.37, 0.81, 0.69, 1.0)


func _ambient_pulse_period(sound: Dictionary) -> float:
	var tag: String = str(sound.get("animation", "")).to_lower()
	for prefix in ["tick_", "click_", "tap_", "pop_", "beep_", "snip_", "crunch_", "crinkle_"]:
		if tag.begins_with(prefix):
			return 1.15
	for prefix in ["wail_", "flash_", "blast_", "honk_", "whistle_"]:
		if tag.begins_with(prefix):
			return 1.35
	return 1.85


func _apply_art_frame(playing: bool) -> void:
	var accent := _ambient_accent_for_sound(_sound)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.13, 0.18, 0.42)
	style.corner_radius_top_left = 28
	style.corner_radius_top_right = 28
	style.corner_radius_bottom_right = 28
	style.corner_radius_bottom_left = 28
	style.set_content_margin_all(10)
	if playing:
		style.border_color = Color(accent.r, accent.g, accent.b, 0.78)
		style.border_width_left = 3
		style.border_width_top = 3
		style.border_width_right = 3
		style.border_width_bottom = 3
		style.shadow_color = Color(accent.r, accent.g, accent.b, 0.42)
		style.shadow_size = 24
	else:
		style.border_color = Color(accent.r, accent.g, accent.b, 0.24)
		style.border_width_left = 1
		style.border_width_top = 1
		style.border_width_right = 1
		style.border_width_bottom = 1
		style.shadow_color = Color(0.02, 0.03, 0.05, 0.3)
		style.shadow_size = 10
	style.shadow_offset = Vector2(0, 4)
	_art_frame.add_theme_stylebox_override("panel", style)


func _on_play_press_down() -> void:
	if _press_tween:
		_press_tween.kill()
	if LocalPrefs.reduced_motion:
		_play_stop_btn.scale = Vector2.ONE
		return
	_press_tween = create_tween()
	_press_tween.tween_property(_play_stop_btn, "scale", Vector2(0.92, 0.92), 0.08).set_trans(Tween.TRANS_SINE)


func _on_play_press_up() -> void:
	if _press_tween:
		_press_tween.kill()
	if LocalPrefs.reduced_motion:
		_play_stop_btn.scale = Vector2.ONE
		return
	_press_tween = create_tween()
	_press_tween.tween_property(_play_stop_btn, "scale", Vector2.ONE, 0.12).set_trans(Tween.TRANS_SINE)


func _on_play_stop() -> void:
	if _preview_mode:
		HapticsService.tap()
		AudioController.stop()
		return
	if _is_playing:
		HapticsService.tap()
		AudioController.stop()
	else:
		HapticsService.play()
		_spawn_ripple_on_control(_play_stop_btn)
		AudioController.play_sound(_sound)


func _spawn_ripple_on_control(ctrl: Control) -> void:
	var layer := get_tree().get_first_node_in_group("tap_ripple_layer")
	if layer != null and layer.has_method("spawn_at_global"):
		layer.call("spawn_at_global", ctrl.get_global_rect().get_center())


func _on_play_ripple_tick() -> void:
	if not _is_playing or not LocalPrefs.tap_ripples_enabled or LocalPrefs.reduced_motion:
		return
	_spawn_ripple_on_control(_art_frame)


func _on_reduced_motion_changed(_enabled: bool) -> void:
	if not _is_playing:
		return
	if LocalPrefs.reduced_motion:
		_stop_breathe()
		if _play_ripple_timer:
			_play_ripple_timer.stop()
	else:
		_start_breathe()
		if LocalPrefs.tap_ripples_enabled and _play_ripple_timer:
			_play_ripple_timer.start()


func _on_playback_started(sound_id: String) -> void:
	if sound_id != str(_sound.get("id", "")):
		return
	_set_play_stop_visual(true)
	_apply_art_frame(true)
	_start_breathe()
	if LocalPrefs.tap_ripples_enabled and not LocalPrefs.reduced_motion and _play_ripple_timer:
		_play_ripple_timer.start()
	_sync_clock_timer()


func _on_playback_stopped(_sound_id: String = "") -> void:
	if _sound.is_empty():
		return
	if _sound_id != "" and _sound_id != str(_sound.get("id", "")):
		return
	_set_play_stop_visual(false)
	_apply_art_frame(false)
	_stop_breathe()
	exit_dim_mode()
	if _play_ripple_timer:
		_play_ripple_timer.stop()
	_sync_clock_timer()


func _on_back() -> void:
	get_tree().get_first_node_in_group("main_nav").call("show_home")


func _on_favorite_toggle() -> void:
	var sound_id := str(_sound.get("id", ""))
	LocalPrefs.toggle_favorite(sound_id)
	if LocalPrefs.is_favorite(sound_id):
		AnalyticsService.log_event("favorite_add", {
			"sound_id": sound_id,
			"favorites_count": LocalPrefs.favorites.size(),
		})
	HapticsService.tap()
	_spawn_ripple_on_control(_favorite_btn)
	_refresh_favorite_icon()


func _refresh_favorite_icon() -> void:
	var on := LocalPrefs.is_favorite(str(_sound.get("id", "")))
	var path := FAV_ON if on else FAV_OFF
	if ResourceLoader.exists(path):
		_favorite_btn.icon = load(path)
		_favorite_btn.expand_icon = true
	_favorite_btn.text = ""
	_favorite_btn.tooltip_text = tr("Remove favorite") if on else tr("Add to favorites")


func _set_play_stop_visual(playing: bool) -> void:
	_is_playing = playing
	if _dim_btn != null:
		_dim_btn.visible = playing and not _preview_mode
	var path := ICON_STOP if playing else ICON_PLAY
	if ResourceLoader.exists(path):
		_play_stop_btn.icon = load(path)
		_play_stop_btn.expand_icon = true
	_play_stop_btn.text = ""
	_play_stop_btn.tooltip_text = tr("Stop") if playing else tr("Play")
	_play_stop_btn.modulate = Color.WHITE


func _start_breathe() -> void:
	_stop_breathe()
	if LocalPrefs.reduced_motion:
		return
	var accent := _ambient_accent_for_sound(_sound)
	var period := _ambient_pulse_period(_sound)
	var tag := str(_sound.get("animation", "")).to_lower()
	_fx_layer.visible = true
	_fx_layer.color = Color(accent.r, accent.g, accent.b, 0.0)
	_breathe_tween = create_tween().set_loops()
	if tag == "note_rainbow":
		_breathe_tween.tween_property(_fx_layer, "color", Color(0.37, 0.81, 0.69, 0.11), 1.6).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_breathe_tween.tween_property(_fx_layer, "color", Color(0.68, 0.58, 0.96, 0.11), 1.6).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_breathe_tween.tween_property(_fx_layer, "color", Color(0.96, 0.78, 0.42, 0.11), 1.6).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	else:
		var art_glow := Color(1.0 + accent.r * 0.05, 1.0 + accent.g * 0.05, 1.0 + accent.b * 0.05, 1.0)
		_breathe_tween.tween_property(_art, "modulate", art_glow, period).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_breathe_tween.parallel().tween_property(_fx_layer, "color:a", 0.11, period).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_breathe_tween.tween_property(_art, "modulate", Color.WHITE, period).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_breathe_tween.parallel().tween_property(_fx_layer, "color:a", 0.0, period).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func _stop_breathe() -> void:
	if _breathe_tween != null:
		_breathe_tween.kill()
		_breathe_tween = null
	_art.modulate = Color.WHITE
	_art.scale = Vector2.ONE
	_fx_layer.color = Color(0.37, 0.81, 0.69, 0.0)
	_fx_layer.visible = false
