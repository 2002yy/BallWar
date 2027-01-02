extends Node2D
class_name Bullet

# Presentation only; see scripts/render/BulletRenderer.gd.
const BulletRendererScript = preload("res://scripts/render/BulletRenderer.gd")

const MAX_RESTORE_TRAIL_POINTS: int = 3

var faction_id: int = GameConfig.Faction.BLUE
var direction: Vector2 = Vector2.RIGHT
var speed = GameConfig.BULLET_SPEED
var battlefield
var target_turrets = {}
var last_cell = Vector2i(-999, -999)
var age = 0.0
# F2-E: lifetime is per bullet (flood shots expire after a finite range);
# normal shots keep the global lifetime. is_flood marks a flood shot;
# gravity_immune keeps D2 (local gravity) from focusing flood shots later.
var lifetime: float = GameConfig.BULLET_MAX_LIFETIME
var is_flood: bool = false
var gravity_immune: bool = false
# F3 fire aggregation: one physical shell carries `fire_weight` logical fire
# points; `remaining_fire` drops by 1 per captured hostile/neutral cell.
var fire_weight: int = 1
var remaining_fire: int = 1
# Transient presentation only, cleared on both sides of pool reuse.
var capture_feedback := Callable()
# Optional observer for one physical round. No match or save state depends on it.
var impact_feedback := Callable()
var duel_piercing := false
# A volley belongs to one treaty, even if a new one names the same foe.
var siege_start := -1:
	set(value):
		if siege_start != value:
			siege_start = value
			queue_redraw()
var controlled: bool = false
var spawn_serial: int = 0
var spawn_frame: int = -1
var step_index: int = -1
var trail_points = []
var trail_max_points = 8
var pool
var trail_layer
var _cached_map_size: float = 0.0
var is_active: bool = false
var simple_draw: bool = false
var reduce_visual_effects: bool = false
var turret_hit_check_timer: float = 0.0
var gravity_field = null
# D2 active local gravity system reference (set by BulletPool). Each bullet
# asks only for its own faction's field; flood/gravity_immune shots ignore it.
var local_gravity = null
# Diplomacy reference (set by BulletPool). Ally cells/turrets are
# checked at hit time using the current relation (option B in pre-research).
var diplomacy = null
# G5-E3-C diagnostics. Off by default; enabling it only writes these counters
# and never changes the direction, speed, collision order or lifetime.
var gravity_diag_enabled: bool = false
var gravity_diag_entered: bool = false
var gravity_diag_turn_total: float = 0.0
var gravity_diag_turn_steps: int = 0
var gravity_diag_in_field_time: float = 0.0
var gravity_diag_last_turn: float = 0.0
var trail_sample_timer: float = 0.0
var last_trail_position: Vector2 = Vector2.INF

func get_trail_segment_count() -> int:
	return maxi(0, trail_points.size() - 1)

func setup(new_faction_id: int, new_position: Vector2, new_direction: Vector2, new_battlefield, new_target_turrets = {}, random_source: RandomNumberGenerator = null, roll_hit_timer: bool = true, normalize_direction: bool = true) -> void:
	var previous_segments: int = get_trail_segment_count()
	faction_id = new_faction_id
	global_position = new_position
	direction = new_direction.normalized() if normalize_direction else new_direction
	if direction.length() <= 0.001:
		direction = Vector2.RIGHT
	battlefield = new_battlefield
	if battlefield != null:
		_cached_map_size = float(battlefield.grid_size) * float(battlefield.cell_size)
	target_turrets = new_target_turrets
	speed = GameConfig.BULLET_SPEED
	last_cell = Vector2i(-999, -999)
	age = 0.0
	lifetime = GameConfig.BULLET_MAX_LIFETIME
	is_flood = false
	gravity_immune = false
	fire_weight = 1
	remaining_fire = 1
	duel_piercing = false
	capture_feedback = Callable()
	impact_feedback = Callable()
	siege_start = -1
	diplomacy = null
	local_gravity = null
	gravity_diag_entered = false
	gravity_diag_turn_total = 0.0
	gravity_diag_turn_steps = 0
	gravity_diag_in_field_time = 0.0
	gravity_diag_last_turn = 0.0
	spawn_serial = 0
	spawn_frame = Engine.get_physics_frames()
	if roll_hit_timer:
		if random_source == null:
			random_source = RandomNumberGenerator.new()
		turret_hit_check_timer = random_source.randf_range(0.0, GameConfig.TURRET_HIT_CHECK_INTERVAL)
	trail_sample_timer = 0.0
	last_trail_position = global_position
	trail_points.clear()
	if not simple_draw and trail_max_points > 0:
		trail_points.append(global_position)
	_notify_trail_segments_if_needed(previous_segments)
	_request_trail_redraw()
	queue_redraw()

