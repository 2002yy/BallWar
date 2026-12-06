extends Node2D
class_name BulletPool

# Presentation-only G3 feedback. No state is written back into collision,
# scoring, RNG or step order.
signal bullets_collided(point: Vector2, first_faction: int, second_faction: int)
signal bullet_reached_enemy_cell(faction_id: int)

var match_random: MatchRandom

var inactive_bullets: Array = []
var active_bullets: Array = []
var active_bullet_indices: Dictionary = {}
# 稳定推进顺序：按生成序号追加，回收时置空，失效过多再压缩。
var step_order: Array = []
var step_holes: int = 0
var next_spawn_serial: int = 1
var controlled_mode: bool = true
var step_calls: int = 0
# G3-A debug experiment only. Classic matches keep this false and use the
# original one-bullet-at-a-time path unchanged.
var bullet_collision_enabled: bool = false
var bullet_collision_pairs_total: int = 0
var bullet_collision_pairs_last_tick: int = 0
var bullet_collision_candidates_last_tick: int = 0
var bullet_collision_candidates_total: int = 0
# Debug-lab only. Classic matches never set this, so Bullet skips the
# per-capture metric signal on the production hot path.
var lab_metrics_enabled: bool = false
const STEP_ORDER_COMPACT_HOLES: int = 64
var peak_active_count: int = 0
var visual_pressure_update_timer: float = 0.0
var trail_layer
var tracked_turrets: Dictionary = {}
var tracked_queue_by_entity: Dictionary = {}
var tracked_queue_total: int = 0
var bullet_trail_segments: Dictionary = {}
var trail_segments_total: int = 0
var perf_elapsed: float = 0.0
var spawned_bullets_this_second: int = 0
var spawned_bullets_per_second: int = 0
var recycled_bullets_this_second: int = 0
var recycled_bullets_per_second: int = 0
var expired_bullets_this_second: int = 0
var expired_bullets_per_second: int = 0
# 累积计数只用于验收记录，不参与模拟哈希。
var recycled_bullets_total: int = 0
var expired_bullets_total: int = 0
var last_visual_profile: Dictionary = {
	"simple_draw": false,
	"reduce_visual_effects": false,
	"trail_points": 0,
	"trail_pressure_level": "none",
	"trail_pressure_severity": 0,
	"trail_degrade_reason": "none",
}

const VISUAL_PRESSURE_UPDATE_INTERVAL: float = 0.35
const PRIORITY: Dictionary = {
	"none": 0,
	"queue_high": 1,
	"active_bullets_high": 2,
	"trail_redraw_high": 3,
	"trail_segments_high": 4,
	"fps_low": 5,
}

func _process(delta: float) -> void:
	visual_pressure_update_timer -= delta
	if visual_pressure_update_timer <= 0.0:
		visual_pressure_update_timer = VISUAL_PRESSURE_UPDATE_INTERVAL
		update_visual_pressure()

	perf_elapsed += delta
	if perf_elapsed >= 1.0:
		spawned_bullets_per_second = spawned_bullets_this_second
		recycled_bullets_per_second = recycled_bullets_this_second
		expired_bullets_per_second = expired_bullets_this_second
		spawned_bullets_this_second = 0
		recycled_bullets_this_second = 0
		expired_bullets_this_second = 0
		perf_elapsed = 0.0

func set_trail_layer(new_trail_layer) -> void:
	trail_layer = new_trail_layer
	if trail_layer != null and is_instance_valid(trail_layer) and trail_layer.has_method("setup"):
		trail_layer.setup(self )

func set_tracked_turrets(turret_map: Dictionary) -> void:
	# Rebuild only at the existing initialization/restore boundary. Snapshot
	# bindings so changing a caller's live target map cannot lose connections.
	var bindings: Dictionary = turret_map.duplicate()
	_disconnect_tracked_turrets()
	tracked_turrets = {}
	tracked_queue_by_entity.clear()
	tracked_queue_total = 0
	for entity_id in bindings:
		track_turret(entity_id, bindings[entity_id])


