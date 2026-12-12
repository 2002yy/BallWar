extends SceneTree

# G5-E3-A controlled trajectory experiment for the pure gravity direction field.
# No production Bullet path is touched here.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const GravityFieldScript = preload("res://scripts/GravityField.gd")
const SPEED: float = 108.0
const DT: float = 1.0 / 60.0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[GravityFieldTest] pure field: range, turn cap, speed, center, symmetry")
	_test_range(t)
	_test_turn_cap_and_speed(t)
	_test_center_crossing(t)
	_test_rotation_equivariance(t)
	_test_zero_vector(t)
	_test_rates(t)
	_test_long_run(t)
	_test_perf(t)
	t.report("GravityFieldTest")
	quit(0 if t.failures.is_empty() else 1)


func _field(rate: float = 1.0) -> GravityField:
	var field := GravityFieldScript.new()
	var ok: bool = field.setup(Vector2(300.0, 300.0), 300.0, 13.0, rate)
	assert(ok)
	return field


func _simulate(field: GravityField, position: Vector2, direction: Vector2, ticks: int, identity: int = 0) -> Dictionary:
	var pos: Vector2 = position
	var dir: Vector2 = direction.normalized()
	for tick in range(ticks):
		var result: Dictionary = field.step_direction(dir, pos, DT, identity)
		if not bool(result.get("ok", false)):
			return {"ok": false, "error": str(result.get("error", "")), "position": pos, "direction": dir}
		dir = result["direction"]
		if not dir.is_finite() or dir.length_squared() <= 0.000001:
			return {"ok": false, "error": "direction became invalid", "position": pos, "direction": dir}
		pos += dir * SPEED * DT
		if not pos.is_finite():
			return {"ok": false, "error": "position became invalid", "position": pos, "direction": dir}
	return {"ok": true, "position": pos, "direction": dir}


func _test_range(t: TestAssert) -> void:
	var field := _field(2.0)
	var outside_pos: Vector2 = field.center + Vector2(field.outer_radius + 10.0, 0.0)
	var outside: Dictionary = field.step_direction(Vector2.UP, outside_pos, DT, 1)
	t.that(bool(outside.get("ok", false)), "outside step is valid")
	t.eq(float(outside.get("strength", -1.0)), 0.0, "outside radius has zero strength")
	t.eq(outside.get("direction", Vector2.ZERO), Vector2.UP, "outside radius changes no direction")

	var core_pos: Vector2 = field.center + Vector2(field.core_radius * 0.5, 0.0)
	var core: Dictionary = field.step_direction(Vector2.UP, core_pos, DT, 1)
	t.eq(float(core.get("strength", -1.0)), 0.0, "core dead zone has zero strength")
	t.eq(core.get("direction", Vector2.ZERO), Vector2.UP, "core dead zone changes no direction")

	var edge_pos: Vector2 = field.center + Vector2(field.outer_radius * 0.95, 0.0)
	var edge: Dictionary = field.step_direction(Vector2.UP, edge_pos, DT, 1)
	t.gt(float(edge.get("strength", 0.0)), 0.0, "edge falloff is positive inside the field")
	t.that(float(edge.get("strength", 1.0)) < 1.0, "edge falloff is weaker than the full field")


func _test_turn_cap_and_speed(t: TestAssert) -> void:
	var field := _field(2.0)
	var pos: Vector2 = field.center + Vector2(field.outer_radius * 0.5, 0.0)
	var result: Dictionary = field.step_direction(Vector2.UP, pos, DT, 1)
	var max_turn: float = field.turn_rate * DT
	t.that(float(result.get("turned", 999.0)) > max_turn, "fixture starts with a larger angle than the cap")
	var new_dir: Vector2 = result["direction"]
	t.that(absf(Vector2.UP.angle_to(new_dir)) <= max_turn + 0.0001, "single-step turn stays under the cap")
	var next_pos: Vector2 = pos + new_dir * SPEED * DT
	t.that(absf((next_pos - pos).length() - SPEED * DT) <= 0.0001, "position step keeps constant speed")


func _test_center_crossing(t: TestAssert) -> void:
	var field := _field(1.0)
	var result: Dictionary = _simulate(field, field.center + Vector2(-40.0, 0.0), Vector2.RIGHT, 600, 2)
	t.that(bool(result.get("ok", false)), "center crossing stays finite")
	var end_pos: Vector2 = result["position"]
	t.that(end_pos.distance_to(field.center) > field.core_radius, "bullet leaves the core after crossing")
	t.that(end_pos.distance_to(field.center) > field.outer_radius, "radial bullet eventually exits the field")
	t.that(result["direction"].is_finite(), "center crossing keeps a finite direction")