func set_trail_layer(new_trail_layer) -> void:
	trail_layer = new_trail_layer

func get_visual_radius() -> float:
	return _visual_radius()

func _ready() -> void:
	z_index = 30
	visible = false
	set_process(false)
	set_physics_process(false)
	queue_redraw()

func activate() -> void:
	is_active = true
	visible = true
	set_process(true)
	set_physics_process(not controlled)
	z_index = 30

func deactivate() -> void:
	var previous_segments: int = get_trail_segment_count()
	is_active = false
	duel_piercing = false
	capture_feedback = Callable()
	if impact_feedback.is_valid():
		_impact(&"recycled")
	spawn_serial = 0
	visible = false
	set_process(false)
	set_physics_process(false)
	battlefield = null
	target_turrets = {}
	trail_points.clear()
	_notify_trail_segments_if_needed(previous_segments)
	_request_trail_redraw()

func _request_trail_redraw() -> void:
	if trail_layer == null or not is_instance_valid(trail_layer):
		return
	if trail_layer.has_method("mark_bullet_dirty"):
		trail_layer.mark_bullet_dirty(self)
	elif trail_layer.has_method("request_trail_redraw"):
		trail_layer.request_trail_redraw()

func _notify_trail_segments_if_needed(previous_segments: int) -> void:
	var current_segments: int = get_trail_segment_count()
	if current_segments == previous_segments:
		return
	if pool != null and is_instance_valid(pool) and pool.has_method("notify_bullet_trail_changed"):
		pool.notify_bullet_trail_changed(self, current_segments)

func replace_trail_points(points: Array) -> void:
	var previous_segments: int = get_trail_segment_count()
	trail_points.clear()
	for point in points:
		if point is Vector2:
			trail_points.append(point)
	if trail_points.is_empty():
		trail_points.append(global_position)
	last_trail_position = trail_points[0] if trail_points.size() > 0 else global_position
	_notify_trail_segments_if_needed(previous_segments)
	_request_trail_redraw()
	queue_redraw()

func restore_from_state(state: Dictionary, new_battlefield, new_target_turrets = {}) -> void:
	var restored_faction_id: int = clampi(int(state.get("faction_id", 0)), 0, 7)
	var stored_position: Vector2 = SaveGameCodec.arr_to_vec2(state.get("position", [0, 0]), Vector2.ZERO)
	var has_battlefield_space: bool = is_instance_valid(new_battlefield) and state.get("position_space") == SaveGameCodec.BULLET_BATTLEFIELD_SPACE
	var restored_position: Vector2 = new_battlefield.to_global(stored_position) if has_battlefield_space else stored_position
	var restored_direction: Vector2 = SaveGameCodec.arr_to_vec2(state.get("direction", [1, 0]), Vector2.RIGHT)
	if restored_direction.length() <= 0.001:
		restored_direction = Vector2.RIGHT

	setup(restored_faction_id, restored_position, restored_direction, new_battlefield, new_target_turrets, null, false, false)
	age = clampf(float(state.get("age", 0.0)), 0.0, GameConfig.BULLET_MAX_LIFETIME)
	lifetime = clampf(float(state.get("lifetime", GameConfig.BULLET_MAX_LIFETIME)), 0.05, GameConfig.BULLET_MAX_LIFETIME)
	is_flood = bool(state.get("is_flood", false))
	siege_start = int(state.get("siege_start", -1))
	gravity_immune = bool(state.get("gravity_immune", false))
	# Historical ordinary bullets carry no fields: default 1/1. The codec has
	# already validated explicit values; clamp defensively for direct callers.
	fire_weight = clampi(int(state.get("fire_weight", 1)), 1, GameConfig.FIRE_AGGREGATION_WEIGHT_MAX)
	remaining_fire = clampi(int(state.get("remaining_fire", fire_weight)), 1, fire_weight)
	if fire_weight > 1:
		trail_max_points = maxi(0, int(trail_max_points) + (fire_weight - 1))
	spawn_serial = maxi(0, int(state.get("spawn_serial", 0)))
	turret_hit_check_timer = clampf(float(state.get("turret_hit_check_timer", turret_hit_check_timer)), 0.0, GameConfig.TURRET_HIT_CHECK_INTERVAL)
	last_cell = SaveGameCodec.arr_to_vec2i(state.get("last_cell", [-999, -999]))

	var restored_trail_points: Array = []
	var trail = state.get("trail_points", [])
	if trail is Array and trail.size() > 0:
		var trail_count: int = mini(trail.size(), MAX_RESTORE_TRAIL_POINTS)
		for i in range(trail_count):
			var point: Vector2 = SaveGameCodec.arr_to_vec2(trail[i], stored_position)
			restored_trail_points.append(new_battlefield.to_global(point) if has_battlefield_space else point)
	else:
		restored_trail_points.append(global_position)
	replace_trail_points(restored_trail_points)

func _impact(kind: StringName, subject := -1, loss := 0, destroyed := false) -> void:
	var notify := impact_feedback
	impact_feedback = Callable()
	notify.call(spawn_serial, kind, subject, loss, destroyed)


func _despawn() -> void:
	if pool != null and is_instance_valid(pool):
		pool.recycle_bullet(self)
	else:
		queue_free()

func set_controlled(value: bool) -> void:
	controlled = value
	if is_active:
		set_physics_process(not value)


func _physics_process(_delta: float) -> void:
	if controlled:
		return
	step_tick(MatchClock.STEP_SECONDS)