func track_turret(entity_id: int, turret) -> bool:
	# Adding a new combat entity must not refresh other turrets' throttled
	# progress caches, which are simulation state in the classic save format.
	# Classic callers still use faction keys 0..3; entity maps use stable IDs.
	if entity_id < 0 or not is_instance_valid(turret) or tracked_turrets.has(entity_id) or tracked_turrets.values().has(turret):
		return false
	tracked_turrets[entity_id] = turret
	var remaining: int = int(turret.get("burst_remaining"))
	tracked_queue_by_entity[entity_id] = remaining
	tracked_queue_total += remaining
	var progress_callable: Callable = Callable(self, "_on_tracked_turret_burst_progress").bind(entity_id)
	turret.burst_progress.connect(progress_callable)
	return true

func spawn_bullet(faction_id: int, pos: Vector2, dir: Vector2, battlefield, target_turrets: Dictionary = {}):
	var max_active: int = GameConfig.get_max_active_bullets()
	while active_bullets.size() >= max_active and active_bullets.size() > 0:
		var oldest_bullet = _get_oldest_active_bullet()
		if oldest_bullet == null:
			prune_invalid_bullets()
			oldest_bullet = _get_oldest_active_bullet()
		if oldest_bullet == null:
			break
		recycle_bullet(oldest_bullet)

	var bullet = _obtain_bullet_with_visual_profile()
	var random_source: RandomNumberGenerator = null
	if match_random != null:
		random_source = match_random.get_stream(MatchRandom.Stream.PROJECTILE, faction_id)
	bullet.setup(faction_id, pos, dir, battlefield, target_turrets, random_source)
	bullet.activate()
	return _finalize_spawned_bullet(bullet)

func spawn_bullet_from_state(state: Dictionary, battlefield, target_turrets: Dictionary = {}):
	var max_active: int = GameConfig.get_max_active_bullets()
	while active_bullets.size() >= max_active and active_bullets.size() > 0:
		var oldest_bullet = _get_oldest_active_bullet()
		if oldest_bullet == null:
			prune_invalid_bullets()
			oldest_bullet = _get_oldest_active_bullet()
		if oldest_bullet == null:
			break
		recycle_bullet(oldest_bullet)

	var bullet = _obtain_bullet_with_visual_profile()
	bullet.restore_from_state(state, battlefield, target_turrets)
	bullet.activate()
	return _finalize_spawned_bullet(bullet, false)

func update_visual_pressure() -> void:
	var visual_profile: Dictionary = _resolve_visual_profile(active_bullets.size())
	last_visual_profile = visual_profile.duplicate(true)
	var use_simple_draw: bool = bool(visual_profile.get("simple_draw", false))
	var use_reduced_effects: bool = bool(visual_profile.get("reduce_visual_effects", false))
	var trail_points: int = int(visual_profile.get("trail_points", GameConfig.get_normal_trail_points()))

	for bullet in active_bullets:
		if bullet != null and is_instance_valid(bullet) and bullet.is_active:
			bullet.configure_visuals(use_simple_draw, use_reduced_effects, trail_points)

func _ready() -> void:
	set_physics_process(controlled_mode)


func _physics_process(_delta: float) -> void:
	if not controlled_mode:
		return
	step_controlled(MatchClock.STEP_SECONDS)


