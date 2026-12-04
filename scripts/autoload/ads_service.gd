extends Node

signal banner_visibility_changed(visible: bool)
signal house_banner_changed
signal privacy_choices_availability_changed(available: bool)
signal rewarded_unlock_completed
signal rewarded_unlock_failed(reason: String)
## Fired when a rewarded ad finishes loading, including after the paywall already gave up waiting.
signal rewarded_became_ready

## iOS production (AdMob app + units).
const PROD_APP_ID_IOS := "ca-app-pub-5356882403986713~1231581339"
const PROD_BANNER_IOS := "ca-app-pub-5356882403986713/8726927974"
const PROD_INTERSTITIAL_IOS := "ca-app-pub-5356882403986713/9050627536"
const PROD_REWARDED_IOS := "ca-app-pub-5356882403986713/3474601293"
## Android production ids. The AdMob Android app is not linked to a store yet;
## Brock links it after the Play launch, and fill may be limited until then.
const PROD_APP_ID_ANDROID := "ca-app-pub-5356882403986713~7546788183"
const PROD_BANNER_ANDROID := "ca-app-pub-5356882403986713/6529044973"
const PROD_INTERSTITIAL_ANDROID := "ca-app-pub-5356882403986713/9366961309"
const PROD_REWARDED_ANDROID := "ca-app-pub-5356882403986713/8333081239"

const GOOGLE_TEST_APP_ID := "ca-app-pub-3940256099942544~3347511713"
const GOOGLE_TEST_BANNER_ANDROID := "ca-app-pub-3940256099942544/6300978111"
const GOOGLE_TEST_INTERSTITIAL_ANDROID := "ca-app-pub-3940256099942544/1033173712"
const GOOGLE_TEST_REWARDED_ANDROID := "ca-app-pub-3940256099942544/5224354917"
const ATT_TEXT := (
	"StimPad uses this to show more relevant ads on the free tier. "
	+ "You can change this anytime in Settings."
)

## Cold-start ads on after splash/home ready (W4D/Circuit Sort: ATT → initialize → UMP).
## Still gated behind notify_ui_ready() so we never init during the texture spike.
const ENABLE_COLD_START_ADS := true

var _ads_enabled: bool = true
## True only after ATT (iOS) + UMP consent + Mobile Ads init — ads must not load before this.
var _sdk_ready: bool = false
var _admob_ready: bool = false
var _mobile_ads_init_started: bool = false
var _admob_init_cb_fired: bool = false
var _ump_started: bool = false
var _android_gather_active: bool = false
var _android_privacy_form_open: bool = false
var _android_consent_finished: bool = false
var _ads_blocked_by_consent: bool = false
var _consent_bridge_cached: Variant = null
var _consent_bridge_lookup_failed: bool = false
var _playback_active: bool = false
var _admob: Admob
var _interstitial_ready: bool = false
var _interstitial_fail_code: int = -1
var _rewarded_ready: bool = false
var _admob_setup_started: bool = false

var _att_resolved: bool = false
var _att_pending: bool = false
var _consent_form_pending: bool = false
var _privacy_settings_request: bool = false
## Single native banner for the whole free-tier session (AdMob auto-refreshes ~30–60s).
var _banner_load_requested: bool = false
var _banner_load_in_flight: bool = false
var _banner_retry_count: int = 0
var _rewarded_load_in_flight: bool = false
var _rewarded_retry_armed: bool = false
var _requested_interstitial_unit: String = ""
var _interstitial_load_in_flight: bool = false
var _interstitial_retry_count: int = 0
## True after AdMob reports a banner impression (ad actually on screen).
var _banner_impression_recorded: bool = false
var _banner_measured_height: float = 0.0

const BANNER_RETRY_MAX := 4
const INTERSTITIAL_RETRY_MAX := 3
## Google: do not immediately re-request after no-fill (code 3). One late retry
## lets fill appear if AdMob verifies the app mid-session.
const NO_FILL_RETRY_SEC := 120.0
const AD_ERROR_INTERNAL := 0
const AD_ERROR_INVALID_REQUEST := 1
const AD_ERROR_NETWORK := 2
const AD_ERROR_NO_FILL := 3

## Fullscreen caps live in res://scripts/ad_policy.gd.
const AdCaps := preload("res://scripts/ad_policy.gd")
const INTERSTITIAL_MIN_INTERVAL_SEC := AdCaps.INTERSTITIAL_MIN_INTERVAL_SEC
const INTERSTITIAL_SESSION_GRACE_SEC := AdCaps.INTERSTITIAL_SESSION_GRACE_SEC
## Android house art rotates on this interval. It does not request an ad.
const BANNER_REFRESH_SEC := 45.0
## Failed banner loads wait 45s, then 90, 180, and 300, then stay at 300.
const BANNER_FAIL_BACKOFF_SEC: Array[float] = [45.0, 90.0, 180.0, 300.0]
## Wait after a rewarded load failure before requesting that unit again.
const REWARDED_LOAD_FAIL_COOLDOWN_SEC := 60.0
## How long a Watch Ad tap waits for an in-flight load before asking the person to tap again.
const REWARDED_SHOW_WAIT_SEC := 20.0
## After a miss, ignore extra taps so the button cannot be spammed. The paywall keeps it visible.
const REWARDED_TAP_COOLDOWN_SEC := 10.0
## Rewarded ads expire about an hour after they load. Reload before that so a tap does not show a dead ad.
const REWARDED_MAX_AGE_SEC := AdCaps.REWARDED_MAX_AGE_SEC
## A load that never calls back must not latch "in flight" and block every later request.
const REWARDED_LOAD_TIMEOUT_SEC := 30.0
## A few points so the last control does not sit on the ad's top edge.
const BANNER_UI_GAP := 4.0

var _session_started_unix: float = 0.0
var _last_interstitial_unix: float = -99999.0
var _banner_mounted: bool = false
var _banner_refresh_armed: bool = false
var _banner_refresh_gen: int = 0
var _banner_ad_id: String = ""
## Session counters flushed when the app leaves the foreground. No ad ids.
var _banner_refresh_count: int = 0
var _banner_impression_count: int = 0
var _banner_foreground_start_unix: float = 0.0
var _application_paused: bool = false
var _last_banner_creative_unix: float = -99999.0
var _house_ad: Dictionary = {}
var _house_logged: bool = false
## House creative only after a no-fill or load error, not during the first request.
var _house_fallback_active: bool = false
var _banner_unit: String = ""
var _rewarded_unit: String = ""
var _last_accel := Vector3.ZERO
var _shake_cool := 0.0
var _singleton_found: bool = false
var _ump_status: String = ""
var _last_ump_state: int = -2
var _last_banner_result: String = "none"
var _last_rewarded_result: String = "none"
var _last_banner_error: String = ""
var _last_rewarded_error: String = ""
var _last_rewarded_failure_code: String = ""
var _rewarded_retry_until_unix: float = 0.0
var _house_reward_offer: bool = false
var _ads_debug_layer: CanvasLayer
var _ads_debug_body: Label
var _test_ads_check: CheckButton
var _house_rotate_armed: bool = false
var _house_rotate_gen: int = 0
var _pending_reward_active: bool = false
var _fullscreen_ad_since_unix: float = 0.0
## When the last fullscreen ad closed. Review waits until this is a quiet moment.
var _fullscreen_closed_unix: float = 0.0
var _reward_earned_pending: bool = false
var _rewarded_loaded_unix: float = 0.0
var _rewarded_load_gen: int = 0
var _rewarded_show_gen: int = 0
var _rewarded_show_started: bool = false
## Main UI (home grid) finished first paint — set via notify_ui_ready().
var _ui_ready: bool = false


func _ready() -> void:
	_session_started_unix = Time.get_unix_time_from_system()
	AudioController.playback_started.connect(_on_playback_started)
	AudioController.playback_stopped.connect(_on_playback_stopped)
	AudioController.playback_finished.connect(_on_playback_stopped)
	## Do not start AdMob until Main dismisses the boot overlay (home content ready).
	## Starting during cold load / texture spike crashes TestFlight devices.
	## Consent polling turns processing on when a gather starts.
	## Shake is debug-only so a release player cannot open the status panel.
	set_process(Platform.is_android() and OS.is_debug_build())


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		_application_paused = true
		_pause_banner_for_background()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_application_paused = false
		_banner_foreground_start_unix = Time.get_unix_time_from_system()
		keep_banner_visible()


func notify_ui_ready() -> void:
	if _ui_ready:
		return
	_ui_ready = true
	print("[AdsService] ui ready")
	if not ENABLE_COLD_START_ADS:
		print("[AdsService] Cold-start ads disabled — skipping AdMob init (crash isolation)")
		return
	call_deferred("_initialize_ads")


func set_ads_enabled(enabled: bool) -> void:
	## Test ads stays on even when Plus would turn the ad layer off.
	if not enabled and _android_test_ads_on():
		enabled = true
	_ads_enabled = enabled
	if not enabled:
		_banner_load_requested = false
		_banner_load_in_flight = false
		_banner_measured_height = 0.0
		hide_banner()
	else:
		ensure_banner_mounted()
		_preload_interstitial()
		_preload_rewarded()
	banner_visibility_changed.emit(should_show_banner())


func ads_allowed() -> bool:
	## StimPad Plus is the remove-ads purchase. Consent denial blocks every format too.
	return _ads_enabled and not _plus_blocks_ads() and not _ads_blocked_by_consent


func _banner_slot_open() -> bool:
	## The bottom slot stays reserved for non-Plus players even before AdMob
	## is ready, so the bar is a house ad instead of an empty gray strip.
	return ads_allowed()


func should_show_banner() -> bool:
	return (
		_banner_slot_open()
		and _has_mobile_ads()
		and _sdk_ready
	)


func is_native_banner_showing() -> bool:
	return _banner_mounted and _banner_impression_recorded


func should_show_house_banner() -> bool:
	if not _banner_slot_open() or _banner_mounted:
		return false
	## Android keeps a house creative in the slot while consent is pending,
	## during the first request, and after no-fill. iOS still waits for a load error.
	if Platform.is_android():
		return true
	return _house_fallback_active


