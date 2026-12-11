extends SceneTree

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const ControlChamberScript = preload("res://scripts/ControlChamber.gd")
const ChamberSaveAdapterScript = preload("res://scripts/ChamberSaveAdapter.gd")

const TEMP_SAVE_PATH: String = "user://t21_float_roundtrip.save"

var _sample_values: Array[float] = [
	1.0 / 60.0,
	-1.0 / 60.0,
	1.2666666666666666,
	21.91684488932269,
	4.24999999999999,
	0.1,
	1.0 / 3.0,
	1e-9,
	1234567.8901234567,
]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[SaveBitExactnessTest] float64 must survive JSON + save pipeline bit-exactly")
	_test_codec_roundtrip(t)
	_test_file_roundtrip(t)
	_test_legacy_number_payload_still_loads(t)
	_test_corrupted_marker_is_rejected(t)
	_test_left_gate_keeps_pending_in_sync(t)
	_test_cross_quality_capacity(t)
	_test_structural_rejections(t)
	_test_restored_simulation_fields_not_normalized(t)
	_test_backup_fallback(t)
	t.report("SaveBitExactnessTest")
	quit(0 if t.failures.is_empty() else 1)


func _bits(value: float) -> String:
	return var_to_bytes(value).hex_encode()


func _test_codec_roundtrip(t: TestAssert) -> void:
	var payload: Dictionary = {
		"floats": _sample_values.duplicate(),
		"nested": {"pair": [_sample_values[0], _sample_values[1]]},
		"int_value": 42,
		"large_ints": [9223372036854775807, -9223372036854775808, -4337937822452207588, 8425668547404661305],
		"text": "keep me",
	}
	var decoded = SaveGameCodec.decode_exact_values(JSON.parse_string(JSON.stringify(SaveGameCodec.encode_exact_values(payload), "", true, true)))
	t.that(decoded is Dictionary, "decoded payload must stay a Dictionary")
	if not (decoded is Dictionary):
		return
	t.eq(typeof(decoded.get("int_value")), TYPE_INT, "small ints must stay ints")
	t.eq(int(decoded.get("int_value", 0)), 42, "int value must survive")
	t.eq(str(decoded.get("text", "")), "keep me", "strings must stay strings")
	for i in range(_sample_values.size()):
		t.eq(_bits(float(decoded["floats"][i])), _bits(_sample_values[i]), "codec float bit-exact [%d]" % i)
	t.eq(_bits(float(decoded["nested"]["pair"][0])), _bits(_sample_values[0]), "codec nested float bit-exact")
	t.eq(_bits(float(decoded["nested"]["pair"][1])), _bits(_sample_values[1]), "codec nested negative float bit-exact")
	var large: Array = decoded.get("large_ints", [])
	t.eq(large.size(), 4, "large int sample count")
	t.eq(typeof(large[0]), TYPE_INT, "int64 must stay int, not float")
	t.eq(int(large[0]), 9223372036854775807, "int64 max exact")
	t.eq(int(large[1]), -9223372036854775808, "int64 min exact")
	t.eq(int(large[2]), -4337937822452207588, "negative seed above 2^53 exact")
	t.eq(int(large[3]), 8425668547404661305, "positive seed above 2^53 exact")


func _test_corrupted_marker_is_rejected(t: TestAssert) -> void:
	var file: FileAccess = FileAccess.open(TEMP_SAVE_PATH, FileAccess.WRITE)
	t.that(file != null, "corrupt fixture must open")
	if file == null:
		return
	file.store_string('{"game_elapsed_time": {"__f64": "zz"}, "factions": []}')
	file.close()
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(TEMP_SAVE_PATH)
	t.that(not bool(read_result.get("ok", true)), "corrupted __f64 marker must fail loudly, not become 0")
	_remove_temp_file()
	file = FileAccess.open(TEMP_SAVE_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string('{"game_elapsed_time": 1.0, "save_slot": {"__i64": "12abc"}}')
	file.close()
	read_result = SaveFlowController._read_save_dictionary(TEMP_SAVE_PATH)
	t.that(not bool(read_result.get("ok", true)), "corrupted __i64 marker must fail loudly")
	_remove_temp_file()


func _test_file_roundtrip(t: TestAssert) -> void:
	var data: Dictionary = {
		"game_elapsed_time": _sample_values[2],
		"win_check_timer": _sample_values[1],
		"match_seed": -4337937822452207588,
		"factions": [{"turret_burst_timer": _sample_values[1], "turret_sweep_phase": _sample_values[3]}],
	}
	t.eq(SaveGameCodec.get_current_save_version(), "2.2.0", "schema bumped for exact-number encoding")
	t.that(SaveGameCodec.is_supported_save_version("2.1.0"), "2.1 saves stay loadable")
	t.that(not SaveGameCodec.is_supported_save_version("9.9.9"), "unknown versions still rejected")
	var write_result: Dictionary = SaveFlowController._write_json_atomically(TEMP_SAVE_PATH, data)
	t.that(bool(write_result.get("ok", false)), "atomic write must succeed")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(TEMP_SAVE_PATH)
	t.that(bool(read_result.get("ok", false)), "atomic read must succeed")
	var restored: Dictionary = read_result.get("data", {})
	t.eq(_bits(float(restored.get("game_elapsed_time", 0.0))), _bits(_sample_values[2]), "game_elapsed_time bit-exact after file round-trip")
	t.eq(_bits(float(restored.get("win_check_timer", 0.0))), _bits(_sample_values[1]), "negative win_check_timer bit-exact after file round-trip")
	var factions_read: Array = restored.get("factions", []) if restored.get("factions", []) is Array else []
	t.that(not factions_read.is_empty(), "file round-trip keeps faction state")
	if not factions_read.is_empty():
		var faction: Dictionary = factions_read[0]
		t.eq(_bits(float(faction.get("turret_burst_timer", 0.0))), _bits(_sample_values[1]), "turret_burst_timer bit-exact after file round-trip")
		t.eq(_bits(float(faction.get("turret_sweep_phase", 0.0))), _bits(_sample_values[3]), "turret_sweep_phase bit-exact after file round-trip")
	t.eq(int(restored.get("match_seed", 0)), -4337937822452207588, "64-bit match_seed exact after file round-trip")
	_remove_temp_file()


func _test_legacy_number_payload_still_loads(t: TestAssert) -> void:
	# 旧存档是普通 JSON 数字，没有 __f64 标记，必须继续按浮点读入。
	var file: FileAccess = FileAccess.open(TEMP_SAVE_PATH, FileAccess.WRITE)
	t.that(file != null, "legacy save fixture must open")
	if file == null:
		return
	file.store_string('{"game_elapsed_time": 12.25, "factions": [{"turret_burst_timer": -0.0166666666666667}]}')
	file.close()
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(TEMP_SAVE_PATH)
	var restored: Dictionary = read_result.get("data", {})
	t.eq(float(restored.get("game_elapsed_time", 0.0)), 12.25, "legacy numeric float still parses")
	var legacy_factions: Array = restored.get("factions", []) if restored.get("factions", []) is Array else []
	if not legacy_factions.is_empty():
		var faction: Dictionary = legacy_factions[0]
		t.eq(float(faction.get("turret_burst_timer", 0.0)), -0.0166666666666667, "legacy negative timer still parses")
	_remove_temp_file()


func _test_left_gate_keeps_pending_in_sync(t: TestAssert) -> void:
	# 回归：左门倍率必须同时更新 shadow 与 chamber_state，否则存档写的是
	# shadow、读回的是 chamber_state，续局后 pending 会分叉。
	var chamber = ControlChamberScript.new()
	root.add_child(chamber)
	chamber.pending_count = 1
	chamber.chamber_state.pending_count = 1
	chamber._on_left_gate(null)
	var expected: int = clampi(1 * GameConfig.get_gate_multiplier(), 1, GameConfig.get_max_pending_count())
	t.eq(int(chamber.pending_count), expected, "left gate multiplies shadow pending")
	t.eq(int(chamber.chamber_state.pending_count), expected, "left gate multiplies chamber_state pending")
	t.eq(int(chamber.pending_count), int(chamber.chamber_state.pending_count), "shadow and chamber_state stay in sync")
	chamber.queue_free()


func _remove_temp_file() -> void:
	if FileAccess.file_exists(TEMP_SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_SAVE_PATH))


