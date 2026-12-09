extends SceneTree

# G4-D P1 cross-process regression: an enemy bullet saved 16 px from a
# non-representative auxiliary must hit it after a cold restart.
#
# Phase "save" (process A) builds the auxiliary, spawns the bullet, saves slot 7
# and exits. Phase "resume" (process B) continues that save and checks damage and
# bullet recycling.
#
# Usage (same APPDATA for both phases):
#   G4D_BULLET_PHASE=save   godot --headless --path . --script res://scripts/tests/development_bullet_cross_process.gd
#   G4D_BULLET_PHASE=resume godot --headless --path . --script res://scripts/tests/development_bullet_cross_process.gd

const GRID: int = 40
const MainScene = preload("res://scripts/Main.gd")

var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var phase: String = OS.get_environment("G4D_BULLET_PHASE").strip_edges().to_lower()
	if not phase in ["save", "resume"]:
		printerr("[G4DBullet] set G4D_BULLET_PHASE=save|resume")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_main = MainScene.new()
	_main.name = "G4DBulletCrossProcess"
	_main.match_seed = 20001
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 10
	_main.selected_save_slot = 7
	get_root().add_child(_main)
	await process_frame
	await process_frame

	if phase == "save":
		await _run_save()
	else:
		await _run_resume()


func _run_save() -> void:
	if not _main.start_development_lab(GRID, 50, 100):
		printerr("[G4DBullet] development lab failed")
		quit(4)
		return
	var development: DevelopmentState = _main.runtime.development
	if not development.import_state({
		"modes": [0, 0, int(DevelopmentState.Mode.CONSTRUCTION), 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [0, 0, 50, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 50,
		"lucky_blast_price": 100,
	}):
		printerr("[G4DBullet] fixture import failed")
		quit(4)
		return
	for faction_id in range(4):
		_main._apply_development_derived(faction_id)
	var cell: Vector2i = _main._find_default_construction_cell(2)
	if not _main._try_build_auxiliary(2, cell):
		printerr("[G4DBullet] auxiliary build failed")
		quit(4)
		return
	var aux: Turret = _main.runtime.combat_turrets.get(5)
	if aux == null or not is_instance_valid(aux):
		printerr("[G4DBullet] auxiliary 5 missing")
		quit(4)
		return
	# 16 px is inside the 24 px hit radius, so the first step after the restart
	# resolves the hit before the enemy-cell capture can consume the bullet.
	var start: Vector2 = aux.global_position + Vector2(16.0, 0.0)
	var bullet = _main.runtime.bullet_pool.spawn_bullet(0, start, Vector2.LEFT, _main.runtime.battlefield, _main.runtime.combat_turrets)
	if bullet == null:
		printerr("[G4DBullet] bullet spawn failed")
		quit(4)
		return
	bullet.turret_hit_check_timer = 0.0
	var saved: Dictionary = _main._save_game_progress()
	if not bool(saved.get("ok", false)):
		printerr("[G4DBullet] save failed: %s" % str(saved.get("error_message", "")))
		quit(4)
		return
	print("[G4DBullet] SAVED aux5_health=%d/%d bullet=%d" % [
		int(aux.health), int(aux.max_health), _main.runtime.bullet_pool.get_active_count(),
	])
	quit(0)


func _run_resume() -> void:
	_main._continue_saved_game()
	var recycled_before: int = int(_main.runtime.bullet_pool.recycled_bullets_total)
	var guard: int = 0
	while guard < 600:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await process_frame

	var aux: Turret = _main.runtime.combat_turrets.get(5)
	if aux == null or not is_instance_valid(aux):
		printerr("[G4DBullet] restored auxiliary 5 missing")
		quit(5)
		return
	var health_max: int = int(aux.max_health)
	var ticks: int = 0
	while ticks < 120 and int(aux.health) >= health_max:
		await physics_frame
		ticks += 1
	var health_after: int = int(aux.health)
	var recycled_after: int = int(_main.runtime.bullet_pool.recycled_bullets_total)
	print("[G4DBullet] RESUME max=%d health=%d recycled=%d->%d ticks=%d" % [
		health_max, health_after, recycled_before, recycled_after, ticks,
	])
	if health_after == health_max - GameConfig.BULLET_DAMAGE and recycled_after >= recycled_before + 1:
		print("[G4DBullet] PASS")
		quit(0)
	else:
		printerr("[G4DBullet] FAIL expected health=%d recycled>=%d" % [
			health_max - GameConfig.BULLET_DAMAGE, recycled_before + 1,
		])
		quit(1)