func house_reward_offer_visible() -> bool:
	return _house_reward_offer and Platform.is_android() and not Entitlements.has_plus()


func current_house_ad() -> Dictionary:
	if _house_ad.is_empty():
		_rotate_house_ad(false)
	return _house_ad


func open_current_house_ad() -> void:
	var ad := current_house_ad()
	var url := str(ad.get("url", ""))
	if url.is_empty():
		return
	print("[AdsService] house ad open id=%s" % str(ad.get("id", "")))
	OS.shell_open(url)


func _rotate_house_ad(avoid_current: bool) -> void:
	var pool := HouseAds.for_platform()
	if pool.is_empty():
		_house_ad = {}
		return
	var choices: Array[Dictionary] = []
	var current_id := str(_house_ad.get("id", ""))
	for ad in pool:
		if avoid_current and str(ad.get("id", "")) == current_id:
			continue
		choices.append(ad)
	if choices.is_empty():
		choices = pool
	_house_ad = choices[randi() % choices.size()]


func _activate_house_fallback() -> void:
	_house_fallback_active = true
	_show_house_banner(true)
	house_banner_changed.emit()
	_arm_house_rotation()


func _show_house_banner(rotate: bool) -> void:
	if not should_show_house_banner():
		return
	if rotate or _house_ad.is_empty():
		_rotate_house_ad(rotate)
	if not _house_logged:
		_house_logged = true
		print("[AdsService] house ad showing id=%s platform=%s" % [
			str(_house_ad.get("id", "")),
			"ios" if OS.has_feature("ios") else "android",
		])
	house_banner_changed.emit()


func _banner_width_dp() -> int:
	## AdMob wants the width in points. Prefer the Godot viewport, which is
	## already in points with this project's stretch settings. Dividing a
	## point width by the screen scale asks AdMob for a banner that is too
	## narrow and looks cut off.
	var view_w := float(get_viewport().get_visible_rect().size.x)
	var scale := DisplayServer.screen_get_scale()
	var win_w := float(DisplayServer.window_get_size().x)
	var points := view_w
	if scale > 1.01 and win_w > view_w * 1.25:
		points = win_w / scale
	if view_w >= 320.0 and points > view_w * 1.25:
		points = view_w
	return maxi(320, int(round(points)))


func _choose_banner_height(measured: float, scale: float, win_h: float, view: Vector2) -> float:
	## Anchored adaptive banners are about 50pt on a phone and 90pt on a tablet.
	## The plugin may report that height in viewport units or in screen pixels.
	## Pick the reading that looks like a banner. Dividing a point height, or
	## clamping a pixel height, is what left the ad covering the sound screen.
	var tablet := Responsive.is_tablet(view)
	var fallback := 90.0 if tablet else 50.0
	var max_h := minf(view.y * 0.22, 160.0 if tablet else 110.0)
	if max_h < 50.0:
		max_h = 50.0
	if measured < 32.0:
		return fallback
	var options: Array[float] = [measured]
	if scale > 1.01:
		options.append(measured / scale)
	if win_h > view.y * 1.2 and win_h > 1.0:
		options.append(measured * view.y / win_h)
	var best := fallback
	var best_dist := 100000.0
	var found := false
	for option in options:
		if option < 32.0 or option > max_h:
			continue
		var dist := absf(option - fallback)
		if not found or dist < best_dist:
			found = true
			best = option
			best_dist = dist
	return best if found else fallback


func _banner_height_viewport() -> float:
	var view := get_viewport().get_visible_rect().size
	var scale := DisplayServer.screen_get_scale()
	var win_h := float(DisplayServer.window_get_size().y)
	var readings: Array[float] = []
	if _banner_measured_height >= 32.0:
		readings.append(_banner_measured_height)
	if _admob != null and _admob.is_banner_ad_loaded():
		var dim := _admob.get_banner_dimension(_banner_ad_id)
		if dim.y >= 32.0:
			readings.append(dim.y)
		var px := _admob.get_banner_dimension_in_pixels(_banner_ad_id)
		if px.y >= 32.0:
			readings.append(px.y)
	if readings.is_empty():
		return _choose_banner_height(0.0, scale, win_h, view)
	## Use the tallest sane reading so a pixel value cannot shrink the slot
	## under the creative that is actually on screen.
	var best := 0.0
	for reading in readings:
		best = maxf(best, _choose_banner_height(reading, scale, win_h, view))
	return best


func banner_reserved_height() -> float:
	if not _banner_slot_open():
		return 0.0
	## Keep the slot from the moment a banner should be on screen, so controls
	## are already above it when the creative appears.
	return _banner_height_viewport() + BANNER_UI_GAP


func can_show_interstitial() -> bool:
	return _interstitial_block_reason().is_empty()


func can_offer_rewarded() -> bool:
	if not ads_allowed():
		return false
	## Desktop/editor: simulate rewarded unlock for testing.
	if not OS.has_feature("mobile"):
		return true
	## Show Watch Ad even before SDK init (_admob may still be null).
	return (
		Engine.has_singleton("AdmobPlugin")
		or ResourceLoader.exists("res://addons/AdmobPlugin/Admob.gd")
	)


func ensure_initialized_for_rewarded() -> void:
	## Safe path: only start AdMob once home UI is up and user hit a locked sound.
	if _sdk_ready or _admob_setup_started:
		return
	if not _ui_ready:
		_ui_ready = true
	call_deferred("_initialize_ads")


func ensure_banner_mounted() -> void:
	## One native banner for the whole free-tier session (Home / Player / Settings / Paywall).
	## Navigation must never loadAd — only show the existing view.
	if not should_show_banner():
		if _banner_mounted:
			hide_banner()
		return
	if _admob != null and _admob.is_banner_ad_loaded():
		_show_current_banner()
		return
	_show_banner_native()


func keep_banner_visible() -> void:
	## Re-show a loaded banner after screen changes, app resume, or a full-screen ad.
	## When none is loaded (including after a background pause), request one.
	if not should_show_banner():
		return
	if _admob != null and _admob.is_banner_ad_loaded():
		_show_current_banner()
		return
	ensure_banner_mounted()


func show_banner_if_allowed() -> void:
	ensure_banner_mounted()


func hide_banner() -> void:
	_remove_known_banner_views()
	_banner_mounted = false
	_banner_impression_recorded = false
	_banner_refresh_armed = false
	_banner_refresh_gen += 1
	_banner_ad_id = ""
	_banner_load_requested = false
	_banner_load_in_flight = false
	banner_visibility_changed.emit(false)
	house_banner_changed.emit()


func _pause_banner_for_background() -> void:
	## Drop the native banner so AdMob stops refreshing while the app is off screen.
	## No layout or house-banner signals: the slot stays as it was until resume.
	if not ads_allowed():
		return
	_flush_banner_stats()
	if _admob != null:
		_remove_known_banner_views()
	_banner_mounted = false
	_banner_impression_recorded = false
	_banner_ad_id = ""
	_banner_load_requested = false
	_banner_load_in_flight = false
	_banner_refresh_armed = false
	_banner_refresh_gen += 1
	_banner_retry_count = 0


func _remove_known_banner_views() -> void:
	if _admob == null:
		return
	var current := _banner_ad_id
	_admob.remove_banner_ad_native(current)
	var cache = _admob._active_banner_ads
	if cache == null or not cache.has_method("all_keys"):
		return
	var keys: Array = cache.all_keys()
	for raw_id in keys:
		var extra := str(raw_id)
		if extra.is_empty() or extra == current:
			continue
		_admob.remove_banner_ad_native(extra)


func _flush_banner_stats() -> void:
	var foreground_sec := 0
	if _banner_foreground_start_unix > 0.0:
		foreground_sec = int(Time.get_unix_time_from_system() - _banner_foreground_start_unix)
		if foreground_sec < 0:
			foreground_sec = 0
	if _banner_refresh_count > 0:
		AnalyticsService.log_event("banner_stats", {
			"refreshes": _banner_refresh_count,
			"impressions": _banner_impression_count,
			"foreground_sec": foreground_sec,
		})
	_banner_refresh_count = 0
	_banner_impression_count = 0
	_banner_foreground_start_unix = 0.0


func try_show_interstitial_on_break(kind: String) -> void:
	## Natural breaks only: a stopped sound session, a timer that already stopped
	## the sound, or coming back from Settings. Callers must not use this mid-loop.
	var reason := _interstitial_block_reason()
	if reason == "not loaded":
		print("[AdsService] interstitial blocked reason=not loaded kind=%s" % kind)
		_preload_interstitial()
		return
	if not reason.is_empty():
		print("[AdsService] interstitial blocked reason=%s kind=%s grace=%.0f cooldown=%.0f" % [
			reason, kind, _session_grace_remaining(), _interstitial_cooldown_remaining(),
		])
		return
	if _admob == null or not _admob.is_interstitial_ad_loaded():
		_interstitial_ready = false
		_preload_interstitial()
		return
	_interstitial_ready = false
	_fullscreen_ad_since_unix = Time.get_unix_time_from_system()
	print("[AdsService] interstitial show kind=%s" % kind)
	_admob.show_interstitial_ad()


func _emit_rewarded_failed(code: String, message: String) -> void:
	_last_rewarded_failure_code = code
	if code in ["loading", "no_ad", "not_ready", "show_failed"]:
		_rewarded_retry_until_unix = Time.get_unix_time_from_system() + REWARDED_TAP_COOLDOWN_SEC
	var params := {"reason": code}
	var detail := _last_rewarded_error.strip_edges()
	if not detail.is_empty():
		params["detail"] = detail.substr(0, 100)
	AnalyticsService.log_event("rewarded_failed", params)
	rewarded_unlock_failed.emit(message)


func rewarded_failure_can_retry() -> bool:
	return _last_rewarded_failure_code in ["loading", "no_ad", "not_ready", "show_failed"]


func rewarded_tap_blocked() -> bool:
	return Time.get_unix_time_from_system() < _rewarded_retry_until_unix


