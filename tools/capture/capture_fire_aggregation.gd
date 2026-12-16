extends SceneTree

# F3 controlled window capture: real windowed match barrages at aggregation
# gears 1 / 2 / 4 plus a remaining-fire visual decay row (weight 4 at remaining
# 4/3/2/1). Test-only inventory injection; no production save.
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --script res://tools/capture/capture_fire_aggregation.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
const SEED: int = 1798343750367

var _main = null
var _out_dir: String = ""


func _initialize() -> void:
	call_deferred("_run")


func _config(gear: int) -> Dictionary:
	var config: Dictionary = FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)
	config["fire_aggregation_weight"] = gear
	return config


func _dispose_main() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	await create_timer(0.12).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null


func _make_main(gear: int) -> bool:
	_main = MAIN_SCENE.instantiate()
	_main.name = "FireAggregationCapture_%d" % gear
	get_root().add_child(_main)
	for i in range(6):
		await process_frame
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	if not _main.start_formal_match(_config(gear)):
		print("[AggCapture] ERROR: formal match failed for gear %d" % gear)
		return false
	for i in range(6):
		await process_frame
	# Hide only the formal/lab panel so the barrage over the board is visible.
	for panel_name in ["FormalMatchPanel", "DevelopmentLabPanel"]:
		var panel = _main.find_child(panel_name, true, false)
		if panel != null:
			panel.visible = false
	return true


func _shot(name: String) -> void:
	for i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	var path: String = "%s/%s.png" % [_out_dir, name]
	var err: int = image.save_png(path)
	print("[AggCapture] %s -> %s" % [name, "ok" if err == OK else "err %d" % err])


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://aggregation_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	for gear in [1, 2, 4]:
		var ok: bool = await _make_main(gear)
		if not ok:
			await _dispose_main()
			quit(4)
			return
		var fs = _main.runtime.fire_system
		fs.add(0, 900)
		for i in range(55):
			await physics_frame
		await _shot("f3_agg_w%d" % gear)
		print("[AggCapture] gear=%d logical_inventory=%d regular_logical=%d regular_entities=%d" % [
			gear, int(fs.inventory[0]), int(fs.regular_emitted_total[0]), int(fs.regular_entities_total[0])
		])
		await _dispose_main()

	# Remaining-fire visual decay row: four weight-4 shells held at remaining
	# 4 / 3 / 2 / 1 (visual only; speed 0, own cells so no capture).
	var ok_row: bool = await _make_main(4)
	if ok_row:
		var bf = _main.runtime.battlefield
		var pool = _main.runtime.bullet_pool
		for x in range(GRID):
			for y in range(GRID):
				bf.owners[x][y] = 0
		bf.rebuild_owner_counts()
		var row_rem: Array = [4, 3, 2, 1]
		for index in range(row_rem.size()):
			var local: Vector2 = Vector2(220.0 + float(index) * 70.0, 360.0)
			var bullet = pool.spawn_bullet(0, bf.to_global(local), Vector2.RIGHT, bf, {}, 4)
			if bullet != null:
				bullet.speed = 0.0
				bullet.remaining_fire = int(row_rem[index])
				bullet.queue_redraw()
		for i in range(4):
			await physics_frame
		await _shot("f3_remaining_decay")
	await _dispose_main()
	quit(0)
