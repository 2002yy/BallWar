extends SceneTree

# G5-E4-C formal dynamic war: one event per match, drawn from a fixed versioned
# pool before the config is assembled, kept secret until its preview.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const GRID: int = 40
const SLOT: int = 5
# Seeds verified against the frozen pool order; one per event.
const SEED_INDUSTRIALIZATION: int = 5
const SEED_CENTRAL: int = 1
const SEED_GRAVITY: int = 3

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[DynamicEventPool] pool, draw, resolve, start, save/restore")
	_test_pool_shape(t)
	_test_draw(t)
	_test_resolve(t)
	_test_resolve_scope(t)
	_test_validate_rejects(t)
	await _test_start_each(t)
	_test_banners(t)
	await _test_negative_seed(t)
	_test_stream_isolation(t)
	await _test_panel_entry(t)
	await _test_lab_entry(t)
	await _test_restart(t)
	await _test_save_restore(t)
	await _test_random_isolation(t)
	await _test_standard_has_no_event(t)
	await _test_early_end(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("DynamicEventPool")
	quit(0 if t.failures.is_empty() else 1)


func _dynamic_config(seed_value: int, play_mode: String = "spectate") -> Dictionary:
	# Unresolved on purpose: the panel hands over exactly this shape.
	return FormalMatchConfigScript.make(
		play_mode, -1, [2, 2, 2, 2], [0, 1, 2, 3], seed_value, GRID,
		"elimination", 15, 0, 2, SLOT, false,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_DYNAMIC
	)


func _standard_config(seed_value: int) -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], seed_value, GRID,
		"elimination", 15, 0, 2, SLOT, false,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD
	)


func _test_pool_shape(t: TestAssert) -> void:
	t.eq(FormalMatchConfigScript.EVENT_POOL.size(), 3, "E4C the pool holds three events")
	t.eq(FormalMatchConfigScript.EVENT_POOL[0], FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
		"E4C pool order is frozen: industrialization first")
	t.eq(FormalMatchConfigScript.EVENT_POOL[1], FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE,
		"E4C pool order is frozen: central collapse second")
	t.eq(FormalMatchConfigScript.EVENT_POOL[2], FormalMatchConfigScript.EVENT_GRAVITY_LENS,
		"E4C pool order is frozen: gravity lens third")
	t.eq(FormalMatchConfigScript.EVENT_POOL_VERSION, 1, "E4C the pool version is 1")
	t.eq(FormalMatchConfigScript.EVENT_POOL_SALT, "ballwar.global_event.v1",
		"E4C the derivation salt is versioned")


func _test_draw(t: TestAssert) -> void:
	t.eq(FormalMatchConfigScript.draw_dynamic_event(SEED_INDUSTRIALIZATION),
		FormalMatchConfigScript.EVENT_INDUSTRIALIZATION, "E4C seed 5 draws industrialization")
	t.eq(FormalMatchConfigScript.draw_dynamic_event(SEED_CENTRAL),
		FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE, "E4C seed 1 draws central collapse")
	t.eq(FormalMatchConfigScript.draw_dynamic_event(SEED_GRAVITY),
		FormalMatchConfigScript.EVENT_GRAVITY_LENS, "E4C seed 3 draws the gravity lens")
	for repeat in range(3):
		t.eq(FormalMatchConfigScript.draw_dynamic_event(SEED_GRAVITY),
			FormalMatchConfigScript.EVENT_GRAVITY_LENS,
			"E4C the same seed draws the same event on repeat %d" % repeat)
	var counts: Dictionary = {}
	for seed_value in range(0, 3000):
		var event_id: String = FormalMatchConfigScript.draw_dynamic_event(seed_value)
		counts[event_id] = int(counts.get(event_id, 0)) + 1
	for event_id in FormalMatchConfigScript.EVENT_POOL:
		var count: int = int(counts.get(event_id, 0))
		t.that(count >= 900 and count <= 1100,
			"E4C %s is roughly one third of 3000 seeds (got %d)" % [event_id, count])