func rewarded_unavailable_text() -> String:
	return tr("No ad is available right now. Try again in a moment.")


func prepare_rewarded_offer() -> void:
	## Keep a fresh rewarded ad loaded before anyone taps Watch Ad.
	if not ads_allowed() or not OS.has_feature("mobile") or not _sdk_ready or _pending_reward_active:
		return
	if _rewarded_is_stale():
		_discard_stale_rewarded()
		return
	if not _rewarded_ready and not _rewarded_load_in_flight:
		_preload_rewarded()


func try_show_rewarded_for_library() -> void:
	if rewarded_tap_blocked():
		return
	if _plus_blocks_ads() or Entitlements.is_library_unlocked():
		rewarded_unlock_completed.emit()
		return
	if not Entitlements.can_start_library_unlock():
		_emit_rewarded_failed("daily_used", tr("Come back tomorrow or get Plus"))
		return
	if not OS.has_feature("mobile"):
		## Editor / desktop: grant immediately so paywall flow is testable.
		Entitlements.grant_library_unlock()
		rewarded_unlock_completed.emit()
		return
	if _playback_active:
		_emit_rewarded_failed("playback_active", tr("Stop playback first."))
		return
	if _pending_reward_active:
		return
	_pending_reward_active = true
	_reward_earned_pending = false
	if not _sdk_ready:
		ensure_initialized_for_rewarded()
		var waited := 0.0
		while not _sdk_ready and waited < 12.0:
			await get_tree().create_timer(0.4).timeout
			waited += 0.4
		if not _pending_reward_active:
			return
		if not _sdk_ready or _admob == null:
			_pending_reward_active = false
			_on_rewarded_not_ready("no_sdk")
			return
	if _admob == null:
		_pending_reward_active = false
		_on_rewarded_not_ready("no_sdk")
		return
	if _rewarded_is_stale() or (_rewarded_ready and not _plugin_has_rewarded()):
		_discard_stale_rewarded()
	if _rewarded_can_present():
		_present_rewarded()
		return
	if not _rewarded_load_in_flight:
		_preload_rewarded()
	var loaded := await _wait_until_rewarded_settled(REWARDED_SHOW_WAIT_SEC)
	if not _pending_reward_active:
		return
	if loaded and _rewarded_can_present():
		_present_rewarded()
		return
	_pending_reward_active = false
	if _rewarded_load_in_flight:
		_offer_android_house_reward("loading")
		if _last_rewarded_error.is_empty():
			_last_rewarded_error = "loading"
		_emit_rewarded_failed("loading", rewarded_unavailable_text())
	else:
		_offer_android_house_reward("load_error")
		if _last_rewarded_error.is_empty():
			_last_rewarded_error = "no_fill"
		_emit_rewarded_failed("no_ad", rewarded_unavailable_text())


func _rewarded_can_present() -> bool:
	return _admob != null and _rewarded_ready and _plugin_has_rewarded() and not _rewarded_is_stale()


func _plugin_has_rewarded() -> bool:
	return _admob != null and _admob.is_rewarded_ad_loaded()


func _rewarded_is_stale() -> bool:
	return _rewarded_ready and AdCaps.rewarded_ad_is_stale(
		_rewarded_loaded_unix, Time.get_unix_time_from_system(), REWARDED_MAX_AGE_SEC
	)


func _discard_stale_rewarded() -> void:
	print("[AdsService] rewarded stale — reloading unit=%s" % _rewarded_unit)
	_rewarded_ready = false
	_rewarded_loaded_unix = 0.0
	_rewarded_load_in_flight = false
	if _admob != null and _admob.is_rewarded_ad_loaded():
		_admob.remove_rewarded_ad()
	_preload_rewarded()


func _present_rewarded() -> void:
	_rewarded_show_gen += 1
	var gen := _rewarded_show_gen
	_rewarded_show_started = false
	print("[AdsService] rewarded show unit=%s" % _rewarded_unit)
	_admob.show_rewarded_ad()
	## A missing cached ad logs and never emits a callback. A real show emits within a few seconds.
	get_tree().create_timer(8.0).timeout.connect(func() -> void:
		if gen != _rewarded_show_gen or _rewarded_show_started or not _pending_reward_active:
			return
		## The plugin logged "ad not found" and never emitted a show callback.
		_pending_reward_active = false
		_reward_earned_pending = false
		_fullscreen_ad_since_unix = 0.0
		_rewarded_ready = false
		_preload_rewarded()
		_last_rewarded_error = "show_timeout"
		_emit_rewarded_failed("show_failed", rewarded_unavailable_text())
	, CONNECT_ONE_SHOT)


func privacy_choices_available() -> bool:
	## UMP privacy-options entry point (EEA / some US states). Hidden when not required.
	if Platform.is_android():
		var bridge: Variant = _consent_bridge()
		if bridge == null:
			return false
		var required: bool = bool(bridge.isPrivacyOptionsRequired())
		if JavaClassWrapper.get_exception() != null:
			return false
		return required
	if not _has_mobile_ads() or not _sdk_ready:
		return false
	return _admob.is_consent_form_available()


func open_privacy_choices_from_settings() -> void:
	## Settings → Manage Ad Consent. Re-opens UMP privacy options when required.
	if Platform.is_android():
		_open_android_privacy_options()
		return
	if not OS.has_feature("mobile") or _admob == null:
		return
	_privacy_settings_request = true
	if _admob.is_consent_form_available():
		_consent_form_pending = true
		_admob.load_consent_form()
		return
	_admob.update_consent_info()


func _process(delta: float) -> void:
	var keep_running := false
	if OS.is_debug_build() and Platform.is_android():
		keep_running = true
		_poll_debug_shake(delta)
	if _android_gather_active:
		keep_running = true
		_poll_android_gather()
	if _android_privacy_form_open:
		keep_running = true
		_poll_android_privacy_form()
	if not keep_running:
		set_process(false)


func _poll_debug_shake(delta: float) -> void:
	_shake_cool = maxf(0.0, _shake_cool - delta)
	var accel := Input.get_accelerometer()
	if _last_accel == Vector3.ZERO:
		_last_accel = accel
		return
	var jerk := (accel - _last_accel).length()
	_last_accel = accel
	if _shake_cool > 0.0 or jerk < 15.0:
		return
	_shake_cool = 2.0
	_open_ads_status_panel()


func open_status_panel() -> void:
	_open_ads_status_panel()


func _open_ads_status_panel() -> void:
	## v6.0 has no open_ad_inspector. The shake panel is the release-build diagnostic.
	print("[AdsService] ads status panel open")
	if _ads_debug_layer != null and is_instance_valid(_ads_debug_layer):
		_ads_debug_layer.visible = true
		if _test_ads_check != null:
			_test_ads_check.set_pressed_no_signal(LocalPrefs.android_test_ads)
		_refresh_ads_status_panel()
		return
	var layer := CanvasLayer.new()
	layer.layer = 120
	layer.name = "AdsStatusPanel"
	add_child(layer)
	_ads_debug_layer = layer
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -170.0
	panel.offset_right = 170.0
	panel.offset_top = -280.0
	panel.offset_bottom = 280.0
	layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	var title := Label.new()
	title.text = "Ads status"
	box.add_child(title)
	var body := Label.new()
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(300, 0)
	box.add_child(body)
	_ads_debug_body = body
	var close := Button.new()
	close.text = "Close"
	close.pressed.connect(func() -> void:
		layer.visible = false
	)
	box.add_child(close)
	var test_ads := CheckButton.new()
	test_ads.text = "Test ads"
	test_ads.button_pressed = LocalPrefs.android_test_ads
	test_ads.toggled.connect(_on_test_ads_toggled)
	box.add_child(test_ads)
	_test_ads_check = test_ads
	if OS.is_debug_build():
		var ignore := Button.new()
		ignore.text = "Ignore premium (show ads)"
		ignore.pressed.connect(func() -> void:
			Entitlements.set_plus_for_debug(false)
			set_ads_enabled(true)
			_preload_interstitial()
			_refresh_ads_status_panel()
		)
		box.add_child(ignore)
	_refresh_ads_status_panel()


func _refresh_ads_status_panel() -> void:
	if _ads_debug_body == null:
		return
	_ads_debug_body.text = "\n".join([
		"singleton=%s" % str(_singleton_found),
		"plus=%s" % str(Entitlements.has_plus()),
		"ads_enabled=%s" % str(_ads_enabled),
		"consent=%s" % (_ump_status if not _ump_status.is_empty() else "unknown"),
		"init_done=%s" % str(_admob_init_cb_fired),
		"banner=%s" % _format_load_status(_last_banner_result, _last_banner_error, _banner_mounted),
		"rewarded=%s" % _format_load_status(_last_rewarded_result, _last_rewarded_error, _rewarded_ready),
		"interstitial=%s grace=%.0f cooldown=%.0f" % [
			_interstitial_status_label(),
			_session_grace_remaining(),
			_interstitial_cooldown_remaining(),
		],
		"test_ads=%s" % str(LocalPrefs.android_test_ads),
		"banner_unit=%s" % _banner_unit,
		"rewarded_unit=%s" % _rewarded_unit,
	])


func _format_load_status(result: String, error_text: String, loaded: bool) -> String:
	if loaded or result == "success":
		return "loaded"
	if result == "fail":
		return error_text if not error_text.is_empty() else "fail"
	return result


func _android_test_ads_on() -> bool:
	return Platform.is_android() and LocalPrefs.android_test_ads


func _plus_blocks_ads() -> bool:
	if _android_test_ads_on():
		return false
	return Entitlements.has_plus()


func _on_test_ads_toggled(on: bool) -> void:
	if not Platform.is_android() or LocalPrefs.android_test_ads == on:
		return
	LocalPrefs.android_test_ads = on
	LocalPrefs.save_prefs()
	print("[AdsService] test ads=%s" % str(on))
	_apply_android_unit_ids()
	_drop_loaded_ads_for_unit_change()
	if on:
		set_ads_enabled(true)
	elif Entitlements.has_plus():
		set_ads_enabled(false)
	elif _sdk_ready:
		ensure_banner_mounted()
		_preload_rewarded()
		_preload_interstitial()
	_show_android_house_slot()
	_refresh_ads_status_panel()


func _apply_android_unit_ids() -> void:
	if _admob == null or not Platform.is_android():
		return
	var banner := GOOGLE_TEST_BANNER_ANDROID if LocalPrefs.android_test_ads else PROD_BANNER_ANDROID
	var interstitial := GOOGLE_TEST_INTERSTITIAL_ANDROID if LocalPrefs.android_test_ads else PROD_INTERSTITIAL_ANDROID
	var rewarded := GOOGLE_TEST_REWARDED_ANDROID if LocalPrefs.android_test_ads else PROD_REWARDED_ANDROID
	_admob.android_real_banner_id = banner
	_admob.android_real_interstitial_id = interstitial
	_admob.android_real_rewarded_id = rewarded
	## Admob copies these into private ids in _ready. Update both so a later toggle is used.
	_admob._banner_id = banner
	_admob._interstitial_id = interstitial
	_admob._rewarded_id = rewarded
	_banner_unit = banner
	_rewarded_unit = rewarded


func _drop_loaded_ads_for_unit_change() -> void:
	if _admob == null:
		return
	if not _banner_ad_id.is_empty():
		_admob.remove_banner_ad(_banner_ad_id)
	elif _admob.is_banner_ad_loaded():
		_admob.hide_banner_ad()
		_admob.remove_banner_ad()
	_banner_mounted = false
	_banner_impression_recorded = false
	_banner_load_requested = false
	_banner_load_in_flight = false
	_banner_ad_id = ""
	_last_banner_result = "none"
	_last_banner_error = ""
	if _admob.is_rewarded_ad_loaded():
		_admob.remove_rewarded_ad()
	_rewarded_ready = false
	_rewarded_load_in_flight = false
	_rewarded_loaded_unix = 0.0
	_last_rewarded_result = "none"
	_last_rewarded_error = ""
	if _admob.is_interstitial_ad_loaded():
		_admob.remove_interstitial_ad()
	_interstitial_ready = false
	_interstitial_load_in_flight = false
	house_banner_changed.emit()
	banner_visibility_changed.emit(false)


func _android_release_ids_blocked() -> bool:
	if not Platform.is_android() or OS.is_debug_build():
		return false
	if PROD_APP_ID_ANDROID.is_empty() or PROD_APP_ID_ANDROID == GOOGLE_TEST_APP_ID:
		push_error("AdMob: Android release build is missing a production app id — ads will not load")
		return true
	return false


func _begin_android_consent_gather() -> void:
	if _android_gather_active or _sdk_ready:
		return
	print("[AdsService] UMP gather start")
	_show_android_house_slot()
	var bridge: Variant = _consent_bridge()
	if bridge == null:
		_retry_android_consent("ConsentBridge missing")
		return
	_android_gather_active = true
	_last_ump_state = -2
	set_process(true)
	get_tree().create_timer(12.0).timeout.connect(_on_android_gather_timeout, CONNECT_ONE_SHOT)
	print("[AdsService] UMP form requested")
	bridge.gatherConsent()
	if JavaClassWrapper.get_exception() != null:
		_android_gather_active = false
		_retry_android_consent("gatherConsent failed to start")


func _on_android_gather_timeout() -> void:
	if not _android_gather_active or _sdk_ready:
		return
	var bridge: Variant = _consent_bridge()
	var state := -1
	if bridge != null:
		state = int(bridge.getGatherState())
		if JavaClassWrapper.get_exception() != null:
			state = -1
	if state == 2:
		_finish_android_gather()
		return
	## Still running: the form may be on screen. Do not request, and do not abandon it.
	if state == 1:
		print("[AdsService] UMP form still open")
		get_tree().create_timer(12.0).timeout.connect(_on_android_gather_timeout, CONNECT_ONE_SHOT)
		return
	_android_gather_active = false
	_retry_android_consent("consent gather timed out")


func _poll_android_gather() -> void:
	if not _android_gather_active:
		return
	var bridge: Variant = _consent_bridge()
	if bridge == null:
		_android_gather_active = false
		_retry_android_consent("ConsentBridge missing")
		return
	var state := int(bridge.getGatherState())
	if JavaClassWrapper.get_exception() != null:
		return
	if state != _last_ump_state:
		_last_ump_state = state
		var status_now := str(bridge.getConsentStatusName())
		if JavaClassWrapper.get_exception() == null and not status_now.is_empty():
			_ump_status = status_now
		print("[AdsService] UMP state=%s status=%s" % [_ump_state_name(state), _ump_status])
	if state != 2:
		return
	_finish_android_gather()


func _finish_android_gather() -> void:
	if not _android_gather_active:
		return
	_android_gather_active = false
	var bridge: Variant = _consent_bridge()
	var err := ""
	if bridge != null:
		err = str(bridge.getGatherError())
		if JavaClassWrapper.get_exception() != null:
			err = "ConsentBridge read failed"
	var status := ""
	if bridge != null:
		status = str(bridge.getConsentStatusName())
	_ump_status = status
	print("[AdsService] UMP gather finished status=%s error=%s" % [status, err])
	## NOT_REQUIRED (and a completed OBTAINED choice that allows requests) may load ads.
	## UNKNOWN, REQUIRED, or a failed gather waits. A finished denial stays blocked.
	if _android_may_request_ads():
		_android_consent_finished = true
		_ads_blocked_by_consent = false
		if status == "NOT_REQUIRED":
			print("[AdsService] UMP NOT_REQUIRED — initializing")
		else:
			print("[AdsService] UMP allows ad requests status=%s" % status)
		_emit_privacy_choices_availability()
		_begin_mobile_ads_initialization()
		return
	if status == "OBTAINED":
		_android_consent_finished = true
		var reason := err if not err.is_empty() else "consent does not allow ad requests"
		_block_ads_for_consent(reason)
		return
	if status == "REQUIRED":
		print("[AdsService] UMP waiting status=REQUIRED — house banner, form still required")
		_show_android_house_slot()
		_emit_privacy_choices_availability()
	_retry_android_consent("status=%s error=%s" % [status, err])


func _android_may_request_ads() -> bool:
	var bridge: Variant = _consent_bridge()
	if bridge == null:
		return false
	var allows: bool = bool(bridge.allowsAdRequests())
	if JavaClassWrapper.get_exception() != null or not allows:
		return false
	var status := str(bridge.getConsentStatusName())
	if JavaClassWrapper.get_exception() != null:
		return false
	if status == "NOT_REQUIRED":
		return true
	if status != "OBTAINED":
		return false
	return _android_has_ads_consent()


func _android_has_ads_consent() -> bool:
	var bridge: Variant = _consent_bridge()
	if bridge == null:
		return false
	var granted: bool = bool(bridge.hasAdsConsent())
	if JavaClassWrapper.get_exception() != null:
		return false
	return granted


func _open_android_privacy_options() -> void:
	var bridge: Variant = _consent_bridge()
	if bridge == null:
		print("[AdsService] privacy options unavailable — ConsentBridge missing")
		return
	print("[AdsService] privacy options open")
	_android_privacy_form_open = true
	set_process(true)
	bridge.showPrivacyOptionsForm()
	if JavaClassWrapper.get_exception() != null:
		_android_privacy_form_open = false


func _poll_android_privacy_form() -> void:
	var bridge: Variant = _consent_bridge()
	if bridge == null:
		_android_privacy_form_open = false
		return
	var state := int(bridge.getPrivacyFormState())
	if JavaClassWrapper.get_exception() != null or state != 2:
		return
	bridge.clearPrivacyFormState()
	if JavaClassWrapper.get_exception() != null:
		_android_privacy_form_open = false
		return
	_android_privacy_form_open = false
	_android_consent_finished = true
	if not _android_may_request_ads():
		_block_ads_for_consent("privacy options denied")
		return
	_ads_blocked_by_consent = false
	if _mobile_ads_init_started:
		_apply_android_mediation_privacy()
	if not _mobile_ads_init_started:
		_begin_mobile_ads_initialization()
		return
	if _sdk_ready:
		ensure_banner_mounted()
		_preload_interstitial()
		_preload_rewarded()
	_emit_privacy_choices_availability()


func _retry_android_consent(reason: String) -> void:
	## Europe still needs a consent choice for non-personalized ads. Only
	## NOT_REQUIRED may continue. A failed or unknown gather waits and tries again.
	if _sdk_ready or _mobile_ads_init_started:
		return
	_android_gather_active = false
	push_warning("AdMob UMP: Android consent not ready (%s) — retrying" % reason)
	print("[AdsService] UMP waiting status=%s — house banner, retry in 30s" % _ump_status)
	print("[AdsService] UMP retry in 30s reason=%s" % reason)
	_show_android_house_slot()
	_emit_privacy_choices_availability()
	get_tree().create_timer(30.0).timeout.connect(func() -> void:
		if _sdk_ready or _mobile_ads_init_started or _android_gather_active:
			return
		_begin_android_consent_gather()
	, CONNECT_ONE_SHOT)


func _show_android_house_slot() -> void:
	if not Platform.is_android() or not _banner_slot_open():
		house_banner_changed.emit()
		return
	if _house_ad.is_empty():
		_rotate_house_ad(false)
	house_banner_changed.emit()
	banner_visibility_changed.emit(should_show_banner())
	_arm_house_rotation()


func _arm_house_rotation() -> void:
	## House art only. A mounted AdMob banner is left to the SDK's own refresh.
	if not Platform.is_android() or _house_rotate_armed:
		return
	if _banner_mounted or not should_show_house_banner():
		return
	_house_rotate_armed = true
	var gen := _house_rotate_gen
	get_tree().create_timer(BANNER_REFRESH_SEC).timeout.connect(func() -> void:
		_house_rotate_armed = false
		if gen != _house_rotate_gen:
			return
		if _banner_mounted or not should_show_house_banner():
			return
		_rotate_house_ad(true)
		house_banner_changed.emit()
		_arm_house_rotation()
	, CONNECT_ONE_SHOT)


