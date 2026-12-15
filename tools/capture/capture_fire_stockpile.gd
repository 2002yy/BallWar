extends SceneTree

# F2-C0 controlled window capture: stockpile ring (partial / ready) and a
# hundreds-shot Fire Flood rendered by the real windowed client.
#
# Runs the real Main.tscn in a window (NOT --headless; a headless run has no
# rendered viewport). Test-only funding: inventory is injected into the shared
# pool so the ring and the flood can be observed without waiting minutes for
# natural accumulation. No production save is touched.
#
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --script res://tools/capture/capture_fire_stockpile.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
const SEED: int = 1798343750367

var _main = null
var _out_dir: String = ""


func _initialize() -> void:
	call_deferred("_run")


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _shot(name: String) -> void:
	for i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	var path: String = "%s/%s.png" % [_out_dir, name]
	var err: int = image.save_png(path)
	print("[FireCapture] %s -> %s" % [name, "ok" if err == OK else "err %d" % err])


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://fire_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "FireCaptureProbe"
	get_root().add_child(_main)
	for i in range(10):
		await process_frame
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	if not _main.start_formal_match(_config()):
		print("[FireCapture] ERROR: formal match failed to start")
		quit(4)
		return
	for i in range(8):
		await process_frame
	var fs = _main.runtime.fire_system
	if fs == null:
		print("[FireCapture] ERROR: no fire system")
		quit(5)
		return
	var actor: int = int(_main.runtime.ai_state.controller_kind[0])
	# Faction 0 is the blue turret at the top-left; it is behind the panel in the
	# command layout, so use faction 3 (yellow, bottom-right) which is visible.
	var visible_faction: int = 3
	var visible_actor: int = int(_main.runtime.ai_state.controller_kind[visible_faction])
	print("[FireCapture] stockpile target set: %s" % str(_main.set_fire_reserve_target(visible_faction, visible_actor, 512)))
	# Partial: 160 / 512 = 31%.
	fs.add(visible_faction, 160)
	for i in range(4):
		await physics_frame
	await _shot("ring_partial_160_of_512")
	# Ready: fill exactly to 512.
	var held: int = int(fs.inventory[visible_faction])
	if held < 512:
		fs.add(visible_faction, 512 - held)
	for i in range(6):
		await physics_frame
	await _shot("ring_ready_512")
	# Hundreds-shot flood: top the pool to its cap, then cast (30% capped at 512).
	fs.add(visible_faction, fs.inventory_cap())
	var cast: Dictionary = _main._request_fire_flood(visible_faction, visible_actor)
	print("[FireCapture] flood cast: %s" % str(cast))
	for i in range(24):
		await physics_frame
	await _shot("flood_wave_early")
	for i in range(110):
		await physics_frame
	await _shot("flood_wave_mid")
	for i in range(160):
		await physics_frame
	await _shot("flood_wave_late")
	print("[FireCapture] emitted=%d casts=%d" % [int(fs.flood_emitted_total[visible_faction]), int(fs.flood_casts[visible_faction])])
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	await create_timer(0.12).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	quit(0)
