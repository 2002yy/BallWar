extends SceneTree

# G2-C real-window fortress evidence.
#
# Runs the REAL Main scene and enters start_fortress_lab(), then pauses the
# tree and drives the real bullet pool through a scripted scenario:
#   permanent wall reflection -> breakable HP loss -> destruction -> pass-through
# The pause is only a camera: every position/HP/owner number below comes from
# the production Bullet/BulletPool/FortressTerrain code. The production fortress
# renderer supplies the wall visuals; its process mode is set to ALWAYS in this
# probe so sparks/shards keep animating while the simulation is paused. That is
# a capture-only setting and never changes collision or HP.
#
# Usage (windowed, NOT --headless):
#   CAPTURE_OUT=<dir> FORTRESS_GRID=40 <godot_console> --path . \
#     --script res://tools/capture/capture_fortress.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const STEP: float = 1.0 / 60.0

var _main = null
var _out_dir: String = ""
var _grid: int = 40
var _seed_value: int = 20001
var _shot_count: int = 0
var _exit_code: int = 0
var _terrain = null
var _bf = null
var _pool = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://captures/fortress"))
	_grid = _env_int("FORTRESS_GRID", 40)
	_seed_value = _env_int("FORTRESS_SEED", 20001)
	if DirAccess.make_dir_recursive_absolute(_out_dir) != OK:
		print("[FortressProbe] ERROR: cannot create %s" % _out_dir)
		quit(2)
		return

	_main = MAIN_SCENE.instantiate()
	_main.name = "FortressProbeMain"
	get_root().add_child(_main)
	for i in 8:
		await process_frame

	_main.selected_grid_size = _grid
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_HIGH
	_main.selected_game_mode_name = GameConfig.GAME_MODE_TIMED
	_main.selected_time_limit_minutes = 1
	_main.selected_save_slot = 5
	_main.match_seed = _seed_value
	var save_path: String = _main._get_save_path(5)
	var save_existed: bool = FileAccess.file_exists(save_path)
	if not bool(_main.start_fortress_lab(_grid)):
		print("[FortressProbe] ERROR: start_fortress_lab(%d) returned false" % _grid)
		quit(4)
		return
	for i in 4:
		await process_frame

	_terrain = _main.runtime.battlefield.fortress
	_bf = _main.runtime.battlefield
	_pool = _main.runtime.bullet_pool
	if _terrain == null:
		print("[FortressProbe] ERROR: fortress did not attach")
		quit(4)
		return
	var renderer = _bf.fortress_renderer
	if renderer == null or not is_instance_valid(renderer):
		print("[FortressProbe] ERROR: production fortress renderer missing")
		quit(4)
		return
	renderer.process_mode = Node.PROCESS_MODE_ALWAYS

	print("[FortressProbe] grid=%d cell=%d walls=%d breakable_ids=%s counts=%s" % [
		_grid, _bf.cell_size, _terrain.wall_count(), str(_breakable_ids()), str(_bf.owner_counts)])
	var owners_before: Array = _owners_flat()

	# The opening banner sits exactly over the central fortress; hide the HUD
	# banner (not gameplay state) so the evidence shows the walls and bullets.
	var banner = _main._hud_ref("opening_banner")
	if banner != null and is_instance_valid(banner):
		banner.visible = false
	paused = true
	await process_frame
	await _shot("01_fortress_start")

	# Clean normal/low contrast on the intact four-wall state.
	var art_style = preload("res://scripts/render/ArtStyle.gd")
	art_style.set_low_effect(true)
	renderer.queue_redraw()
	for i in 2:
		await process_frame
	await _shot("01b_low_effect_start")
	art_style.set_low_effect(false)
	renderer.queue_redraw()
	for i in 2:
		await process_frame

	# C03: permanent wall keeps the bullet alive and flips its normal component.
	var permanent: Rect2 = _terrain.wall_rect(1)
	var reflect_start := Vector2(permanent.position.x - 0.5, permanent.position.y + permanent.size.y * 0.5)
	var reflect_bullet = _spawn(reflect_start, Vector2.RIGHT, _cell_faction(reflect_start))
	_step_once()
	await process_frame
	var reflected_pos: Vector2 = _bf.to_local(reflect_bullet.global_position)
	print("[FortressProbe] permanent wall1 hp=%d active=%s dir_x=%.3f pos_x=%.2f face_x=%.2f" % [
		int(_terrain.wall_hp(1)), str(reflect_bullet.is_active), float(reflect_bullet.direction.x),
		reflected_pos.x, permanent.position.x])
	if not reflect_bullet.is_active or float(reflect_bullet.direction.x) >= 0.0:
		print("[FortressProbe] FAIL: permanent wall did not reflect")
		_exit_code = 4
	await _shot("02a_permanent_impact")
	for i in 25:
		_step_once()
	await _shot("02b_permanent_reflect")

	# C04: one breakable hit costs HP and consumes the bullet.
	var breakable: Rect2 = _terrain.wall_rect(3)
	var hit_start := Vector2(breakable.position.x - 0.5, breakable.position.y + breakable.size.y * 0.5)
	var hit_faction: int = _cell_faction(hit_start)
	var hit_bullet = _spawn(hit_start, Vector2.RIGHT, hit_faction)
	_step_once()
	print("[FortressProbe] breakable wall3 hp=%d hit_bullet_active=%s" % [
		int(_terrain.wall_hp(3)), str(hit_bullet.is_active)])
	if _terrain.wall_hp(3) != FortressTerrain.WALL_HEALTH - 1 or hit_bullet.is_active:
		print("[FortressProbe] FAIL: breakable hit did not cost exactly one HP and the bullet")
		_exit_code = 4
	for i in 2:
		await process_frame
	await _shot("03a_breakable_hit")
	for i in 9:
		await process_frame
	await _shot("03b_breakable_damaged")

	# C05/C07: two more same-tick hits finish it; ownership must not move.
	var owners_at_hit: Array = _owners_flat()
	var finishers: Array = [
		_spawn(hit_start, Vector2.RIGHT, hit_faction),
		_spawn(hit_start, Vector2.RIGHT, hit_faction),
	]
	_step_once()
	print("[FortressProbe] destroy hp=%d active_walls=%s finishers_active=%s owners_unchanged=%s" % [
		int(_terrain.wall_hp(3)), str(_terrain.active_wall_ids()),
		str([finishers[0].is_active, finishers[1].is_active]),
		str(_owners_flat() == owners_at_hit)])
	if _terrain.is_wall_active(3) or _owners_flat() != owners_at_hit:
		print("[FortressProbe] FAIL: destruction did not open the wall without touching owners")
		_exit_code = 4
	# Let the capture-only ALWAYS process mode advance shards/open pulse while
	# the simulation stays paused.
	for i in 2:
		await process_frame
	await _shot("04a_destroyed_impact")
	for i in 8:
		await process_frame
	await _shot("04b_destroyed_settled")

	# C06: the next bullet crosses the former footprint and stays alive.
	var pass_start := Vector2(breakable.position.x - 1.5, breakable.position.y + breakable.size.y * 0.5)
	var pass_bullet = _spawn(pass_start, Vector2.RIGHT, _cell_faction(pass_start))
	for i in 12:
		_step_once()
	var pass_pos: Vector2 = _bf.to_local(pass_bullet.global_position)
	var crossed: bool = pass_pos.x > breakable.position.x
	var inside: bool = pass_pos.x > breakable.position.x and pass_pos.x < breakable.end.x
	print("[FortressProbe] pass active=%s pos_x=%.2f footprint=[%.1f,%.1f] crossed=%s inside=%s" % [
		str(pass_bullet.is_active), pass_pos.x, breakable.position.x, breakable.end.x, str(crossed), str(inside)])
	if not pass_bullet.is_active or not crossed:
		print("[FortressProbe] FAIL: bullet did not pass through the destroyed wall")
		_exit_code = 4
	await _shot("05_passed_through")

	var owners_after: Array = _owners_flat()
	print("[FortressProbe] owner_grid_unchanged=%s grid_cells=%d counts_total=%d" % [
		str(owners_after == owners_before), int(_bf.grid_size * _bf.grid_size), _counts_total()])
	if owners_after != owners_before:
		# Pass-through may legitimately claim a cell in the former footprint; the
		# strict check is that wall damage itself did not move owners, which
		# section 04 already asserted.
		print("[FortressProbe] note: pass-through captured a cell (normal territory rule)")
	paused = false
	print("[FortressProbe] save_slot_5_existed_before=%s after=%s" % [
		str(save_existed), str(FileAccess.file_exists(save_path))])
	print("[FortressProbe] done, %d shots, exit=%d" % [_shot_count, _exit_code])
	quit(_exit_code)