func _stop_house_rotation() -> void:
	_house_rotate_gen += 1
	_house_rotate_armed = false


func _ump_state_name(state: int) -> String:
	match state:
		0:
			return "idle"
		1:
			return "running"
		2:
			return "done"
		_:
			return str(state)


func _android_consent_label() -> String:
	var bridge: Variant = _consent_bridge()
	if bridge == null:
		return ""
	var status := str(bridge.getConsentStatusName())
	if JavaClassWrapper.get_exception() != null:
		return ""
	_ump_status = status
	return status


func _on_rewarded_not_ready(fallback: String) -> void:
	var reason := fallback
	if Entitlements.has_plus():
		reason = "plus"
	elif Platform.is_android() and not _android_consent_finished:
		reason = "consent"
	print("[AdsService] rewarded not ready reason=%s" % reason)
	_last_rewarded_result = "not_ready"
	_last_rewarded_error = reason
	if Platform.is_android() and _android_consent_label() == "REQUIRED" and not _android_gather_active and not _sdk_ready:
		_begin_android_consent_gather()
	if Platform.is_android():
		_house_reward_offer = true
	_emit_rewarded_failed("not_ready", rewarded_unavailable_text())


func _offer_android_house_reward(reason: String) -> void:
	if not Platform.is_android():
		return
	print("[AdsService] rewarded not ready reason=%s" % reason)
	_last_rewarded_result = "not_ready"
	_last_rewarded_error = reason
	_house_reward_offer = true


func _block_ads_for_consent(reason: String) -> void:
	_ads_blocked_by_consent = true
	push_warning("AdMob: ads blocked by consent (%s)" % reason)
	AnalyticsService.log_event("ads_blocked_by_consent", {"reason": reason})
	if _banner_mounted:
		hide_banner()
	house_banner_changed.emit()
	_emit_privacy_choices_availability()


func _consent_bridge() -> Variant:
	if not Platform.is_android():
		return null
	if _consent_bridge_lookup_failed:
		return null
	if _consent_bridge_cached != null:
		return _consent_bridge_cached
	if not ClassDB.class_exists("JavaClassWrapper"):
		_consent_bridge_lookup_failed = true
		push_warning("UMP ConsentBridge unavailable — JavaClassWrapper missing")
		return null
	var bridge: Variant = JavaClassWrapper.wrap("com.godot.game.ConsentBridge")
	if JavaClassWrapper.get_exception() != null or bridge == null:
		_consent_bridge_lookup_failed = true
		push_warning("UMP ConsentBridge unavailable — rebuild the Android app so user-messaging-platform is packaged")
		return null
	_consent_bridge_cached = bridge
	return bridge


func _has_mobile_ads() -> bool:
	return OS.has_feature("mobile") and _admob != null and Engine.has_singleton("AdmobPlugin")


func _initialize_ads() -> void:
	if not OS.has_feature("mobile"):
		return
	if not ResourceLoader.exists("res://addons/AdmobPlugin/Admob.gd"):
		return
	if _admob_setup_started:
		return
	_admob_setup_started = true
	print("[AdsService] plus=%s ads_enabled=%s" % [str(Entitlements.has_plus()), str(_ads_enabled)])

	var admob_script: Script = load("res://addons/AdmobPlugin/Admob.gd")
	_admob = admob_script.new()
	_admob.name = "Admob"
	## Android always requests StimPad's own units, including debug exports.
	## iOS debug exports still use Google's demo units.
	_admob.is_real = true if Platform.is_android() else not OS.is_debug_build()
	_admob.auto_configure_on_initialize = false
	_admob.remove_banner_ads_after_scene = false
	_admob.remove_interstitial_ads_after_displayed = true
	_admob.banner_position = LoadAdRequest.AdPosition.BOTTOM
	## iOS: pin to the physical bottom so the ad covers the home-indicator strip.
	## Safe-area anchoring left a gray gap under the banner on iOS.
	## Must stay true on Android. GodotApp always calls EdgeToEdge.enable(), so a BOTTOM
	## banner with safe-area off sits under the nav/gesture bar: AdMob counts the request, never the impression.
	_admob.banner_anchor_to_safe_area = Platform.is_android()
	## Anchored adaptive fills much better than a fixed 320×50 on modern phones.
	_admob.banner_size = LoadAdRequest.RequestedAdSize.ADAPTIVE
	## Unity Ads mediation — same as Circuit Sort (pods via AdmobPlugin ios_export.cfg).
	_admob.enabled_networks = MediationNetwork.Flag.UNITY
	## Teen rating widens fill vs G without allowing mature ads (Circuit Sort note).
	_admob.max_ad_content_rating = AdmobConfig.ContentRating.T
	## iOS — real App ID in both slots (Google wants your App ID even with demo units).
	_admob.ios_debug_application_id = PROD_APP_ID_IOS
	_admob.ios_real_application_id = PROD_APP_ID_IOS
	_admob.ios_real_banner_id = PROD_BANNER_IOS
	_admob.ios_real_interstitial_id = PROD_INTERSTITIAL_IOS
	_admob.ios_real_rewarded_id = PROD_REWARDED_IOS
	_admob.ios_debug_banner_id = Admob.IOS_BANNER_DEMO_AD_UNIT_ID
	_admob.ios_debug_interstitial_id = Admob.IOS_INTERSTITIAL_DEMO_AD_UNIT_ID
	_admob.ios_debug_rewarded_id = Admob.IOS_REWARDED_DEMO_AD_UNIT_ID
	## Android — real App ID in both slots (Google wants it even when a debug build uses demo units).
	_admob.android_debug_application_id = PROD_APP_ID_ANDROID
	_admob.android_real_application_id = PROD_APP_ID_ANDROID
	_admob.android_real_banner_id = PROD_BANNER_ANDROID
	_admob.android_real_interstitial_id = PROD_INTERSTITIAL_ANDROID
	_admob.android_real_rewarded_id = PROD_REWARDED_ANDROID
	_admob.android_debug_banner_id = Admob.ANDROID_BANNER_DEMO_AD_UNIT_ID
	_admob.android_debug_interstitial_id = Admob.ANDROID_INTERSTITIAL_DEMO_AD_UNIT_ID
	_admob.android_debug_rewarded_id = Admob.ANDROID_REWARDED_DEMO_AD_UNIT_ID
	var test_mode := not _admob.is_real
	var on_ios := OS.has_feature("ios")
	_banner_unit = PROD_BANNER_IOS if on_ios else PROD_BANNER_ANDROID
	_rewarded_unit = PROD_REWARDED_IOS if on_ios else PROD_REWARDED_ANDROID
	if test_mode:
		_banner_unit = Admob.IOS_BANNER_DEMO_AD_UNIT_ID if on_ios else Admob.ANDROID_BANNER_DEMO_AD_UNIT_ID
		_rewarded_unit = Admob.IOS_REWARDED_DEMO_AD_UNIT_ID if on_ios else Admob.ANDROID_REWARDED_DEMO_AD_UNIT_ID
	_apply_android_unit_ids()
	print("[AdsService] init platform=%s test_mode=%s app_id=%s banner_unit=%s rewarded_unit=%s" % [
		"ios" if on_ios else "android",
		str(test_mode),
		PROD_APP_ID_IOS if on_ios else PROD_APP_ID_ANDROID,
		_banner_unit,
		_rewarded_unit,
	])
	if OS.get_name() == "iOS":
		_admob.att_enabled = true
		_admob.att_text = tr(ATT_TEXT)
	add_child(_admob)

	_admob.initialization_completed.connect(_on_admob_initialized)
	_admob.consent_info_updated.connect(_on_consent_info_updated)
	_admob.consent_info_update_failed.connect(_on_consent_info_update_failed)
	_admob.consent_form_loaded.connect(_on_consent_form_loaded)
	_admob.consent_form_failed_to_load.connect(_on_consent_form_failed_to_load)
	_admob.consent_form_dismissed.connect(_on_consent_form_dismissed)
	_admob.banner_ad_loaded.connect(_on_banner_loaded)
	_admob.banner_ad_failed_to_load.connect(_on_banner_failed_to_load)
	_admob.banner_ad_impression.connect(func(_a): _on_banner_impression())
	_admob.banner_ad_refreshed.connect(_on_banner_refreshed)
	_admob.banner_ad_size_measured.connect(_on_banner_size_measured)
	_admob.interstitial_ad_loaded.connect(func(_a, _r):
		_interstitial_ready = true
		_interstitial_load_in_flight = false
		_interstitial_retry_count = 0
		_interstitial_fail_code = -1
		print("[AdsService] interstitial loaded")
		_refresh_ads_status_panel()
	)
	_admob.interstitial_ad_failed_to_load.connect(_on_interstitial_failed_to_load)
	_admob.interstitial_ad_showed_full_screen_content.connect(_on_interstitial_showed)
	_admob.interstitial_ad_failed_to_show_full_screen_content.connect(_on_interstitial_failed_to_show)
	_admob.interstitial_ad_dismissed_full_screen_content.connect(_on_interstitial_dismissed)
	_admob.rewarded_ad_loaded.connect(_on_rewarded_loaded)
	_admob.rewarded_ad_failed_to_load.connect(_on_rewarded_failed_to_load)
	_admob.rewarded_ad_user_earned_reward.connect(_on_rewarded_earned)
	_admob.rewarded_ad_showed_full_screen_content.connect(_on_rewarded_showed)
	_admob.rewarded_ad_dismissed_full_screen_content.connect(_on_rewarded_dismissed)
	_admob.rewarded_ad_failed_to_show_full_screen_content.connect(_on_rewarded_failed_to_show)
	if OS.get_name() == "iOS":
		_admob.tracking_authorization_granted.connect(_on_att_resolved)
		_admob.tracking_authorization_denied.connect(_on_att_resolved)

	if not _admob.is_node_ready():
		await _admob.ready
	await get_tree().process_frame
	## Settle after splash fade before ATT (playbook: never fire ATT/init during boot spike).
	await get_tree().create_timer(1.2).timeout
	if _admob == null:
		return
	_singleton_found = Engine.has_singleton("AdmobPlugin")
	print("[AdsService] AdmobPlugin singleton found=%s" % str(_singleton_found))
	if not _singleton_found:
		push_error("AdMob: AdmobPlugin singleton missing — enable plugins/AdmobPlugin in export preset")
		_activate_house_fallback()
		return

	## iOS: ATT → Mobile Ads initialize() → plugin UMP → load ads.
	## Android: ConsentBridge on the main thread, then initialize(). Never call
	## _admob.update_consent_info() on Android.
	if _android_release_ids_blocked():
		return
	if Platform.is_android():
		_begin_android_consent_gather()
		return
	if OS.get_name() == "iOS" and not _att_resolved:
		await _request_ios_tracking_authorization()
		return
	_begin_mobile_ads_initialization()


