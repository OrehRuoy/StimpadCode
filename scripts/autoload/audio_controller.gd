extends Node
## StimPad mixes with other apps. Do not request Android audio focus.
## Stock Godot 4.6 pauses the driver when the app backgrounds, on Android and iOS.

signal playback_started(sound_id: String)
signal playback_stopped(sound_id: String)
signal playback_finished(sound_id: String)
signal timer_finished(sound_id: String)
signal session_duration_changed(seconds: int)
signal preview_finished(sound_id: String, reason: String)
signal listened_enough(sound_id: String)
signal mix_changed

const PREVIEW_SECONDS := 8
const LISTEN_ENOUGH_SEC := 45.0
const MAX_MIX_LAYERS_FREE := 2
const MAX_MIX_LAYERS_PLUS := 4

## 0 = until the user hits Stop. Other values are minutes, stored in seconds.
const DURATION_UNTIL_STOP := 0
const DURATION_PRESETS := [0, 15 * 60, 30 * 60, 60 * 60]

var _player: AudioStreamPlayer
var _current_sound: Dictionary = {}
var _session_duration_sec: int = 0
var _session_timer: Timer
## Wall-clock deadline so a lock/unlock still ends the session if the Timer was paused.
var _stop_at_unix: int = 0
var _stop_after_loop: bool = false
var _loop_pass_pending: bool = false
var _play_started_msec: int = 0
var _listen_accum_sec := 0.0
var _listen_30_logged := false
var _listen_enough_logged := false
var _previewing := false
var _preview_end_unix := 0
var _preview_timer: Timer
var _paused_by_os := false
var _focus_interrupt_logged := false
var _noisy_bridge: Variant = null
var _noisy_bridge_failed := false
var _noisy_poll_accum := 0.0
var _fade_tween: Tween = null
var _fading_out := false
var _timer_fading := false
var _mix_players: Array[AudioStreamPlayer] = []
var _mix_fade_tweens: Array[Tween] = []
var _mix_active := false
var _mix_name := ""
var _mix_id := ""
var _mix_layers: Array[Dictionary] = [] ## [{sound_id, volume, player_idx}]
var _warmth_filter: AudioEffectLowPassFilter = null
var _warmth_fx_idx: int = -1


func _ready() -> void:
	_player = AudioStreamPlayer.new()
	_player.name = "MainAudioPlayer"
	## HeadFlossService pans this bus; falls back to Master if SFX is missing.
	_player.bus = "SFX" if AudioServer.get_bus_index("SFX") >= 0 else "Master"
	add_child(_player)
	_player.finished.connect(_on_player_finished)
	var bus_name: String = str(_player.bus)
	for i in range(MAX_MIX_LAYERS_PLUS):
		var mp := AudioStreamPlayer.new()
		mp.name = "MixAudioPlayer%d" % i
		mp.bus = bus_name
		add_child(mp)
		mp.finished.connect(_on_mix_player_finished.bind(i))
		_mix_players.append(mp)
		_mix_fade_tweens.append(null)

	_session_timer = Timer.new()
	_session_timer.one_shot = true
	_session_timer.timeout.connect(_on_session_timer_timeout)
	add_child(_session_timer)
	_preview_timer = Timer.new()
	_preview_timer.one_shot = true
	_preview_timer.timeout.connect(func() -> void: end_preview("timeout"))
	add_child(_preview_timer)
	set_process(true)
	apply_sfx_volume(LocalPrefs.sfx_volume)
	apply_sensory_warmth(LocalPrefs.sensory_warmth)


