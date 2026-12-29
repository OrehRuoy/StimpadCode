extends Control

@onready var _buy_btn: Button = $Margin/VBox/BuyWrap/BuyBtn
@onready var _buy_wrap: Control = $Margin/VBox/BuyWrap
@onready var _buy_bg: TextureRect = $Margin/VBox/BuyWrap/BuyBg
@onready var _buy_label: Label = $Margin/VBox/BuyWrap/BuyContent/BuyLabel
@onready var _buy_icon: TextureRect = $Margin/VBox/BuyWrap/BuyContent/BuyIcon
@onready var _price_label: Label = $Margin/VBox/PriceLabel
@onready var _watch_wrap: Control = $Margin/VBox/WatchWrap
@onready var _watch_bg: TextureRect = $Margin/VBox/WatchWrap/WatchBg
@onready var _watch_label: Label = $Margin/VBox/WatchWrap/WatchContent/WatchLabel
@onready var _watch_icon: TextureRect = $Margin/VBox/WatchWrap/WatchContent/WatchIcon
@onready var _watch_btn: Button = $Margin/VBox/WatchWrap/WatchAdBtn
@onready var _watch_meta: HBoxContainer = $Margin/VBox/WatchMeta
@onready var _watch_hint: Label = $Margin/VBox/WatchMeta/WatchHint
@onready var _restore_wrap: Control = $Margin/VBox/RestoreWrap
@onready var _restore_bg: TextureRect = $Margin/VBox/RestoreWrap/RestoreBg
@onready var _restore_label: Label = $Margin/VBox/RestoreWrap/RestoreLabel
@onready var _restore_btn: Button = $Margin/VBox/RestoreWrap/RestoreBtn
@onready var _back_btn: Button = $TopBar/BackBtn
@onready var _status: Label = $Margin/VBox/StatusLabel
@onready var _margin: MarginContainer = $Margin
@onready var _top_bar: MarginContainer = $TopBar
@onready var _hero: TextureRect = $Margin/VBox/HeroFrame/Hero
@onready var _hero_frame: PanelContainer = $Margin/VBox/HeroFrame
@onready var _perks: TextureRect = $Margin/VBox/Perks
@onready var _subtitle: Label = $Margin/VBox/Subtitle
@onready var _title: Label = $Margin/VBox/Title
@onready var _title_art: TextureRect = $Margin/VBox/TitleArt
@onready var _perk_labels: HBoxContainer = $Margin/VBox/PerkLabels
@onready var _vbox: VBoxContainer = $Margin/VBox

var _focus_sound: Dictionary = {}
var _open_reason: String = ""
var _countdown_accum := 0.0
var _paywall_scroll: ScrollContainer
var _house_offer_btn: Button
var _waiting_for_ad := false
var _cooldown_gen := 0


func _ready() -> void:
	_buy_btn.pressed.connect(_on_buy)
	_watch_btn.pressed.connect(_on_watch_ad)
	_restore_btn.pressed.connect(_on_restore)
	_back_btn.pressed.connect(_on_back)
	IAPService.purchase_completed.connect(_on_purchase_done)
	IAPService.purchase_restored.connect(_on_restored)
	IAPService.purchase_failed.connect(_on_failed)
	IAPService.display_price_updated.connect(_on_display_price_updated)
	Entitlements.plus_changed.connect(func(_v): _refresh())
	AdsService.rewarded_unlock_completed.connect(_on_rewarded_done)
	AdsService.rewarded_unlock_failed.connect(_on_rewarded_failed)
	AdsService.rewarded_became_ready.connect(_on_rewarded_became_ready)
	AdsService.privacy_choices_availability_changed.connect(func(_available): _refresh())
	resized.connect(_apply_responsive_layout)
	_style_controls()
	_make_content_scroll()
	_ensure_house_offer_button()
	_apply_responsive_layout()
	_refresh()
	set_process(true)


func _process(delta: float) -> void:
	if not visible or not Entitlements.is_library_unlocked():
		return
	_countdown_accum += delta
	if _countdown_accum < 1.0:
		return
	_countdown_accum = 0.0
	_refresh()


func open_for_sound(sound: Dictionary = {}, reason: String = "", start_rewarded: bool = false) -> void:
	_focus_sound = sound
	_open_reason = reason
	_waiting_for_ad = false
	if not Entitlements.has_plus() and Entitlements.can_start_library_unlock():
		AdsService.ensure_initialized_for_rewarded()
		AdsService.prepare_rewarded_offer()
	_refresh()
	if AdsService.rewarded_tap_blocked():
		_status.text = AdsService.rewarded_unavailable_text()
		_apply_watch_cooldown()
		_arm_cooldown_refresh()
	elif start_rewarded and _watch_wrap.visible:
		call_deferred("_on_watch_ad")


