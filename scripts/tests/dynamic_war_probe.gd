extends SceneTree

# G5-E4-A formal dynamic war probe. It can run the dynamic preset or the same
# classic-plains neutral match without the event, hash the pre-event trajectory,
# capture the real creation/preview/collapse/after window, and exercise a
# save/restore cut. Not part of the shipping game.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const GRID: int = 40
const SEED: int = 20002
const PREVIEW_TICK: int = 21000
const APPLY_TICK: int = 21600

var _main = null
var _hashes: Dictionary = {}
var _shot_dir: String = ""
var _review: bool = false


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var rule: String = OS.get_environment("G5D4_RULE").strip_edges().to_lower()
	if rule.is_empty():
		rule = "dynamic"
	if not rule in ["dynamic", "standard_neutral"]:
		printerr("[G5D4] G5D4_RULE must be dynamic|standard_neutral")
		quit(2)
		return
	_shot_dir = OS.get_environment("G5D4_SHOT_DIR").strip_edges()
	_review = OS.get_environment("G5D4_REVIEW").strip_edges() == "1"
	var seconds: int = clampi(_env_int("G5D4_SECONDS", 420), 10, 900)
	var cut_tick: int = _env_int("G5D4_CUT_TICK", -1)
	if _shot_dir != "":
		DirAccess.make_dir_recursive_absolute(_shot_dir)
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "G5D4Probe"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 15
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	if _shot_dir != "":
		_main._show_formal_setup()
		await create_timer(0.25).timeout
		var setup = _main._formal_setup_panel
		if setup != null and setup._rule_option != null:
			setup._rule_option.select(1)
			setup._refresh_rule_visibility()
			await create_timer(0.1).timeout
		_scroll_setup_to_rule(setup)
		await create_timer(0.1).timeout
		await _shot("e4_creation")
		_main._close_formal_setup()
		await create_timer(0.1).timeout
	var config := _config(rule, seconds)
	if not _main.start_formal_match(config):
		printerr("[G5D4] match failed")
		quit(3)
		return
	if _review and not _main.enable_war_review():
		printerr("[G5D4] recorder failed")
		quit(3)
		return
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var max_ticks: int = seconds * 60
	var cut_done: bool = false
	var restore_report: Dictionary = {}
	var guard: int = 0
	while _main.match_tick < max_ticks and not _main.is_game_over and guard < 60000:
		guard += 1
		await physics_frame
		var tick: int = int(_main.match_tick)
		if tick % 60 == 0:
			_hashes[str(tick)] = _sim_hash()
		if _shot_dir != "" and tick == PREVIEW_TICK - 30:
			_hide_formal_panel()
		if _shot_dir != "" and tick == PREVIEW_TICK + 30:
			await _shot("e4_preview")
		if _shot_dir != "" and tick == APPLY_TICK + 30:
			await _shot("e4_collapse")
		if _shot_dir != "" and tick == APPLY_TICK + 1200:
			await _shot("e4_recontest")
		if _shot_dir != "" and tick == APPLY_TICK + 2400:
			await _shot("e4_recontest_late")
		if cut_tick >= 0 and not cut_done and tick >= cut_tick:
			cut_done = true
			var saved: Dictionary = _main._save_game_progress()
			if not bool(saved.get("ok", false)):
				printerr("[G5D4] cut save failed: %s" % str(saved.get("error_message", "")))
				quit(4)
				return
			_main._continue_saved_game()
			var wait: int = 0
			while wait < 600:
				wait += 1
				if _main.runtime != null and _main.runtime.battlefield != null \
					and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
					break
				await process_frame
			restore_report = _event_report()
			restore_report["cut_tick"] = tick
			restore_report["save_ok"] = true
			if _shot_dir != "":
				await _shot("e4_restore_%d" % tick)
	var report: Dictionary = {
		"rule": rule,
		"seed": SEED,
		"seconds": seconds,
		"cut_tick": cut_tick,
		"end_tick": int(_main.match_tick),
		"end_reason": "elimination" if _main.is_game_over else "timeout",
		"hashes": _hashes,
		"event": _event_report(),
		"restore": restore_report,
		"formal_config": _main.runtime.formal_config.duplicate(true),
		"war_review": _main.runtime.war_review.export_state() if _main.runtime.war_review != null else {},
		"timeline": _main.runtime.war_review.text_timeline() if _main.runtime.war_review != null else [],
	}
	var file: FileAccess = FileAccess.open("user://dynamic_war_probe.json", FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(report, "", true, true))
		file.close()
	print("[G5D4] END rule=%s end=%s@%d hashes=%d event=%s restore=%s records=%d" % [
		rule, str(report["end_reason"]), int(report["end_tick"]), _hashes.size(),
		JSON.stringify(report["event"]), JSON.stringify(restore_report),
		_main.runtime.war_review.records.size() if _main.runtime.war_review != null else 0,
	])
	quit(0)