func _request_ios_tracking_authorization() -> void:
	if _admob == null or _att_resolved or _att_pending:
		return
	_att_pending = true
	await get_tree().process_frame
	await get_tree().create_timer(1.0).timeout
	if _admob == null or _att_resolved:
		return
	if _admob.has_method("request_tracking_authorization"):
		_admob.request_tracking_authorization()
	else:
		_on_att_resolved()
		return
	var att_fallback: SceneTreeTimer = get_tree().create_timer(8.0)
	att_fallback.timeout.connect(func() -> void:
		if _att_pending and not _att_resolved:
			push_warning("AdMob ATT: authorization timed out — continuing to UMP consent")
			_on_att_resolved()
	, CONNECT_ONE_SHOT)


func _on_att_resolved() -> void:
	if _att_resolved:
		return
	_att_resolved = true
	_att_pending = false
	## Apple 5.1.2: no tracking SDK init before ATT response.
	_begin_mobile_ads_initialization()


func _start_ump_consent_flow() -> void:
	## UMP only AFTER Mobile Ads initialize() (W4D / Circuit Sort order).
	if _admob == null or _sdk_ready:
		return
	if not _mobile_ads_init_started and not _admob_ready:
		return
	if _ump_started:
		return
	_ump_started = true
	_consent_form_pending = false
	_admob.update_consent_info()
	var consent_fallback: SceneTreeTimer = get_tree().create_timer(12.0)
	consent_fallback.timeout.connect(func() -> void:
		_on_consent_startup_timeout()
	, CONNECT_ONE_SHOT)


func _on_consent_startup_timeout() -> void:
	if _sdk_ready:
		return
	push_warning("AdMob UMP: consent startup timed out — fail-open NPA, then serve ads")
	_consent_form_pending = false
	_privacy_settings_request = false
	_fail_open_and_serve_ads()


func _on_consent_info_updated() -> void:
	if _admob == null:
		if not _sdk_ready:
			_fail_open_and_serve_ads()
		return
	## Settings re-open of privacy options.
	if _privacy_settings_request and _sdk_ready:
		if _admob.is_consent_form_available():
			_consent_form_pending = true
			_admob.load_consent_form()
		else:
			_privacy_settings_request = false
			_emit_privacy_choices_availability()
		return
	var consent := _admob.get_consent_status()
	var need_form := false
	if consent != null and consent.status == UserConsent.Status.REQUIRED and not _sdk_ready:
		need_form = true
	if need_form:
		_consent_form_pending = true
		_admob.load_consent_form()
		var form_fallback: SceneTreeTimer = get_tree().create_timer(8.0)
		form_fallback.timeout.connect(func() -> void:
			if _consent_form_pending and not _sdk_ready:
				push_warning("AdMob UMP: consent form timed out — fail-open NPA")
				_consent_form_pending = false
				_fail_open_and_serve_ads()
		, CONNECT_ONE_SHOT)
		return
	_emit_privacy_choices_availability()
	if not _sdk_ready:
		_finish_consent_then_serve_ads()


func _on_consent_info_update_failed(_err: FormError) -> void:
	push_warning("AdMob UMP: consent info update failed — fail-open NPA")
	if _privacy_settings_request:
		_privacy_settings_request = false
		_emit_privacy_choices_availability()
		return
	_fail_open_and_serve_ads()


func _on_consent_form_loaded() -> void:
	if _admob != null:
		_admob.show_consent_form()


func _on_consent_form_failed_to_load(_err: FormError) -> void:
	push_warning("AdMob UMP: consent form failed to load — fail-open NPA")
	_consent_form_pending = false
	if _privacy_settings_request:
		_privacy_settings_request = false
		_emit_privacy_choices_availability()
		return
	_fail_open_and_serve_ads()


func _on_consent_form_dismissed(_err: FormError) -> void:
	_consent_form_pending = false
	_emit_privacy_choices_availability()
	if _privacy_settings_request:
		_apply_mediation_and_request_config()
		_privacy_settings_request = false
		return
	_finish_consent_then_serve_ads()


func _consent_resolved() -> bool:
	if _admob == null:
		return false
	var consent := _admob.get_consent_status()
	if consent == null:
		return false
	return consent.status in [UserConsent.Status.OBTAINED, UserConsent.Status.NOT_REQUIRED]


func _apply_mediation_and_request_config(gdpr_override: Variant = null) -> void:
	if _admob == null:
		return
	var gdpr_ok := _consent_resolved()
	if gdpr_override is bool:
		gdpr_ok = gdpr_override
	var privacy := NetworkPrivacySettings.new()
	privacy.set_has_gdpr_consent(gdpr_ok)
	privacy.set_has_ccpa_sale_consent(gdpr_ok)
	## Forward consent flags to Unity / mediation adapters before the first ad request.
	if privacy.has_method("set_enabled_networks"):
		privacy.set_enabled_networks(MediationNetwork.get_all_enabled_tags(_admob.enabled_networks))
	_admob.set_mediation_privacy_settings(privacy)
	var cfg := _admob.create_request_configuration()
	if gdpr_ok:
		cfg.set_personalization_state(AdmobConfig.PersonalizationState.DEFAULT)
	else:
		cfg.set_personalization_state(AdmobConfig.PersonalizationState.DISABLED)
	_admob.set_request_configuration(cfg)


func _apply_request_config_before_ad_load() -> void:
	## Android applies mediation privacy once, before MobileAds.initialize().
	## A per-load request configuration fights Unity mediation. iOS keeps this call.
	if Platform.is_android():
		return
	_apply_mediation_and_request_config()


func _apply_android_mediation_privacy() -> void:
	if _admob == null or not Platform.is_android():
		return
	var status := _android_consent_label()
	## NOT_REQUIRED (US and other non-EEA) is a yes for Unity. OBTAINED uses the real choice.
	var granted := status == "NOT_REQUIRED" or _android_has_ads_consent()
	var privacy := NetworkPrivacySettings.new()
	privacy.set_has_gdpr_consent(granted)
	privacy.set_has_ccpa_sale_consent(granted)
	if privacy.has_method("set_enabled_networks"):
		privacy.set_enabled_networks(MediationNetwork.get_all_enabled_tags(_admob.enabled_networks))
	_admob.set_mediation_privacy_settings(privacy)
	if granted:
		_admob.personalization_state = AdmobConfig.PersonalizationState.DEFAULT
	else:
		_admob.personalization_state = AdmobConfig.PersonalizationState.DISABLED
	print("[AdsService] mediation privacy gdpr=%s ccpa=%s personalization=%s" % [
		str(granted),
		str(granted),
		"DEFAULT" if granted else "DISABLED",
	])


func _log_android_consent_before_init() -> void:
	var bridge: Variant = _consent_bridge()
	var status := _ump_status
	var allows := false
	var granted := false
	if bridge != null:
		status = str(bridge.getConsentStatusName())
		if JavaClassWrapper.get_exception() == null and not status.is_empty():
			_ump_status = status
		allows = bool(bridge.allowsAdRequests())
		if JavaClassWrapper.get_exception() != null:
			allows = false
		granted = bool(bridge.hasAdsConsent())
		if JavaClassWrapper.get_exception() != null:
			granted = false
	print("[AdsService] ConsentBridge status=%s allowsAdRequests=%s hasAdsConsent=%s" % [
		status,
		str(allows),
		str(granted),
	])


func _fail_open_and_serve_ads() -> void:
	## Network / form failure: continue with non-personalized ads rather than blocking forever.
	if _sdk_ready:
		return
	if _admob != null:
		_admob.personalization_state = AdmobConfig.PersonalizationState.DISABLED
		_apply_mediation_and_request_config()
	_serve_ads_now()


func _finish_consent_then_serve_ads() -> void:
	if _sdk_ready:
		return
	if not _consent_resolved() and _admob != null:
		_admob.personalization_state = AdmobConfig.PersonalizationState.DISABLED
	_apply_mediation_and_request_config()
	_serve_ads_now()


func _begin_mobile_ads_initialization() -> void:
	## Only after ATT. UMP + ad loads happen after initialization_completed.
	if _admob == null or _mobile_ads_init_started:
		return
	if Platform.is_android():
		_apply_android_mediation_privacy()
		_log_android_consent_before_init()
	_mobile_ads_init_started = true
	print("[AdsService] MobileAds.initialize")
	_admob.initialize()
	var init_fallback: SceneTreeTimer = get_tree().create_timer(20.0)
	init_fallback.timeout.connect(func() -> void:
		_on_mobile_ads_init_timeout()
	, CONNECT_ONE_SHOT)


func _on_mobile_ads_init_timeout() -> void:
	if _admob_init_cb_fired:
		return
	push_warning("AdMob: Mobile Ads SDK init timed out — continuing to UMP / ads if allowed")
	_admob_init_cb_fired = true
	_admob_ready = true
	print("[AdsService] MobileAds init timeout — continuing")
	_on_mobile_ads_ready_for_ump()


func _on_admob_initialized(_status) -> void:
	if _admob_init_cb_fired:
		return
	_admob_init_cb_fired = true
	_admob_ready = true
	print("[AdsService] MobileAds init complete")
	_on_mobile_ads_ready_for_ump()


