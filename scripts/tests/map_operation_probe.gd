extends SceneTree

# G5-C5 real-window operation smoke for the three formal maps: paid add-ball,
# legal auxiliary build, fortress wall conflict, save/continue identity.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
var _main = null
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if condition:
		print("[C5Op] OK %s" % message)
	else:
		_failures += 1
		printerr("[C5Op] FAIL %s" % message)


func _run() -> void:
	var shot_dir: String = OS.get_environment("C5_SHOT_DIR").strip_edges()
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "C5OperationProbe"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	for map_id in MapRules.formal_map_ids():
		await _run_map(map_id, shot_dir)
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	print("[C5Op] failures=%d" % _failures)
	quit(0 if _failures == 0 else 1)


func _run_map(map_id: String, shot_dir: String) -> void:
	var fc: int = MapRules.faction_count(map_id)
	var ctrls: Array = []
	var personas: Array = []
	for fi in range(fc):
		ctrls.append(1 if fi == 0 else 2)
		personas.append(fi % 4)
	var map_grid: int = MapRules.default_grid_size(map_id)
	var config := FormalMatchConfigScript.make(
		"command", 0, ctrls, personas, 20001, map_grid,
		"elimination", 15, 0, 2, 5, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC
	)
	_check(_main.start_formal_match(config), "%s starts" % map_id)
	await create_timer(0.5).timeout
	_check(_main.runtime.map_id == map_id, "%s identity" % map_id)
	var development = _main.runtime.development
	var state: Dictionary = development.export_state()
	var reserves: Array = state.get("reserve_balances", [0, 0, 0, 0])
	var materials: Array = state.get("material_balances", [0, 0, 0, 0])
	var modes: Array = state.get("modes", [0, 0, 0, 0])
	reserves[0] = 200
	materials[0] = 50
	modes[0] = int(DevelopmentState.Mode.RESERVE)
	state["reserve_balances"] = reserves
	state["material_balances"] = materials
	state["modes"] = modes
	_check(development.import_state(state), "%s fixture imports" % map_id)
	_main._apply_development_derived(0)

	var chamber = _main.runtime.chambers[0]
	var balls_before: int = chamber.balls.size()
	var reserve_before: int = development.reserve_balance(0)
	var bought: bool = _main._buy_add_ball(0, int(FactionAIState.Controller.HUMAN))
	_check(bought, "%s paid add-ball succeeds" % map_id)
	_check(chamber.balls.size() == balls_before + 1, "%s control ball count grows" % map_id)
	_check(development.reserve_balance(0) < reserve_before, "%s reserve is charged" % map_id)

	if map_id == MapRules.BORDER_FORTRESS:
		var terrain = _main.runtime.battlefield.fortress
		var wall_cell: Vector2i = terrain.blocked_cells()[0]
		_main.runtime.battlefield.owners[wall_cell.x][wall_cell.y] = 0
		_main.runtime.battlefield.rebuild_owner_counts()
		_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN))
		var wall_issue: String = _main._construction_site_issue(0, wall_cell)
		_check(not wall_issue.is_empty(), "%s wall cell is rejected: %s" % [map_id, wall_issue])
	else:
		_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN))
	var materials_before: int = development.material_balance(0)
	var cell: Vector2i = _main._find_default_construction_cell(0)
	_check(cell.x >= 0, "%s finds a legal build cell" % map_id)
	var built: bool = _main._try_build_auxiliary(0, cell, int(FactionAIState.Controller.HUMAN))
	_check(built, "%s auxiliary build succeeds" % map_id)
	var aux_id: int = development.auxiliary_id(0)
	_check(aux_id > 0, "%s development account records an auxiliary id" % map_id)
	var aux = _main.runtime.combat_turrets.get(aux_id)
	_check(aux != null and is_instance_valid(aux), "%s auxiliary entity exists" % map_id)
	_check(development.material_balance(0) < materials_before, "%s materials are charged" % map_id)
	if aux != null:
		_check((aux.all_turrets as Dictionary).size() == _main.runtime.combat_turrets.size(),
			"%s auxiliary shares the full fire table" % map_id)
	if map_id == MapRules.BORDER_FACILITY:
		_check(_main.runtime.combat_turrets.has(5) and _main.runtime.combat_turrets.has(6),
			"%s facilities coexist with the auxiliary" % map_id)

	_main.match_tick = maxi(int(_main.match_tick), 60)
	_main.game_elapsed_time = maxf(float(_main.game_elapsed_time), 1.0)
	_main.runtime.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	_check(bool(saved.get("ok", false)), "%s save succeeds: %s" % [map_id, str(saved.get("error_message", ""))])
	_main._continue_saved_game()
	await create_timer(0.9).timeout
	_check(_main.runtime.map_id == map_id, "%s continue keeps the map" % map_id)
	_check(_main.runtime.development.auxiliary_id(0) == aux_id, "%s continue keeps the auxiliary id" % map_id)
	_check(_main.runtime.combat_turrets.has(aux_id), "%s continue keeps the auxiliary entity" % map_id)
	if shot_dir != "":
		await RenderingServer.frame_post_draw
		var image: Image = get_root().get_texture().get_image()
		if image != null:
			image.save_png(shot_dir.path_join("op_%s.png" % map_id))
	_main._close_formal_setup()
	await process_frame