# A 移动 → A 结算 → B 移动 → B 结算，按生成序号顺序。
# 同一物理帧内生成的炮弹从下一帧才开始推进，避免“谁先被树调用”的隐式差异。
func step_controlled(delta: float) -> void:
	step_calls += 1
	if active_bullets.is_empty():
		step_order.clear()
		step_holes = 0
		bullet_collision_pairs_last_tick = 0
		bullet_collision_candidates_last_tick = 0
		return
	if bullet_collision_enabled:
		# G3-A is a no-wall experiment. If a fortress is present, keep the
		# proven classic path instead of predicting past a dynamic wall.
		var first_bullet = active_bullets[0]
		var first_field = first_bullet.battlefield if first_bullet != null and is_instance_valid(first_bullet) else null
		if first_field != null and first_field.fortress == null:
			_step_controlled_with_bullet_collisions(delta)
			return
	bullet_collision_pairs_last_tick = 0
	bullet_collision_candidates_last_tick = 0
	var frame: int = Engine.get_physics_frames()
	for index in range(step_order.size()):
		var bullet = step_order[index]
		if bullet == null or not is_instance_valid(bullet) or not bullet.is_active:
			continue
		if bullet.spawn_frame == frame:
			continue
		bullet.step_tick(delta)
	if step_holes > STEP_ORDER_COMPACT_HOLES:
		_compact_step_order()


# G3-A two-phase tick:
#   1. collect bullets that may advance and compute a side-effect-free plan
#   2. resolve enemy-bullet contacts with continuous relative motion
#   3. recycle canceled bullets, then submit survivors in spawn order
#   4. emit presentation signals only after simulation state has settled
# This keeps the classic path above byte-for-byte separate.
#
# identity = spawn_serial for this tick. Instance ids are only a node handle;
# the pool reuses nodes and deactivate() clears the serial, so a recycled node
# can never be mistaken for the bullet that was collected here.
func _step_controlled_with_bullet_collisions(delta: float) -> void:
	var frame: int = Engine.get_physics_frames()
	var entries: Array = []
	for index in range(step_order.size()):
		var bullet = step_order[index]
		if bullet == null or not is_instance_valid(bullet) or not bullet.is_active:
			continue
		if bullet.spawn_frame == frame:
			continue
		# Classic increments age before planning; use the same age here so an
		# untouched bullet plans an identical bounce direction on both paths.
		var planning_age: float = float(bullet.age) + delta
		var will_expire: bool = planning_age >= GameConfig.BULLET_MAX_LIFETIME
		var planned: bool = false
		if not will_expire:
			planned = bullet.plan_step(delta, planning_age)
		entries.append({
			"bullet": bullet,
			"serial": int(bullet.spawn_serial),
			"planned": planned,
			"planning_age": planning_age,
			"expire": will_expire,
		})

	var pairs: Array = _find_bullet_collision_pairs(entries)
	var canceled: Dictionary = {}
	for pair in pairs:
		canceled[int(pair["first_serial"])] = true
		canceled[int(pair["second_serial"])] = true

	# Settle every cancellation before moving survivors, so no survivor can
	# observe a half-finished pair.
	for entry in entries:
		var bullet = entry["bullet"]
		if bullet == null or not is_instance_valid(bullet) or not bullet.is_active:
			continue
		if int(bullet.spawn_serial) != int(entry["serial"]):
			continue
		if canceled.has(int(entry["serial"])):
			recycle_bullet(bullet)

	for entry in entries:
		var bullet = entry["bullet"]
		if bullet == null or not is_instance_valid(bullet) or not bullet.is_active:
			continue
		# Identity must still be the bullet collected at the start of this tick.
		if int(bullet.spawn_serial) != int(entry["serial"]):
			continue
		bullet.age = float(entry["planning_age"])
		if bool(entry["expire"]):
			notify_bullet_expired()
			bullet._despawn()
			continue
		if not bool(entry["planned"]) or not bullet.has_plan():
			bullet._despawn()
			continue
		bullet.apply_planned_step(delta)

	# Presentation last: listeners may add visuals, never simulation state.
	for pair in pairs:
		bullets_collided.emit(
			Vector2(pair["point"]),
			int(pair["first_faction"]),
			int(pair["second_faction"])
		)

	if step_holes > STEP_ORDER_COMPACT_HOLES:
		_compact_step_order()