func _test_resolve(t: TestAssert) -> void:
	var cases: Array = [
		[SEED_INDUSTRIALIZATION, FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
			MapRules.TERRITORY_CLASSIC,
			FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK,
			FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK, 0],
		[SEED_CENTRAL, FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE,
			MapRules.TERRITORY_NEUTRAL_EXPERIMENT,
			FormalMatchConfigScript.CENTRAL_PREVIEW_TICK,
			FormalMatchConfigScript.CENTRAL_APPLY_TICK, 0],
		[SEED_GRAVITY, FormalMatchConfigScript.EVENT_GRAVITY_LENS,
			MapRules.TERRITORY_CLASSIC,
			FormalMatchConfigScript.GRAVITY_PREVIEW_TICK,
			FormalMatchConfigScript.GRAVITY_APPLY_TICK,
			FormalMatchConfigScript.GRAVITY_END_TICK],
	]
	for entry in cases:
		var seed_value: int = int(entry[0])
		var expected_event: String = str(entry[1])
		var resolved: Dictionary = FormalMatchConfigScript.resolve_dynamic(_dynamic_config(seed_value))
		t.eq(str(resolved.get("event_id", "")), expected_event,
			"E4C resolve fills the drawn identity for seed %d" % seed_value)
		t.eq(int(resolved.get("event_pool_version", 0)), 1,
			"E4C resolve stamps the pool version for seed %d" % seed_value)
		t.eq(str(resolved.get("territory_rule", "")), str(entry[2]),
			"E4C %s decides the territory rule" % expected_event)
		t.eq(int(resolved.get("event_preview_tick", -1)), int(entry[3]),
			"E4C %s keeps its preview tick" % expected_event)
		t.eq(int(resolved.get("event_apply_tick", -1)), int(entry[4]),
			"E4C %s keeps its apply tick" % expected_event)
		t.eq(int(resolved.get("event_end_tick", -1)), int(entry[5]),
			"E4C %s keeps its end tick" % expected_event)
		t.eq(int(resolved.get("seed", -1)), seed_value,
			"E4C resolve keeps the seed for %s" % expected_event)
		t.eq(int(resolved.get("grid_size", -1)), GRID,
			"E4C resolve keeps the grid for %s" % expected_event)
		t.that(bool(FormalMatchConfigScript.validate(resolved).get("ok", false)),
			"E4C the resolved %s config validates" % expected_event)
		var twice: Dictionary = FormalMatchConfigScript.resolve_dynamic(resolved)
		t.eq(str(twice.get("event_id", "")), expected_event,
			"E4C resolving twice keeps the event for %s" % expected_event)
		t.eq(int(twice.get("event_pool_version", 0)), 1,
			"E4C resolving twice keeps the pool version for %s" % expected_event)


func _test_resolve_scope(t: TestAssert) -> void:
	var standard: Dictionary = _standard_config(7)
	var resolved_standard: Dictionary = FormalMatchConfigScript.resolve_dynamic(standard)
	t.eq(str(resolved_standard.get("event_id", "x")), "",
		"E4C a standard war never gets an event from the pool")
	t.eq(int(resolved_standard.get("event_pool_version", -1)), 0,
		"E4C a standard war never carries a pool version")
	var explicit: Dictionary = _dynamic_config(SEED_CENTRAL)
	explicit["event_id"] = FormalMatchConfigScript.EVENT_GRAVITY_LENS
	explicit["event_version"] = FormalMatchConfigScript.EVENT_VERSION_GRAVITY
	explicit["event_end_tick"] = FormalMatchConfigScript.GRAVITY_END_TICK
	explicit["territory_rule"] = MapRules.TERRITORY_CLASSIC
	var resolved_explicit: Dictionary = FormalMatchConfigScript.resolve_dynamic(explicit)
	t.eq(str(resolved_explicit.get("event_id", "")), FormalMatchConfigScript.EVENT_GRAVITY_LENS,
		"E4C an explicit event is not overwritten by the pool")
	t.eq(int(resolved_explicit.get("event_pool_version", -1)), 0,
		"E4C an explicit event carries no pool version")
	t.that(bool(FormalMatchConfigScript.validate(resolved_explicit).get("ok", false)),
		"E4C an explicitly chosen lab event still validates")


func _test_validate_rejects(t: TestAssert) -> void:
	var unresolved: Dictionary = _dynamic_config(SEED_GRAVITY)
	t.that(not bool(FormalMatchConfigScript.validate(unresolved).get("ok", true)),
		"E4C an unresolved dynamic config is rejected before the draw")

	var bad_version: Dictionary = FormalMatchConfigScript.resolve_dynamic(_dynamic_config(SEED_GRAVITY))
	bad_version["event_pool_version"] = 2
	t.that(not bool(FormalMatchConfigScript.validate(bad_version).get("ok", true)),
		"E4C an unknown pool version is rejected")

	var tampered: Dictionary = FormalMatchConfigScript.resolve_dynamic(_dynamic_config(SEED_GRAVITY))
	tampered["event_id"] = FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE
	tampered["event_version"] = FormalMatchConfigScript.EVENT_VERSION_CENTRAL
	tampered["event_end_tick"] = 0
	tampered["territory_rule"] = MapRules.TERRITORY_NEUTRAL_EXPERIMENT
	t.that(not bool(FormalMatchConfigScript.validate(tampered).get("ok", true)),
		"E4C an event that its seed does not draw is rejected")

	var standard_pool: Dictionary = _standard_config(7)
	standard_pool["event_pool_version"] = 1
	t.that(not bool(FormalMatchConfigScript.validate(standard_pool).get("ok", true)),
		"E4C a standard war cannot carry a pool version")


func _test_banners(t: TestAssert) -> void:
	for seed_value in [SEED_INDUSTRIALIZATION, SEED_CENTRAL, SEED_GRAVITY]:
		var resolved: Dictionary = FormalMatchConfigScript.resolve_dynamic(_dynamic_config(seed_value))
		var subtitle: String = _main._formal_banner_subtitle(resolved) if _main != null else ""
		t.that(subtitle.contains("预告时揭晓"),
			"E4C the formal start banner does not reveal the drawn event")
		for name_part in ["全民工业化", "中央崩塌", "引力透镜"]:
			t.that(not subtitle.contains(name_part),
				"E4C the formal start banner hides %s" % name_part)
	# An explicitly chosen event (the controlled lab path) may be named up front.
	# A lab match that goes through the pool is still a secret draw.
	var explicit: Dictionary = _dynamic_config(SEED_GRAVITY, "lab")
	explicit["event_id"] = FormalMatchConfigScript.EVENT_GRAVITY_LENS
	explicit["event_version"] = FormalMatchConfigScript.EVENT_VERSION_GRAVITY
	explicit["event_end_tick"] = FormalMatchConfigScript.GRAVITY_END_TICK
	explicit["territory_rule"] = MapRules.TERRITORY_CLASSIC
	t.that(_main._formal_banner_subtitle(explicit).contains("引力透镜"),
		"E4C an explicitly chosen event is named on the start banner")
	var pooled_lab: Dictionary = FormalMatchConfigScript.resolve_dynamic(
		_dynamic_config(SEED_GRAVITY, "lab"))
	t.that(not _main._formal_banner_subtitle(pooled_lab).contains("引力透镜"),
		"E4C a lab match that draws from the pool stays secret")


func _test_start_each(t: TestAssert) -> void:
	await _start(SEED_INDUSTRIALIZATION)
	t.that(_main.runtime.formal_mode, "E4C the dynamic war starts in formal mode")
	t.eq(str(_main.runtime.formal_config.get("event_id", "")),
		FormalMatchConfigScript.EVENT_INDUSTRIALIZATION, "E4C seed 5 starts industrialization")
	t.that(_main.runtime.central_collapse == null, "E4C industrialization arms no collapse")
	t.that(_main.runtime.gravity_field == null, "E4C industrialization arms no gravity lens")
	if _main.runtime.phase_event != null:
		var state: Dictionary = _main.runtime.phase_event.export_state()
		t.eq(str(state.get("event_id", "")), FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
			"E4C the live phase event is industrialization")
		t.that(bool(state.get("enabled", false)), "E4C industrialization is enabled")
		t.that(not bool(state.get("announced", false)),
			"E4C industrialization is not announced at the start")
	t.eq(_main.runtime.territory_rule, MapRules.TERRITORY_CLASSIC,
		"E4C industrialization keeps the classic territory rule")

	await _start(SEED_CENTRAL)
	t.eq(str(_main.runtime.formal_config.get("event_id", "")),
		FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE, "E4C seed 1 starts central collapse")
	t.that(_main.runtime.central_collapse != null, "E4C the collapse is armed")
	t.that(_main.runtime.gravity_field == null, "E4C the collapse arms no gravity lens")
	t.eq(_main.runtime.territory_rule, MapRules.TERRITORY_NEUTRAL_EXPERIMENT,
		"E4C the collapse brings the neutral territory rule")
	if _main.runtime.central_collapse != null:
		t.that(not bool(_main.runtime.central_collapse.is_triggered()),
			"E4C the collapse is not triggered at the start")

	await _start(SEED_GRAVITY)
	t.eq(str(_main.runtime.formal_config.get("event_id", "")),
		FormalMatchConfigScript.EVENT_GRAVITY_LENS, "E4C seed 3 starts the gravity lens")
	t.that(_main.runtime.gravity_field != null, "E4C the lens is armed")
	t.that(_main.runtime.central_collapse == null, "E4C the lens arms no collapse")
	t.eq(_main.runtime.territory_rule, MapRules.TERRITORY_CLASSIC,
		"E4C the lens keeps the classic territory rule")
	if _main.runtime.gravity_field != null:
		t.that(not bool(_main.runtime.gravity_field.announced),
			"E4C the lens is not announced at the start")
		t.that(not bool(_main.runtime.gravity_field.active), "E4C the lens is not active at the start")


