extends SceneTree

# D2 controlled window acceptance: real windowed formal command match.
# Presses the formal panel gravity button, moves the placement preview over
# the board, left-clicks to activate, shows the active lens feedback, and
# verifies cost/no-fire/no-bullet-creation and natural expiry/cooldown.
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --script res://tools/capture/capture_local_gravity.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
const SEED: int = 1798343750367

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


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


func _shot(name: String) -> void:
	for i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	var path: String = "%s/%s.png" % [_out_dir, name]
	var err: int = image.save_png(path)
	print("[D2Capture] %s -> %s" % [name, "ok" if err == OK else "err %d" % err])
	if err != OK:
		_failures += 1


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[D2Capture] check ok: %s" % label)
	else:
		_failures += 1
		print("[D2Capture] check FAIL: %s" % label)


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://local_gravity_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "LocalGravityCaptureProbe"
	get_root().add_child(_main)
	for i in range(8):
		await process_frame
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	if not _main.start_formal_match(_config()):
		print("[D2Capture] ERROR: formal match failed")
		await _dispose_main()
		quit(4)
		return
	for i in range(6):
		await process_frame
	var runtime = _main.runtime
	var field = runtime.battlefield
	var pool = runtime.bullet_pool
	var state = runtime.local_gravity
	var economy = _main._active_reserve_economy()
	_check(state != null and field != null and pool != null and economy != null, "formal match owns D2 systems")
	if state == null or field == null or pool == null or economy == null:
		await _dispose_main()
		quit(5)
		return
	# Test-only reserve funding through the normal account entry.
	var add: int = 200 - int(economy.balance(0))
	if add > 0:
		economy.commit_divert(0, add)
	var panel = _main.find_child("FormalMatchPanel", true, false)
	_check(panel != null, "formal panel exists")
	if panel == null:
		await _dispose_main()
		quit(6)
		return
	panel._refresh()
	var gravity_buttons = panel.get("_gravity_buttons")
	_check(gravity_buttons is Array and (gravity_buttons as Array).size() == 4, "panel has gravity buttons")
	if not (gravity_buttons is Array) or (gravity_buttons as Array).size() != 4:
		await _dispose_main()
		quit(7)
		return
	var btn0 = gravity_buttons[0]
	_check(not bool(btn0.disabled), "human gravity button enabled with reserve")
	var active_before: int = int(pool.get_active_count())
	var inventory_before: int = int(runtime.fire_system.inventory[0])
	var reserve_before: int = int(economy.balance(0))
	btn0.emit_signal("pressed")
	_check(int(_main._local_gravity_target_faction) == 0, "gravity button enters placement targeting mode")
	# Choose a visible board point below the formal panel so the placement ring
	# and active lens feedback are clearly shown in the window screenshots.
	var map_size: float = float(field.grid_size * field.cell_size)
	var target_local := Vector2(map_size * 0.5, map_size * 0.68)
	var viewport_pos: Vector2 = field.get_global_transform_with_canvas() * target_local
	var motion := InputEventMouseMotion.new()
	motion.device = 0
	motion.position = viewport_pos
	_main._unhandled_input(motion)
	panel._refresh()
	await _shot("d2_target_preview")
	var click := InputEventMouseButton.new()
	click.device = 0
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = viewport_pos
	_main._unhandled_input(click)
	_check(state.has_active_field(0), "left click activates local gravity field")
	_check(int(_main._local_gravity_target_faction) == -1, "activation exits placement targeting mode")
	_check(int(pool.get_active_count()) == active_before, "activation creates no bullets")
	_check(int(runtime.fire_system.inventory[0]) == inventory_before, "activation creates no fire")
	_check(int(economy.balance(0)) == reserve_before - GameConfig.LOCAL_GRAVITY_RESERVE_COST, "activation spends configured reserve cost")
	var active_field = state.field_for_faction(0)
	_check(active_field != null and active_field.center.distance_to(target_local) < 1.0, "field center matches clicked board position")
	if active_field != null:
		print("[D2Capture] field center=%s radius=%.1f start=%d end=%d cooldown=%d" % [
			str(active_field.center), float(active_field.outer_radius),
			int(active_field.start_tick), int(active_field.end_tick), int(state.cooldown_until[0]),
		])
	# Let the simulation run a short while so shells/trails/panel update under
	# the active field; screenshot the real feedback (ring, streamlines, core).
	for i in range(35):
		await physics_frame
	panel._refresh()
	await _shot("d2_active_field")
	# Board-only view of the same active field (ring + streamlines + core).
	var panel_was_visible: bool = panel.visible
	panel.visible = false
	await _shot("d2_active_field_board")
	panel.visible = panel_was_visible
	for i in range(2):
		await process_frame
	# Wait for the natural inclusive lifetime expiry (<= ~5 s) and screenshot
	# the cleared field + cooldown state.
	var guard: int = 0
	while state.has_active_field(0) and guard < 420:
		guard += 1
		await physics_frame
	_check(not state.has_active_field(0), "field expires naturally after configured lifetime")
	_check(_main.get_local_gravity_activation_block(0) == "cooldown", "expiry leaves configured cooldown active")
	panel._refresh()
	await _shot("d2_field_expired")
	print("[D2Capture] guard=%d cooldown_remaining=%d failures=%d" % [
		guard, int(state.cooldown_remaining(0, _main.match_tick)), _failures,
	])
	await _dispose_main()
	quit(0 if _failures == 0 else 1)
