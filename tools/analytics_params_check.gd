extends SceneTree

## Confirms the payload handed to the iOS plugin. The 0.5.6 plugin still drops it.


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var failed := 0
	var analytics: Script = load("res://scripts/autoload/analytics_service.gd")
	var stop: Dictionary = analytics.sound_stop_params({
		"id": "rain",
		"name": "Rain",
		"category": "Nature",
		"tier": "plus",
	}, 12.34)
	failed += _expect("tier", "plus", str(stop.get("tier", "")))
	failed += _expect("duration type", TYPE_FLOAT, typeof(stop.get("duration_sec", null)))
	if not is_equal_approx(float(stop.get("duration_sec", -1.0)), 12.3):
		push_error("duration_sec: want 12.3 got %s" % str(stop.get("duration_sec", "")))
		failed += 1
	var bridged: Dictionary = analytics.bridge_params(stop)
	failed += _expect("bridged tier", "plus", str(bridged.get("tier", "")))
	failed += _expect("bridged duration type", TYPE_FLOAT, typeof(bridged.get("duration_sec", null)))
	if float(bridged.get("duration_sec", 0.0)) <= 0.0:
		push_error("bridged duration_sec was not sent")
		failed += 1
	var play: Dictionary = analytics.bridge_params({
		"sound_id": "rain",
		"sound_name": "Rain",
		"tier": "plus",
		"category": "Nature",
	})
	for key in ["sound_id", "sound_name", "tier", "category"]:
		if str(play.get(key, "")).is_empty():
			push_error("sound_play param missing: %s" % key)
			failed += 1
	if failed > 0:
		push_error("analytics params check failed: %d" % failed)
		quit(1)
		return
	print("analytics params check ok")
	quit(0)


func _expect(label: String, want, got) -> int:
	if got == want:
		return 0
	push_error("%s: want '%s' got '%s'" % [label, str(want), str(got)])
	return 1