func _find_bullet_collision_pairs(entries: Array) -> Array:
	var candidates: Array = []
	var radius_sum: float = GameConfig.BULLET_RADIUS * 2.0
	for i in range(entries.size()):
		var first: Dictionary = entries[i]
		if bool(first["expire"]) or not bool(first["planned"]):
			continue
		var first_bullet = first["bullet"]
		if int(first_bullet.faction_id) < 0:
			continue
		var first_start: Vector2 = first_bullet.plan_start_local()
		var first_delta: Vector2 = first_bullet.plan_end_local() - first_start
		for j in range(i + 1, entries.size()):
			var second: Dictionary = entries[j]
			if bool(second["expire"]) or not bool(second["planned"]):
				continue
			var second_bullet = second["bullet"]
			if int(second_bullet.faction_id) < 0:
				continue
			if int(first_bullet.faction_id) == int(second_bullet.faction_id):
				continue
			var second_start: Vector2 = second_bullet.plan_start_local()
			var second_delta: Vector2 = second_bullet.plan_end_local() - second_start
			var t: float = BulletCollision.first_contact_time(
				first_start, first_delta, second_start, second_delta, radius_sum
			)
			if t < 0.0:
				continue
			var first_serial: int = int(first["serial"])
			var second_serial: int = int(second["serial"])
			candidates.append({
				"first_serial": first_serial,
				"second_serial": second_serial,
				"first_faction": int(first_bullet.faction_id),
				"second_faction": int(second_bullet.faction_id),
				"point": first_start + first_delta * t,
				"contact_key": BulletCollision.contact_key(t),
				"min_serial": mini(first_serial, second_serial),
				"max_serial": maxi(first_serial, second_serial),
			})
	bullet_collision_candidates_last_tick = candidates.size()
	bullet_collision_candidates_total += candidates.size()
	if candidates.is_empty():
		bullet_collision_pairs_last_tick = 0
		return []
	candidates.sort_custom(_sort_collision_candidate)
	var pairs: Array = []
	var canceled: Dictionary = {}
	for candidate in candidates:
		if canceled.has(int(candidate["first_serial"])) or canceled.has(int(candidate["second_serial"])):
			continue
		canceled[int(candidate["first_serial"])] = true
		canceled[int(candidate["second_serial"])] = true
		pairs.append(candidate)
	bullet_collision_pairs_last_tick = pairs.size()
	bullet_collision_pairs_total += pairs.size()
	return pairs


func _sort_collision_candidate(first: Dictionary, second: Dictionary) -> bool:
	if int(first["contact_key"]) != int(second["contact_key"]):
		return int(first["contact_key"]) < int(second["contact_key"])
	if int(first["min_serial"]) != int(second["min_serial"]):
		return int(first["min_serial"]) < int(second["min_serial"])
	return int(first["max_serial"]) < int(second["max_serial"])


func set_controlled_mode(value: bool) -> void:
	controlled_mode = value
	set_physics_process(value)
	for bullet in active_bullets:
		if bullet != null and is_instance_valid(bullet):
			bullet.set_controlled(value)


func _drop_from_step_order(bullet) -> void:
	var index: int = int(bullet.step_index)
	if index >= 0 and index < step_order.size() and step_order[index] == bullet:
		step_order[index] = null
		step_holes += 1
	bullet.step_index = -1


func _compact_step_order() -> void:
	var compacted: Array = []
	for bullet in step_order:
		if bullet != null and is_instance_valid(bullet) and bullet.is_active:
			bullet.step_index = compacted.size()
			compacted.append(bullet)
	step_order = compacted
	step_holes = 0


func recycle_bullet(bullet) -> void:
	if bullet == null:
		return
	_drop_from_step_order(bullet)
	_remove_active_bullet_fast(bullet)
	_unregister_active_bullet(bullet)
	if inactive_bullets.find(bullet) < 0:
		inactive_bullets.append(bullet)
	recycled_bullets_this_second += 1
	recycled_bullets_total += 1
	bullet.deactivate()
	if trail_layer != null and is_instance_valid(trail_layer) and trail_layer.has_method("request_trail_redraw"):
		trail_layer.request_trail_redraw()

