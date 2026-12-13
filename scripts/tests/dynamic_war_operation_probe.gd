extends SceneTree

# G5-E4-A command-mode real-window operation smoke. One dynamic war played as
# the human faction: paid add-ball, legal auxiliary build, central collapse,
# a post-collapse purchase, and save/continue. It is a probe, not a runner.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
const HUMAN: int = 1
const SEED: int = 20002
const PREVIEW_TICK: int = 21000
const APPLY_TICK: int = 21600
const BUY_TICK: int = 900
const BUILD_TICK: int = 1200
const POST_TICK: int = APPLY_TICK + 120
const END_TICK: int = APPLY_TICK + 900

var _main = null
var _failures: int = 0
var _shot_dir: String = ""
var _aux_id: int = 0
var _health_before: Array = []
var _health_delta: Dictionary = {}
var _report: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if condition:
		print("[G5E4Op] OK %s" % message)
	else:
		_failures += 1
		printerr("[G5E4Op] FAIL %s" % message)


func _run() -> void:
	_shot_dir = OS.get_environment("G5E4_OP_SHOT_DIR").strip_edges()
	if _shot_dir != "":
		DirAccess.make_dir_recursive_absolute(_shot_dir)
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "G5E4OperationProbe"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "缁忓吀"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 15
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame

	var config := FormalMatchConfigScript.make(
		"command", HUMAN, [2, 1, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, HUMAN, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_NEUTRAL_EXPERIMENT,
		FormalMatchConfigScript.RULE_DYNAMIC,
		FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE,
		FormalMatchConfigScript.EVENT_VERSION_CENTRAL,
		FormalMatchConfigScript.CENTRAL_PREVIEW_TICK,
		FormalMatchConfigScript.CENTRAL_APPLY_TICK,
		0
	)
	_check(_main.start_formal_match(config), "command dynamic war starts")
	_check(_main.runtime.central_collapse != null, "command dynamic war arms the event")
	if _main.runtime.central_collapse != null:
		_check(int(_main.runtime.central_collapse.width()) == 6, "40x40 collapse is six cells wide")
		_check(int(_main.runtime.central_collapse.preview_tick()) == PREVIEW_TICK, "preview tick is 350 s")
		_check(int(_main.runtime.central_collapse.apply_tick()) == APPLY_TICK, "apply tick is 360 s")
	_check(int(_main.runtime.human_faction) == HUMAN, "human faction is the command faction")

	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)

	var bought_once: bool = false
	var built_once: bool = false
	var bought_after: bool = false
	var collapsed: bool = false
	var restored: bool = false
	var guard: int = 0
	while int(_main.match_tick) < END_TICK and not _main.is_game_over and guard < 90000:
		guard += 1
		await physics_frame
		var tick: int = int(_main.match_tick)
		if not bought_once and tick >= BUY_TICK:
			bought_once = true
			_check(_fund_development(), "reserve and material fixture imports")
			_check(_main.set_development_mode(HUMAN, int(DevelopmentState.Mode.RESERVE),
				int(FactionAIState.Controller.HUMAN)), "human enters the reserve direction")
			var chamber = _main.runtime.chambers.get(HUMAN)
			var balls_before: int = chamber.balls.size() if chamber != null else -1
			var reserve_before: int = _main.runtime.development.reserve_balance(HUMAN)
			var bought: bool = _main._buy_add_ball(HUMAN, int(FactionAIState.Controller.HUMAN))
			_check(bought, "paid add-ball succeeds before the event")
			if chamber != null:
				_check(chamber.balls.size() == balls_before + 1, "control ball count grows")
			_check(_main.runtime.development.reserve_balance(HUMAN) < reserve_before, "reserve is charged")
			await _shot("e4_op_purchase")
		if not built_once and tick >= BUILD_TICK:
			built_once = true
			_check(_main.set_development_mode(HUMAN, int(DevelopmentState.Mode.CONSTRUCTION),
				int(FactionAIState.Controller.HUMAN)), "human enters the construction direction")
			var cell: Vector2i = _main._find_default_construction_cell(HUMAN)
			_check(cell.x >= 0, "a legal build cell is found")
			var materials_before: int = _main.runtime.development.material_balance(HUMAN)
			var built: bool = _main._try_build_auxiliary(HUMAN, cell, int(FactionAIState.Controller.HUMAN))
			_check(built, "auxiliary build succeeds before the event")
			_aux_id = int(_main.runtime.development.auxiliary_id(HUMAN))
			_check(_aux_id > 0, "development account records the auxiliary id")
			_check(_main.runtime.combat_turrets.has(_aux_id), "auxiliary entity exists")
			_check(_main.runtime.development.material_balance(HUMAN) < materials_before, "materials are charged")
			await _shot("e4_op_build")
		if not collapsed and tick == APPLY_TICK - 30:
			_health_before = _turret_health()
		if not collapsed and tick >= APPLY_TICK + 30:
			collapsed = true
			var field = _main.runtime.central_collapse
			_check(field != null and bool(field.is_triggered()), "the collapse applied")
			if field != null:
				_check(int(field.changed_cells()) == 444, "the collapse changed 444 cells")
				_check(int(field.applied_tick()) == APPLY_TICK, "the collapse applied at 360 s")
			_check(_cross_is_neutral(), "the central cross is neutral")
			var health_after: Array = _turret_health()
			var ids_before: Array = _entity_ids(_health_before)
			var ids_after: Array = _entity_ids(health_after)
			_check(ids_before == ids_after, "the collapse removes or adds no turret")
			_health_delta = _health_deltas(_health_before, health_after)
			_hide_formal_panel()
			await _shot("e4_op_collapse")
		if collapsed and not bought_after and tick >= POST_TICK:
			bought_after = true
			var chamber_probe = _main.runtime.chambers.get(HUMAN)
			var chamber_down: bool = chamber_probe == null or bool(chamber_probe.is_damaged)
			var switched: bool = _main.set_development_mode(HUMAN, int(DevelopmentState.Mode.RESERVE),
				int(FactionAIState.Controller.HUMAN))
			_check(switched, "human returns to the reserve direction after the collapse (chamber_down=%s)" % str(chamber_down))
			var chamber = _main.runtime.chambers.get(HUMAN)
			var balls_before: int = chamber.balls.size() if chamber != null else -1
			var bought: bool = _main._buy_add_ball(HUMAN, int(FactionAIState.Controller.HUMAN))
			_check(bought, "paid add-ball succeeds after the collapse")
			if chamber != null:
				_check(chamber.balls.size() == balls_before + 1, "control ball count grows after the collapse")
			await _shot("e4_op_after")
			restored = await _save_and_continue()
	_report = {
		"bought_once": bought_once,
		"built_once": built_once,
		"aux_id": _aux_id,
		"collapsed": collapsed,
		"bought_after": bought_after,
		"restored": restored,
		"health_before": _health_before,
		"health_after_delta": _health_delta,
		"end_tick": int(_main.match_tick),
		"end_reason": "elimination" if _main.is_game_over else "timeout",
	}
	var file: FileAccess = FileAccess.open("user://dynamic_war_operation.json", FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(_report, "", true, true))
		file.close()
	print("[G5E4Op] END failures=%d %s" % [_failures, JSON.stringify(_report)])
	quit(0 if _failures == 0 else 1)