func _test_rotation_equivariance(t: TestAssert) -> void:
	var field := _field(1.0)
	var start: Vector2 = field.center + Vector2(-120.0, 0.0)
	var direction := Vector2(0.25, 1.0).normalized()
	var plain: Dictionary = _simulate(field, start, direction, 180, 4)
	var rotated_start: Vector2 = field.center + (start - field.center).rotated(PI * 0.5)
	var rotated_direction: Vector2 = direction.rotated(PI * 0.5)
	var rotated: Dictionary = _simulate(field, rotated_start, rotated_direction, 180, 4)
	t.that(bool(plain.get("ok", false)) and bool(rotated.get("ok", false)), "rotation fixture stays valid")
	var expected_pos: Vector2 = field.center + ((plain["position"] as Vector2) - field.center).rotated(PI * 0.5)
	t.that((rotated["position"] as Vector2).distance_to(expected_pos) <= 0.001, "position is rotation-equivariant")
	var expected_dir: Vector2 = (plain["direction"] as Vector2).rotated(PI * 0.5)
	t.that((rotated["direction"] as Vector2).distance_to(expected_dir) <= 0.0001, "direction is rotation-equivariant")


func _test_zero_vector(t: TestAssert) -> void:
	var field := _field(1.0)
	var result: Dictionary = field.step_direction(Vector2.ZERO, field.center + Vector2(50.0, 0.0), DT, 0)
	t.that(not bool(result.get("ok", true)), "zero direction is rejected, not repaired")
	t.eq(result.get("direction", Vector2.ONE), Vector2.ZERO, "zero direction is returned unchanged")
	var invalid := Vector2(INF, 0.0)
	var invalid_result: Dictionary = field.step_direction(invalid, field.center + Vector2(50.0, 0.0), DT, 0)
	t.that(not bool(invalid_result.get("ok", true)), "non-finite direction is rejected")


func _test_rates(t: TestAssert) -> void:
	var turns: Array[float] = []
	for rate in [0.5, 1.0, 2.0]:
		var field := _field(rate)
		var pos: Vector2 = field.center + Vector2(field.outer_radius * 0.5, 0.0)
		var result: Dictionary = _simulate(field, pos, Vector2.UP, 120, 1)
		turns.append(absf(Vector2.UP.angle_to(result["direction"])))
	t.that(turns[0] < turns[1] and turns[1] < turns[2], "0.5 < 1.0 < 2.0 rad/s produce increasing turn")


func _test_long_run(t: TestAssert) -> void:
	var field := _field(2.0)
	var result: Dictionary = _simulate(field, field.center + Vector2(-100.0, 40.0), Vector2(1.0, 0.2).normalized(), 3600, 7)
	t.that(bool(result.get("ok", false)), "3600-tick trajectory stays finite")
	t.that((result["direction"] as Vector2).is_finite(), "long-run direction is finite")


func _test_perf(t: TestAssert) -> void:
	var field := _field(1.0)
	var on_samples: Array[float] = []
	var off_samples: Array[float] = []
	for round_index in range(3):
		off_samples.append(_measure_round(field, false))
		on_samples.append(_measure_round(field, true))
	var on_avg: float = _avg(on_samples)
	var off_avg: float = _avg(off_samples)
	print("[GravityFieldTest] perf pure steps 300x600 on avg=%.3fms p95=%.3fms max=%.3fms; off avg=%.3fms; delta=%.3fms" % [
		on_avg, _p95(on_samples), _max(on_samples), off_avg, on_avg - off_avg,
	])
	t.that(on_avg >= off_avg, "field-on pure steps are not faster than field-off")
	t.that(on_avg < 2.0, "field-on pure steps stay under a loose 2 ms/tick budget")


func _measure_round(field: GravityField, enabled: bool) -> float:
	var positions: Array[Vector2] = []
	var directions: Array[Vector2] = []
	for identity in range(300):
		positions.append(field.center + Vector2(-200.0 + float(identity % 20) * 16.0, -120.0 + float(identity / 20) * 16.0))
		directions.append(Vector2(1.0, 0.2).normalized())
	var tick_us: Array[float] = []
	for tick in range(600):
		var started: int = Time.get_ticks_usec()
		for index in range(300):
			var direction: Vector2 = directions[index]
			var position: Vector2 = positions[index]
			if enabled:
				var result: Dictionary = field.step_direction(direction, position, DT, index)
				if bool(result.get("ok", false)):
					direction = result["direction"]
			directions[index] = direction
			positions[index] = position + direction * SPEED * DT
		tick_us.append(float(Time.get_ticks_usec() - started) / 1000.0)
	return _avg(tick_us)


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
