extends SceneTree

# G5-C1/C2: map identity seam and real neutral territory (owner=4).

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[NeutralTerritoryTest] map identity, owner=4, neutralization, save/restore")
	_test_map_identity(t)
	await _test_owner_grid(t)
	await _test_match_neutral_and_save(t)
	await _dispose_async()
	t.report("NeutralTerritoryTest")
	quit(0 if t.failures.is_empty() else 1)


func _test_map_identity(t: TestAssert) -> void:
	t.eq(MapRules.entity_capacity(MapRules.CLASSIC_PLAINS), 8, "C1 classic capacity is eight")
	t.eq(MapRules.entity_capacity(MapRules.BORDER_FACILITY), 10, "C1 facility capacity is ten")
	t.eq(MapRules.entity_capacity(MapRules.BORDER_FORTRESS), 8, "C1 fortress capacity is eight")
	t.that(MapRules.allows_neutral(MapRules.BORDER_FACILITY), "C1 facility map allows neutral territory")
	t.that(not MapRules.allows_neutral(MapRules.CLASSIC_PLAINS), "C1 classic map has no neutral territory")

	var default_cfg := FormalMatchConfigScript.make("command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, 20, "elimination", 15, 0, 2, 5, true)
	var default_check: Dictionary = FormalMatchConfigScript.validate(default_cfg)
	t.that(bool(default_check.get("ok", false)), "C1 default formal config validates")
	t.eq(str(default_check.get("config", {}).get("map_id", "")), MapRules.CLASSIC_PLAINS, "C1 default map is classic plains")
	t.eq(int(default_check.get("config", {}).get("map_version", -1)), 1, "C1 default map version is one")

	var facility_cfg := default_cfg.duplicate(true)
	facility_cfg["map_id"] = MapRules.BORDER_FACILITY
	var facility_check: Dictionary = FormalMatchConfigScript.validate(facility_cfg)
	t.that(bool(facility_check.get("ok", false)), "C1 border facility config validates")
	t.eq(int(MapRules.resolve(str(facility_check["config"]["map_id"]), int(facility_check["config"]["map_version"])).get("entity_capacity", -1)), 10,
		"C1 map rules derive the facility entity capacity")

	var unknown := default_cfg.duplicate(true)
	unknown["map_id"] = "unknown_map"
	t.that(not bool(FormalMatchConfigScript.validate(unknown).get("ok", true)), "C1 unknown map is rejected")
	var wrong_version := default_cfg.duplicate(true)
	wrong_version["map_version"] = 99
	t.that(not bool(FormalMatchConfigScript.validate(wrong_version).get("ok", true)), "C1 unknown map version is rejected")


func _test_owner_grid(t: TestAssert) -> void:
	var field := Battlefield.new()
	field.configure(20)
	get_root().add_child(field)
	await process_frame
	t.eq(int(field.owner_counts.get(0, 0)), 100, "C2 initial blue quadrant")
	t.eq(field.count_neutral_cells(), 0, "C2 no neutral cells initially")

	var neutral_cell := Vector2i(1, 1)
	var blue_before: int = int(field.owner_counts[0])
	var result: String = field.apply_bullet(neutral_cell, 4)  # invalid faction
	t.eq(result, "INVALID_FACTION", "C2 neutral is not a firing faction")
	t.eq(int(field.owner_counts[0]), blue_before, "C2 invalid faction changes no counts")

	field.owners[1][1] = 4
	t.that(field.rebuild_owner_counts(), "C2 owner=4 grid rebuilds")
	t.eq(field.count_neutral_cells(), 1, "C2 neutral cell counted")
	t.eq(int(field.owner_counts[0]), blue_before - 1, "C2 neutral cell leaves the faction count")
	t.eq(int(field.owner_counts[0]) + int(field.owner_counts[1]) + int(field.owner_counts[2]) + int(field.owner_counts[3]) + field.count_neutral_cells(), 400,
		"C2 faction plus neutral counts equal the full board")

	var capture: String = field.apply_bullet(neutral_cell, 2)
	t.eq(capture, "HIT_NEUTRAL_CELL", "C2 a normal bullet captures a neutral cell")
	t.eq(field.owner_at(neutral_cell), 2, "C2 captured neutral cell changes owner")
	t.eq(field.count_neutral_cells(), 0, "C2 capture removes the neutral cell")
	t.eq(int(field.owner_counts[2]), 101, "C2 capture credits the firing faction")

	field.owners[3][3] = 4
	field.rebuild_owner_counts()
	var claimed: int = field.claim_cell(Vector2i(3, 3), 1)
	t.eq(claimed, 1, "C2 a territory claim can take a neutral cell")
	t.eq(field.owner_at(Vector2i(3, 3)), 1, "C2 claim captures the neutral cell")

	var before_counts: Dictionary = field.owner_counts.duplicate()
	field.owners[5][5] = 7
	t.that(not field.rebuild_owner_counts(), "C2 invalid owner is rejected, not clamped")
	field.owners[5][5] = 0
	t.that(field.rebuild_owner_counts(), "C2 grid recovers after removing the invalid owner")

	var target := [Vector2i(6, 6), Vector2i(6, 7), Vector2i(7, 6), Vector2i(7, 7)]
	var changed: int = field.neutralize_region(target)
	t.eq(changed, 4, "C2 controlled region neutralization changes four cells")
	t.eq(field.count_neutral_cells(), 4, "C2 region neutralization updates the neutral count")
	var deduped: int = field.neutralize_region([Vector2i(8, 8), Vector2i(8, 8), Vector2i(8, 8)])
	t.eq(deduped, 1, "C2 region neutralization deduplicates")
	var atomic_before: int = field.count_neutral_cells()
	var atomic: int = field.neutralize_region([Vector2i(9, 9), Vector2i(999, 999)])
	t.eq(atomic, 0, "C2 invalid region is rejected as a whole")
	t.eq(field.count_neutral_cells(), atomic_before, "C2 rejected region changes nothing")

	field.queue_free()


func _test_match_neutral_and_save(t: TestAssert) -> void:
	_main = MainScene.new()
	_main.name = "NeutralMatch"
	_main.selected_grid_size = 20
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, 20,
		"elimination", 15, 0, 2, 5, true, MapRules.BORDER_FACILITY, 1
	)
	t.that(_main.start_formal_match(config), "C2 formal border facility match starts")
	await create_timer(0.3).timeout
	var field = _main.runtime.battlefield
	t.eq(_main.runtime.map_id, MapRules.BORDER_FACILITY, "C2 runtime carries the map id")
	t.that(_main.runtime.map_allows_neutral, "C2 runtime allows neutral territory")

	var region := [Vector2i(1, 1), Vector2i(1, 2), Vector2i(2, 1)]
	var neutralized: int = field.neutralize_region(region)
	t.eq(neutralized, 3, "C2 formal match neutralizes a small region")
	t.eq(field.count_neutral_cells(), 3, "C2 formal match neutral count")
	t.eq(_main._construction_site_issue(0, region[0]), "非己方领土", "C2 gray cell is not a build site")
	t.that(not _main._try_build_auxiliary(0, region[0]), "C2 building on a gray cell is rejected")

	var blast_cell := Vector2i(3, 1)
	field.owners[blast_cell.x][blast_cell.y] = 4
	field.rebuild_owner_counts()
	var blast_changed: int = _main._apply_lucky_blast(blast_cell, 0, 0)
	t.eq(blast_changed, 1, "C2 lucky blast can take one gray cell")
	t.eq(field.owner_at(blast_cell), 0, "C2 lucky blast owner result")
	t.that(not _main._try_build_auxiliary(0, blast_cell), "C2 blast capture still needs the build checks")

	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "C2 neutral save succeeds: %s" % str(saved.get("error_message", "")))
	var payload: Dictionary = _read_payload()
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "C2 neutral save validates: %s" % str(clean.get("_invalid_reason", "")))
	t.eq(str(payload.get("map_id", "")), MapRules.BORDER_FACILITY, "C2 save carries the facility map id")
	t.eq(int(payload.get("map_version", -1)), 1, "C2 save carries the map version")

	var bad_classic: Dictionary = payload.duplicate(true)
	bad_classic.erase("formal_state")
	bad_classic["map_id"] = MapRules.CLASSIC_PLAINS
	var bad_clean: Dictionary = SaveGameCodec.validate_save_data(bad_classic)
	t.that(bad_clean.has("_invalid_reason"), "C2 classic-rules save rejects owner=4")

	var neutral_before_restore: int = field.count_neutral_cells()
	var blast_owner_before_restore: int = field.owner_at(blast_cell)

	_main._continue_saved_game()
	await create_timer(0.8).timeout
	t.that(_main.runtime != null and _main.runtime.battlefield != null, "C2 neutral cold restore creates the battlefield")
	var restored = _main.runtime.battlefield
	t.eq(restored.count_neutral_cells(), neutral_before_restore, "C2 cold restore keeps the neutral count")
	t.eq(restored.owner_at(region[0]), 4, "C2 cold restore keeps gray ownership")
	t.eq(restored.owner_at(blast_cell), blast_owner_before_restore, "C2 cold restore keeps the blast capture")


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
