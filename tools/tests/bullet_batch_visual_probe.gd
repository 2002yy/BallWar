extends SceneTree

# P4.2 visual parity fixture. No simulation, no RNG: bullets are placed on a
# fixed grid with fixed factions and fixed trail points, so nodes / batch /
# batch_trail screenshots show the exact same state.
#
# BALLWAR_BULLET_LAYOUT  nodes | batch | batch_trail (read by GameSceneBuilder)
# BALLWAR_MM_GRID_COLS   default 28
# BALLWAR_MM_GRID_ROWS   default 18
# BALLWAR_MM_SHOT        output png path

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const GRID_SIZE: int = 40
const SEED: int = 424242

var _main: Node = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 60
	_main = MAIN_SCENE.instantiate()
	_main.name = "MMVisual"
	get_root().add_child(_main)
	for i in 4:
		await process_frame
	_main.selected_grid_size = GRID_SIZE
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_HIGH
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	_main._start_game(GRID_SIZE, true, false)
	for i in 10:
		await process_frame

	var pool = _main.runtime.bullet_pool
	if pool == null or not is_instance_valid(pool):
		print("[MM] FAILED: bullet_pool missing")
		quit(2)
		return
	for turret in _main.runtime.turrets.values():
		if turret != null and is_instance_valid(turret):
			turret.set_process(false)
			turret.set_physics_process(false)
	for chamber in _main.runtime.chambers.values():
		if chamber != null and is_instance_valid(chamber):
			chamber.set_process(false)
			chamber.set_physics_process(false)
	pool.match_random = null
	pool.clear_active()
	pool.set_physics_process(false)
	pool.set_process(false)
	# Uniform background: the 10 startup frames let real bullets paint cells, and
	# that paint differs run to run. The fixture must compare bullets, not territory.
	var bf0 = _main.runtime.battlefield
	for x in bf0.grid_size:
		for y in bf0.grid_size:
			bf0.owners[x][y] = 3
	bf0.rebuild_owner_counts()
	bf0.flush_visual_update()
	pool.last_visual_profile = {
		"simple_draw": false,
		"reduce_visual_effects": false,
		"trail_points": 8,
		"trail_pressure_level": "none",
		"trail_pressure_severity": 0,
		"trail_degrade_reason": "none",
	}

	var no_trails: bool = OS.get_environment("BALLWAR_MM_NO_TRAILS") == "1"
	var cols: int = int(OS.get_environment("BALLWAR_MM_GRID_COLS")) if not OS.get_environment("BALLWAR_MM_GRID_COLS").is_empty() else 28
	var rows: int = int(OS.get_environment("BALLWAR_MM_GRID_ROWS")) if not OS.get_environment("BALLWAR_MM_GRID_ROWS").is_empty() else 18
	_place_grid(pool, cols, rows, not no_trails)
	# Spawning re-resolves the pressure profile, so pin it afterwards and apply
	# the full-visual tier to every bullet.
	pool.last_visual_profile = {
		"simple_draw": false,
		"reduce_visual_effects": false,
		"trail_points": 8,
		"trail_pressure_level": "none",
		"trail_pressure_severity": 0,
		"trail_degrade_reason": "none",
	}
	for bullet in pool.active_bullets:
		if bullet != null and is_instance_valid(bullet):
			bullet.configure_visuals(false, false, 0 if no_trails else 8)
	var fixture_batch = _main.game_layer.find_child("BulletBatchLayer", true, false)
	if fixture_batch != null:
		fixture_batch.invalidate()

	# Let the trail layer take its dirty list through one flush.
	for i in 6:
		await process_frame
	if pool.trail_layer != null:
		pool.trail_layer.queue_redraw()
	await RenderingServer.frame_post_draw
	await process_frame
	await RenderingServer.frame_post_draw

	var batch = _main.game_layer.find_child("BulletBatchLayer", true, false)
	print("[MM] profile=%s trail_level=%s" % [
		str(pool.last_visual_profile.get("trail_pressure_level")),
		str(pool.trail_layer.last_pressure_level) if pool.trail_layer != null else "-",
	])
	print("[MM] layout=%s bullets=%d draws=%d objects=%d batch=%s" % [
		OS.get_environment("BALLWAR_BULLET_LAYOUT"),
		pool.active_bullets.size(),
		int(get_root().get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)),
		int(get_root().get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS, Viewport.RENDER_INFO_OBJECTS_IN_FRAME)),
		str(batch.get_metrics()) if batch != null else "none",
	])
	var shot: String = OS.get_environment("BALLWAR_MM_SHOT").strip_edges()
	if not shot.is_empty():
		var img: Image = get_root().get_texture().get_image()
		if img != null:
			img.save_png(shot)
			print("[MM] shot -> %s" % shot)
	quit(0)


func _place_grid(pool, cols: int, rows: int, with_trails: bool) -> void:
	var bf = _main.runtime.battlefield
	var span: float = float(bf.grid_size * bf.cell_size)
	var margin: float = 26.0
	var step_x: float = (span - margin * 2.0) / float(maxi(1, cols - 1))
	var step_y: float = (span - margin * 2.0) / float(maxi(1, rows - 1))
	for ry in rows:
		for cx in cols:
			var local := Vector2(margin + step_x * cx, margin + step_y * ry)
			var faction: int = (cx + ry * 2) % 4
			var bullet = pool.spawn_bullet(faction, bf.to_global(local), Vector2.RIGHT, bf, {})
			if bullet == null or not is_instance_valid(bullet):
				continue
			bullet.set_controlled(true)
			bullet.spawn_frame = -1
			bullet.turret_hit_check_timer = 99.0
			if with_trails:
				var tail := Vector2(-16.0, 10.0)
				var points: Array = []
				for i in 5:
					points.append(bf.to_global(local + tail * (float(i) / 4.0)))
				bullet.replace_trail_points(points)