func _process(delta: float) -> void:
	_check_stop_deadline()
	if Platform.is_android() and is_playing():
		_noisy_poll_accum += delta
		if _noisy_poll_accum >= 0.25:
			_noisy_poll_accum = 0.0
			_poll_audio_noisy()
	if is_playing() and not _previewing:
		_listen_accum_sec += minf(delta, 0.5)
		var track_id := "mix" if _mix_active else str(_current_sound.get("id", ""))
		var track_mode := "mix" if _mix_active else str(_current_sound.get("mode", ""))
		if not _listen_30_logged and _listen_accum_sec >= 30.0:
			_listen_30_logged = true
			AnalyticsService.log_event("listen_30s", {
				"sound_id": track_id,
				"mode": track_mode,
			})
		if not _listen_enough_logged and _listen_accum_sec >= LISTEN_ENOUGH_SEC:
			_listen_enough_logged = true
			listened_enough.emit(track_id)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		if is_playing():
			_paused_by_os = true
			if not _focus_interrupt_logged:
				_focus_interrupt_logged = true
				AnalyticsService.log_event("playback_interrupted", {
					"sound_id": str(_current_sound.get("id", "")),
					"reason": "focus_out",
				})
		return
	if what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_check_stop_deadline()
		_focus_interrupt_logged = false
		if not _paused_by_os:
			return
		_paused_by_os = false
		if _mix_active:
			for layer in _mix_layers:
				var idx: int = int(layer.get("player_idx", -1))
				if idx >= 0 and idx < _mix_players.size():
					var mp: AudioStreamPlayer = _mix_players[idx]
					if mp.stream != null and not mp.playing:
						mp.play()
			playback_started.emit("mix")
			return
		if _current_sound.is_empty():
			return
		if not is_playing():
			_player.play()
		playback_started.emit(str(_current_sound.get("id", "")))


func _exit_tree() -> void:
	DisplayServer.screen_set_keep_on(false)


func apply_sfx_volume(linear_01: float) -> void:
	var v := clampf(linear_01, 0.0, 1.0)
	LocalPrefs.sfx_volume = v
	var bus_name := "SFX"
	if _player != null and not str(_player.bus).is_empty():
		bus_name = str(_player.bus)
	var bus := AudioServer.get_bus_index(bus_name)
	if bus < 0:
		bus = AudioServer.get_bus_index("Master")
	if bus < 0:
		return
	## 0 → true bus mute, 1 → 0 dB
	if v <= 0.001:
		AudioServer.set_bus_mute(bus, true)
		AudioServer.set_bus_volume_db(bus, -80.0)
	else:
		AudioServer.set_bus_mute(bus, false)
		AudioServer.set_bus_volume_db(bus, maxf(-60.0, 20.0 * log(v) / log(10.0)))


func _ensure_warmth_filter() -> int:
	var bus_name := "SFX"
	if _player != null and not str(_player.bus).is_empty():
		bus_name = str(_player.bus)
	var bus := AudioServer.get_bus_index(bus_name)
	if bus < 0:
		bus = AudioServer.get_bus_index("Master")
	if bus < 0:
		return -1
	var count := AudioServer.get_bus_effect_count(bus)
	if _warmth_filter != null and _warmth_fx_idx >= 0 and _warmth_fx_idx < count:
		if AudioServer.get_bus_effect(bus, _warmth_fx_idx) == _warmth_filter:
			return bus
	for i in range(count):
		var fx := AudioServer.get_bus_effect(bus, i)
		if fx is AudioEffectLowPassFilter:
			_warmth_filter = fx as AudioEffectLowPassFilter
			_warmth_fx_idx = i
			return bus
	_warmth_filter = AudioEffectLowPassFilter.new()
	_warmth_filter.cutoff_hz = 20500.0
	_warmth_filter.resonance = 0.5
	_warmth_filter.db = AudioEffectFilter.FILTER_12DB
	AudioServer.add_bus_effect(bus, _warmth_filter)
	_warmth_fx_idx = AudioServer.get_bus_effect_count(bus) - 1
	AudioServer.set_bus_effect_enabled(bus, _warmth_fx_idx, false)
	return bus


func apply_sensory_warmth(amount_01: float) -> void:
	var w := clampf(amount_01, 0.0, 1.0)
	LocalPrefs.sensory_warmth = w
	var bus := _ensure_warmth_filter()
	if bus < 0 or _warmth_filter == null or _warmth_fx_idx < 0:
		return
	if w <= 0.01:
		AudioServer.set_bus_effect_enabled(bus, _warmth_fx_idx, false)
		_warmth_filter.cutoff_hz = 20500.0
	else:
		## Logarithmic sweep: 18 kHz down to 900 Hz for natural, non-nasal warmth.
		var hz := 18000.0 * pow(900.0 / 18000.0, w)
		_warmth_filter.cutoff_hz = hz
		_warmth_filter.resonance = 0.5
		AudioServer.set_bus_effect_enabled(bus, _warmth_fx_idx, true)


func is_warmth_active() -> bool:
	var bus := _ensure_warmth_filter()
	if bus < 0 or _warmth_fx_idx < 0:
		return false
	return AudioServer.is_bus_effect_enabled(bus, _warmth_fx_idx)