func _test_negative_seed(t: TestAssert) -> void:
	# A negative seed means "let the battle pick one". The pool must draw from the
	# same real seed the battle uses, or restart/save identity would disagree.
	await _start_with(_dynamic_config(-1))
	var resolved_seed: int = int(_main.runtime.formal_config.get("seed", -1))
	t.that(resolved_seed >= 0, "E4C a negative seed is replaced by a real one")
	t.eq(int(_main.runtime.match_random.root_seed), resolved_seed,
		"E4C the battle stream uses the same real seed")
	t.eq(str(_main.runtime.formal_config.get("event_id", "")),
		FormalMatchConfigScript.draw_dynamic_event(resolved_seed),
		"E4C the draw uses the same real seed as the battle")
	var before: String = str(_main.runtime.formal_config.get("event_id", ""))
	t.that(_main.restart_formal_match(), "E4C a match started from a negative seed restarts")
	t.eq(str(_main.runtime.formal_config.get("event_id", "")), before,
		"E4C the restart keeps the drawn event after a negative seed")


func _test_stream_isolation(t: TestAssert) -> void:
	# Direct proof: interleaving draws does not move the existing battle stream.
	var untouched := MatchRandom.new(SEED_INDUSTRIALIZATION)
	var interleaved := MatchRandom.new(SEED_INDUSTRIALIZATION)
	var equal: bool = true
	for index in range(8):
		var expected: int = untouched.get_stream(MatchRandom.Stream.EVENT).randi()
		FormalMatchConfigScript.draw_dynamic_event(SEED_INDUSTRIALIZATION + index)
		FormalMatchConfigScript.resolve_dynamic(_dynamic_config(SEED_INDUSTRIALIZATION + index))
		var actual: int = interleaved.get_stream(MatchRandom.Stream.EVENT).randi()
		if actual != expected:
			equal = false
	t.that(equal, "E4C the pool draw never consumes the battle random stream")


func _test_panel_entry(t: TestAssert) -> void:
	# Drive the real creation panel: both formal modes must reach a random dynamic
	# war, and the start banner must not name the drawn event.
	for mode_id in [0, 1]:
		_main._show_formal_setup()
		await process_frame
		var panel = _main._formal_setup_panel
		t.that(panel != null, "E4C the setup panel opens for mode %d" % mode_id)
		if panel == null:
			continue
		panel._mode_option.select(mode_id)
		panel._rule_option.select(1)
		panel._refresh_visibility()
		panel._refresh_rule_visibility()
		panel._grid_option.select(2)
		panel._slot_option.select(mode_id)
		panel._seed_edit.text = str(SEED_GRAVITY)
		panel._on_start()
		await process_frame
		await process_frame
		t.eq(int(_main.selected_save_slot), mode_id + 1,
			"E4C mode %d actually started a new match in its own slot" % mode_id)
		t.that(_main.runtime.formal_mode, "E4C mode %d enters a formal war" % mode_id)
		t.eq(str(_main.runtime.formal_config.get("rule_preset", "")),
			FormalMatchConfigScript.RULE_DYNAMIC, "E4C mode %d starts a dynamic war" % mode_id)
		t.eq(str(_main.runtime.formal_config.get("event_id", "")),
			FormalMatchConfigScript.EVENT_GRAVITY_LENS,
			"E4C mode %d draws the seeded event" % mode_id)
		t.eq(int(_main.runtime.formal_config.get("event_pool_version", 0)), 1,
			"E4C mode %d goes through the pool" % mode_id)
		var subtitle: String = _main._formal_banner_subtitle(_main.runtime.formal_config)
		t.that(not subtitle.contains("引力透镜"),
			"E4C mode %d does not leak the event before its preview" % mode_id)
		t.that(subtitle.contains("预告时揭晓"),
			"E4C mode %d says the event is revealed later" % mode_id)


