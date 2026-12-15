extends SceneTree

# F2-C1 controlled window capture: turret upgrade flash and persistent level
# look (Lv.1 base -> Lv.2 -> Lv.3) rendered by the real windowed client.
#
# Test-only materials funding (normal claim path loop). No production save.
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --script res://tools/capture/capture_turret_upgrade.gd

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
	print("[UpgradeCapture] %s -> %s" % [name, "ok" if err == OK else "err %d" % err])


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://upgrade_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "UpgradeCaptureProbe"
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
		print("[UpgradeCapture] ERROR: formal match failed to start")
		quit(4)
		return
	for i in range(8):
		await process_frame
	var runtime = _main.runtime
	var development = runtime.development
	if development == null or runtime.turret_roster == null:
		print("[UpgradeCapture] ERROR: no development economy")
		quit(5)
		return
	var faction: int = 3
	var actor: int = int(runtime.ai_state.controller_kind[faction])
	var construction = development.construction
	var primary = runtime.turrets.get(faction)
	var entity_id: int = int(runtime.turret_roster.id_of(primary))
	await _shot("upgrade_lv1_base")
	# Fund synchronously right before each upgrade: between screenshots the AI
	# may legitimately spend materials on the auxiliary build.
	var guard: int = 0
	while int(construction.balance(faction)) < 90 and guard < 50:
		guard += 1
		if int(construction.claim_multiplier_materials(faction)) <= 0:
			break
	var r1: Dictionary = _main.upgrade_turret(entity_id, faction, actor)
	print("[UpgradeCapture] lv1->lv2: %s" % str(r1))
	for i in range(10):
		await physics_frame
	await _shot("upgrade_lv2_flash")
	for i in range(70):
		await physics_frame
	await _shot("upgrade_lv2_persistent")
	guard = 0
	while int(construction.balance(faction)) < 60 and guard < 50:
		guard += 1
		if int(construction.claim_multiplier_materials(faction)) <= 0:
			break
	var r2: Dictionary = _main.upgrade_turret(entity_id, faction, actor)
	print("[UpgradeCapture] lv2->lv3: %s" % str(r2))
	for i in range(10):
		await physics_frame
	await _shot("upgrade_lv3_flash")
	for i in range(70):
		await physics_frame
	await _shot("upgrade_lv3_persistent")
	print("[UpgradeCapture] level=%d materials=%d" % [_main.get_turret_upgrade_level(entity_id), int(development.material_balance(faction))])
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	await create_timer(0.12).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	quit(0)