func _fund_development() -> bool:
	var development = _main.runtime.development
	if development == null:
		return false
	var state: Dictionary = development.export_state()
	var reserves: Array = state.get("reserve_balances", [0, 0, 0, 0])
	var materials: Array = state.get("material_balances", [0, 0, 0, 0])
	var modes: Array = state.get("modes", [0, 0, 0, 0])
	reserves[HUMAN] = maxi(int(reserves[HUMAN]), 400)
	materials[HUMAN] = maxi(int(materials[HUMAN]), 80)
	modes[HUMAN] = int(DevelopmentState.Mode.RESERVE)
	state["reserve_balances"] = reserves
	state["material_balances"] = materials
	state["modes"] = modes
	if not development.import_state(state):
		return false
	_main._apply_development_derived(HUMAN)
	return true


func _turret_health() -> Array:
	var health: Array = []
	for entity_id in _main.runtime.combat_turrets.keys():
		var turret = _main.runtime.combat_turrets[entity_id]
		if turret != null and is_instance_valid(turret):
			health.append([int(entity_id), int(turret.health)])
	health.sort()
	return health


func _entity_ids(health: Array) -> Array:
	var ids: Array = []
	for entry in health:
		ids.append(entry[0])
	return ids


func _health_deltas(before: Array, after: Array) -> Dictionary:
	var old: Dictionary = {}
	for entry in before:
		old[int(entry[0])] = int(entry[1])
	var delta: Dictionary = {}
	for entry in after:
		delta[int(entry[0])] = int(entry[1]) - int(old.get(int(entry[0]), 0))
	return delta


func _cross_is_neutral() -> bool:
	var field = _main.runtime.battlefield
	if field == null:
		return false
	var mid: int = int(field.grid_size) / 2
	# Width 6 on 40: columns/rows 17..22, i.e. offsets -3..+2 from mid.
	for offset in range(-3, 3):
		if int(field.owner_at(Vector2i(mid + offset, mid))) != 4:
			return false
		if int(field.owner_at(Vector2i(mid, mid + offset))) != 4:
			return false
	return true


func _save_and_continue() -> bool:
	var saved: Dictionary = _main._save_game_progress()
	_check(bool(saved.get("ok", false)), "post-collapse save succeeds: %s" % str(saved.get("error_message", "")))
	if not bool(saved.get("ok", false)):
		return false
	_main._continue_saved_game()
	var wait: int = 0
	while wait < 1200:
		wait += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	_check(_main.runtime != null, "continue rebuilds the runtime")
	if _main.runtime == null:
		return false
	var field = _main.runtime.central_collapse
	_check(field != null and bool(field.is_triggered()), "continue keeps the applied collapse")
	if field != null:
		_check(int(field.applied_tick()) == APPLY_TICK, "continue keeps the applied tick")
		_check(int(field.changed_cells()) == 444, "continue keeps 444 changed cells")
	_check(str(_main.runtime.formal_config.get("rule_preset", "")) == FormalMatchConfigScript.RULE_DYNAMIC,
		"continue keeps the dynamic rule identity")
	_check(int(_main.runtime.human_faction) == HUMAN, "continue keeps the human faction")
	_check(int(_main.runtime.development.auxiliary_id(HUMAN)) == _aux_id, "continue keeps the auxiliary id")
	_check(_main.runtime.combat_turrets.has(_aux_id), "continue keeps the auxiliary entity")
	await create_timer(0.2).timeout
	await _shot("e4_op_restore")
	return true


func _hide_formal_panel() -> void:
	if _main == null or _main.game_layer == null:
		return
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	if panel != null:
		panel.visible = false


func _shot(name: String) -> void:
	if _shot_dir == "" or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image == null:
		return
	var path: String = _shot_dir.path_join("%s.png" % name)
	var error: Error = image.save_png(path)
	print("[G5E4Op] shot %s -> %s rc=%d" % [name, path, int(error)])