func _test_lab_entry(t: TestAssert) -> void:
	for i in 3:
		_main._show_formal_setup()
		await process_frame
		var panel = _main._formal_setup_panel
		panel._mode_option.select(2)
		panel._rule_option.select(1)
		panel._refresh_visibility()
		t.that(panel._event_row.visible, "lab can choose a dynamic event")
		panel._event_option.select(i + 1)
		panel._mode_option.select(1)
		panel._refresh_visibility()
		t.that(not panel._event_row.visible and panel._event_option.selected == 0, "leaving lab clears explicit selection")
		panel._mode_option.select(2)
		panel._refresh_visibility()
		panel._event_option.select(i + 1)
		panel._seed_edit.text = str(SEED_CENTRAL if i == 2 else SEED_GRAVITY)
		panel._slot_option.select(2)
		panel._on_start()
		await process_frame
		await process_frame
		var config: Dictionary = _main.runtime.formal_config
		t.eq(config.get("play_mode"), FormalMatchConfigScript.PLAY_LAB, "started via lab UI")
		t.eq(config.get("event_id"), FormalMatchConfigScript.EVENT_POOL[i], "explicit event overrides seed")
		t.eq(config.get("event_pool_version"), 0, "explicit event is public")
		t.that(not _main._formal_banner_subtitle(config).contains("预告时揭晓"), "explicit banner reveals event")
	# Seed 1 would normally draw central collapse. The explicit lens must survive.
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "save explicit scenario")
	_main._continue_saved_game()
	await _wait_restore()
	t.eq(_main.runtime.formal_config.get("event_id"), FormalMatchConfigScript.EVENT_GRAVITY_LENS, "lab restore does not redraw")
	t.eq(_main.runtime.formal_config.get("event_pool_version"), 0, "restored lab event remains public")
	t.that(_main.runtime.gravity_field != null and _main.runtime.central_collapse == null, "restore only arms selected lens")


func _test_restart(t: TestAssert) -> void:
	await _start(SEED_GRAVITY)
	var before: String = str(_main.runtime.formal_config.get("event_id", ""))
	t.that(_main.restart_formal_match(), "E4C the dynamic restart succeeds")
	t.eq(str(_main.runtime.formal_config.get("event_id", "")), before,
		"E4C the restart keeps the drawn event")
	t.eq(int(_main.runtime.formal_config.get("event_pool_version", 0)), 1,
		"E4C the restart keeps the pool version")
	t.that(_main.runtime.gravity_field != null, "E4C the restart re-arms the same event")
	if _main.runtime.gravity_field != null:
		t.that(not bool(_main.runtime.gravity_field.announced),
			"E4C the restarted lens is not announced")


func _test_save_restore(t: TestAssert) -> void:
	await _start(SEED_GRAVITY)
	await _advance_to(3000)
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "E4C the dynamic save succeeds")
	var payload: Dictionary = _read_payload()
	var valid: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not valid.has("_invalid_reason"),
		"E4C the dynamic save validates: %s" % str(valid.get("_invalid_reason", "")))
	var initial: Dictionary = payload.get("formal_state", {}).get("initial_config", {})
	t.eq(str(initial.get("event_id", "")), FormalMatchConfigScript.EVENT_GRAVITY_LENS,
		"E4C the save carries the drawn identity")
	t.eq(int(initial.get("event_pool_version", 0)), 1, "E4C the save carries the pool version")

	if not payload.is_empty():
		var swapped: Dictionary = payload.duplicate(true)
		var swapped_config: Dictionary = swapped["formal_state"]["initial_config"]
		swapped_config["event_id"] = FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE
		t.that(SaveGameCodec.validate_save_data(swapped).has("_invalid_reason"),
			"E4C the Codec rejects a save whose event is not its seed's draw")

	_main._continue_saved_game()
	await _wait_restore()
	t.eq(str(_main.runtime.formal_config.get("event_id", "")),
		FormalMatchConfigScript.EVENT_GRAVITY_LENS,
		"E4C the restore keeps the drawn event without re-drawing")
	t.that(_main.runtime.gravity_field != null, "E4C the restore re-arms the same event")
	t.that(_main.runtime.central_collapse == null, "E4C the restore arms no second event")