func clear_active() -> void:
	var copy: Array = active_bullets.duplicate()
	for bullet in copy:
		recycle_bullet(bullet)

func get_active_bullets() -> Array:
	var result: Array = []
	for bullet in active_bullets:
		if bullet != null and is_instance_valid(bullet) and bullet.is_active:
			result.append(bullet)
	return result

func prune_invalid_bullets() -> void:
	var removed_any: bool = false
	for i in range(active_bullets.size() - 1, -1, -1):
		var b = active_bullets[i]
		if b == null or not is_instance_valid(b) or not b.is_active:
			_remove_active_bullet_at(i)
			removed_any = true
	if removed_any:
		_rebuild_active_bullet_indices()
	_compact_active_spawn_order()

func get_active_count() -> int:
	return active_bullets.size()

func get_peak_active_count() -> int:
	return peak_active_count

func reset_stats() -> void:
	peak_active_count = 0
	bullet_collision_pairs_total = 0
	bullet_collision_pairs_last_tick = 0
	bullet_collision_candidates_last_tick = 0
	bullet_collision_candidates_total = 0

func get_tracked_queue_total() -> int:
	return tracked_queue_total

func estimate_trail_segments() -> int:
	return trail_segments_total

func get_debug_metrics() -> Dictionary:
	var visual_profile: Dictionary = _get_current_visual_profile()
	return {
		"active_bullets": get_active_count(),
		"tracked_queue_total": get_tracked_queue_total(),
		"step_order_size": step_order.size(),
		"step_holes": step_holes,
		"step_calls": step_calls,
		"controlled_mode": controlled_mode,
		"bullet_collision_enabled": bullet_collision_enabled,
		"lab_metrics_enabled": lab_metrics_enabled,
		"bullet_collision_pairs_total": bullet_collision_pairs_total,
		"bullet_collision_pairs_last_tick": bullet_collision_pairs_last_tick,
		"bullet_collision_candidates_last_tick": bullet_collision_candidates_last_tick,
		"bullet_collision_candidates_total": bullet_collision_candidates_total,
		"next_spawn_serial": next_spawn_serial,
		"spawned_bullets_per_second": spawned_bullets_per_second,
		"recycled_bullets_per_second": recycled_bullets_per_second,
		"expired_bullets_per_second": expired_bullets_per_second,
		"trail_segments_estimate": estimate_trail_segments(),
		"trail_pressure_level": str(visual_profile.get("trail_pressure_level", "none")),
		"trail_pressure_severity": int(visual_profile.get("trail_pressure_severity", 0)),
		"trail_budget_active": int(visual_profile.get("trail_points", GameConfig.get_normal_trail_points())) > 0,
		"trail_degrade_reason": str(visual_profile.get("trail_degrade_reason", "none")),
		"current_fps": floori(Engine.get_frames_per_second()),
		"draw_calls": _read_draw_calls_monitor(),
		"visible_canvas_items_estimate": _estimate_visible_canvas_items(),
	}

func notify_bullet_expired() -> void:
	expired_bullets_this_second += 1
	expired_bullets_total += 1


func notify_bullet_reached_enemy_cell(faction_id: int) -> void:
	# Presentation-only lab metric; never feeds collision, scoring or RNG.
	bullet_reached_enemy_cell.emit(faction_id)

func notify_bullet_trail_changed(bullet, new_segments: int) -> void:
	if bullet == null or not is_instance_valid(bullet):
		return
	var bullet_id: int = bullet.get_instance_id()
	var previous_segments: int = int(bullet_trail_segments.get(bullet_id, 0))
	var next_segments: int = maxi(0, new_segments)
	if previous_segments == next_segments:
		return
	trail_segments_total += next_segments - previous_segments
	if next_segments <= 0:
		bullet_trail_segments.erase(bullet_id)
	else:
		bullet_trail_segments[bullet_id] = next_segments