func _style_controls() -> void:
	UiLook.style_back(_back_btn)
	_apply_cta_bold_font()
	_style_buy_cta()
	_style_watch_cta()
	_style_restore_cta()
	_style_hero()


func _apply_cta_bold_font() -> void:
	var base := load("res://assets/fonts/Nunito.ttf") as FontFile
	if base == null:
		return
	var bold := FontVariation.new()
	bold.base_font = base
	bold.variation_embolden = 0.65
	for lbl in [_buy_label, _watch_label, _restore_label]:
		if lbl != null:
			lbl.add_theme_font_override("font", bold)


func _style_flat_hit(btn: Button) -> void:
	btn.flat = true
	btn.text = ""
	var empty := StyleBoxEmpty.new()
	btn.add_theme_stylebox_override("normal", empty)
	btn.add_theme_stylebox_override("hover", empty)
	btn.add_theme_stylebox_override("pressed", empty)
	btn.add_theme_stylebox_override("disabled", empty)
	btn.add_theme_stylebox_override("focus", empty)


func _style_buy_cta() -> void:
	_buy_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_buy_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_buy_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style_flat_hit(_buy_btn)
	_wire_press_squash(_buy_btn, _buy_wrap)


func _style_watch_cta() -> void:
	_watch_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_watch_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_watch_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style_flat_hit(_watch_btn)
	_wire_press_squash(_watch_btn, _watch_wrap)


func _style_restore_cta() -> void:
	_restore_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_restore_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_restore_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style_flat_hit(_restore_btn)
	_wire_press_squash(_restore_btn, _restore_wrap)


func _wire_press_squash(btn: Button, wrap: Control) -> void:
	btn.button_down.connect(func() -> void:
		wrap.pivot_offset = wrap.size * 0.5
		var tw := create_tween()
		tw.tween_property(wrap, "scale", Vector2(0.97, 0.97), 0.06).set_trans(Tween.TRANS_SINE)
	)
	btn.button_up.connect(func() -> void:
		wrap.pivot_offset = wrap.size * 0.5
		var tw := create_tween()
		tw.tween_property(wrap, "scale", Vector2.ONE, 0.12).set_trans(Tween.TRANS_BACK)
	)


func _fit_cta_label(label: Label, max_width: float, max_size: int, min_size: int) -> void:
	if label == null or max_width < 40.0:
		return
	var font := label.get_theme_font("font")
	if font == null:
		font = ThemeDB.fallback_font
	var sz := max_size
	while sz > min_size:
		var tw := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		if tw <= max_width:
			break
		sz -= 1
	label.add_theme_font_size_override("font_size", sz)


func _style_hero() -> void:
	## Borderless Plus hero — same art for Plus menu and locked-sound offer.
	var empty := StyleBoxEmpty.new()
	_hero_frame.add_theme_stylebox_override("panel", empty)
	_hero_frame.clip_contents = false
	_hero.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hero.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if ResourceLoader.exists("res://assets/ui/paywall_hero.png"):
		_hero.texture = load("res://assets/ui/paywall_hero.png")


