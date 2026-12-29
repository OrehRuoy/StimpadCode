extends Node

signal catalog_loaded

const CATALOG_PATH := "res://data/sounds.json"
const DEFAULT_ICON_SCALE := 1.14
const MOOD_PREFIX := "mood:"
const MOODS: Array[String] = ["Sleep", "Focus", "Calm", "Crisp & Tactile"]
const MOOD_SOUND_IDS: Dictionary = {
	"Sleep": [
		"rain", "rain_metal_roof", "ocean_waves", "thunder", "brown_noise",
		"pink_noise", "white_noise", "campfire", "night_crickets", "forest_insects",
		"cat_purr", "heartbeat_slow", "fan_hum", "ac_hum", "dryer", "shower",
		"flowing_water", "fridge_hum", "dishwasher", "washing_machine", "vacuum",
	],
	"Focus": [
		"brown_noise", "pink_noise", "white_noise", "tv_static", "fan_hum",
		"ac_hum", "os_loading_hum", "keyboard_typing", "keyboard_thock", "rain",
		"rain_metal_roof", "flowing_water", "restaurant_crowd", "clock_tick",
		"metronome", "microwave_hum", "vacuum", "campfire",
	],
	"Calm": [
		"ocean_waves", "rain", "flowing_water", "tap_drip", "campfire",
		"morning_birds", "night_crickets", "forest_insects", "cat_purr",
		"heartbeat_slow", "wind_chimes", "xylophone", "triangle_ting", "shower",
		"brown_noise", "pink_noise",
	],
	"Crisp & Tactile": [
		"pen_click", "bubble_wrap", "camera_shutter", "circuit_breaker",
		"fidget_click", "zipper", "magsafe_snap", "magnetic_fidget",
		"keyboard_typing", "keyboard_thock", "nails_glass", "nails_plastic",
		"nails_wood", "relay_click", "rotary_selector", "velcro", "light_switch",
		"paper_crinkle", "ice_crunch", "popcorn_pop", "scissors_snip", "coin_drop",
		"retro_game_notify", "cassette_deck", "unlock_chime", "bicycle_bell",
		"doorbell", "school_bell", "toaster_pop", "oven_ding",
	],
}
const ICON_SCALE_OVERRIDES := {
	"fire_whistle": 1.08,
	"police_siren": 1.08,
	"vacuum": 1.08,
	"school_bell": 1.08,
	"hair_dryer": 1.0,
	"car_horn": 1.08,
	"morning_birds": 1.18,
	"night_crickets": 1.18,
	"ocean_waves": 1.18,
	"forest_insects": 1.18,
	"flowing_water": 1.18,
	"restaurant_crowd": 1.18,
}

var sounds: Array[Dictionary] = []
var categories: Array[String] = []


func _ready() -> void:
	load_catalog()


func load_catalog() -> void:
	sounds.clear()
	categories.clear()
	var file := FileAccess.open(CATALOG_PATH, FileAccess.READ)
	if file == null:
		push_error("Failed to open sound catalog: %s" % CATALOG_PATH)
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Invalid sound catalog JSON")
		return
	var entries: Array = parsed.get("sounds", [])
	var preferred := [
		"Alarms", "Bells", "Household", "Clicks", "Vehicles", "Water",
		"Noise", "Nature", "Animals", "Tools", "Retro", "Misc"
	]
	for entry in entries:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		sounds.append(entry)
		var category: String = str(entry.get("category", "Misc"))
		if category not in categories:
			categories.append(category)
	categories.sort_custom(func(a: String, b: String) -> bool:
		var ia := preferred.find(a)
		var ib := preferred.find(b)
		if ia < 0:
			ia = 100
		if ib < 0:
			ib = 100
		if ia == ib:
			return a < b
		return ia < ib
	)
	catalog_loaded.emit()


func get_all_sounds() -> Array[Dictionary]:
	return _sorted_free_first(sounds)


func get_sound_by_id(sound_id: String) -> Dictionary:
	for sound in sounds:
		if str(sound.get("id", "")) == sound_id:
			return sound
	return {}


## Optional per-sound icon_scale on the catalog entry wins. Otherwise the
## named overrides, then 1.14. Enlarges the icon under the shared tile frame.
func icon_scale(sound: Dictionary) -> float:
	if sound.has("icon_scale"):
		return float(sound.get("icon_scale", DEFAULT_ICON_SCALE))
	var sound_id := str(sound.get("id", ""))
	if ICON_SCALE_OVERRIDES.has(sound_id):
		return float(ICON_SCALE_OVERRIDES[sound_id])
	return DEFAULT_ICON_SCALE


func get_sounds_for_category(category: String) -> Array[Dictionary]:
	if category.is_empty() or category == "All":
		return get_all_sounds()
	if category == "Free":
		return get_free_sounds()
	var filtered: Array[Dictionary] = []
	for sound in sounds:
		if str(sound.get("category", "")) == category:
			filtered.append(sound)
	return _sorted_free_first(filtered)


func get_favorite_sounds(favorite_ids: Array) -> Array[Dictionary]:
	var favs: Array[Dictionary] = []
	for sound in sounds:
		if str(sound.get("id", "")) in favorite_ids:
			favs.append(sound)
	return _sorted_free_first(favs)


func get_sounds_by_ids(ids: Array) -> Array[Dictionary]:
	## Preserve caller order (e.g. recent = newest first).
	var by_id: Dictionary = {}
	for sound in sounds:
		by_id[str(sound.get("id", ""))] = sound
	var out: Array[Dictionary] = []
	for id_v in ids:
		var id := str(id_v)
		if by_id.has(id):
			out.append(by_id[id])
	return out


func is_sound_unlocked(sound: Dictionary) -> bool:
	if DailySound.is_free_today(str(sound.get("id", ""))):
		return true
	if str(sound.get("tier", "plus")) == "free" or Entitlements.has_plus():
		return true
	return Entitlements.is_temp_unlocked(str(sound.get("id", "")))


func get_free_sounds() -> Array[Dictionary]:
	var free_list: Array[Dictionary] = []
	for sound in sounds:
		if str(sound.get("tier", "")) == "free":
			free_list.append(sound)
	return free_list


func is_mood_filter(filter_id: String) -> bool:
	return filter_id.begins_with(MOOD_PREFIX)


func mood_name_from_filter(filter_id: String) -> String:
	return filter_id.trim_prefix(MOOD_PREFIX)


func sound_matches_mood(sound: Dictionary, mood_name: String) -> bool:
	var ids: Variant = MOOD_SOUND_IDS.get(mood_name, [])
	if not (ids is Array):
		return false
	return str(sound.get("id", "")) in (ids as Array)


func get_moods_for_sounds(source: Array[Dictionary]) -> Array[String]:
	var out: Array[String] = []
	for mood_name in MOODS:
		for sound in source:
			if sound_matches_mood(sound, mood_name):
				out.append(mood_name)
				break
	return out


func _sorted_free_first(source: Array) -> Array[Dictionary]:
	var free_list: Array[Dictionary] = []
	var plus_list: Array[Dictionary] = []
	for entry in source:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		if str(entry.get("tier", "")) == "free":
			free_list.append(entry)
		else:
			plus_list.append(entry)
	var out: Array[Dictionary] = []
	out.append_array(free_list)
	out.append_array(plus_list)
	return out