func _owners_grid() -> Array:
	var grid: Array = []
	for x in range(40):
		var col: Array = []
		for y in range(40):
			col.append(0)
		grid.append(col)
	return grid


func _test_cross_quality_capacity(t: TestAssert) -> void:
	# 高画质存档（6000 发）在低画质菜单里读取时不得被截断。
	var bullets: Array = []
	for i in range(6000):
		bullets.append({"spawn_serial": i + 1})
	var payload: Dictionary = {
		"save_version": "2.2.0",
		"quality_name": GameConfig.QUALITY_HIGH,
		"bullets": bullets,
		"next_spawn_serial": 6001,
		"owners": _owners_grid(),
		"event_state": {"is_presenting_event": false, "event_history": [], "next_event_time_left": 30.0, "current_event_interval": 60.0, "reroll_count": 0},
	}
	GameConfig.set_quality_by_name(GameConfig.QUALITY_LOW)
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "high-quality save stays valid when the menu is low quality")
	t.eq((clean.get("bullets", []) as Array).size(), 6000, "high-quality save keeps every bullet when the menu is low quality")
	t.eq(int(clean.get("next_spawn_serial", 0)), 6001, "next_spawn_serial survives cross-quality load")

	# 低画质存档带 6000 发超出自身容量：必须拒绝，不能静默截断成 1800。
	var over_capacity: Dictionary = payload.duplicate(true)
	over_capacity["quality_name"] = GameConfig.QUALITY_LOW
	var over_clean: Dictionary = SaveGameCodec.validate_save_data(over_capacity)
	t.that(over_clean.has("_invalid_reason"), "2.2 save above its own quality capacity is rejected")
	t.that(str(over_clean.get("_invalid_reason", "")).contains("容量"), "capacity rejection names the reason")

	# 恰好卡在低画质容量上的存档仍然合法。
	var at_capacity: Dictionary = payload.duplicate(true)
	at_capacity["quality_name"] = GameConfig.QUALITY_LOW
	at_capacity["bullets"] = bullets.slice(0, 1800)
	at_capacity["next_spawn_serial"] = 1801
	var at_clean: Dictionary = SaveGameCodec.validate_save_data(at_capacity)
	t.that(not at_clean.has("_invalid_reason"), "save exactly at low-quality capacity is accepted")
	t.eq((at_clean.get("bullets", []) as Array).size(), 1800, "capacity-boundary save keeps all bullets")
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)