func get_warmth_cutoff_hz() -> float:
	if _warmth_filter == null:
		return 20500.0
	return _warmth_filter.cutoff_hz


func sync_keep_screen_awake() -> void:
	DisplayServer.screen_set_keep_on(LocalPrefs.keep_screen_awake and (is_playing() or _timer_fading))


func _kill_fade_tween() -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = null
	_fading_out = false
	_timer_fading = false
	if _player != null:
		_player.volume_db = 0.0


func set_session_duration(seconds: int) -> void:
	if not (seconds in DURATION_PRESETS):
		seconds = DURATION_UNTIL_STOP
	_session_duration_sec = seconds
	if LocalPrefs.session_duration_sec != seconds:
		LocalPrefs.session_duration_sec = seconds
		LocalPrefs.save_prefs()
	if is_playing() and seconds > 0 and not _previewing:
		_arm_stop_timer()
	else:
		_clear_stop_timer()
	session_duration_changed.emit(seconds)
	if is_playing() and not _previewing:
		LocalPrefs.capture_playback_session()


func get_session_duration() -> int:
	return _session_duration_sec


## Seconds until the stop timer fires, or -1 when the sound plays until Stop.
func get_stop_seconds_left() -> int:
	if _stop_at_unix <= 0 or not is_playing():
		return -1
	return maxi(0, _stop_at_unix - int(Time.get_unix_time_from_system()))


func _linear_to_db(linear_01: float) -> float:
	var v := clampf(linear_01, 0.0, 1.0)
	if v <= 0.001:
		return -80.0
	return maxf(-60.0, 20.0 * log(v) / log(10.0))


func _any_mix_player_playing() -> bool:
	for mp in _mix_players:
		if mp.playing:
			return true
	return false


func is_playing() -> bool:
	return ((_player.playing or (_mix_active and _any_mix_player_playing())) and not _fading_out)


func max_mix_layers() -> int:
	if Entitlements.has_plus() or Entitlements.is_library_unlocked():
		return MAX_MIX_LAYERS_PLUS
	return MAX_MIX_LAYERS_FREE


func is_mix_active() -> bool:
	return _mix_active


func is_mix_playing() -> bool:
	return _mix_active and _any_mix_player_playing() and not _fading_out


func get_mix_layers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for layer in _mix_layers:
		out.append({
			"sound_id": str(layer.get("sound_id", "")),
			"volume": float(layer.get("volume", 0.75)),
		})
	return out


func get_mix_name() -> String:
	return _mix_name


func get_mix_id() -> String:
	return _mix_id


func set_mix_meta(mix_name: String, mix_id: String = "") -> void:
	_mix_name = mix_name
	_mix_id = mix_id
	mix_changed.emit()


func get_mix_display_title() -> String:
	if not _mix_name.is_empty():
		return tr(_mix_name)
	if _mix_layers.is_empty():
		return tr("Sound Mixer")
	var first_sound: Dictionary = SoundCatalog.get_sound_by_id(str(_mix_layers[0].get("sound_id", "")))
	var first_name: String = tr(str(first_sound.get("name", "Sound")))
	if _mix_layers.size() == 1:
		return first_name
	if _mix_layers.size() == 2:
		var second_sound: Dictionary = SoundCatalog.get_sound_by_id(str(_mix_layers[1].get("sound_id", "")))
		var second_name: String = tr(str(second_sound.get("name", "Sound")))
		return "%s + %s" % [first_name, second_name]
	return "%s +%d" % [first_name, _mix_layers.size() - 1]


func get_mix_primary_art() -> String:
	if _mix_layers.is_empty():
		return ""
	var first_sound: Dictionary = SoundCatalog.get_sound_by_id(str(_mix_layers[0].get("sound_id", "")))
	return str(first_sound.get("art", ""))


func _free_mix_player_idx() -> int:
	var used: Dictionary = {}
	for layer in _mix_layers:
		used[int(layer.get("player_idx", -1))] = true
	for i in range(_mix_players.size()):
		if not used.has(i):
			return i
	return -1


func _kill_mix_fade(idx: int) -> void:
	if idx < 0 or idx >= _mix_fade_tweens.size():
		return
	var tw: Tween = _mix_fade_tweens[idx]
	if tw != null and tw.is_valid():
		tw.kill()
	_mix_fade_tweens[idx] = null