func _apply_responsive_layout() -> void:
	var vs := get_viewport_rect().size
	var margins := Responsive.safe_outer_margins(Responsive.content_margins(vs))
	var tablet := Responsive.is_tablet(vs)
	var watch_on := _watch_wrap.visible
	## Tighter packing when Watch Ad is shown so Restore stays on-screen.
	_margin.add_theme_constant_override("margin_left", int(margins.x))
	_margin.add_theme_constant_override("margin_top", int(maxf(margins.y, 6.0) + (44.0 if watch_on else 52.0)))
	_margin.add_theme_constant_override("margin_right", int(margins.z))
	_margin.add_theme_constant_override("margin_bottom", int(maxf(margins.w, 6.0)))
	_top_bar.add_theme_constant_override("margin_left", int(margins.x))
	_top_bar.add_theme_constant_override("margin_top", int(maxf(margins.y * 0.45, 6.0)))
	_top_bar.add_theme_constant_override("margin_right", int(margins.z))
	_vbox.add_theme_constant_override("separation", (6 if watch_on else 10) if tablet else (4 if watch_on else 7))
	_hero.custom_minimum_size = Vector2(0, (120 if watch_on else 150) if tablet else (88 if watch_on else 118))
	_hero_frame.custom_minimum_size = Vector2(0, (120 if watch_on else 150) if tablet else (88 if watch_on else 118))
	_title_art.custom_minimum_size = Vector2(0, (58 if watch_on else 72) if tablet else (42 if watch_on else 52))
	_perks.custom_minimum_size = Vector2(0, (70 if watch_on else 92) if tablet else (52 if watch_on else 68))
	_perk_labels.visible = not watch_on
	_buy_wrap.custom_minimum_size = Vector2(0, (92 if watch_on else 104) if tablet else (78 if watch_on else 90))
	_watch_wrap.custom_minimum_size = Vector2(0, 82 if tablet else 72)
	_restore_wrap.custom_minimum_size = Vector2(0, 74 if tablet else 64)
	var content_w := maxf(160.0, vs.x - margins.x - margins.z)
	var buy_h := _buy_wrap.custom_minimum_size.y
	var watch_h := _watch_wrap.custom_minimum_size.y
	var restore_h := _restore_wrap.custom_minimum_size.y
	if _buy_label != null:
		_buy_label.text = tr("Unlock StimPad Plus")
		_buy_icon.custom_minimum_size = Vector2(38 if tablet else 32, 38 if tablet else 32)
		_fit_cta_label(_buy_label, minf(content_w, buy_h * 2.95) - 96.0, 23 if tablet else 19, 13)
	if _watch_label != null:
		_watch_label.text = tr("Watch Ad")
		_watch_icon.custom_minimum_size = Vector2(36 if tablet else 30, 36 if tablet else 30)
		_fit_cta_label(_watch_label, minf(content_w, watch_h * 2.95) - 90.0, 23 if tablet else 19, 13)
	if _restore_label != null:
		_restore_label.text = tr("Restore Purchases")
		_fit_cta_label(_restore_label, minf(content_w, restore_h * 2.95) - 44.0, 20 if tablet else 16, 12)
	_title.add_theme_font_size_override("font_size", 34 if tablet else 28)
	_subtitle.add_theme_font_size_override("font_size", 17 if tablet else 14)
	_status.add_theme_font_size_override("font_size", 15 if tablet else 12)
	_price_label.add_theme_font_size_override("font_size", 17 if tablet else 14)
	_watch_hint.add_theme_font_size_override("font_size", 14 if tablet else 12)
	for child in _perk_labels.get_children():
		if child is Label:
			(child as Label).add_theme_font_size_override("font_size", 14 if tablet else 12)


func _set_plus_title(_use_art: bool = true, _fallback_text: String = "StimPad Plus") -> void:
	## Always keep Plus branding (hero + title art) on this screen.
	_title_art.visible = true
	_title.visible = false


func _make_content_scroll() -> void:
	## Hero copy scrolls. Watch Ad and Unlock stay pinned under it so a tall
	## banner cannot cover them and they cannot scroll off the phone.
	var margin := _vbox.get_parent()
	var scroll := ScrollContainer.new()
	_paywall_scroll = scroll
	scroll.name = "PaywallScroll"
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	var actions := VBoxContainer.new()
	actions.name = "PaywallActions"
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.size_flags_vertical = Control.SIZE_SHRINK_END
	actions.add_theme_constant_override("separation", 4)
	for node in [_watch_wrap, _watch_meta, _buy_wrap, _price_label, _restore_wrap]:
		_vbox.remove_child(node)
		actions.add_child(node)
	margin.remove_child(_vbox)
	var column := VBoxContainer.new()
	column.name = "PaywallColumn"
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 6)
	margin.add_child(column)
	column.add_child(scroll)
	scroll.add_child(_vbox)
	column.add_child(actions)
	_vbox.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_vbox.alignment = BoxContainer.ALIGNMENT_BEGIN
	for bar in [scroll.get_h_scroll_bar(), scroll.get_v_scroll_bar()]:
		bar.modulate.a = 0.0
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _set_watch_visible(on: bool) -> void:
	_watch_wrap.visible = on
	_watch_meta.visible = on
	_watch_wrap.custom_minimum_size.y = 78.0 if on else 0.0
	_apply_responsive_layout()


func _reveal_actions() -> void:
	_apply_watch_cooldown()
	if AdsService.rewarded_tap_blocked() and not Entitlements.has_plus() and _watch_wrap.visible:
		_status.text = AdsService.rewarded_unavailable_text()
	if _paywall_scroll == null:
		return
	_paywall_scroll.call_deferred("ensure_control_visible", _status)