func _test_structural_rejections(t: TestAssert) -> void:
	var base_event: Dictionary = {
		"is_presenting_event": false,
		"event_history": [],
		"next_event_time_left": 30.0,
		"current_event_interval": 60.0,
		"reroll_count": 0,
	}
	var bad_bullets: Dictionary = {"save_version": "2.2.0", "next_spawn_serial": 1, "bullets": "nope", "event_state": base_event}
	t.that(not bool(SaveGameCodec.validate_bullet_serials_for_version(bad_bullets).get("ok", true)), "non-array bullets rejected for 2.2 saves")
	var bad_next: Dictionary = {"save_version": "2.2.0", "bullets": [], "next_spawn_serial": 1.5}
	t.that(not bool(SaveGameCodec.validate_bullet_serials_for_version(bad_next).get("ok", true)), "fractional next_spawn_serial rejected on empty battlefield")
	var modern_no_owners: Dictionary = {"save_version": "2.2.0", "bullets": [], "next_spawn_serial": 1, "event_state": base_event}
	t.that(SaveGameCodec.validate_save_data(modern_no_owners).has("_invalid_reason"), "modern save without an owner grid is rejected")
	var legacy_no_owners: Dictionary = modern_no_owners.duplicate(true)
	legacy_no_owners["save_version"] = "2.1.0"
	t.that(not SaveGameCodec.validate_save_data(legacy_no_owners).has("_invalid_reason"), "explicitly old save without an owner grid keeps legacy compatibility")
	var string_next: Dictionary = {"save_version": "2.2.0", "bullets": [], "next_spawn_serial": "6001"}
	t.that(not bool(SaveGameCodec.validate_bullet_serials_for_version(string_next).get("ok", true)), "string next_spawn_serial rejected before any int() conversion")
	var absurd_serial: Dictionary = {"save_version": "2.2.0", "bullets": [{"spawn_serial": SaveGameCodec.MAX_SPAWN_SERIAL + 1}], "next_spawn_serial": SaveGameCodec.MAX_SPAWN_SERIAL + 2}
	t.that(not bool(SaveGameCodec.validate_bullet_serials_for_version(absurd_serial).get("ok", true)), "spawn_serial above the exact-integer bound rejected")
	var absurd_next: Dictionary = {"save_version": "2.2.0", "bullets": [], "next_spawn_serial": SaveGameCodec.MAX_SPAWN_SERIAL + 1}
	t.that(not bool(SaveGameCodec.validate_bullet_serials_for_version(absurd_next).get("ok", true)), "next_spawn_serial above the exact-integer bound rejected")

	var bad_event: Dictionary = {
		"save_version": "2.2.0",
		"event_state": {
			"is_presenting_event": true,
			"presentation_time_left": 1.0,
			"next_event_time_left": 30.0,
			"current_event_interval": 60.0,
			"reroll_count": 0,
			"pending_event": {"faction_id": 9, "final_effect": "x2", "effect_sequence": ["x2"]},
			"event_history": [],
		},
	}
	t.that(not bool(SaveGameCodec.validate_event_state_for_version(bad_event).get("ok", true)), "illegal pending faction rejected, not clamped")
	var bad_effect: Dictionary = bad_event.duplicate(true)
	bad_effect["event_state"]["pending_event"]["faction_id"] = 2
	bad_effect["event_state"]["pending_event"]["final_effect"] = "not_an_effect"
	t.that(not bool(SaveGameCodec.validate_event_state_for_version(bad_effect).get("ok", true)), "unknown pending effect rejected")
	var bad_final_reroll: Dictionary = bad_event.duplicate(true)
	bad_final_reroll["event_state"]["pending_event"]["faction_id"] = 2
	bad_final_reroll["event_state"]["pending_event"]["final_effect"] = "reroll"
	bad_final_reroll["event_state"]["pending_event"]["effect_sequence"] = ["reroll"]
	t.that(not bool(SaveGameCodec.validate_event_state_for_version(bad_final_reroll).get("ok", true)), "final effect reroll rejected")
	var bad_sequence: Dictionary = bad_event.duplicate(true)
	bad_sequence["event_state"]["pending_event"]["faction_id"] = 2
	bad_sequence["event_state"]["pending_event"]["final_effect"] = "x3"
	bad_sequence["event_state"]["pending_event"]["effect_sequence"] = ["reroll", "not_an_effect", "x3"]
	t.that(not bool(SaveGameCodec.validate_event_state_for_version(bad_sequence).get("ok", true)), "unknown reroll sequence element rejected")
	var mismatched_sequence: Dictionary = bad_event.duplicate(true)
	mismatched_sequence["event_state"]["pending_event"]["faction_id"] = 2
	mismatched_sequence["event_state"]["pending_event"]["final_effect"] = "x3"
	mismatched_sequence["event_state"]["pending_event"]["effect_sequence"] = ["x2", "x2"]
	t.that(not bool(SaveGameCodec.validate_event_state_for_version(mismatched_sequence).get("ok", true)), "sequence not ending in the final effect rejected")
	var pending_while_idle: Dictionary = bad_event.duplicate(true)
	pending_while_idle["event_state"]["is_presenting_event"] = false
	t.that(not bool(SaveGameCodec.validate_event_state_for_version(pending_while_idle).get("ok", true)), "pending payload without presentation rejected")
	var bad_countdown: Dictionary = {"save_version": "2.2.0", "event_state": base_event.duplicate(true)}
	bad_countdown["event_state"]["next_event_time_left"] = -0.5
	t.that(not bool(SaveGameCodec.validate_event_state_for_version(bad_countdown).get("ok", true)), "negative ordinary countdown rejected")
	bad_countdown["event_state"]["next_event_time_left"] = INF
	t.that(not bool(SaveGameCodec.validate_event_state_for_version(bad_countdown).get("ok", true)), "non-finite ordinary countdown rejected")
	var good_event: Dictionary = bad_event.duplicate(true)
	good_event["event_state"]["pending_event"]["faction_id"] = 2
	good_event["event_state"]["pending_event"]["final_effect"] = "x3"
	good_event["event_state"]["pending_event"]["effect_sequence"] = ["reroll", "x3"]
	t.that(bool(SaveGameCodec.validate_event_state_for_version(good_event).get("ok", false)), "valid pending event accepted")