func _on_mobile_ads_ready_for_ump() -> void:
	## Android already gathered consent before initialize(). Do not call plugin UMP.
	if Platform.is_android():
		if _android_consent_finished and _android_may_request_ads() and not _ads_blocked_by_consent:
			_serve_ads_now()
		return
	## iOS: SDK is up — now UMP, then load ads.
	_start_ump_consent_flow()


func _serve_ads_now() -> void:
	if _sdk_ready:
		return
	_sdk_ready = true
	print("[AdsService] serving ads")
	_emit_privacy_choices_availability()
	ensure_banner_mounted()
	_preload_interstitial()
	_preload_rewarded()


func _finish_mobile_ads_startup() -> void:
	## Legacy name kept for any callers — redirect to UMP-then-serve path.
	_on_mobile_ads_ready_for_ump()


func _emit_privacy_choices_availability() -> void:
	privacy_choices_availability_changed.emit(privacy_choices_available())


func _on_banner_loaded(ad_info: AdInfo, _response = null) -> void:
	var new_id := ""
	if ad_info != null:
		new_id = ad_info.get_ad_id()
	if _application_paused:
		if _admob != null and not new_id.is_empty():
			_admob.remove_banner_ad_native(new_id)
		_banner_load_requested = false
		_banner_load_in_flight = false
		_banner_mounted = false
		_banner_impression_recorded = false
		_banner_ad_id = ""
		return
	_banner_load_in_flight = false
	_banner_retry_count = 0
	_banner_load_requested = true
	_banner_refresh_count += 1
	if _banner_foreground_start_unix <= 0.0:
		_banner_foreground_start_unix = Time.get_unix_time_from_system()
	_last_banner_result = "success"
	_last_banner_error = ""
	print("[AdsService] banner load success unit=%s" % _banner_unit)
	## Native banners start hidden — show on the next frame so the plugin cache is populated.
	await get_tree().process_frame
	if _application_paused:
		if _admob != null and not new_id.is_empty():
			_admob.remove_banner_ad_native(new_id)
		_banner_load_requested = false
		_banner_load_in_flight = false
		_banner_mounted = false
		_banner_impression_recorded = false
		_banner_ad_id = ""
		return
	if _admob == null:
		return
	if not should_show_banner():
		banner_visibility_changed.emit(false)
		return
	var previous := _banner_ad_id
	if not new_id.is_empty():
		_admob.show_banner_ad(new_id)
		_banner_ad_id = new_id
	else:
		_admob.show_banner_ad()
	_banner_mounted = true
	_house_fallback_active = false
	_house_logged = false
	print("[AdsService] banner show id=%s unit=%s" % [_banner_ad_id, _banner_unit])
	_last_banner_creative_unix = Time.get_unix_time_from_system()
	if not previous.is_empty() and previous != _banner_ad_id:
		_admob.remove_banner_ad(previous)
	_stop_house_rotation()
	banner_visibility_changed.emit(true)
	house_banner_changed.emit()


func _on_banner_impression() -> void:
	_banner_impression_count += 1
	_banner_impression_recorded = true
	_banner_mounted = true
	print("[AdsService] banner impression")
	banner_visibility_changed.emit(true)


func _on_banner_size_measured(ad_info: AdInfo) -> void:
	if ad_info == null:
		return
	var h := float(ad_info.get_measured_height())
	if h >= 40.0:
		_banner_measured_height = h
		banner_visibility_changed.emit(_banner_mounted)


func _on_banner_refreshed(ad_info: AdInfo, _response = null) -> void:
	if _application_paused:
		if _admob != null and ad_info != null and not ad_info.get_ad_id().is_empty():
			_admob.remove_banner_ad_native(ad_info.get_ad_id())
		return
	_banner_refresh_count += 1
	_last_banner_creative_unix = Time.get_unix_time_from_system()
	if ad_info != null and not ad_info.get_ad_id().is_empty():
		_banner_ad_id = ad_info.get_ad_id()
	if should_show_banner() and _admob:
		_show_current_banner()


func _on_banner_failed_to_load(_ad_info, error) -> void:
	_banner_load_requested = false
	_banner_load_in_flight = false
	if _ad_info != null and _admob != null and _ad_info.has_method("get_ad_id"):
		var failed_id := str(_ad_info.get_ad_id())
		if not failed_id.is_empty():
			_admob.remove_banner_ad_native(failed_id)
			if failed_id == _banner_ad_id:
				_banner_ad_id = ""
				_banner_mounted = false
				_banner_impression_recorded = false
	var still_up := _banner_mounted and not _banner_ad_id.is_empty()
	if not still_up:
		_banner_mounted = false
	_log_ad_error("banner", error)
	if not still_up:
		_activate_house_fallback()
	## A banner that is already on screen stays there. Retry only when the load failed
	## and nothing is mounted. AdMob refreshes a visible banner itself.
	if still_up:
		return
	var delay := _retry_delay(error, _banner_retry_count, BANNER_RETRY_MAX, true)
	if delay < 0.0:
		banner_visibility_changed.emit(false)
		return
	_banner_retry_count += 1
	print("[AdsService] banner retry in %ds (attempt %d)" % [int(delay), _banner_retry_count])
	var gen := _banner_refresh_gen
	get_tree().create_timer(delay).timeout.connect(func() -> void:
		if gen != _banner_refresh_gen:
			return
		if not should_show_banner() or _banner_load_in_flight or _banner_mounted:
			return
		ensure_banner_mounted()
	)


func _on_interstitial_failed_to_load(_ad_info, error) -> void:
	_interstitial_ready = false
	_interstitial_load_in_flight = false
	_interstitial_fail_code = _ad_error_code(error)
	_log_ad_error("interstitial", error, _requested_interstitial_unit)
	_refresh_ads_status_panel()
	var delay := _retry_delay(error, _interstitial_retry_count, INTERSTITIAL_RETRY_MAX)
	if delay < 0.0:
		delay = 60.0
	_interstitial_retry_count += 1
	get_tree().create_timer(delay).timeout.connect(func() -> void:
		if _ads_enabled and not _plus_blocks_ads() and not _interstitial_ready:
			_preload_interstitial()
	)


func is_fullscreen_ad_showing() -> bool:
	if _fullscreen_ad_since_unix <= 0.0:
		return false
	if Time.get_unix_time_from_system() - _fullscreen_ad_since_unix > 180.0:
		return false
	return true


func blocks_review_prompt() -> bool:
	## Native review must not land on top of an ad, or in the moment it closes.
	if is_fullscreen_ad_showing():
		return true
	if _fullscreen_closed_unix <= 0.0:
		return false
	return Time.get_unix_time_from_system() - _fullscreen_closed_unix < 45.0


func _note_fullscreen_ad_closed() -> void:
	_fullscreen_ad_since_unix = 0.0
	_fullscreen_closed_unix = Time.get_unix_time_from_system()


func _on_interstitial_showed(_ad_info) -> void:
	_fullscreen_ad_since_unix = Time.get_unix_time_from_system()
	_last_interstitial_unix = Time.get_unix_time_from_system()
	print("[AdsService] interstitial shown")
	_preload_interstitial()


func _on_interstitial_failed_to_show(_ad_info, error) -> void:
	_fullscreen_ad_since_unix = 0.0
	_interstitial_ready = false
	_interstitial_fail_code = _ad_error_code(error)
	_log_ad_error("interstitial", error, _requested_interstitial_unit)
	_refresh_ads_status_panel()
	_preload_interstitial()


func _on_interstitial_dismissed(_ad_info) -> void:
	_note_fullscreen_ad_closed()
	print("[AdsService] interstitial closed")
	_preload_interstitial()
	keep_banner_visible()


func _log_ad_error(kind: String, error, unit: String = "") -> void:
	var code := _ad_error_code(error)
	var message := "unknown"
	if error != null and error.has_method("get_message"):
		message = str(error.get_message())
	var domain := ""
	if error != null and error.has_method("get_domain"):
		domain = str(error.get_domain())
	var fullscreen_load := kind == "rewarded" or kind == "interstitial"
	var detailed := fullscreen_load or (Platform.is_android() and kind.begins_with("banner"))
	var adapters := _adapter_failure_text(error) if detailed else ""
	var line := "[AdsService] %s fail code=%s message=%s" % [kind, str(code), message]
	if kind == "interstitial":
		line = "[AdsService] interstitial failed code=%s message=%s domain=%s adapters=%s" % [
			str(code),
			message,
			domain,
			adapters,
		]
	elif fullscreen_load:
		line = "[AdsService] %s fail unit=%s code=%s message=%s domain=%s adapters=%s" % [
			kind,
			unit,
			str(code),
			message,
			domain,
			adapters,
		]
	elif Platform.is_android() and kind.begins_with("banner"):
		line = "[AdsService] %s fail code=%s message=%s domain=%s adapters=%s" % [
			kind,
			str(code),
			message,
			domain,
			adapters,
		]
	print(line)
	push_warning(line)
	var detail := "code=%s message=%s domain=%s" % [str(code), message, domain]
	if kind.begins_with("banner"):
		_last_banner_result = "fail"
		_last_banner_error = detail
	elif kind.begins_with("rewarded"):
		_last_rewarded_result = "fail"
		_last_rewarded_error = detail


func _adapter_failure_text(error) -> String:
	if error == null or not error.has_method("get_response_info"):
		return ""
	var info: Variant = error.get_response_info()
	if info == null or not info.has_method("get_adapter_responses"):
		return ""
	var raw: Variant = info.get("_data")
	if not (raw is Dictionary) or not (raw as Dictionary).has("adapter_responses"):
		return ""
	var parts: PackedStringArray = []
	for adapter in info.get_adapter_responses():
		var source := str(adapter.get_ad_source_name()) if adapter.has_method("get_ad_source_name") else ""
		var klass := str(adapter.get_adapter_class_name()) if adapter.has_method("get_adapter_class_name") else ""
		var err_bit := ""
		if adapter.has_method("get_ad_error"):
			var ad_err: Variant = adapter.get_ad_error()
			if ad_err != null and ad_err.has_method("get_code"):
				err_bit = " code=%s message=%s domain=%s" % [
					str(ad_err.get_code()),
					str(ad_err.get_message()) if ad_err.has_method("get_message") else "",
					str(ad_err.get_domain()) if ad_err.has_method("get_domain") else "",
				]
		parts.append("%s/%s%s" % [klass, source, err_bit])
	return "; ".join(parts)