func _cell_faction(local_position: Vector2) -> int:
	var cell: Vector2i = _bf.world_to_cell(_bf.to_global(local_position))
	if not _bf.is_inside(cell):
		return 0
	return int(_bf.owners[cell.x][cell.y])


func _spawn(local_position: Vector2, direction: Vector2, faction_id: int):
	var bullet = _pool.spawn_bullet(faction_id, _bf.to_global(local_position), direction, _bf, {})
	bullet.spawn_frame = -1
	return bullet


func _step_once() -> void:
	_pool.step_controlled(STEP)


func _breakable_ids() -> Array:
	var ids: Array = []
	for wall_id in _terrain.active_wall_ids():
		if _terrain.is_wall_breakable(wall_id):
			ids.append(wall_id)
	return ids


func _owners_flat() -> Array:
	var flat: Array = []
	for x in range(_bf.grid_size):
		for y in range(_bf.grid_size):
			flat.append(int(_bf.owners[x][y]))
	return flat


func _counts_total() -> int:
	var total: int = 0
	for faction_id in [0, 1, 2, 3]:
		total += int(_bf.owner_counts.get(faction_id, 0))
	return total


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var tex: ViewportTexture = get_root().get_texture()
	if tex == null:
		print("[FortressProbe] ERROR: no viewport texture (headless?)")
		_exit_code = 3
		return
	var img: Image = tex.get_image()
	if img == null:
		print("[FortressProbe] ERROR: null viewport image")
		_exit_code = 3
		return
	_shot_count += 1
	var path: String = "%s/%02d_%s.png" % [_out_dir, _shot_count, label]
	if img.save_png(path) != OK:
		print("[FortressProbe] ERROR: save_png(%s)" % path)
		_exit_code = 3
		return
	print("[FortressProbe] shot %s %dx%d" % [path, img.get_width(), img.get_height()])


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback
