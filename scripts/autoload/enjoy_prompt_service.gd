extends Node
## The one automatic review prompt. It asks the OS to show its own sheet
## (iOS SKStoreReviewController / Android Play In-App Review). It does not
## show a custom "are you enjoying this?" card first.
##
## When a positive moment has happened:
## - About 3 minutes of listening, added up across opens, after the sound stops, or
## - A sound is added to favorites, or
## - A timer finishes (the sound has already stopped), or
## - The 3rd app open in which a real sound was played, after that sound stops.
## Never while audio is playing, and not in the 45 seconds after a fullscreen ad.
## At most once every 90 days. The OS may still show nothing.

signal prompt_visibility_changed(visible: bool)

## Kept so the old card script still compiles if a debug build opens it.
const SNOOZE_DISMISS_SEC := 60 * 60 * 24 * 5
const SNOOZE_NO_SEC := 60 * 60 * 24 * 7
const MIN_LISTEN_SESSIONS := 3
const MIN_LISTEN_SEC := 180
const MIN_INTERVAL_SEC := 60 * 60 * 24 * 90

var _prompt: Control = null
var _delay_timer: SceneTreeTimer = null
var _check_gen := 0
var _counted_this_open := false
var _timer_ready := false
var _favorite_ready := false
var _pending_trigger := ""
var _listen_bank := 0.0
var _retries := 0


func _ready() -> void:
	LocalPrefs.note_app_open()
	AudioController.playback_started.connect(_on_playback_started)
	AudioController.playback_stopped.connect(_on_playback_stopped)
	AudioController.playback_finished.connect(_on_playback_stopped)
	AudioController.timer_finished.connect(_on_timer_finished)
	LocalPrefs.favorite_added.connect(_on_favorite_added)


func _process(delta: float) -> void:
	if not AudioController.is_playing() or AudioController.is_previewing():
		return
	_listen_bank += minf(delta, 0.5)
	if _listen_bank >= 10.0:
		_flush_listen_bank()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST:
		_flush_listen_bank()


func _on_playback_started(_sound_id: String) -> void:
	if AudioController.is_previewing() or _counted_this_open:
		return
	_counted_this_open = true
	LocalPrefs.note_review_listen_session()


func _on_playback_stopped(_sound_id: String = "") -> void:
	_flush_listen_bank()
	if _pending_trigger.is_empty() and LocalPrefs.review_listen_sessions >= MIN_LISTEN_SESSIONS:
		_note_moment("sessions", 1.2)


func _on_timer_finished(_sound_id: String) -> void:
	## The interstitial, if any, is decided on this same signal. Wait until that settles.
	_note_moment("timer", 2.0, true)


func _on_favorite_added(_sound_id: String) -> void:
	_note_moment("favorite", 1.2)


func on_returned_home() -> void:
	_flush_listen_bank()
	if not _moment_ready():
		return
	if _pending_trigger.is_empty():
		_pending_trigger = _fallback_trigger()
	_schedule_check(1.2)


func is_showing() -> bool:
	return _prompt != null and is_instance_valid(_prompt)


func dismiss() -> void:
	if not is_showing():
		return
	if _prompt.has_method("_on_close"):
		_prompt.call("_on_close")


func force_show_now() -> void:
	## Debug menu. Still the native sheet, not the old Yes/No card.
	var ok: bool = ReviewService.request_review()
	if ok:
		LocalPrefs.mark_review_requested()
	print("[Review] force native request ok=%s" % str(ok))


static func automatic_review_block_reason(
	playing: bool,
	previewing: bool,
	ad_blocking: bool,
	other_prompt: bool,
	sessions: int,
	timer_moment: bool,
	now: float,
	last_request: float,
	min_sessions: int,
	min_interval: float,
	listen_ready: bool = false,
	favorite_ready: bool = false,
) -> String:
	if playing or previewing:
		return "audio"
	if ad_blocking:
		return "ad"
	if other_prompt:
		return "prompt"
	if last_request > 0.0 and now - last_request < min_interval:
		return "cooldown"
	if timer_moment or favorite_ready or listen_ready or sessions >= min_sessions:
		return ""
	return "too_soon"