func get_trail_pressure_state() -> Dictionary:
	return _get_current_visual_profile().duplicate(true)

func _get_current_visual_profile() -> Dictionary:
	if last_visual_profile.is_empty():
		last_visual_profile = _resolve_visual_profile(active_bullets.size())
	return last_visual_profile

func _resolve_visual_profile(active_count: int) -> Dictionary:
	var fps: int = floori(Engine.get_frames_per_second())
	var queue_total: int = get_tracked_queue_total()
	var trail_segments: int = estimate_trail_segments()
	var trail_redraws: int = 0
	if trail_layer != null and is_instance_valid(trail_layer) and trail_layer.has_method("get_debug_metrics"):
		trail_redraws = int(trail_layer.get_debug_metrics().get("redraw_calls_per_second", 0))

	var severity: int = 0
	var reason: String = "none"

	if active_count >= GameConfig.get_force_simple_threshold():
		severity = 3
		reason = _prefer_reason(reason, "active_bullets_high", 3, severity)
	elif active_count >= GameConfig.get_high_pressure_threshold():
		severity = maxi(severity, 2)
		reason = _prefer_reason(reason, "active_bullets_high", 2, severity)
	elif active_count >= GameConfig.get_mid_pressure_threshold():
		severity = maxi(severity, 1)
		reason = _prefer_reason(reason, "active_bullets_high", 1, severity)

	if queue_total >= 1500:
		severity = maxi(severity, 3)
		reason = _prefer_reason(reason, "queue_high", 3, severity)
	elif queue_total >= 1000:
		severity = maxi(severity, 2)
		reason = _prefer_reason(reason, "queue_high", 2, severity)
	elif queue_total >= 500:
		severity = maxi(severity, 1)
		reason = _prefer_reason(reason, "queue_high", 1, severity)

	if trail_segments >= GameConfig.get_trail_extreme_segments_threshold():
		severity = maxi(severity, 3)
		reason = _prefer_reason(reason, "trail_segments_high", 3, severity)
	elif trail_segments >= GameConfig.get_trail_high_segments_threshold():
		severity = maxi(severity, 2)
		reason = _prefer_reason(reason, "trail_segments_high", 2, severity)
	elif trail_segments >= GameConfig.get_trail_mid_segments_threshold():
		severity = maxi(severity, 1)
		reason = _prefer_reason(reason, "trail_segments_high", 1, severity)

	if fps > 0:
		if fps < GameConfig.get_trail_extreme_fps_threshold():
			severity = maxi(severity, 3)
			reason = _prefer_reason(reason, "fps_low", 3, severity)
		elif fps < GameConfig.get_trail_high_fps_threshold():
			severity = maxi(severity, 2)
			reason = _prefer_reason(reason, "fps_low", 2, severity)
		elif fps < GameConfig.get_trail_mid_fps_threshold():
			severity = maxi(severity, 1)
			reason = _prefer_reason(reason, "fps_low", 1, severity)

	if trail_redraws >= GameConfig.get_trail_extreme_redraws_threshold():
		severity = maxi(severity, 3)
		reason = _prefer_reason(reason, "trail_redraw_high", 3, severity)
	elif trail_redraws >= GameConfig.get_trail_high_redraws_threshold():
		severity = maxi(severity, 2)
		reason = _prefer_reason(reason, "trail_redraw_high", 2, severity)
	elif trail_redraws >= GameConfig.get_trail_mid_redraws_threshold():
		severity = maxi(severity, 1)
		reason = _prefer_reason(reason, "trail_redraw_high", 1, severity)

	var trail_points: int = GameConfig.get_normal_trail_points()
	var use_reduced_effects: bool = severity >= 1
	var use_simple_draw: bool = severity >= 3 or active_count >= GameConfig.get_force_simple_threshold()
	match severity:
		3:
			trail_points = 0
		2:
			trail_points = GameConfig.get_high_trail_points()
		1:
			trail_points = GameConfig.get_mid_trail_points()
		_:
			if active_count >= GameConfig.get_high_pressure_threshold():
				trail_points = GameConfig.get_high_trail_points()
			elif active_count >= GameConfig.get_mid_pressure_threshold():
				trail_points = GameConfig.get_mid_trail_points()

	return {
		"simple_draw": use_simple_draw,
		"reduce_visual_effects": use_reduced_effects,
		"trail_points": maxi(trail_points, 0),
		"trail_pressure_level": _severity_to_level(severity),
		"trail_pressure_severity": severity,
		"trail_degrade_reason": reason,
	}