func _apply_watch_cooldown() -> void:
	var blocked := AdsService.rewarded_tap_blocked()
	_watch_btn.disabled = blocked
	_watch_wrap.modulate = Color(1, 1, 1, 0.55) if blocked else Color.WHITE


func _arm_cooldown_refresh() -> void:
	_cooldown_gen += 1
	var gen := _cooldown_gen
	get_tree().create_timer(AdsService.REWARDED_TAP_COOLDOWN_SEC).timeout.connect(func() -> void:
		if gen != _cooldown_gen or not is_instance_valid(self):
			return
		if AdsService.rewarded_tap_blocked():
			return
		_apply_watch_cooldown()
		if visible and _watch_wrap.visible and _waiting_for_ad:
			_waiting_for_ad = false
			_status.text = tr("Tap Watch Ad to try again.")
	, CONNECT_ONE_SHOT)


func _price_copy() -> String:
	return tr("%s · one-time") % IAPService.get_display_price()


func _on_display_price_updated(_price: String) -> void:
	_price_label.text = _price_copy()


func _library_clock() -> String:
	var left := Entitlements.library_unlock_seconds_left()
	return "%d:%02d" % [int(left / 60), left % 60]


func _all_sounds_status() -> String:
	var total := SoundCatalog.sounds.size()
	var free_count := SoundCatalog.get_free_sounds().size()
	return tr("Buying unlocks StimPad: all %d sounds (%d free, %d with Plus) and no ads.") % [total, free_count, total - free_count]


func _refresh() -> void:
	var sound_id := str(_focus_sound.get("id", ""))
	var sound_name := tr(str(_focus_sound.get("name", "this sound")))
	var has_focus := not sound_id.is_empty()
	## Daily unlock is offered on every locked paywall, including after a preview.
	## Ads that are not ready yet still show the button; the tap explains why.
	_set_plus_title(true)
	_buy_btn.disabled = false
	_buy_btn.mouse_filter = Control.MOUSE_FILTER_STOP
	_buy_wrap.modulate = Color.WHITE

	if Entitlements.has_plus():
		_subtitle.text = tr("You're all set")
		_status.text = tr("You have StimPad Plus. StimPad is unlocked, and ads are removed.")
		_price_label.text = tr("Owned")
		_set_watch_visible(false)
		_sync_house_offer_button()
		_reveal_actions()
		return
	_price_label.text = _price_copy()

	if Entitlements.is_library_unlocked():
		_subtitle.text = tr("Plus unlocked: %s left") % _library_clock()
		_status.text = tr("Everything is open for now. One purchase keeps StimPad unlocked, with no ads.")
		_set_watch_visible(false)
		_sync_house_offer_button()
		_reveal_actions()
		return

	## Watch Ad stays on a locked paywall until today's unlock is used.
	## Hidden for Plus, for a consent block, and after the daily unlock.
	_watch_hint.text = tr("Plus free for 20 min")
	var can_watch := AdsService.can_offer_rewarded() and Entitlements.can_start_library_unlock()
	_set_watch_visible(can_watch)
	if _open_reason == "library_window_ended":
		_subtitle.text = tr("One purchase unlocks StimPad")
		_status.text = tr("Your 20 minutes of Plus are up. Get Plus to keep every sound, or tap Restore if you already bought it.")
	elif Entitlements.library_used_today() or not Entitlements.can_start_library_unlock():
		_subtitle.text = tr("\"%s\" is a Plus sound. Buying unlocks StimPad.") % sound_name if has_focus else tr("One purchase unlocks StimPad")
		_status.text = tr("Come back tomorrow or get Plus")
	elif has_focus:
		_subtitle.text = tr("\"%s\" is a Plus sound. Buying unlocks StimPad.") % sound_name
		_status.text = tr("Watch one ad and every sound is open for 20 minutes today. Or get Plus for good.")
	else:
		_subtitle.text = tr("One purchase unlocks StimPad")
		_status.text = _all_sounds_status()
	_sync_house_offer_button()
	_reveal_actions()


func _on_watch_ad() -> void:
	if _watch_btn.disabled or AdsService.rewarded_tap_blocked():
		_apply_watch_cooldown()
		return
	_watch_btn.disabled = true
	_watch_wrap.modulate = Color(1, 1, 1, 0.72)
	_waiting_for_ad = true
	_status.text = tr("Loading ad…")
	AnalyticsService.log_event("paywall_watch_ad_tap", {"scope": "library"})
	AdsService.try_show_rewarded_for_library()