func _test_restored_simulation_fields_not_normalized(t: TestAssert) -> void:
	# 长局切点：已摧毁炮台的 burst_index/timer、控制仓底部球位都不能在恢复时被“修正”。
	var turret = Turret.new()
	root.add_child(turret)
	turret.restore_from_state({
		"turret_health": 0,
		"turret_destroyed": true,
		"turret_burst_remaining": 0,
		"turret_burst_total": 0,
		"turret_burst_index": 7,
		"turret_burst_timer": -0.42,
		"turret_burst_progress_emit_timer": 0.031,
		"turret_burst_last_reported_remaining": 12,
	})
	t.eq(int(turret.burst_index), 7, "destroyed turret keeps burst_index")
	t.eq(_bits(float(turret.burst_timer)), _bits(-0.42), "destroyed turret keeps burst_timer bit-exactly")
	t.eq(_bits(float(turret.burst_progress_emit_timer)), _bits(0.031), "turret keeps progress emit timer")
	t.eq(int(turret.burst_last_reported_remaining), 12, "turret keeps last reported remaining")
	turret.free()

	var ball_state: Dictionary = ChamberSaveAdapterScript._sanitize_control_ball_state(
		{
			"position": [99.0, 283.0],
			"velocity": [-89.5, 278.3],
			"radius": 5.4,
			"stay_time": 6.6,
		},
		Vector2(100.0, 286.0),
		5.4
	)
	t.eq(_bits(float((ball_state["position"] as Vector2).y)), _bits(283.0), "control ball keeps its real out-of-clamp y")
	t.eq(var_to_bytes(ball_state["velocity"]).hex_encode(), var_to_bytes(Vector2(-89.5, 278.3)).hex_encode(), "control ball keeps its real velocity")
	t.eq(_bits(float(ball_state["radius"])), _bits(5.4), "control ball keeps its radius")

	var chamber = ControlChamberScript.new()
	root.add_child(chamber)
	chamber.pending_count = 2048
	chamber.chamber_state.pending_count = 2048
	chamber.locked_remaining = 867
	chamber.chamber_state.locked_remaining = 0
	chamber.is_locked = true
	chamber.chamber_state.is_locked = true
	var collected = ChamberSaveAdapterScript.collect_state(chamber)
	chamber.locked_remaining = 0
	chamber.chamber_state.locked_remaining = 0
	chamber.restore_from_state(collected)
	t.eq(int(chamber.locked_remaining), 867, "shadow locked_remaining restored")
	t.eq(int(chamber.chamber_state.locked_remaining), 0, "stale chamber_state locked_remaining preserved")
	t.that(chamber.is_locked, "lock state restored")
	chamber.free()


