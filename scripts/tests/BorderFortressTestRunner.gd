extends SceneTree

# G5-C4: formal border fortress map. B1 permanent walls are a separate spatial
# layer; construction and lucky blast remain territory transactions.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[BorderFortressTest] C4 permanent walls, build clearance, save")
	await _start(t)
	await _test_initial_walls(t)
	await _test_build_and_wall_conflict(t)
	await _test_blast_keeps_walls(t)
	await _test_save_restore(t)
	await _dispose_async()
	t.report("BorderFortressTest")
	quit(0 if t.failures.is_empty() else 1)


func _start(t: TestAssert) -> void:
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "BorderFortress"
	_main.selected_grid_size = 20
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, 20,
		"elimination", 15, 0, 2, 5, true,
		MapRules.BORDER_FORTRESS, 1, MapRules.TERRITORY_CLASSIC
	)
	t.that(_main.start_formal_match(config), "C4 formal border fortress match starts")
	await create_timer(0.3).timeout


func _test_initial_walls(t: TestAssert) -> void:
	t.eq(_main.runtime.map_id, MapRules.BORDER_FORTRESS, "C4 runtime map id")
	t.eq(_main.runtime.map_fortress_layout, "B1", "C4 fortress layout is B1")
	t.that(_main.runtime.battlefield.fortress != null, "C4 fortress terrain is attached")
	t.that(_main.runtime.fortress_lab, "C4 fortress lab flag")
	t.eq(_main.runtime.combat_turrets.size(), 4, "C4 starts with four primaries")
	var terrain = _main.runtime.battlefield.fortress
	t.gt(terrain.wall_count(), 0, "C4 B1 has walls")
	for wall_id in terrain.active_wall_ids():
		t.that(not terrain.is_wall_breakable(wall_id), "C4 wall %d is permanent" % wall_id)
	t.eq(_main.runtime.development.construction.max_auxiliary_id, 8, "C4 auxiliary capacity stays eight")


func _test_build_and_wall_conflict(t: TestAssert) -> void:
	var development = _main.runtime.development
	var state: Dictionary = development.export_state()
	var materials: Array = state.get("material_balances", [0, 0, 0, 0])
	materials[0] = 50
	state["material_balances"] = materials
	var modes: Array = state.get("modes", [0, 0, 0, 0])
	modes[0] = int(DevelopmentState.Mode.CONSTRUCTION)
	state["modes"] = modes
	t.that(development.import_state(state), "C4 build fixture imports materials")
	_main._apply_development_derived(0)
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(_main._try_build_auxiliary(0, cell, int(FactionAIState.Controller.HUMAN)), "C4 auxiliary build succeeds away from walls")
	var aux = _main.runtime.combat_turrets.get(5)
	t.that(aux != null and is_instance_valid(aux), "C4 auxiliary uses id 5")
	t.that(not bool(aux.facility), "C4 auxiliary is not a facility")
	t.eq(_main.runtime.combat_turrets.size(), 5, "C4 build adds one entity")

	var terrain = _main.runtime.battlefield.fortress
	var blocked: Array = terrain.blocked_cells()
	t.that(not blocked.is_empty(), "C4 B1 exposes blocked wall cells")
	var wall_cell: Vector2i = blocked[0]
	_main.runtime.battlefield.owners[wall_cell.x][wall_cell.y] = 0
	_main.runtime.battlefield.rebuild_owner_counts()
	var issue: String = _main._construction_site_issue(0, wall_cell)
	t.that(not issue.is_empty(), "C4 wall cell is not a legal build site")
	t.that(not _main._try_build_auxiliary(0, wall_cell, int(FactionAIState.Controller.HUMAN)), "C4 building into a wall is rejected")


func _test_blast_keeps_walls(t: TestAssert) -> void:
	var terrain = _main.runtime.battlefield.fortress
	var blocked: Array = terrain.blocked_cells()
	var wall_cell: Vector2i = blocked[0]
	var wall_id: int = terrain.active_wall_ids()[0]
	var hp_before: int = int(terrain.wall_hp(wall_id))
	var active_before: bool = bool(terrain.is_wall_active(wall_id))
	_main.runtime.battlefield.owners[wall_cell.x][wall_cell.y] = 1
	_main.runtime.battlefield.rebuild_owner_counts()
	var changed: int = _main._apply_lucky_blast(wall_cell, 0, 0)
	t.eq(changed, 1, "C4 lucky blast changes one territory cell")
	t.eq(_main.runtime.battlefield.owner_at(wall_cell), 0, "C4 lucky blast changes territory only")
	t.eq(int(terrain.wall_hp(wall_id)), hp_before, "C4 lucky blast does not damage the wall")
	t.eq(bool(terrain.is_wall_active(wall_id)), active_before, "C4 lucky blast does not remove the wall")


func _test_save_restore(t: TestAssert) -> void:
	_main.match_tick = 30
	_main.game_elapsed_time = 0.5
	_main.runtime.telemetry.tick = 30
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "C4 fortress save succeeds: %s" % str(saved.get("error_message", "")))
	var payload: Dictionary = _read_payload()
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "C4 fortress save validates: %s" % str(clean.get("_invalid_reason", "")))
	t.eq(str(payload.get("map_id", "")), MapRules.BORDER_FORTRESS, "C4 save carries the fortress map")
	t.that(payload.has("fortress"), "C4 save carries the fortress block")
	var wall_hp_before: Array = (payload.get("fortress", {}) as Dictionary).get("wall_health", [])
	_main._continue_saved_game()
	await create_timer(0.8).timeout
	t.that(_main.runtime != null and _main.runtime.battlefield != null, "C4 fortress cold restore creates the battlefield")
	t.that(_main.runtime.battlefield.fortress != null, "C4 restore reattaches the fortress")
	t.eq(_main.runtime.combat_turrets.size(), 5, "C4 restore keeps the auxiliary")
	t.that(_main.runtime.combat_turrets.has(5), "C4 restore keeps auxiliary id 5")
	t.eq(_main.runtime.battlefield.fortress.export_wall_health(), wall_hp_before, "C4 restore keeps wall health")


func _read_payload() -> Dictionary:
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	return read_result.get("data", {}) if read_result is Dictionary else {}


func _dispose_async() -> void:
	if _main != null and is_instance_valid(_main):
		var audio = _main.get("audio_manager")
		if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
			audio.stop_all()
		await create_timer(0.1).timeout
		if _main.get_parent() != null:
			_main.get_parent().remove_child(_main)
		_main.free()
		_main = null