# 由 BulletPool 按稳定生成序号逐颗调用：A 移动 → A 结算 → B 移动 → B 结算。
func step_tick(delta: float) -> void:
	if not is_active:
		return
	if battlefield == null:
		_despawn()
		return

	age += delta
	if age >= lifetime:
		if impact_feedback.is_valid():
			_impact(&"expired")
		# F3 explicit sink: any remaining fire dissipates with the expired
		# shell; it is never returned to the inventory (it was already drawn).
		remaining_fire = 0
		if pool != null and is_instance_valid(pool) and pool.has_method("notify_bullet_expired"):
			pool.notify_bullet_expired()
		_despawn()
		return

	var map_size: float = _cached_map_size
	if map_size <= 0.0 and battlefield != null:
		map_size = float(battlefield.grid_size) * float(battlefield.cell_size)
	# Fixed gravity order before movement (D2 contract):
	#   1. global gravity lens (environment): turns every bullet, including flood;
	#   2. active local gravity field (owner only): turns only own normal and
	#      aggregated shells, skipping is_flood/gravity_immune, allied and enemy
	#      shells. It never changes speed, damage, capture, wall order or lifetime.
	var start_local: Vector2 = battlefield.to_local(global_position)
	if gravity_field != null and bool(gravity_field.active):
		var gravity_local: Vector2 = start_local
		var direction_before: Vector2 = direction
		direction = gravity_field.turn_direction(
			direction, gravity_local, delta, spawn_serial
		)
		if gravity_diag_enabled:
			var outer: float = float(gravity_field.outer_radius)
			if gravity_local.distance_squared_to(gravity_field.center) < outer * outer:
				gravity_diag_entered = true
				gravity_diag_in_field_time += delta
				var executed_turn: float = absf(direction_before.angle_to(direction))
				if executed_turn > 0.000001:
					gravity_diag_turn_total += executed_turn
					gravity_diag_turn_steps += 1
					gravity_diag_last_turn = executed_turn
	if not gravity_immune and not is_flood and local_gravity != null:
		var local_field = local_gravity.field_for_faction(faction_id)
		if local_field != null:
			direction = local_field.turn_direction(direction, start_local, delta, spawn_serial)
	# M1-3 T0 ordered movement within one tick: walls and the outer boundary
	# are resolved in path order. A wall contact before the boundary reflects
	# (permanent) or absorbs (breakable); after a wall reflection the remaining
	# movement keeps checking for further walls and the boundary. A boundary hit
	# with no earlier wall keeps the historical discrete clamp/projection bounce.
	var terrain = battlefield.fortress
	var breach = diplomacy.court_siege if diplomacy is DiplomacyState else null
	if breach != null and not breach.pierces(faction_id, spawn_serial, diplomacy.combat_tick):
		breach = null
	var map_shape: String = ""
	if battlefield != null and battlefield.get("shape_id") != null:
		map_shape = str(battlefield.get("shape_id"))
	var step_start: Vector2 = start_local
	var step_dir: Vector2 = direction
	# A direct salvo is ballistic. Turrets, walls and gravity still intercept
	# it. A rebound or dissolution ends the bypass, even before the next tick.
	if siege_start >= 0 and (not diplomacy is DiplomacyState or diplomacy.goal(faction_id) < 0 \
			or diplomacy.alliance_started_tick[diplomacy.host(faction_id)] != siege_start):
		siege_start = -1
	var step_remaining: Vector2 = step_dir * speed * delta * (2.0 if siege_start >= 0 else 1.0)
	var local_position: Vector2 = start_local + step_remaining
	var wall_reflections: int = 0
	var max_wall_reflections: int = FortressTerrain.MAX_REFLECTIONS
	var resolved: bool = false
	while not resolved:
		var remaining_len: float = step_remaining.length()
		var move_end: Vector2 = step_start + step_remaining
		var wall_id: int = 0
		var wall_t: float = INF
		var wall_normal: Vector2 = Vector2.ZERO
		if terrain != null and terrain.has_method("first_contact") and remaining_len > 0.0:
			var contact: Dictionary = terrain.first_contact(step_start, step_remaining)
			if bool(contact.get("ok", false)):
				var candidate_id: int = int(contact.get("wall_id", 0))
				if candidate_id > 0:
					wall_id = candidate_id
					wall_t = float(contact.get("fraction", INF))
					wall_normal = contact.get("normal", Vector2.ZERO)
		var boundary_t: float = INF
		if remaining_len > 0.0 and battlefield.has_method("boundary_contact_fraction"):
			boundary_t = float(battlefield.call("boundary_contact_fraction", step_start, move_end))
		if wall_id > 0 and wall_t <= 1.0 and wall_t <= boundary_t + 0.000001:
			var impact: Vector2 = step_start + step_remaining * wall_t
			if bool(terrain.is_wall_breakable(wall_id)):
				# F3 explicit sink: all remaining fire is spent on the breakable
				# wall as damage; the shell is consumed. This also applies when a
				# permanent wall earlier in the same tick redirected the shell.
				var damage := GameConfig.BULLET_DAMAGE * maxi(1, remaining_fire)
				var before: int = terrain.wall_hp(wall_id) if impact_feedback.is_valid() else 0
				if breach != null:
					breach.strike(terrain, wall_id, faction_id, damage, diplomacy.combat_tick, spawn_serial)
				else:
					terrain.damage_wall(wall_id, damage)
				if impact_feedback.is_valid():
					var after: int = terrain.wall_hp(wall_id)
					_impact(&"wall", wall_id, before - after, before > 0 and after == 0)
				remaining_fire = 0
				_despawn()
				return
			if wall_reflections >= max_wall_reflections:
				local_position = step_start
				direction = step_dir
				resolved = true
				break
			duel_piercing = false
			siege_start = -1
			if breach != null:
				breach.deflect(spawn_serial)
				breach = null
			wall_reflections += 1
			var flip := Vector2(-1.0 if wall_normal.x != 0.0 else 1.0, -1.0 if wall_normal.y != 0.0 else 1.0)
			step_dir = (step_dir * flip).normalized()
			step_remaining = step_dir * (remaining_len * (1.0 - wall_t))
			step_start = impact + wall_normal * FortressTerrain.CONTACT_OFFSET
			direction = step_dir
			if terrain.has_method("record_reflection"):
				terrain.record_reflection(wall_id, impact, wall_normal)
			continue
		if boundary_t <= 1.0:
			duel_piercing = false
			siege_start = -1
			if breach != null:
				breach.deflect(spawn_serial)
				breach = null
			var boundary_result: Dictionary = _apply_boundary_bounce(move_end, step_dir, map_shape, map_size)
			local_position = boundary_result.get("position", move_end)
			direction = boundary_result.get("direction", step_dir)
			resolved = true
			break
		local_position = move_end
		direction = step_dir
		resolved = true
	global_position = battlefield.to_global(local_position)
	_update_visual_trace(delta)

	turret_hit_check_timer -= delta
	if turret_hit_check_timer <= 0.0:
		turret_hit_check_timer = GameConfig.TURRET_HIT_CHECK_INTERVAL
		if _try_hit_enemy_turret():
			_despawn()
			return

	var cell = battlefield.world_to_cell(global_position)
	if not battlefield.is_inside(cell):
		return

	if cell == last_cell:
		return

	last_cell = cell
	if duel_piercing or siege_start >= 0 or breach != null:
		return
	# D1 ally immunity: a shell passes through allied territory without
	# capturing and without spending fire. Third-party/own rules are unchanged.
	if diplomacy != null and battlefield.has_method("owner_at"):
		var cell_owner: int = int(battlefield.owner_at(cell))
		if diplomacy.are_allies(faction_id, cell_owner):
			return
	var result = battlefield.apply_bullet(cell, faction_id)
	if result == "HIT_ENEMY_CELL" or result == "HIT_NEUTRAL_CELL":
		if capture_feedback.is_valid():
			capture_feedback.call(cell, faction_id)
		# F3: each successful capture consumes 1 logical fire; remaining fire
		# keeps the shell flying to the next cells. W=1 despawns as before.
		remaining_fire -= 1
		if remaining_fire <= 0:
			if impact_feedback.is_valid():
				_impact(&"land")
			remaining_fire = 0
			_despawn()
		else:
			queue_redraw()