func _test_backup_fallback(t: TestAssert) -> void:
	var path_template: String = "user://t21_backup_slot_%d.json"
	var primary_path: String = SaveFlowController.get_save_path(1, path_template, 5)
	var backup_path: String = SaveFlowController.get_backup_path(primary_path)
	_remove_paths([primary_path, backup_path])
	var primary: FileAccess = FileAccess.open(primary_path, FileAccess.WRITE)
	if primary != null:
		primary.store_string('{"save_version":"2.2.0","bullets":"broken","next_spawn_serial":1,"quality_name":"\u4e2d"}')
		primary.close()
	var backup: FileAccess = FileAccess.open(backup_path, FileAccess.WRITE)
	if backup != null:
		backup.store_string(JSON.stringify({
			"save_version": "2.2.0",
			"bullets": [],
			"next_spawn_serial": 1,
			"quality_name": "中",
			"owners": _owners_grid(),
			"event_state": {"is_presenting_event": false, "event_history": []},
		}))
		backup.close()
	var result: Dictionary = SaveFlowController.load_saved_data_result(1, 1, 5, path_template, "user://t21_legacy_missing.json", false, "")
	t.that(bool(result.get("ok", false)), "corrupted primary falls back to the backup")
	t.eq(str(result.get("source_kind", "")), "backup", "backup is the reported source")
	t.that(bool(result.get("recovered_from_backup", false)), "recovery flag set")
	var damaged: Dictionary = SaveFlowController.load_saved_data_result(1, 1, 5, "user://t21_backup_bad_slot_%d.json", "user://t21_legacy_missing.json", false, "")
	t.that(not bool(damaged.get("ok", true)), "missing save reports failure instead of empty data")

	# 主档事件状态非法（最终效果 reroll），合法备份仍应接管。
	var primary_bad_event: FileAccess = FileAccess.open(primary_path, FileAccess.WRITE)
	if primary_bad_event != null:
		primary_bad_event.store_string('{"save_version":"2.2.0","bullets":[],"next_spawn_serial":1,"quality_name":"\u4e2d","event_state":{"is_presenting_event":true,"presentation_time_left":1.0,"next_event_time_left":30.0,"current_event_interval":60.0,"reroll_count":0,"pending_event":{"faction_id":1,"final_effect":"reroll","effect_sequence":["reroll"]},"event_history":[]}}')
		primary_bad_event.close()
	var event_fallback: Dictionary = SaveFlowController.load_saved_data_result(1, 1, 5, path_template, "user://t21_legacy_missing.json", false, "")
	t.that(bool(event_fallback.get("ok", false)), "corrupted primary event state falls back to the backup")
	t.eq(str(event_fallback.get("source_kind", "")), "backup", "event corruption reports the backup source")

	# 主档倒计时非法（负数），同样应走备份。
	var primary_bad_timer: FileAccess = FileAccess.open(primary_path, FileAccess.WRITE)
	if primary_bad_timer != null:
		primary_bad_timer.store_string('{"save_version":"2.2.0","bullets":[],"next_spawn_serial":1,"quality_name":"\u4e2d","event_state":{"is_presenting_event":false,"next_event_time_left":-1.0,"current_event_interval":60.0,"reroll_count":0,"event_history":[]}}')
		primary_bad_timer.close()
	var timer_fallback: Dictionary = SaveFlowController.load_saved_data_result(1, 1, 5, path_template, "user://t21_legacy_missing.json", false, "")
	t.that(bool(timer_fallback.get("ok", false)), "negative countdown in primary falls back to the backup")
	t.eq(str(timer_fallback.get("source_kind", "")), "backup", "timer corruption reports the backup source")

	# 主档炮弹数超过自身画质容量，同样不能静默截断后继续。
	var oversized_bullets: Array = []
	for i in range(1801):
		oversized_bullets.append({"spawn_serial": i + 1})
	var primary_oversized: FileAccess = FileAccess.open(primary_path, FileAccess.WRITE)
	if primary_oversized != null:
		primary_oversized.store_string(JSON.stringify({
			"save_version": "2.2.0",
			"bullets": oversized_bullets,
			"next_spawn_serial": 1802,
			"quality_name": GameConfig.QUALITY_LOW,
			"event_state": {"is_presenting_event": false, "next_event_time_left": 30.0, "current_event_interval": 60.0, "reroll_count": 0, "event_history": []},
		}))
		primary_oversized.close()
	var oversized_fallback: Dictionary = SaveFlowController.load_saved_data_result(1, 1, 5, path_template, "user://t21_legacy_missing.json", false, "")
	t.that(bool(oversized_fallback.get("ok", false)), "over-capacity primary falls back to the backup")
	t.eq(str(oversized_fallback.get("source_kind", "")), "backup", "over-capacity corruption reports the backup source")
	_remove_paths([primary_path, backup_path])


func _remove_paths(paths: Array) -> void:
	for path in paths:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
