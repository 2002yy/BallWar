extends SceneTree

# G4-A visuals: neutral, claimed, destroyed and low-effects states.
#
# The tree is paused for the shots so no stray volley changes the state between
# capture and screenshot. The claim uses the real Main transaction (banner,
# anchor cell, ownership), not a direct faction write.

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const ArtStyle = preload("res://scripts/render/ArtStyle.gd")

var _main = null
var _out_dir: String = ""
var _shot_count: int = 0
var _exit_code: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://g4_capture"))
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "G4FacilityProbe"
	get_root().add_child(_main)
	for i in range(8):
		await process_frame
	_main.selected_grid_size = 40
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5
	_main.match_seed = 20001

	if not _main.start_facility_lab(40, "lr"):
		print("[G4Capture] ERROR: facility lab failed")
		quit(4)
		return
	paused = true
	for i in range(3):
		await process_frame

	var facilities: Array = []
	for entity_id in _main.runtime.combat_turrets:
		var turret = _main.runtime.combat_turrets[entity_id]
		if turret != null and turret.facility:
			facilities.append(turret)
	facilities.sort_custom(func(a, b): return int(_main.runtime.turret_roster.id_of(a)) < int(_main.runtime.turret_roster.id_of(b)))
	await _shot("01_neutral")

	ArtStyle.set_low_effect(true)
	for turret in facilities:
		turret.queue_redraw()
	await _shot("02_neutral_low")
	ArtStyle.set_low_effect(false)
	for turret in facilities:
		turret.queue_redraw()

	_main._on_neutral_claim_requested(facilities[0], GameConfig.Faction.BLUE)
	for i in range(3):
		await process_frame
	await _shot("03_claimed_blue")

	facilities[0].take_damage(int(facilities[0].health))
	for i in range(30):
		await process_frame
	await _shot("04_destroyed")

	print("[G4Capture] done exit=%d shots=%d" % [_exit_code, _shot_count])
	quit(_exit_code)


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var texture: ViewportTexture = get_root().get_texture()
	if texture == null:
		_exit_code = 3
		return
	var image: Image = texture.get_image()
	if image == null:
		_exit_code = 3
		return
	_shot_count += 1
	var path: String = "%s/%02d_%s.png" % [_out_dir, _shot_count, label]
	image.save_png(path)
	print("[G4Capture] shot %s" % path)


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback
