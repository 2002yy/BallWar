extends SceneTree

# G5-E3-A2 controlled experiment for the pure gravity direction field.
# No production Bullet path is touched here. Two models share one math core:
#   radial_full_v2    - always pulls toward the centre while inside
#   radial_inbound_v2 - pulls only while still approaching the centre

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const GravityFieldScript = preload("res://scripts/GravityField.gd")
const SPEED: float = 108.0
const DT: float = 1.0 / 60.0
const OUTER: float = 300.0
const CORE: float = 13.0
const CENTER := Vector2(300.0, 300.0)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[GravityFieldTest] two models, validation, trajectories, grouped perf")
	_test_validation(t)
	_test_range(t)
	_test_turn_cap_and_speed(t)
	_test_model_difference(t)
	_test_center_crossing(t)
	_test_rotation_equivariance(t)
	_test_zero_and_non_unit(t)
	_test_rates(t)
	_test_gameplay_metrics(t)
	_test_window_validation(t)
	_test_perf(t)
	t.report("GravityFieldTest")
	quit(0 if t.failures.is_empty() else 1)


func _field(model: String = GravityFieldScript.MODEL_ONE_WAY, rate: float = 1.0) -> GravityField:
	var field := GravityFieldScript.new()
	var ok: bool = field.setup(CENTER, OUTER, CORE, rate, GravityFieldScript.DEFAULT_FALLOFF_RATIO, model)
	assert(ok)
	return field


func _test_validation(t: TestAssert) -> void:
	var field := GravityFieldScript.new()
	t.that(not field.setup(CENTER, OUTER, CORE, 1.0, INF), "non-finite falloff is rejected")
	t.that(not field.setup(CENTER, OUTER, CORE, 1.0, -0.1), "negative falloff is rejected")
	t.that(not field.setup(CENTER, OUTER, CORE, 1.0, 1.0), "falloff of one is rejected")
	t.that(not field.setup(CENTER, OUTER, CORE, 1.0, 0.25, "unknown_model"), "unknown model id is rejected")
	t.that(not field.setup(CENTER, OUTER, CORE, -1.0), "negative turn rate is rejected")
	t.that(not field.setup(CENTER, OUTER, OUTER + 1.0, 1.0), "core larger than outer is rejected")
	t.that(field.setup(CENTER, OUTER, CORE, 1.0, 0.25, GravityFieldScript.MODEL_RADIAL_FULL), "full model sets up")

	var exported: Dictionary = field.export_state()
	t.eq(str(exported.get("model", "")), GravityFieldScript.MODEL_RADIAL_FULL, "export carries the model id")
	t.eq(int(exported.get("version", -1)), 2, "export carries version two")
	var restored := GravityFieldScript.new()
	t.that(restored.import_state(exported), "state imports")
	t.eq(restored.model, GravityFieldScript.MODEL_RADIAL_FULL, "import keeps the model")
	var wrong_id: Dictionary = exported.duplicate(true)
	wrong_id["field_id"] = GravityFieldScript.MODEL_ONE_WAY
	t.that(not restored.import_state(wrong_id), "mismatched field_id is rejected")
	var wrong_version: Dictionary = exported.duplicate(true)
	wrong_version["version"] = 1
	t.that(not restored.import_state(wrong_version), "old version is rejected")


func _test_range(t: TestAssert) -> void:
	var field := _field(GravityFieldScript.MODEL_RADIAL_FULL, 2.0)
	var outside_pos: Vector2 = field.center + Vector2(field.outer_radius + 10.0, 0.0)
	t.eq(field.strength_at(outside_pos), 0.0, "outside radius has zero strength")
	var core_pos: Vector2 = field.center + Vector2(field.core_radius * 0.5, 0.0)
	t.eq(field.strength_at(core_pos), 0.0, "core dead zone has zero strength")
	var edge_pos: Vector2 = field.center + Vector2(field.outer_radius * 0.95, 0.0)
	t.that(field.strength_at(edge_pos) > 0.0, "edge falloff is positive inside the field")
	t.that(field.strength_at(edge_pos) < 1.0, "edge falloff is weaker than the full field")
	var full_pos: Vector2 = field.center + Vector2(field.outer_radius * 0.5, 0.0)
	t.eq(field.strength_at(full_pos), 1.0, "inner radius has full strength")


func _test_turn_cap_and_speed(t: TestAssert) -> void:
	for model in GravityFieldScript.MODEL_IDS:
		var field := _field(model, 2.0)
		var pos: Vector2 = field.center + Vector2(field.outer_radius * 0.5, 0.0)
		var result: Dictionary = field.step_direction(Vector2.UP, pos, DT, 1)
		t.that(bool(result.get("ok", false)), "%s single step is valid" % model)
		var max_turn: float = field.turn_rate * DT
		t.that(float(result.get("required_turn", 0.0)) > max_turn, "%s fixture needs more than the cap" % model)
		var new_dir: Vector2 = result["direction"]
		t.that(absf(Vector2.UP.angle_to(new_dir)) <= max_turn + 0.0001, "%s single-step turn stays under the cap" % model)
		t.that(float(result.get("turned", 999.0)) <= max_turn + 0.0001, "%s turned is the executed angle" % model)
		var next_pos: Vector2 = pos + new_dir * SPEED * DT
		t.that(absf((next_pos - pos).length() - SPEED * DT) <= 0.0001, "%s position step keeps constant speed" % model)


func _test_model_difference(t: TestAssert) -> void:
	var full := _field(GravityFieldScript.MODEL_RADIAL_FULL, 2.0)
	var one_way := _field(GravityFieldScript.MODEL_ONE_WAY, 2.0)
	var pos: Vector2 = CENTER + Vector2(-OUTER * 0.5, 0.0)
	var away := Vector2.LEFT
	var full_dir: Vector2 = full.turn_direction(away, pos, DT, 1)
	var one_way_dir: Vector2 = one_way.turn_direction(away, pos, DT, 1)
	t.that(absf(away.angle_to(full_dir)) > 0.001, "full radial model turns an outbound bullet")
	t.eq(one_way_dir, away, "one-way model leaves an outbound bullet alone")
	t.that(absf(away.angle_to(full_dir)) > absf(away.angle_to(one_way_dir)), "the two models are observably different")


func _test_center_crossing(t: TestAssert) -> void:
	var field := _field(GravityFieldScript.MODEL_ONE_WAY, 1.0)
	var result: Dictionary = _simulate(field, field.center + Vector2(-40.0, 0.0), Vector2.RIGHT, 600, 2)
	t.that(bool(result.get("ok", false)), "one-way center crossing stays finite")
	t.that((result["position"] as Vector2).distance_to(field.center) > field.outer_radius,
		"one-way bullet exits the field after crossing")
	# The full radial model is not assumed unusable; record its orbit instead.
	var full := _field(GravityFieldScript.MODEL_RADIAL_FULL, 2.0)
	var full_result: Dictionary = _simulate(full, full.center + Vector2(-40.0, 0.0), Vector2.RIGHT, 600, 2)
	t.that(bool(full_result.get("ok", false)), "full radial center crossing stays finite")
	print("[GravityFieldTest] full radial after 600 ticks distance=%.1f" % [
		(full_result["position"] as Vector2).distance_to(full.center),
	])


func _test_rotation_equivariance(t: TestAssert) -> void:
	for model in GravityFieldScript.MODEL_IDS:
		var field := _field(model, 1.0)
		var start: Vector2 = field.center + Vector2(-120.0, 0.0)
		var direction := Vector2(0.25, 1.0).normalized()
		var plain: Dictionary = _simulate(field, start, direction, 180, 4)
		var rotated_start: Vector2 = field.center + (start - field.center).rotated(PI * 0.5)
		var rotated_direction: Vector2 = direction.rotated(PI * 0.5)
		var rotated: Dictionary = _simulate(field, rotated_start, rotated_direction, 180, 4)
		t.that(bool(plain.get("ok", false)) and bool(rotated.get("ok", false)), "%s rotation fixture stays valid" % model)
		var expected_pos: Vector2 = field.center + ((plain["position"] as Vector2) - field.center).rotated(PI * 0.5)
		t.that((rotated["position"] as Vector2).distance_to(expected_pos) <= 0.001, "%s position is rotation-equivariant" % model)
		var expected_dir: Vector2 = (plain["direction"] as Vector2).rotated(PI * 0.5)
		t.that((rotated["direction"] as Vector2).distance_to(expected_dir) <= 0.0001, "%s direction is rotation-equivariant" % model)


func _test_zero_and_non_unit(t: TestAssert) -> void:
	var field := _field(GravityFieldScript.MODEL_RADIAL_FULL, 1.0)
	var pos: Vector2 = field.center + Vector2(50.0, 0.0)
	var zero: Dictionary = field.step_direction(Vector2.ZERO, pos, DT, 0)
	t.that(not bool(zero.get("ok", true)), "zero direction is rejected, not repaired")
	t.eq(zero.get("direction", Vector2.ONE), Vector2.ZERO, "zero direction is returned unchanged")
	var non_unit := Vector2(2.0, 0.0)
	var non_unit_result: Dictionary = field.step_direction(non_unit, pos, DT, 0)
	t.that(not bool(non_unit_result.get("ok", true)), "non-unit direction is rejected by the diagnostic API")
	t.eq(field.turn_direction(non_unit, pos, DT, 0), non_unit, "the hot path leaves a non-unit direction unchanged")
	var invalid := Vector2(INF, 0.0)
	t.that(not bool(field.step_direction(invalid, pos, DT, 0).get("ok", true)), "non-finite direction is rejected")


func _test_rates(t: TestAssert) -> void:
	for model in GravityFieldScript.MODEL_IDS:
		var turns: Array[float] = []
		for rate in [0.5, 1.0, 2.0]:
			var field := _field(model, rate)
			var pos: Vector2 = field.center + Vector2(field.outer_radius * 0.5, 0.0)
			var result: Dictionary = _simulate(field, pos, Vector2.UP, 120, 1)
			turns.append(absf(Vector2.UP.angle_to(result["direction"])))
		t.that(turns[0] < turns[1] and turns[1] < turns[2], "%s 0.5 < 1.0 < 2.0 rad/s produce increasing turn" % model)


func _test_gameplay_metrics(t: TestAssert) -> void:
	print("[GravityFieldTest] gameplay metrics (300 bullets, 600 ticks)")
	for model in GravityFieldScript.MODEL_IDS:
		for rate in [0.5, 1.0, 2.0]:
			var metrics: Dictionary = _swarm_metrics(model, rate)
			print("[GravityFieldTest] model=%s rate=%.1f entered=%d exits=%d orbit_end=%d crossings=%d mean_turn=%.3f" % [
				model, rate, int(metrics["entered"]), int(metrics["exits"]),
				int(metrics["orbit_end"]), int(metrics["center_crossings"]), float(metrics["mean_turn"]),
			])
	var one_way: Dictionary = _swarm_metrics(GravityFieldScript.MODEL_ONE_WAY, 2.0)
	var full: Dictionary = _swarm_metrics(GravityFieldScript.MODEL_RADIAL_FULL, 2.0)
	t.that(int(one_way["exits"]) >= int(full["exits"]), "the one-way model lets at least as many bullets leave as the full model")
	t.that(float(full["mean_turn"]) >= float(one_way["mean_turn"]), "the full model executes at least as much total turning")


func _test_window_validation(t: TestAssert) -> void:
	var field := _field(GravityFieldScript.MODEL_ONE_WAY, 1.0)
	t.that(field.configure_window(100, 200, 300), "E3-B window configures")
	var preview: Dictionary = field.tick_window(100)
	t.that(bool(preview.get("preview", false)), "E3-B window announces the preview")
	var started: Dictionary = field.tick_window(200)
	t.that(bool(started.get("started", false)), "E3-B window starts at the apply tick")
	t.that(bool(field.active), "E3-B field is active after the start tick")
	var exported: Dictionary = field.export_state()
	var restored := GravityFieldScript.new()
	t.that(restored.import_state(exported, 250), "E3-B active window imports at an in-window tick")
	t.that(bool(restored.active), "E3-B import keeps the active state")
	var early := GravityFieldScript.new()
	t.that(not early.import_state(exported, 150), "E3-B an active field cannot be restored before its start")
	var string_radius: Dictionary = exported.duplicate(true)
	string_radius["outer_radius"] = "300"
	t.that(not restored.import_state(string_radius, 250), "E3-B string parameters are rejected")
	var infinite_radius: Dictionary = exported.duplicate(true)
	infinite_radius["outer_radius"] = INF
	t.that(not restored.import_state(infinite_radius, 250), "E3-B non-finite parameters are rejected")
	var float_tick: Dictionary = exported.duplicate(true)
	float_tick["apply_tick"] = 200.0
	t.that(not restored.import_state(float_tick, 250), "E3-B float ticks are rejected")
	var end_boundary = GravityFieldScript.new()
	t.that(end_boundary.import_state(exported, 300), "E3-B an active field at the end boundary is accepted")
	var ended_early: Dictionary = exported.duplicate(true)
	ended_early["active"] = false
	ended_early["ended"] = true
	t.that(not restored.import_state(ended_early, 250), "E3-B an ended field before its end tick is rejected")
	t.that(field.validate_geometry(600.0, 24.0), "E3-B field geometry matches a 600px map")
	var off_center := GravityFieldScript.new()
	off_center.setup(Vector2(100.0, 300.0), 300.0, 13.0, 1.0)
	t.that(not off_center.validate_geometry(600.0, 24.0), "E3-B an off-centre field is rejected")
	var too_wide := GravityFieldScript.new()
	too_wide.setup(CENTER, 600.0 * (GravityFieldScript.MAX_OUTER_RATIO + 0.05), 13.0, 1.0)
	t.that(not too_wide.validate_geometry(600.0, 24.0), "E3-C outer radius above the shared cap is rejected")
	var at_cap := GravityFieldScript.new()
	at_cap.setup(CENTER, 600.0 * GravityFieldScript.MAX_OUTER_RATIO, 13.0, 1.0)
	t.that(at_cap.validate_geometry(600.0, 24.0), "E3-C outer radius at the shared cap is accepted")
	var too_core := GravityFieldScript.new()
	too_core.setup(CENTER, 300.0, 24.0 * (GravityFieldScript.MAX_CORE_CELLS + 0.5), 1.0)
	t.that(not too_core.validate_geometry(600.0, 24.0), "E3-C core radius above the shared cell cap is rejected")


func _test_perf(t: TestAssert) -> void:
	print("[GravityFieldTest] grouped perf: per-tick raw samples, 300 bullets x 600 ticks")
	var scenarios: Array[String] = ["off", "full", "falloff", "dynamic"]
	var rows: Array[Dictionary] = []
	for scenario in scenarios:
		var model: String = GravityFieldScript.MODEL_ONE_WAY
		var field := _field(model, 1.0)
		var off: Dictionary = _measure_perf(field, false, scenario)
		var on: Dictionary = _measure_perf(field, true, scenario)
		rows.append({"label": "%s/one-way" % scenario, "on": on, "off": off})
		print("[GravityFieldTest] perf %-14s on avg=%.4fms p95=%.4fms max=%.4fms off avg=%.4fms delta=%.4fms min_in_field=%d" % [
			"%s/one-way" % scenario, float(on["avg"]), float(on["p95"]), float(on["max"]),
			float(off["avg"]), float(on["avg"]) - float(off["avg"]), int(on["min_in_field"]),
		])
		t.that(float(on["avg"]) < 2.0, "%s one-way stays under a loose 2 ms/tick budget" % scenario)
		if scenario != "off":
			t.eq(int(on["min_in_field"]), 300, "%s keeps all 300 bullets inside the field every tick" % scenario)
	var full_field := _field(GravityFieldScript.MODEL_RADIAL_FULL, 1.0)
	var full_off: Dictionary = _measure_perf(full_field, false, "full")
	var full_on: Dictionary = _measure_perf(full_field, true, "full")
	print("[GravityFieldTest] perf %-14s on avg=%.4fms p95=%.4fms max=%.4fms off avg=%.4fms delta=%.4fms min_in_field=%d" % [
		"full/full-radial", float(full_on["avg"]), float(full_on["p95"]), float(full_on["max"]),
		float(full_off["avg"]), float(full_on["avg"]) - float(full_off["avg"]), int(full_on["min_in_field"]),
	])
	t.that(float(full_on["avg"]) < 2.0, "full radial stays under a loose 2 ms/tick budget")
	t.eq(int(full_on["min_in_field"]), 300, "full radial keeps all 300 bullets inside the field every tick")


func _simulate(field: GravityField, position: Vector2, direction: Vector2, ticks: int, identity: int = 0) -> Dictionary:
	var pos: Vector2 = position
	var dir: Vector2 = direction.normalized()
	for tick in range(ticks):
		dir = field.turn_direction(dir, pos, DT, identity)
		if not dir.is_finite() or dir.length_squared() <= 0.000001:
			return {"ok": false, "error": "direction became invalid", "position": pos, "direction": dir}
		pos += dir * SPEED * DT
		if not pos.is_finite():
			return {"ok": false, "error": "position became invalid", "position": pos, "direction": dir}
	return {"ok": true, "position": pos, "direction": dir}