func _ad_error_code(error) -> int:
	if error != null and error.has_method("get_code"):
		return int(error.get_code())
	return -1


## Returns seconds to wait, or -1 to stop. A failed banner waits 45s, then 90,
## 180, then 300, and stays at 300, except on an invalid request.
## Interstitials stay capped. Rewarded load failures use REWARDED_LOAD_FAIL_COOLDOWN_SEC.
func _retry_delay(error, retry_count: int, max_retries: int, persistent: bool = false) -> float:
	var code := _ad_error_code(error)
	if code == AD_ERROR_INVALID_REQUEST:
		return -1.0
	if persistent:
		var index := mini(maxi(retry_count, 0), BANNER_FAIL_BACKOFF_SEC.size() - 1)
		return BANNER_FAIL_BACKOFF_SEC[index]
	if retry_count >= max_retries:
		return -1.0
	if code == AD_ERROR_NO_FILL:
		return NO_FILL_RETRY_SEC if retry_count == 0 else -1.0
	return 20.0 * float(retry_count + 1)


func _interstitial_unit_id() -> String:
	if Platform.is_android():
		## Production Android interstitial (.../9366961309). Test-ads uses Google's unit.
		return GOOGLE_TEST_INTERSTITIAL_ANDROID if _android_test_ads_on() else PROD_INTERSTITIAL_ANDROID
	if _admob != null and not _admob.is_real:
		return Admob.IOS_INTERSTITIAL_DEMO_AD_UNIT_ID
	return PROD_INTERSTITIAL_IOS


func _interstitial_block_reason() -> String:
	return AdCaps.interstitial_block_reason_for(
		_ads_enabled,
		_plus_blocks_ads(),
		_playback_active,
		_ads_blocked_by_consent,
		Entitlements.is_library_unlocked(),
		_has_mobile_ads() and _sdk_ready,
		_interstitial_ready,
		is_fullscreen_ad_showing(),
		Time.get_unix_time_from_system(),
		_session_started_unix,
		_last_interstitial_unix,
		INTERSTITIAL_SESSION_GRACE_SEC,
		INTERSTITIAL_MIN_INTERVAL_SEC,
	)


func _session_grace_remaining() -> float:
	if _session_started_unix <= 0.0:
		return INTERSTITIAL_SESSION_GRACE_SEC
	var elapsed := Time.get_unix_time_from_system() - _session_started_unix
	return maxf(0.0, INTERSTITIAL_SESSION_GRACE_SEC - elapsed)


func _interstitial_cooldown_remaining() -> float:
	if _last_interstitial_unix <= 0.0:
		return 0.0
	var elapsed := Time.get_unix_time_from_system() - _last_interstitial_unix
	return maxf(0.0, INTERSTITIAL_MIN_INTERVAL_SEC - elapsed)


func _interstitial_status_label() -> String:
	if _interstitial_load_in_flight:
		return "loading"
	if _interstitial_ready:
		return "loaded"
	if _interstitial_fail_code >= 0:
		return "failed:%d" % _interstitial_fail_code
	return "not_loaded"


func _preload_interstitial() -> void:
	if not _admob or not _sdk_ready:
		return
	if not _ads_enabled or _plus_blocks_ads():
		return
	if _interstitial_ready or _interstitial_load_in_flight:
		return
	_interstitial_load_in_flight = true
	_apply_request_config_before_ad_load()
	var unit := _interstitial_unit_id()
	_requested_interstitial_unit = unit
	var req := _admob.create_interstitial_ad_request()
	req.set_ad_unit_id(unit)
	print("[AdsService] interstitial preload unit=%s" % unit)
	_admob.load_interstitial_ad(req)
	_refresh_ads_status_panel()


func _preload_rewarded() -> void:
	if not _admob or not _sdk_ready or not ads_allowed():
		return
	if _rewarded_ready or _rewarded_load_in_flight:
		return
	if _rewarded_unit.is_empty() or not Engine.has_singleton("AdmobPlugin"):
		push_warning("AdMob rewarded load skipped — unit or plugin missing")
		return
	_rewarded_load_gen += 1
	var gen := _rewarded_load_gen
	_rewarded_load_in_flight = true
	_apply_request_config_before_ad_load()
	_last_rewarded_result = "requested"
	print("[AdsService] rewarded load unit=%s" % _rewarded_unit)
	var req := _admob.create_rewarded_ad_request()
	req.set_ad_unit_id(_rewarded_unit)
	_admob.load_rewarded_ad(req)
	get_tree().create_timer(REWARDED_LOAD_TIMEOUT_SEC).timeout.connect(func() -> void:
		if gen != _rewarded_load_gen or not _rewarded_load_in_flight:
			return
		push_warning("AdMob rewarded load timed out — will try again")
		_rewarded_load_in_flight = false
		_last_rewarded_result = "timeout"
		_schedule_rewarded_preload(5.0)
	, CONNECT_ONE_SHOT)


func _schedule_rewarded_preload(delay_sec: float) -> void:
	if _rewarded_retry_armed:
		return
	_rewarded_retry_armed = true
	get_tree().create_timer(delay_sec).timeout.connect(func() -> void:
		_rewarded_retry_armed = false
		if _plus_blocks_ads() or not _ads_enabled:
			return
		if not _rewarded_ready:
			_preload_rewarded()
	, CONNECT_ONE_SHOT)


func _show_banner_native() -> void:
	if _application_paused:
		return
	if not _sdk_ready or _admob == null:
		banner_visibility_changed.emit(should_show_banner())
		return
	_apply_request_config_before_ad_load()
	if _admob.is_banner_ad_loaded():
		_show_current_banner()
		return
	## One in-flight load. Screen changes must not start another.
	if _banner_load_requested or _banner_load_in_flight:
		banner_visibility_changed.emit(_banner_mounted)
		return
	_banner_load_requested = true
	_banner_load_in_flight = true
	_last_banner_result = "requested"
	print("[AdsService] banner load unit=%s" % _banner_unit)
	if Platform.is_android():
		## ADAPTIVE, BOTTOM, and safe-area anchoring are already on the Admob node.
		_admob.load_banner_ad()
	else:
		var req := _admob.create_banner_ad_request()
		var width_dp := _banner_width_dp()
		if width_dp >= 320:
			req.set_adaptive_width(width_dp)
		_admob.load_banner_ad(req)
	banner_visibility_changed.emit(false)


func _on_rewarded_loaded(_ad_info, _response = null) -> void:
	_rewarded_ready = true
	_rewarded_load_in_flight = false
	_rewarded_loaded_unix = Time.get_unix_time_from_system()
	_last_rewarded_result = "success"
	_last_rewarded_error = ""
	_rewarded_retry_until_unix = 0.0
	_house_reward_offer = false
	print("[AdsService] rewarded load success unit=%s" % _rewarded_unit)
	rewarded_became_ready.emit()
	_refresh_ads_status_panel()


func _on_rewarded_earned(_ad_info, _reward) -> void:
	_reward_earned_pending = true


func _on_rewarded_showed(_ad_info) -> void:
	_rewarded_show_started = true
	_rewarded_ready = false
	_rewarded_loaded_unix = 0.0
	_fullscreen_ad_since_unix = Time.get_unix_time_from_system()
	print("[AdsService] rewarded shown")


func _on_rewarded_dismissed(_ad_info) -> void:
	_note_fullscreen_ad_closed()
	_rewarded_ready = false
	_rewarded_load_in_flight = false
	_rewarded_loaded_unix = 0.0
	_rewarded_show_started = false
	var active := _pending_reward_active
	var earned := _reward_earned_pending
	_pending_reward_active = false
	_reward_earned_pending = false
	## The shown ad is single-use. Request the next one immediately.
	_preload_rewarded()
	keep_banner_visible()
	if not active:
		return
	if earned:
		Entitlements.grant_library_unlock()
		AnalyticsService.log_event("rewarded_earned", {"scope": "library", "minutes": 20})
		rewarded_unlock_completed.emit()
	else:
		_emit_rewarded_failed("closed_early", tr("Watch the full ad to unlock."))


func _on_rewarded_failed_to_load(_ad_info, error) -> void:
	## A load that already finished (or was replaced) must not cancel the ad we are showing next.
	if not _rewarded_load_in_flight:
		_log_ad_error("rewarded", error, _rewarded_unit)
		return
	_rewarded_ready = false
	_rewarded_load_in_flight = false
	_rewarded_loaded_unix = 0.0
	_log_ad_error("rewarded", error, _rewarded_unit)
	_schedule_rewarded_preload(REWARDED_LOAD_FAIL_COOLDOWN_SEC)


func _on_rewarded_failed_to_show(_ad_info, error) -> void:
	_fullscreen_ad_since_unix = 0.0
	_pending_reward_active = false
	_reward_earned_pending = false
	_rewarded_show_started = false
	_rewarded_ready = false
	_rewarded_loaded_unix = 0.0
	_log_ad_error("rewarded show", error)
	_preload_rewarded()
	keep_banner_visible()
	_emit_rewarded_failed("show_failed", rewarded_unavailable_text())


func _on_playback_started(_sound_id: String) -> void:
	_playback_active = true


func _on_playback_stopped(_sound_id: String = "") -> void:
	_playback_active = false


func _wait_until_rewarded_settled(timeout_sec: float) -> bool:
	await get_tree().process_frame
	var waited := 0.0
	while waited < timeout_sec:
		if _rewarded_ready:
			return true
		if not _rewarded_load_in_flight and not _rewarded_ready:
			return false
		await get_tree().create_timer(0.25).timeout
		waited += 0.25
	return _rewarded_ready


func _show_current_banner() -> void:
	if _admob == null:
		return
	if not _banner_ad_id.is_empty():
		_admob.show_banner_ad(_banner_ad_id)
	else:
		_admob.show_banner_ad()
	_banner_mounted = true
	_stop_house_rotation()
	banner_visibility_changed.emit(true)