func _test_random_isolation(t: TestAssert) -> void:
	# Industrialization keeps the classic territory rule, so a dynamic war must
	# be bit-identical to a standard war with the same seed until its preview.
	await _start(SEED_INDUSTRIALIZATION)
	await _advance_to(12000)
	var dynamic_tick: int = int(_main.match_tick)
	var dynamic_print: String = _battle_print()
	t.that(dynamic_print.length() > 4 and dynamic_print != "<null>|<null>",
		"E4C the dynamic battle fingerprint is real: %s" % dynamic_print)
	await _start_with(_standard_config(SEED_INDUSTRIALIZATION))
	await _advance_to(12000)
	t.eq(int(_main.match_tick), dynamic_tick,
		"E4C the dynamic and baseline wars reach the same tick")
	t.eq(_battle_print(), dynamic_print,
		"E4C the pool draw does not touch the battle random stream")


func _battle_print() -> String:
	var counts: Array = _main._battle_territory_counts()
	var health: Array = []
	for faction in range(4):
		var turret = _main.runtime.turrets.get(faction)
		health.append(int(turret.health) if turret != null and is_instance_valid(turret) else -1)
	return "%s|%s" % [str(counts), str(health)]


func _test_standard_has_no_event(t: TestAssert) -> void:
	await _start_with(_standard_config(SEED_GRAVITY))
	t.eq(str(_main.runtime.formal_config.get("event_id", "x")), "",
		"E4C a standard war carries no event identity")
	t.that(_main.runtime.central_collapse == null, "E4C a standard war arms no collapse")
	t.that(_main.runtime.gravity_field == null, "E4C a standard war arms no lens")
	if _main.runtime.phase_event != null:
		t.that(not bool(_main.runtime.phase_event.export_state().get("enabled", true)),
			"E4C a standard war leaves the phase event off")
	t.eq(_main.runtime.territory_rule, MapRules.TERRITORY_CLASSIC,
		"E4C a standard war keeps the classic territory rule")


func _test_early_end(t: TestAssert) -> void:
	await _start(SEED_INDUSTRIALIZATION)
	await _advance_to(600)
	for faction in [1, 2, 3]:
		var turret = _main.runtime.turrets.get(faction)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)
	await process_frame
	t.that(_main.is_game_over, "E4C the short war ends before the event window")
	if _main.runtime.phase_event != null:
		var state: Dictionary = _main.runtime.phase_event.export_state()
		t.that(not bool(state.get("announced", false)),
			"E4C a short war never announces its event")
		t.that(not bool(state.get("triggered", false)),
			"E4C a short war never triggers its event")
	t.that(_count_event_records("event_apply") == 0,
		"E4C a short war records no applied event")


func _count_event_records(kind: String) -> int:
	var recorder = _main.runtime.war_review
	if recorder == null:
		return 0
	var count: int = 0
	for entry in recorder.records:
		if str(entry.get("kind", "")) != kind:
			continue
		var payload: Dictionary = entry.get("payload", {})
		if str(payload.get("event", "")) == FormalMatchConfigScript.EVENT_INDUSTRIALIZATION:
			count += 1
	return count


func _read_payload() -> Dictionary:
	var result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(SLOT))
	return result.get("data", {}) if result is Dictionary else {}


func _start(seed_value: int) -> void:
	await _start_with(_dynamic_config(seed_value))


func _start_with(config: Dictionary) -> void:
	await _dispose_async(_main)
	_main = MainScene.new()
	_main.name = "DynamicPool_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = int(config.get("seed", 0))
	get_root().add_child(_main)
	await process_frame
	_main.start_formal_match(config)
	await process_frame


func _advance_to(target: int) -> void:
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var guard: int = 0
	while int(_main.match_tick) < target and not _main.is_game_over and guard < 30000:
		guard += 1
		await physics_frame
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND


func _wait_restore() -> void:
	var wait: int = 0
	while wait < 1200:
		wait += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.3).timeout
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()