func _stop_mix_players_immediate() -> void:
	for i in range(_mix_players.size()):
		_kill_mix_fade(i)
		var mp: AudioStreamPlayer = _mix_players[i]
		mp.stop()
		mp.stream = null
		mp.volume_db = 0.0
	_mix_layers.clear()
	_mix_active = false
	_mix_name = ""
	_mix_id = ""


func _load_looping_stream(sound: Dictionary) -> AudioStream:
	var path: String = str(sound.get("path", ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	var stream: AudioStream = load(path)
	if stream == null:
		return null
	if stream.has_method("duplicate"):
		stream = stream.duplicate()
	_enable_stream_loop(stream)
	return stream


func start_mix(layers: Array, mix_name: String = "", mix_id: String = "") -> bool:
	var cap: int = max_mix_layers()
	var valid: Array[Dictionary] = []
	var seen: Dictionary = {}
	for raw_layer in layers:
		if valid.size() >= cap:
			break
		if typeof(raw_layer) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw_layer
		var sid: String = str(d.get("sound_id", "")).strip_edges()
		if sid.is_empty() or seen.has(sid):
			continue
		var sound: Dictionary = SoundCatalog.get_sound_by_id(sid)
		if sound.is_empty() or not SoundCatalog.is_sound_unlocked(sound):
			continue
		seen[sid] = true
		valid.append({
			"sound_id": sid,
			"volume": clampf(float(d.get("volume", 0.75)), 0.0, 1.0),
			"sound": sound,
		})
	if valid.is_empty():
		return false
	_stop_immediate()
	_mix_active = true
	_mix_name = mix_name
	_mix_id = mix_id
	var pitch: float = clampf(LocalPrefs.playback_rate, 0.5, 1.5)
	var started_any := false
	for i in range(valid.size()):
		var entry: Dictionary = valid[i]
		var sound: Dictionary = entry["sound"]
		var vol: float = float(entry["volume"])
		var stream: AudioStream = _load_looping_stream(sound)
		if stream == null:
			continue
		var mp: AudioStreamPlayer = _mix_players[i]
		mp.stream = stream
		mp.pitch_scale = pitch
		var target_db: float = _linear_to_db(vol)
		if vol <= 0.001:
			mp.volume_db = -80.0
			mp.play()
		else:
			mp.volume_db = -28.0
			mp.play()
			var tw: Tween = create_tween()
			_mix_fade_tweens[i] = tw
			tw.tween_property(mp, "volume_db", target_db, 0.16).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_mix_layers.append({
			"sound_id": str(entry["sound_id"]),
			"volume": vol,
			"player_idx": i,
		})
		started_any = true
	if not started_any:
		_stop_mix_players_immediate()
		mix_changed.emit()
		return false
	_arm_stop_timer()
	_play_started_msec = Time.get_ticks_msec()
	_listen_accum_sec = 0.0
	_listen_30_logged = false
	_listen_enough_logged = false
	sync_keep_screen_awake()
	AnalyticsService.log_event("mix_play", {
		"layer_count": _mix_layers.size(),
		"mix_id": _mix_id,
	})
	mix_changed.emit()
	playback_started.emit("mix")
	return true


func promote_current_to_mix() -> void:
	if _mix_active:
		return
	var sid: String = str(_current_sound.get("id", ""))
	if sid.is_empty():
		return
	var sound: Dictionary = _current_sound.duplicate()
	if not SoundCatalog.is_sound_unlocked(sound):
		return
	start_mix([{"sound_id": sid, "volume": 1.0}], "", "")


func add_mix_layer(sound: Dictionary, volume: float = 0.75) -> bool:
	if sound.is_empty() or not SoundCatalog.is_sound_unlocked(sound):
		return false
	var sid: String = str(sound.get("id", ""))
	if sid.is_empty():
		return false
	if not _mix_active and not _current_sound.is_empty():
		promote_current_to_mix()
	for layer in _mix_layers:
		if str(layer.get("sound_id", "")) == sid:
			return false
	if _mix_layers.size() >= max_mix_layers():
		return false
	var idx: int = _free_mix_player_idx()
	if idx < 0:
		return false
	var stream: AudioStream = _load_looping_stream(sound)
	if stream == null:
		return false
	var vol: float = clampf(volume, 0.0, 1.0)
	var was_active: bool = _mix_active and _any_mix_player_playing()
	_mix_active = true
	_mix_name = ""
	_mix_id = ""
	var mp: AudioStreamPlayer = _mix_players[idx]
	mp.stream = stream
	mp.pitch_scale = clampf(LocalPrefs.playback_rate, 0.5, 1.5)
	_kill_mix_fade(idx)
	var target_db: float = _linear_to_db(vol)
	if vol <= 0.001:
		mp.volume_db = -80.0
		mp.play()
	else:
		mp.volume_db = -28.0
		mp.play()
		var tw: Tween = create_tween()
		_mix_fade_tweens[idx] = tw
		tw.tween_property(mp, "volume_db", target_db, 0.16).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_mix_layers.append({
		"sound_id": sid,
		"volume": vol,
		"player_idx": idx,
	})
	if not was_active:
		_arm_stop_timer()
		_play_started_msec = Time.get_ticks_msec()
		_listen_accum_sec = 0.0
		_listen_30_logged = false
		_listen_enough_logged = false
	sync_keep_screen_awake()
	mix_changed.emit()
	playback_started.emit("mix")
	return true


func remove_mix_layer(sound_id: String) -> void:
	for i in range(_mix_layers.size()):
		if str(_mix_layers[i].get("sound_id", "")) == sound_id:
			var idx: int = int(_mix_layers[i].get("player_idx", -1))
			if idx >= 0 and idx < _mix_players.size():
				_kill_mix_fade(idx)
				var mp: AudioStreamPlayer = _mix_players[idx]
				mp.stop()
				mp.stream = null
				mp.volume_db = 0.0
			_mix_layers.remove_at(i)
			if _mix_layers.is_empty():
				stop()
			else:
				_mix_name = ""
				_mix_id = ""
				mix_changed.emit()
			return


func set_mix_layer_volume(sound_id: String, linear_01: float) -> void:
	var vol: float = clampf(linear_01, 0.0, 1.0)
	for i in range(_mix_layers.size()):
		if str(_mix_layers[i].get("sound_id", "")) == sound_id:
			_mix_layers[i]["volume"] = vol
			var idx: int = int(_mix_layers[i].get("player_idx", -1))
			if idx >= 0 and idx < _mix_players.size():
				_kill_mix_fade(idx)
				_mix_players[idx].volume_db = _linear_to_db(vol)
			return


func prune_locked_mix_layers() -> bool:
	if not _mix_active:
		return false
	var cap: int = max_mix_layers()
	var changed := false
	for i in range(_mix_layers.size() - 1, -1, -1):
		var sid: String = str(_mix_layers[i].get("sound_id", ""))
		var sound: Dictionary = SoundCatalog.get_sound_by_id(sid)
		if sound.is_empty() or not SoundCatalog.is_sound_unlocked(sound):
			var idx: int = int(_mix_layers[i].get("player_idx", -1))
			if idx >= 0 and idx < _mix_players.size():
				_kill_mix_fade(idx)
				_mix_players[idx].stop()
				_mix_players[idx].stream = null
			_mix_layers.remove_at(i)
			changed = true
	while _mix_layers.size() > cap:
		var removed: Dictionary = _mix_layers.pop_back()
		var idx: int = int(removed.get("player_idx", -1))
		if idx >= 0 and idx < _mix_players.size():
			_kill_mix_fade(idx)
			_mix_players[idx].stop()
			_mix_players[idx].stream = null
		changed = true
	if _mix_layers.is_empty():
		stop()
	elif changed:
		mix_changed.emit()
	return changed


func _on_mix_player_finished(player_idx: int) -> void:
	if not _mix_active or _fading_out or _timer_fading:
		return
	if player_idx < 0 or player_idx >= _mix_players.size():
		return
	var mp: AudioStreamPlayer = _mix_players[player_idx]
	if mp.stream != null:
		mp.play()


func get_current_sound_id() -> String:
	return str(_current_sound.get("id", ""))


func get_current_sound() -> Dictionary:
	return _current_sound


func play_sound(sound: Dictionary) -> void:
	if sound.is_empty():
		return
	_kill_fade_tween()
	if _previewing:
		end_preview("cancel")
	if is_playing() and (_mix_active or str(_current_sound.get("id", "")) != str(sound.get("id", ""))):
		_stop_immediate()
	elif _mix_active:
		_stop_mix_players_immediate()
		mix_changed.emit()
	_current_sound = sound
	var path: String = str(sound.get("path", ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		push_warning("Missing audio for %s" % sound.get("id", ""))
		sync_keep_screen_awake()
		return
	var stream: AudioStream = load(path)
	if stream == null:
		sync_keep_screen_awake()
		return
	## Important: load() returns a shared cached resource — duplicate before mutating loop flags.
	if stream.has_method("duplicate"):
		stream = stream.duplicate()
	_player.stream = stream
	var mode: String = str(sound.get("mode", "oneshot"))
	var force_repeat := LocalPrefs.repeat_oneshots and mode != "loop"
	if mode == "loop" or force_repeat:
		_enable_stream_loop(stream)
		_stop_after_loop = false
		_loop_pass_pending = false
		_arm_stop_timer()
	else:
		if _session_duration_sec > 0:
			_arm_stop_timer()
		else:
			_clear_stop_timer()
		_stop_after_loop = false
	_player.pitch_scale = clampf(LocalPrefs.playback_rate, 0.5, 1.5)
	if mode == "loop":
		_player.volume_db = -28.0
		_player.play()
		_fade_tween = create_tween()
		_fade_tween.tween_property(_player, "volume_db", 0.0, 0.14).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	else:
		_player.volume_db = 0.0
		_player.play()
	_play_started_msec = Time.get_ticks_msec()
	_listen_accum_sec = 0.0
	_listen_30_logged = false
	_listen_enough_logged = false
	sync_keep_screen_awake()
	playback_started.emit(str(sound.get("id", "")))
	var sound_id := str(sound.get("id", ""))
	if LocalPrefs.recent_sound_ids.is_empty():
		AnalyticsService.log_event("first_sound_play", {
			"sound_id": sound_id,
			"tier": str(sound.get("tier", "")),
			"mode": str(sound.get("mode", "")),
		})
	LocalPrefs.note_recent_sound(sound_id)
	AnalyticsService.log_sound_play(sound)
	if DailySound.is_free_today(sound_id):
		AnalyticsService.log_event("daily_sound_play", {
			"sound_id": sound_id,
			"days_since_first_open": LocalPrefs.days_since_first_open(),
		})
	LocalPrefs.capture_playback_session()


func set_playback_rate(rate: float) -> void:
	LocalPrefs.playback_rate = clampf(rate, 0.5, 1.5)
	if _player != null:
		_player.pitch_scale = LocalPrefs.playback_rate
	for mp in _mix_players:
		mp.pitch_scale = LocalPrefs.playback_rate
	if is_playing() and not _previewing:
		LocalPrefs.capture_playback_session()


func get_playback_rate() -> float:
	return clampf(LocalPrefs.playback_rate, 0.5, 1.5)


func _enable_stream_loop(stream: AudioStream) -> void:
	## Godot 4: MP3/OGG use `.loop`; WAV uses loop_mode + sample points.
	if stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = true
	elif stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	elif stream is AudioStreamWAV:
		var wav := stream as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		var frames := int(round(wav.get_length() * float(wav.mix_rate)))
		if frames > 0:
			wav.loop_end = frames


func replay_current() -> void:
	if _current_sound.is_empty():
		return
	play_sound(_current_sound)


func is_previewing() -> bool:
	return _previewing


func get_preview_seconds_left() -> int:
	if not _previewing:
		return 0
	return maxi(0, _preview_end_unix - int(Time.get_unix_time_from_system()))


func play_preview(sound: Dictionary) -> bool:
	if sound.is_empty():
		return false
	if is_playing() or _timer_fading:
		_stop_immediate()
	else:
		_kill_fade_tween()
	var path: String = str(sound.get("path", ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		return false
	var stream: AudioStream = load(path)
	if stream == null:
		return false
	if stream.has_method("duplicate"):
		stream = stream.duplicate()
	_current_sound = sound
	_enable_stream_loop(stream)
	_clear_stop_timer()
	_player.stream = stream
	_previewing = true
	_preview_end_unix = int(Time.get_unix_time_from_system()) + PREVIEW_SECONDS
	_preview_timer.start(float(PREVIEW_SECONDS))
	_player.pitch_scale = clampf(LocalPrefs.playback_rate, 0.5, 1.5)
	_player.volume_db = 0.0
	_player.play()
	sync_keep_screen_awake()
	playback_started.emit(str(sound.get("id", "")))
	return true


func end_preview(reason: String) -> void:
	if not _previewing:
		return
	var sound_id := str(_current_sound.get("id", ""))
	_kill_fade_tween()
	_player.stop()
	_preview_timer.stop()
	_previewing = false
	_preview_end_unix = 0
	_current_sound = {}
	sync_keep_screen_awake()
	playback_stopped.emit(sound_id)
	preview_finished.emit(sound_id, reason)


func _stop_immediate() -> void:
	_kill_fade_tween()
	if _previewing:
		end_preview("cancel")
		return
	var had_mix: bool = _mix_active
	if had_mix:
		_stop_mix_players_immediate()
	if not _player.playing and _current_sound.is_empty() and not had_mix:
		sync_keep_screen_awake()
		return
	var stopped := _current_sound.duplicate()
	var stopped_id := "mix" if had_mix else str(stopped.get("id", ""))
	var duration_sec := 0.0
	if _play_started_msec > 0:
		duration_sec = float(Time.get_ticks_msec() - _play_started_msec) / 1000.0
	_player.stop()
	_clear_stop_timer()
	_stop_after_loop = false
	_loop_pass_pending = false
	_play_started_msec = 0
	_listen_accum_sec = 0.0
	_listen_30_logged = false
	_listen_enough_logged = false
	_current_sound = {}
	sync_keep_screen_awake()
	if not had_mix and not stopped_id.is_empty():
		AnalyticsService.log_sound_stop(stopped, duration_sec)
	if had_mix:
		mix_changed.emit()
	playback_stopped.emit(stopped_id)


func stop() -> void:
	if _previewing:
		end_preview("stop")
		return
	var had_mix: bool = _mix_active
	var was_playing: bool = _player.playing or (had_mix and _any_mix_player_playing())
	if not was_playing and _current_sound.is_empty() and not had_mix:
		sync_keep_screen_awake()
		return
	if _fading_out and _current_sound.is_empty() and not had_mix:
		return
	var stopped := _current_sound.duplicate()
	var stopped_id := "mix" if had_mix else str(stopped.get("id", ""))
	var duration_sec := 0.0
	if _play_started_msec > 0:
		duration_sec = float(Time.get_ticks_msec() - _play_started_msec) / 1000.0
	_clear_stop_timer()
	_stop_after_loop = false
	_loop_pass_pending = false
	_play_started_msec = 0
	_listen_accum_sec = 0.0
	_listen_30_logged = false
	_listen_enough_logged = false
	_current_sound = {}
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	_timer_fading = false
	if was_playing:
		_fading_out = true
		var tw: Tween = create_tween()
		_fade_tween = tw
		if had_mix:
			tw.set_parallel(true)
			for layer in _mix_layers:
				var idx: int = int(layer.get("player_idx", -1))
				if idx >= 0 and idx < _mix_players.size() and _mix_players[idx].playing:
					_kill_mix_fade(idx)
					tw.tween_property(_mix_players[idx], "volume_db", -45.0, 0.08).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
			tw.chain().tween_callback(func() -> void:
				if _fade_tween != tw:
					return
				_fade_tween = null
				_fading_out = false
				_stop_mix_players_immediate()
				sync_keep_screen_awake()
				mix_changed.emit()
			)
		else:
			tw.tween_property(_player, "volume_db", -45.0, 0.08).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
			tw.tween_callback(func() -> void:
				if _fade_tween != tw:
					return
				_fade_tween = null
				_fading_out = false
				_player.stop()
				_player.volume_db = 0.0
				sync_keep_screen_awake()
			)
		if had_mix:
			_mix_active = false
			_mix_name = ""
			_mix_id = ""
			mix_changed.emit()
	else:
		_fading_out = false
		_player.stop()
		_player.volume_db = 0.0
		if had_mix:
			_stop_mix_players_immediate()
			mix_changed.emit()
	sync_keep_screen_awake()
	if not had_mix and not stopped_id.is_empty():
		AnalyticsService.log_sound_stop(stopped, duration_sec)
	playback_stopped.emit(stopped_id)


func _arm_stop_timer() -> void:
	_clear_stop_timer()
	if _session_duration_sec <= 0:
		return
	_stop_at_unix = int(Time.get_unix_time_from_system()) + _session_duration_sec
	_session_timer.wait_time = float(_session_duration_sec)
	_session_timer.start()
	AnalyticsService.log_event("timer_started", {
		"minutes": int(_session_duration_sec / 60),
		"sound_id": str(_current_sound.get("id", "")),
		"mode": str(_current_sound.get("mode", "")),
	})


func _clear_stop_timer() -> void:
	_session_timer.stop()
	_stop_at_unix = 0


func _poll_audio_noisy() -> void:
	var bridge: Variant = _audio_noisy_bridge()
	if bridge == null:
		return
	var noisy: bool = bool(bridge.takeNoisyFlag())
	if JavaClassWrapper.get_exception() != null or not noisy:
		return
	stop()


func _audio_noisy_bridge() -> Variant:
	if not Platform.is_android() or _noisy_bridge_failed:
		return null
	if _noisy_bridge != null:
		return _noisy_bridge
	if not ClassDB.class_exists("JavaClassWrapper"):
		_noisy_bridge_failed = true
		return null
	var bridge: Variant = JavaClassWrapper.wrap("com.godot.game.AudioNoisyBridge")
	if JavaClassWrapper.get_exception() != null or bridge == null:
		_noisy_bridge_failed = true
		return null
	_noisy_bridge = bridge
	return bridge


func _check_stop_deadline() -> void:
	if _timer_fading:
		return
	if _previewing and int(Time.get_unix_time_from_system()) >= _preview_end_unix:
		end_preview("timeout")
		return
	if _stop_at_unix <= 0 or (not is_playing() and _current_sound.is_empty()):
		return
	if int(Time.get_unix_time_from_system()) >= _stop_at_unix:
		_stop_at_unix = 0
		_session_timer.stop()
		_on_session_timer_timeout()


func _on_session_timer_timeout() -> void:
	## Looping streams (esp. MP3 with loop=true) often never emit `finished`,
	## so end the session on the timer itself with a gentle 4-second fade-out.
	if _timer_fading:
		return
	var is_mix: bool = _mix_active
	var finished_id := "mix" if is_mix else str(_current_sound.get("id", ""))
	var minutes := int(_session_duration_sec / 60)
	_stop_at_unix = 0
	_session_timer.stop()
	var active_playing: bool = _any_mix_player_playing() if is_mix else _player.playing
	if not active_playing or finished_id.is_empty():
		_stop_immediate()
		if not finished_id.is_empty():
			AnalyticsService.log_event("timer_finished", {
				"minutes": minutes,
				"sound_id": finished_id,
			})
			timer_finished.emit(finished_id)
			playback_finished.emit(finished_id)
		return
	_timer_fading = true
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	var tw: Tween = create_tween()
	_fade_tween = tw
	if is_mix:
		tw.set_parallel(true)
		for layer in _mix_layers:
			var idx: int = int(layer.get("player_idx", -1))
			if idx >= 0 and idx < _mix_players.size() and _mix_players[idx].playing:
				_kill_mix_fade(idx)
				tw.tween_property(_mix_players[idx], "volume_db", -45.0, 4.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		tw.chain().tween_callback(func() -> void:
			if _fade_tween != tw:
				return
			_stop_immediate()
			AnalyticsService.log_event("timer_finished", {
				"minutes": minutes,
				"sound_id": finished_id,
			})
			timer_finished.emit(finished_id)
			playback_finished.emit(finished_id)
		)
	else:
		tw.tween_property(_player, "volume_db", -45.0, 4.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		tw.tween_callback(func() -> void:
			if _fade_tween != tw:
				return
			_stop_immediate()
			AnalyticsService.log_event("timer_finished", {
				"minutes": minutes,
				"sound_id": finished_id,
			})
			timer_finished.emit(finished_id)
			playback_finished.emit(finished_id)
		)


func _on_player_finished() -> void:
	if _previewing or _fading_out or _timer_fading:
		return
	var finished_id := str(_current_sound.get("id", ""))
	if finished_id.is_empty():
		return
	_check_stop_deadline()
	if not is_playing() and _current_sound.is_empty():
		return
	if _stop_after_loop:
		_stop_immediate()
		playback_finished.emit(finished_id)
		return
	## Fallback: if native loop didn't engage, keep replaying until Stop.
	var mode := str(_current_sound.get("mode", ""))
	if mode == "loop" or LocalPrefs.repeat_oneshots or _stop_at_unix > 0:
		_player.play()
		return
	## Oneshot finished.
	var finished_sound := _current_sound.duplicate()
	var duration_sec := 0.0
	if _play_started_msec > 0:
		duration_sec = float(Time.get_ticks_msec() - _play_started_msec) / 1000.0
	_play_started_msec = 0
	_current_sound = {}
	sync_keep_screen_awake()
	AnalyticsService.log_sound_stop(finished_sound, duration_sec)
	playback_finished.emit(finished_id)
