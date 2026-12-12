extends SceneTree

# G5-D1 cross-process save/restore check. The save phase records one fixture
# transaction, saves, and exits. The resume phase must restore the same ledger
# and must not duplicate the fixture or restart its order counter.

const MainScene = preload("res://scripts/Main.gd")
const GRID: int = 20

var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var phase: String = OS.get_environment("G5D1_XPROC_PHASE").strip_edges().to_lower()
	if not phase in ["save", "resume"]:
		printerr("[WarReviewXProc] set G5D1_XPROC_PHASE=save|resume")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_main = MainScene.new()
	_main.name = "WarReviewXProc"
	_main.match_seed = 20001
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 10
	_main.selected_save_slot = 8
	get_root().add_child(_main)
	await process_frame
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	if phase == "resume":
		_main._continue_saved_game()
		var guard: int = 0
		while guard < 600:
			guard += 1
			if _main.runtime != null and _main.runtime.battlefield != null \
				and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
				break
			await process_frame
		var restored: Dictionary = _fixture_report()
		print("[WarReviewXProc] RESTORED %s" % JSON.stringify(restored))
		await _wait_ticks(900)
		var after: Dictionary = _fixture_report()
		print("[WarReviewXProc] AFTER %s" % JSON.stringify(after))
		var ok: bool = int(restored.get("fixtures", 0)) == 1 \
			and int(after.get("fixtures", 0)) == 1 \
			and int(after.get("max_order", -1)) >= int(restored.get("max_order", -1)) \
			and int(after.get("records", 0)) >= int(restored.get("records", 0))
		print("[WarReviewXProc] RESULT %s" % ("PASS" if ok else "FAIL"))
		quit(0 if ok else 1)
		return
	if not _main.start_ai_lab(GRID, [2, 2, 2, 2], [0, 1, 2, 3], 2):
		printerr("[WarReviewXProc] match failed")
		quit(3)
		return
	if not _main.enable_war_review():
		printerr("[WarReviewXProc] recorder failed")
		quit(3)
		return
	await _wait_ticks(600)
	_main._war_review_record("build", 0, "fixture", 5, {"cell": [1, 2]})
	var before_save: Dictionary = _fixture_report()
	var saved: Dictionary = _main._save_game_progress()
	print("[WarReviewXProc] SAVE ok=%s tick=%d %s" % [
		str(saved.get("ok", false)), int(_main.match_tick), JSON.stringify(before_save)
	])
	quit(0 if bool(saved.get("ok", false)) else 4)


func _fixture_report() -> Dictionary:
	var fixtures: int = 0
	var max_order: int = -1
	var count: int = 0
	if _main.runtime.war_review != null:
		count = _main.runtime.war_review.records.size()
		for entry in _main.runtime.war_review.records:
			max_order = maxi(max_order, int(entry.get("order", -1)))
			if str(entry.get("detail", "")) == "fixture":
				fixtures += 1
	return {"records": count, "fixtures": fixtures, "max_order": max_order}


func _wait_ticks(target: int) -> void:
	var guard: int = 0
	while _main.match_tick < target and guard < 40000:
		guard += 1
		await physics_frame