func _swarm_metrics(model: String, rate: float) -> Dictionary:
	var field := _field(model, rate)
	var count: int = 300
	var ticks: int = 600
	var positions: Array[Vector2] = []
	var directions: Array[Vector2] = []
	var was_inside: Array[bool] = []
	var crossed: Array[bool] = []
	for index in range(count):
		positions.append(field.center + Vector2(-field.outer_radius * 0.95, -90.0 + float(index % 30) * 6.0))
		directions.append(Vector2.RIGHT)
		was_inside.append(false)
		crossed.append(false)
	var entered: int = 0
	var center_crossings: int = 0
	var total_turn: float = 0.0
	for tick in range(ticks):
		for index in range(count):
			var pos: Vector2 = positions[index]
			var dir: Vector2 = directions[index]
			var before_distance: float = pos.distance_to(field.center)
			var new_dir: Vector2 = field.turn_direction(dir, pos, DT, index)
			total_turn += absf(dir.angle_to(new_dir))
			dir = new_dir
			pos += dir * SPEED * DT
			var after_distance: float = pos.distance_to(field.center)
			if not was_inside[index] and before_distance < field.outer_radius:
				was_inside[index] = true
				entered += 1
			if not crossed[index] and before_distance < field.core_radius + 1.0 and after_distance > before_distance:
				crossed[index] = true
				center_crossings += 1
			positions[index] = pos
			directions[index] = dir
	var exits: int = 0
	var orbit_end: int = 0
	for index in range(count):
		var distance: float = positions[index].distance_to(field.center)
		if was_inside[index] and distance > field.outer_radius:
			exits += 1
		if distance <= field.outer_radius:
			orbit_end += 1
	return {
		"entered": entered,
		"exits": exits,
		"orbit_end": orbit_end,
		"center_crossings": center_crossings,
		"mean_turn": total_turn / float(count * ticks),
	}


func _measure_perf(field: GravityField, enabled: bool, scenario: String) -> Dictionary:
	var count: int = 300
	var ticks: int = 600
	var positions: Array[Vector2] = []
	var directions: Array[Vector2] = []
	for index in range(count):
		var spawn: Dictionary = _scenario_spawn(field, scenario, index)
		positions.append(spawn["position"])
		directions.append(spawn["direction"])
	var tick_ms: Array[float] = []
	var min_in_field: int = count
	for tick in range(ticks):
		var started: int = Time.get_ticks_usec()
		var in_field: int = 0
		for index in range(count):
			var pos: Vector2 = positions[index]
			var dir: Vector2 = directions[index]
			if enabled:
				dir = field.turn_direction(dir, pos, DT, index)
			pos += dir * SPEED * DT
			if scenario != "off" and pos.distance_to(field.center) > field.outer_radius * 0.98:
				var spawn: Dictionary = _scenario_spawn(field, scenario, index)
				pos = spawn["position"]
				dir = spawn["direction"]
			positions[index] = pos
			directions[index] = dir
			if pos.distance_to(field.center) < field.outer_radius:
				in_field += 1
		tick_ms.append(float(Time.get_ticks_usec() - started) / 1000.0)
		min_in_field = mini(min_in_field, in_field)
	return {
		"avg": _avg(tick_ms),
		"p95": _p95(tick_ms),
		"max": _max(tick_ms),
		"min_in_field": min_in_field,
	}


func _scenario_spawn(field: GravityField, scenario: String, index: int) -> Dictionary:
	var spread: float = -90.0 + float(index % 30) * 6.0
	var offset: float = field.outer_radius * 0.5
	if scenario == "off":
		offset = field.outer_radius * 1.5
	elif scenario == "falloff":
		offset = field.outer_radius * 0.9
	elif scenario == "dynamic":
		offset = field.outer_radius * 0.95
	return {
		"position": field.center + Vector2(-offset, spread),
		"direction": Vector2.RIGHT,
	}


func _avg(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var total: float = 0.0
	for value in values:
		total += value
	return total / float(values.size())


func _max(values: Array[float]) -> float:
	var best: float = 0.0
	for value in values:
		best = maxf(best, value)
	return best


func _p95(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var sorted: Array[float] = values.duplicate()
	sorted.sort()
	var index: int = clampi(int(ceil(float(sorted.size()) * 0.95)) - 1, 0, sorted.size() - 1)
	return sorted[index]