func _apply_boundary_bounce(end_local: Vector2, current_direction: Vector2, map_shape: String, map_size: float) -> Dictionary:
	var pos: Vector2 = end_local
	var dir: Vector2 = current_direction
	var bounced: bool = false
	if map_shape != "" and battlefield.has_method("bounce_polygon_point"):
		var poly_bounce: Dictionary = battlefield.bounce_polygon_point(pos, dir)
		pos = poly_bounce.get("position", pos)
		dir = poly_bounce.get("direction", dir)
		bounced = bool(poly_bounce.get("bounced", false))
	else:
		if pos.x < 0.0:
			pos.x = 0.0
			dir.x = absf(dir.x)
			bounced = true
		elif pos.x > map_size:
			pos.x = map_size
			dir.x = -absf(dir.x)
			bounced = true
		if pos.y < 0.0:
			pos.y = 0.0
			dir.y = absf(dir.y)
			bounced = true
		elif pos.y > map_size:
			pos.y = map_size
			dir.y = -absf(dir.y)
			bounced = true
	if bounced:
		if map_shape != "":
			dir = dir.normalized()
		else:
			dir = _stabilize_bounce_direction(dir).normalized()
	else:
		dir = dir.normalized()
	return {"position": pos, "direction": dir, "bounced": bounced}