func _on_rewarded_became_ready() -> void:
	if not visible:
		return
	var resume := _waiting_for_ad or _watch_btn.disabled
	_apply_watch_cooldown()
	if not resume or not Entitlements.can_start_library_unlock():
		return
	_waiting_for_ad = false
	_status.text = tr("Ad ready — tap Watch Ad")


func _on_rewarded_done() -> void:
	_waiting_for_ad = false
	_refresh()
	if not _focus_sound.is_empty():
		_nav_call("show_player", [_focus_sound])
	else:
		_nav_call("show_home")


func _ensure_house_offer_button() -> void:
	## Opening the partner app does not grant the 20-minute unlock.
	var btn := Button.new()
	btn.name = "HouseOfferBtn"
	btn.text = tr("Open a partner app")
	btn.visible = false
	btn.custom_minimum_size = Vector2(0, 48)
	btn.pressed.connect(func() -> void:
		AdsService.open_current_house_ad()
	)
	var actions := _vbox.get_parent().get_parent().get_node_or_null("PaywallActions")
	if actions == null:
		_vbox.add_child(btn)
	else:
		actions.add_child(btn)
		actions.move_child(btn, mini(2, actions.get_child_count() - 1))
	_house_offer_btn = btn


func _sync_house_offer_button() -> void:
	if _house_offer_btn == null:
		return
	_house_offer_btn.visible = AdsService.house_reward_offer_visible()


func _on_rewarded_failed(reason: String) -> void:
	## A miss stays on screen with the button visible, but taps wait out the short cooldown.
	## Closing early or hitting the daily cap is not that miss, and neither one unlocks anything.
	var retry := AdsService.rewarded_failure_can_retry()
	_waiting_for_ad = retry
	if retry:
		_status.text = AdsService.rewarded_unavailable_text()
		_apply_watch_cooldown()
		_arm_cooldown_refresh()
	else:
		_status.text = reason
		_apply_watch_cooldown()
	_sync_house_offer_button()


func _on_buy() -> void:
	if Entitlements.has_plus():
		if not _focus_sound.is_empty():
			_nav_call("show_player", [_focus_sound])
		else:
			_nav_call("show_home")
		return
	var buy := {"source": "iap"}
	if IAPService.has_live_price():
		buy["price"] = IAPService.get_display_price()
	AnalyticsService.log_event("paywall_buy_tap", buy)
	IAPService.purchase_plus()


func _on_restore() -> void:
	AnalyticsService.log_event("paywall_restore_tap", {})
	if OS.get_name() == "iOS" or Platform.is_android():
		_status.text = tr("Checking your purchases…")
		var missing := tr("No purchase found for this Google account.") if Platform.is_android() else tr("No purchase found for this Apple ID.")
		get_tree().create_timer(6.0).timeout.connect(func() -> void:
			if Entitlements.has_plus() or not is_instance_valid(self) or not visible:
				return
			_status.text = missing
		, CONNECT_ONE_SHOT)
	IAPService.restore_purchases()


func _on_purchase_done(_product_id: String) -> void:
	var done := {"product_id": str(_product_id)}
	if IAPService.has_live_price() and IAPService.get_price_value() > 0.0 and not IAPService.get_currency_code().is_empty():
		done["value"] = IAPService.get_price_value()
		done["currency"] = IAPService.get_currency_code()
	elif IAPService.has_live_price():
		done["price_display"] = IAPService.get_display_price()
	AnalyticsService.log_event("plus_purchase_success", done)
	_refresh()
	_nav_call("show_home")


func _on_restored(product_ids: Array) -> void:
	if product_ids.is_empty():
		if Platform.is_android():
			_status.text = tr("No purchase found for this Google account.")
		else:
			_status.text = tr("No purchases found to restore.")
	else:
		_status.text = tr("Purchase restored.")
		_refresh()


func _on_failed(_product_id: String, reason: String) -> void:
	_status.text = tr("Purchase failed: %s") % reason


func _on_back() -> void:
	AnalyticsService.log_event("paywall_back_tap", {})
	if not _nav_call("show_home"):
		visible = false


func _nav_call(method_name: String, args: Array = []) -> bool:
	var nav := get_tree().get_first_node_in_group("main_nav")
	if nav == null:
		push_warning("PaywallScreen: main_nav missing for %s" % method_name)
		return false
	if not nav.has_method(method_name):
		push_warning("PaywallScreen: main_nav missing method %s" % method_name)
		return false
	nav.callv(method_name, args)
	return true
