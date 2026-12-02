extends SceneTree

const INTERVAL := 60.0 * 60.0 * 24.0 * 90.0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var failed := 0
	var review := root.get_node_or_null("EnjoyPromptService")
	if review == null:
		push_error("EnjoyPromptService missing")
		quit(1)
		return
	failed += _expect("playing blocks", "audio", review.automatic_review_block_reason(
		true, false, false, false, 3, true, 1000.0, 0.0, 3, INTERVAL
	))
	failed += _expect("ad blocks", "ad", review.automatic_review_block_reason(
		false, false, true, false, 3, true, 1000.0, 0.0, 3, INTERVAL
	))
	failed += _expect("90 days", "cooldown", review.automatic_review_block_reason(
		false, false, false, false, 5, false, 1000.0, 1000.0, 3, INTERVAL
	))
	failed += _expect("too soon", "too_soon", review.automatic_review_block_reason(
		false, false, false, false, 2, false, 1000.0, 0.0, 3, INTERVAL
	))
	failed += _expect("third session", "", review.automatic_review_block_reason(
		false, false, false, false, 3, false, 1000.0, 0.0, 3, INTERVAL
	))
	failed += _expect("timer before third", "", review.automatic_review_block_reason(
		false, false, false, false, 1, true, 1000.0, 0.0, 3, INTERVAL
	))
	var later := 1000.0 + INTERVAL
	failed += _expect("after 90 days", "", review.automatic_review_block_reason(
		false, false, false, false, 4, false, later, 1000.0, 3, INTERVAL
	))
	failed += _expect("listen time", "", review.automatic_review_block_reason(
		false, false, false, false, 0, false, 1000.0, 0.0, 3, INTERVAL, true, false
	))
	failed += _expect("favorite", "", review.automatic_review_block_reason(
		false, false, false, false, 0, false, 1000.0, 0.0, 3, INTERVAL, false, true
	))
	failed += _expect("listen during cooldown", "cooldown", review.automatic_review_block_reason(
		false, false, false, false, 0, false, 1000.0, 1000.0, 3, INTERVAL, true, false
	))
	failed += _expect("listen while playing", "audio", review.automatic_review_block_reason(
		true, false, false, false, 0, false, 1000.0, 0.0, 3, INTERVAL, true, true
	))
	failed += _expect("trigger listen", "listen_time", review.review_moment_trigger(true, false, false, 0, 3))
	failed += _expect("trigger favorite", "favorite", review.review_moment_trigger(true, true, true, 5, 3))
	failed += _expect("trigger timer", "timer", review.review_moment_trigger(false, false, true, 0, 3))
	failed += _expect("trigger sessions", "sessions", review.review_moment_trigger(false, false, false, 3, 3))
	failed += _expect("trigger none", "", review.review_moment_trigger(false, false, false, 2, 3))
	if failed > 0:
		push_error("review policy check failed: %d" % failed)
		quit(1)
		return
	print("review policy check ok")
	quit(0)


func _expect(label: String, want: String, got: String) -> int:
	if got == want:
		return 0
	push_error("%s: want '%s' got '%s'" % [label, want, got])
	return 1