func _severity_to_level(severity: int) -> String:
	match severity:
		3:
			return "extreme"
		2:
			return "high"
		1:
			return "mid"
		_:
			return "none"

func _read_draw_calls_monitor() -> int:
	for monitor_name in ["RENDER_TOTAL_DRAW_CALLS_IN_FRAME", "RENDER_TOTAL_PRIMITIVES_IN_FRAME"]:
		var monitor_value = _try_get_performance_monitor(monitor_name)
		if monitor_value != null:
			return int(monitor_value)
	return -1

func _try_get_performance_monitor(constant_name: String):
	if not ClassDB.class_has_integer_constant("Performance", constant_name):
		return null
	var monitor_id: int = ClassDB.class_get_integer_constant("Performance", constant_name)
	return Performance.get_monitor(monitor_id)

func _estimate_visible_canvas_items() -> int:
	return get_active_count() + estimate_trail_segments()

func _disconnect_tracked_turrets() -> void:
	for entity_id in tracked_turrets:
		var turret = tracked_turrets[entity_id]
		if not is_instance_valid(turret):
			continue
		var progress_callable: Callable = Callable(self, "_on_tracked_turret_burst_progress").bind(entity_id)
		if turret.burst_progress.is_connected(progress_callable):
			turret.burst_progress.disconnect(progress_callable)

func _on_tracked_turret_burst_progress(_faction_id, remaining, entity_id: int) -> void:
	if not tracked_queue_by_entity.has(entity_id):
		return
	var previous_remaining: int = int(tracked_queue_by_entity[entity_id])
	var next_remaining: int = maxi(0, int(remaining))
	if previous_remaining == next_remaining:
		return
	tracked_queue_total += next_remaining - previous_remaining
	tracked_queue_by_entity[entity_id] = next_remaining

func _register_active_bullet(bullet) -> void:
	if bullet == null or not is_instance_valid(bullet):
		return
	var current_segments: int = 0
	if bullet.has_method("get_trail_segment_count"):
		current_segments = int(bullet.get_trail_segment_count())
	else:
		current_segments = maxi(0, bullet.trail_points.size() - 1)
	notify_bullet_trail_changed(bullet, current_segments)

func _unregister_active_bullet(bullet) -> void:
	if bullet == null:
		return
	notify_bullet_trail_changed(bullet, 0)

func _obtain_bullet_with_visual_profile():
	var bullet
	if inactive_bullets.size() > 0:
		bullet = inactive_bullets.pop_back()
	else:
		bullet = Bullet.new()
		bullet.pool = self
		add_child(bullet)

	var visual_profile: Dictionary = _resolve_visual_profile(active_bullets.size())
	last_visual_profile = visual_profile.duplicate(true)
	bullet.pool = self
	if bullet.has_method("set_trail_layer"):
		bullet.set_trail_layer(trail_layer)
	bullet.simple_draw = bool(visual_profile.get("simple_draw", false))
	bullet.reduce_visual_effects = bool(visual_profile.get("reduce_visual_effects", false))
	bullet.trail_max_points = int(visual_profile.get("trail_points", GameConfig.get_normal_trail_points()))
	return bullet