func _config(rule: String, seconds: int) -> Dictionary:
	var dynamic: bool = rule == "dynamic"
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_NEUTRAL_EXPERIMENT if dynamic else MapRules.TERRITORY_NEUTRAL_EXPERIMENT,
		FormalMatchConfigScript.RULE_DYNAMIC if dynamic else FormalMatchConfigScript.RULE_STANDARD,
		FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE if dynamic else "",
		FormalMatchConfigScript.EVENT_VERSION_CENTRAL,
		FormalMatchConfigScript.CENTRAL_PREVIEW_TICK,
		FormalMatchConfigScript.CENTRAL_APPLY_TICK,
		0
	)


func _event_report() -> Dictionary:
	var field = _main.runtime.central_collapse
	if field == null:
		return {"present": false}
	return {
		"present": true,
		"preview_tick": int(field.preview_tick()),
		"apply_tick": int(field.apply_tick()),
		"width": int(field.width()),
		"triggered": bool(field.is_triggered()),
		"applied_tick": int(field.applied_tick()) if bool(field.is_triggered()) else -1,
		"changed": int(field.changed_cells()) if bool(field.is_triggered()) else -1,
		"loss": field.loss() if bool(field.is_triggered()) else [],
	}


func _sim_hash() -> int:
	# Deliberately excludes the armed event object so the dynamic and the
	# no-event neutral runs can be compared before the preview/trigger.
	var field = _main.runtime.battlefield
	var parts: Array = [field.owners, field.owner_counts, int(field.neutral_count)]
	for faction in range(4):
		var turret = _main.runtime.turrets.get(faction)
		if turret != null and is_instance_valid(turret):
			parts.append([
				int(turret.health), bool(turret.is_destroyed), float(turret.rotation),
				float(turret.sweep_phase), int(turret.burst_remaining), int(turret.burst_total),
			])
		var chamber = _main.runtime.chambers.get(faction)
		if chamber != null and is_instance_valid(chamber):
			parts.append([chamber.balls.size(), int(chamber.pending_count), bool(chamber.is_locked)])
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bool(bullet.is_active):
			parts.append([
				int(bullet.spawn_serial), bullet.global_position, bullet.direction, float(bullet.age),
			])
	if _main.runtime.match_random != null:
		parts.append(_main.runtime.match_random.simulation_states())
	if _main.runtime.development != null:
		parts.append(_main.runtime.development.export_state())
	return hash(parts)


func _hide_formal_panel() -> void:
	if _main == null or _main.game_layer == null:
		return
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	if panel != null:
		panel.visible = false


func _scroll_setup_to_rule(panel) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	var scroll = _find_scroll(panel)
	if scroll != null:
		scroll.scroll_vertical = 190


func _find_scroll(node):
	if node is ScrollContainer:
		return node
	for child in node.get_children():
		var found = _find_scroll(child)
		if found != null:
			return found
	return null


func _shot(name: String) -> void:
	if _shot_dir == "" or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image == null:
		return
	var path: String = _shot_dir.path_join("%s.png" % name)
	var error: Error = image.save_png(path)
	print("[G5D4] shot %s -> %s rc=%d" % [name, path, int(error)])


func _env_int(name: String, fallback: int) -> int:
	var text: String = OS.get_environment(name).strip_edges()
	if text.is_valid_int():
		return int(text)
	return fallback