func _stabilize_bounce_direction(raw_direction: Vector2) -> Vector2:
	# v1.9.28：防止正上/正下/正左/正右方向在边界之间无限来回弹。
	# 初始发射仍然严格跟随炮管方向；只有碰到战场边界后，才给近轴向弹道一点切向分量。
	var fixed_direction: Vector2 = raw_direction
	var tangent_min: float = 0.115
	if absf(fixed_direction.x) < tangent_min:
		fixed_direction.x = _bounce_tangent_sign() * tangent_min
	if absf(fixed_direction.y) < tangent_min:
		fixed_direction.y = _bounce_tangent_sign() * tangent_min
	return fixed_direction

func _bounce_tangent_sign() -> float:
	# 用阵营和当前寿命做一个确定性符号，避免每次随机导致轨迹抖动。
	var board_position: Vector2 = battlefield.to_local(global_position) if is_instance_valid(battlefield) else global_position
	var seed_value: int = int(age * 1000.0) + faction_id * 37 + int(board_position.x + board_position.y)
	return -1.0 if seed_value % 2 == 0 else 1.0

func configure_visuals(new_simple_draw: bool, new_reduce_visual_effects: bool, new_trail_max_points: int) -> void:
	var previous_segments: int = get_trail_segment_count()
	# F3: heavier shells keep a slightly longer trail (visual only; W=1 adds 0).
	var target_trail_points: int = maxi(0, new_trail_max_points + (fire_weight - 1))
	var changed: bool = simple_draw != new_simple_draw or reduce_visual_effects != new_reduce_visual_effects or trail_max_points != target_trail_points
	if not changed and (simple_draw or trail_max_points <= 0 or not trail_points.is_empty()):
		return
	simple_draw = new_simple_draw
	reduce_visual_effects = new_reduce_visual_effects
	trail_max_points = target_trail_points

	if simple_draw or trail_max_points <= 0:
		if trail_points.size() > 0:
			trail_points.clear()
			_request_trail_redraw()
			changed = true
	else:
		while trail_points.size() > trail_max_points:
			trail_points.pop_back()
			changed = true
		if trail_points.size() == 0:
			trail_points.append(global_position)
			last_trail_position = global_position
			_request_trail_redraw()
			changed = true

	if changed:
		_notify_trail_segments_if_needed(previous_segments)
		queue_redraw()

func _trail_sample_interval() -> float:
	# v1.9.28：拖尾继续增强。
	# 高画质/正常状态更接近每帧采样，中低画质也提高连续度；高压状态仍保留保护。
	if simple_draw:
		return 9999.0
	if reduce_visual_effects:
		return 0.075
	if trail_max_points >= 12:
		return 0.022
	if trail_max_points >= 8:
		return 0.028
	if trail_max_points >= 5:
		return 0.036
	return 0.050

func _trail_min_distance_sq() -> float:
	var radius: float = _visual_radius()
	if reduce_visual_effects:
		return radius * radius * 0.65
	return radius * radius * 0.14

func _update_visual_trace(delta: float) -> void:
	var previous_segments: int = get_trail_segment_count()
	if simple_draw or trail_max_points <= 0:
		if trail_points.size() > 0:
			trail_points.clear()
			_notify_trail_segments_if_needed(previous_segments)
			_request_trail_redraw()
		return

	trail_sample_timer -= delta
	if trail_sample_timer > 0.0:
		return

	if last_trail_position != Vector2.INF and global_position.distance_squared_to(last_trail_position) < _trail_min_distance_sq():
		return

	trail_sample_timer = _trail_sample_interval()
	trail_points.push_front(global_position)
	last_trail_position = global_position
	while trail_points.size() > trail_max_points:
		trail_points.pop_back()
	_notify_trail_segments_if_needed(previous_segments)
	_request_trail_redraw()