func _finalize_spawned_bullet(bullet, assign_new_serial: bool = true):
	var bullet_id: int = bullet.get_instance_id()
	active_bullet_indices[bullet_id] = active_bullets.size()
	active_bullets.append(bullet)
	# 新生成无条件拿新序号；恢复保留校验过的历史序号。
	if assign_new_serial or int(bullet.spawn_serial) <= 0:
		if next_spawn_serial > SaveGameCodec.MAX_SPAWN_SERIAL:
			# 理论上不可达（2^53 发），但必须在自增前挡住，不能回绕成重复序号。
			push_error("[BulletPool] spawn_serial exhausted; recycling the new bullet")
			recycle_bullet(bullet)
			return null
		bullet.spawn_serial = next_spawn_serial
		next_spawn_serial = mini(next_spawn_serial + 1, SaveGameCodec.MAX_SPAWN_SERIAL + 1)
	else:
		next_spawn_serial = maxi(next_spawn_serial, mini(int(bullet.spawn_serial) + 1, SaveGameCodec.MAX_SPAWN_SERIAL + 1))
	bullet.step_index = step_order.size()
	step_order.append(bullet)
	bullet.set_controlled(controlled_mode)
	peak_active_count = maxi(peak_active_count, active_bullets.size())
	_register_active_bullet(bullet)
	spawned_bullets_this_second += 1
	if trail_layer != null and is_instance_valid(trail_layer) and trail_layer.has_method("request_trail_redraw"):
		trail_layer.request_trail_redraw()
	return bullet

func _remove_active_bullet_fast(bullet) -> bool:
	if bullet == null or not is_instance_valid(bullet):
		return false
	var bullet_id: int = bullet.get_instance_id()
	if not active_bullet_indices.has(bullet_id):
		return false
	var idx: int = int(active_bullet_indices[bullet_id])
	_remove_active_bullet_at(idx)
	return true

func _remove_active_bullet_at(idx: int) -> void:
	if idx < 0 or idx >= active_bullets.size():
		return
	var last_idx: int = active_bullets.size() - 1
	var removed_bullet = active_bullets[idx]
	var removed_bullet_id: int = removed_bullet.get_instance_id() if removed_bullet != null and is_instance_valid(removed_bullet) else -1
	if idx != last_idx:
		var last_bullet = active_bullets[last_idx]
		active_bullets[idx] = last_bullet
		if last_bullet != null and is_instance_valid(last_bullet):
			active_bullet_indices[last_bullet.get_instance_id()] = idx
	active_bullets.pop_back()
	if removed_bullet_id >= 0:
		active_bullet_indices.erase(removed_bullet_id)

func _get_oldest_active_bullet():
	# 权威生成顺序 = step_order（按 spawn_serial 追加、回收即置空）。
	# 不再用对象池节点 ID 判断身份：节点回收后复用时，ID 会指向新炮弹。
	for bullet in step_order:
		if bullet != null and is_instance_valid(bullet) and bullet.is_active:
			return bullet
	return null

func _compact_active_spawn_order() -> void:
	_compact_step_order()

func _rebuild_active_bullet_indices() -> void:
	active_bullet_indices.clear()
	for i in range(active_bullets.size()):
		var bullet = active_bullets[i]
		if bullet == null or not is_instance_valid(bullet):
			continue
		active_bullet_indices[bullet.get_instance_id()] = i

func _prefer_reason(current_reason: String, candidate_reason: String, candidate_severity: int, new_severity: int) -> String:
	if candidate_severity < new_severity and current_reason != "none":
		return current_reason
	if candidate_severity > 0 and PRIORITY.get(candidate_reason, 0) >= int(PRIORITY.get(current_reason, 0)):
		return candidate_reason
	return current_reason

func get_pressure_level() -> String:
	var level: String = str(_get_current_visual_profile().get("trail_pressure_level", "none"))
	match level:
		"extreme":
			return "极高"
		"high":
			return "高"
		"mid":
			return "中"
		_:
			return "低"