static func review_moment_trigger(
	listen_ready: bool,
	favorite_ready: bool,
	timer_moment: bool,
	sessions: int,
	min_sessions: int,
) -> String:
	if favorite_ready:
		return "favorite"
	if timer_moment:
		return "timer"
	if listen_ready:
		return "listen_time"
	if sessions >= min_sessions:
		return "sessions"
	return ""


func _flush_listen_bank() -> void:
	var whole := int(_listen_bank)
	if whole <= 0:
		return
	var before := LocalPrefs.review_listen_sec
	LocalPrefs.add_review_listen_sec(whole)
	_listen_bank -= float(whole)
	if before < MIN_LISTEN_SEC and LocalPrefs.review_listen_sec >= MIN_LISTEN_SEC:
		_note_moment("listen_time", 1.2)


func _moment_ready() -> bool:
	return (
		_timer_ready
		or _favorite_ready
		or LocalPrefs.review_listen_sec >= MIN_LISTEN_SEC
		or LocalPrefs.review_listen_sessions >= MIN_LISTEN_SESSIONS
	)


func _fallback_trigger() -> String:
	return review_moment_trigger(
		LocalPrefs.review_listen_sec >= MIN_LISTEN_SEC,
		_favorite_ready,
		_timer_ready,
		LocalPrefs.review_listen_sessions,
		MIN_LISTEN_SESSIONS,
	)


func _note_moment(trigger: String, delay_sec: float, replace: bool = false) -> void:
	_pending_trigger = trigger
	if trigger == "favorite":
		_favorite_ready = true
	if trigger == "timer":
		_timer_ready = true
	_schedule_check(delay_sec, replace)


func _schedule_check(delay_sec: float, replace: bool = false) -> void:
	if _delay_timer != null and not replace:
		return
	_check_gen += 1
	var gen := _check_gen
	_delay_timer = get_tree().create_timer(delay_sec)
	_delay_timer.timeout.connect(func() -> void:
		if gen != _check_gen:
			return
		_delay_timer = null
		_on_check()
	, CONNECT_ONE_SHOT)


func _on_check() -> void:
	var reason := _current_block_reason()
	if reason == "":
		var trigger := _pending_trigger
		if trigger.is_empty():
			trigger = _fallback_trigger()
		var ok: bool = ReviewService.request_review(trigger)
		if ok:
			LocalPrefs.mark_review_requested()
			print("[Review] native request trigger=%s sessions=%d listen=%d" % [
				trigger, LocalPrefs.review_listen_sessions, LocalPrefs.review_listen_sec,
			])
			_timer_ready = false
			_favorite_ready = false
			_pending_trigger = ""
			_retries = 0
		else:
			print("[Review] native request unavailable trigger=%s" % trigger)
		return
	print("[Review] skipped reason=%s trigger=%s sessions=%d listen=%d" % [
		reason, _pending_trigger, LocalPrefs.review_listen_sessions, LocalPrefs.review_listen_sec,
	])
	if reason in ["audio", "ad", "prompt"] and _retries < 2:
		_retries += 1
		_schedule_check(50.0 if reason == "ad" else 20.0)


func _current_block_reason() -> String:
	var other := FeatureTipService.is_showing() or ReminderService.is_showing() or is_showing()
	return automatic_review_block_reason(
		AudioController.is_playing(),
		AudioController.is_previewing(),
		AdsService.blocks_review_prompt(),
		other,
		LocalPrefs.review_listen_sessions,
		_timer_ready,
		Time.get_unix_time_from_system(),
		float(LocalPrefs.review_request_unix()),
		MIN_LISTEN_SESSIONS,
		float(MIN_INTERVAL_SEC),
		LocalPrefs.review_listen_sec >= MIN_LISTEN_SEC,
		_favorite_ready,
	)