func _try_hit_enemy_turret() -> bool:
	if is_flood and not GameConfig.FIRE_FLOOD_TURRET_DAMAGE:
		return false
	# The dictionary key identifies a target slot, not its allegiance.
	# Keep caller insertion order (classic targeting precedence is unchanged).
	var tick: int = -1
	if pool != null and is_instance_valid(pool) and pool.has_method("sim_tick"):
		tick = int(pool.sim_tick())
	for target_id in target_turrets:
		var turret = target_turrets[target_id]
		if not is_instance_valid(turret) or turret.is_destroyed:
			continue
		if turret.faction_id == faction_id:
			continue
		if diplomacy != null and diplomacy.are_allies(faction_id, int(turret.faction_id)):
			# D1: allied turret takes no damage and does not absorb the shell.
			continue
		var hit_radius_sq: float = GameConfig.TURRET_HIT_RADIUS * GameConfig.TURRET_HIT_RADIUS
		if global_position.distance_squared_to(turret.global_position) <= hit_radius_sq:
			# Neutral facilities ask the owner to claim; the bullet is not consumed
			# by that request. Owned turrets consume the hit (with tick-local claim
			# protection) and take damage normally.
			# F3: damage is settled from the effective remaining fire. A neutral
			# facility claim keeps the shell alive with its remaining fire intact;
			# a damaging hit consumes the shell.
			var damage: int = GameConfig.BULLET_DAMAGE * maxi(1, remaining_fire)
			var consumed: bool = false
			if turret.has_method("receive_projectile_hit"):
				var joint: bool = diplomacy is DiplomacyState and turret is Turret and turret.faction_id >= 0 \
						and diplomacy.goal(faction_id) == turret.faction_id and (tick < 0 or tick != turret.claim_guard_tick)
				if joint:
					damage = DiplomacyState.Joint.hit(diplomacy, faction_id, turret.faction_id, int(target_id),
						diplomacy.combat_tick, direction, damage, turret.health)
				var siege = diplomacy.court_siege if diplomacy is DiplomacyState and turret is Turret else null
				if siege != null and (siege.objective != turret.faction_id or (siege.objective == 0 and int(target_id) != 1)):
					siege = null
				var observe: bool = impact_feedback.is_valid() and turret is Turret
				var hp: int = turret.health if siege != null or observe else 0
				var victim: int = turret.faction_id
				consumed = bool(turret.receive_projectile_hit(faction_id, damage, tick))
				if observe and consumed:
					_impact(&"turret", victim, hp - turret.health, hp > 0 and turret.is_destroyed)
				if siege != null and siege.objective != 0:
					siege.raid_hit(faction_id, spawn_serial, diplomacy.combat_tick, hp - turret.health)
				elif siege != null:
					siege.core_hit(faction_id, spawn_serial, diplomacy.combat_tick, hp - turret.health)
				if joint:
					diplomacy.lethal_attacker = -1
			else:
				turret.take_damage(damage)
				consumed = true
			if consumed:
				remaining_fire = 0
			return consumed
	return false


# F3 presentation: visual size follows the EFFECTIVE remaining fire, so a heavy
# shell visibly shrinks as it spends points on captures (remaining 4/3/2/1).
# Collision geometry is unchanged (bullet position / cell / turret hit radius).
func _remaining_radius_scale() -> float:
	match maxi(1, remaining_fire):
		4:
			return 1.55
		3:
			return 1.42
		2:
			return 1.28
		_:
			return 1.0


func _visual_radius() -> float:
	var scale: float = _remaining_radius_scale()
	if battlefield != null:
		return minf(GameConfig.BULLET_RADIUS * scale, float(battlefield.cell_size) * 0.42 * scale)
	return GameConfig.BULLET_RADIUS * scale

func _draw() -> void:
	if (duel_piercing or siege_start >= 0) and not simple_draw and not reduce_visual_effects:
		draw_line(-direction * 16, Vector2.ZERO, Color("#ffbd58"), 3.0, true)
		draw_line(-direction * 11, Vector2.ZERO, Color("#fff6dc"), 1.4, true)
	var court: bool = battlefield is Battlefield and battlefield.court_art_enabled()
	texture_filter = TEXTURE_FILTER_LINEAR if court else TEXTURE_FILTER_PARENT_NODE
	BulletRendererScript.draw(self, {
		"color": GameConfig.faction_color(faction_id),
		"radius": _visual_radius(),
		"court": court,
		"salvo": is_flood,
		"simple": simple_draw,
		"reduce": reduce_visual_effects,
		"weight": fire_weight,
		"remaining": remaining_fire,
	})
