extends Node2D
class_name Bullet

# Presentation only; see scripts/render/BulletRenderer.gd.
const BulletRendererScript = preload("res://scripts/render/BulletRenderer.gd")

const MAX_RESTORE_TRAIL_POINTS: int = 3
const HEAVY_INITIAL_ENERGY: int = 10
const PIERCING_INITIAL_BUDGET: int = 5
const INTERCEPTOR_INITIAL_ENERGY: int = 6
const INTERCEPTOR_LIFETIME: float = 15.0
const HOMING_CAPTURE_LIMIT: int = 3
const HOMING_BASE_DAMAGE: int = 6
const HOMING_TURN_RADIANS: float = 2.0 * PI / 3.0
const HOMING_WALL_CLEARANCE: float = 32.0

var type_id: int = WeaponRuleset.BulletType.STANDARD
var capture_budget: int = 1
var interception_energy: int = 0
var homing_target: Turret
var spawn_sequence: int = 0
var collision_mass: float = 1.0
var turret_damage: int:
	get:
		match type_id:
			WeaponRuleset.BulletType.HEAVY:
				return capture_budget * 2
			WeaponRuleset.BulletType.VELOCITY:
				return 2
			WeaponRuleset.BulletType.PIERCING:
				return capture_budget
			WeaponRuleset.BulletType.EXPLOSIVE:
				return 5
			WeaponRuleset.BulletType.INTERCEPTOR:
				return 0
			WeaponRuleset.BulletType.HOMING:
				return HOMING_BASE_DAMAGE - (HOMING_CAPTURE_LIMIT - capture_budget)
			_:
				return GameConfig.BULLET_DAMAGE
var physical_radius: float = GameConfig.BULLET_RADIUS
var prev_position: Vector2
var controlled_by_pool: bool = false

var faction_id: int = GameConfig.Faction.BLUE
var direction: Vector2 = Vector2.RIGHT
var speed = GameConfig.BULLET_SPEED
var battlefield
var target_turrets = {}
var last_cell = Vector2i(-999, -999)
var age = 0.0
var trail_points = []
var trail_max_points = 8
var pool
var trail_layer
var _cached_map_size: float = 0.0
var is_active: bool = false
var simple_draw: bool = false
var reduce_visual_effects: bool = false
var turret_hit_check_timer: float = 0.0
var trail_sample_timer: float = 0.0
var last_trail_position: Vector2 = Vector2.INF

func get_trail_segment_count() -> int:
	return maxi(0, trail_points.size() - 1)

func setup(new_faction_id: int, new_position: Vector2, new_direction: Vector2, new_battlefield, new_target_turrets = {}, random_source: RandomNumberGenerator = null, projectile_type: int = WeaponRuleset.BulletType.STANDARD) -> void:
	var previous_segments: int = get_trail_segment_count()
	faction_id = new_faction_id
	global_position = new_position
	direction = new_direction.normalized()
	if direction.length() <= 0.001:
		direction = Vector2.RIGHT
	battlefield = new_battlefield
	if battlefield != null:
		_cached_map_size = float(battlefield.grid_size) * float(battlefield.cell_size)
	target_turrets = new_target_turrets
	_apply_projectile_profile(projectile_type)
	last_cell = Vector2i(-999, -999)
	age = 0.0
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

func _apply_projectile_profile(projectile_type: int) -> void:
	type_id = WeaponRuleset.BulletType.STANDARD
	speed = GameConfig.BULLET_SPEED
	physical_radius = GameConfig.BULLET_RADIUS
	collision_mass = 1.0
	capture_budget = 1
	interception_energy = 0
	homing_target = null
	match projectile_type:
		WeaponRuleset.BulletType.VELOCITY:
			type_id = projectile_type
			speed = 324.0
			physical_radius = 3.0
			collision_mass = 0.6
			capture_budget = 2
		WeaponRuleset.BulletType.PIERCING:
			type_id = projectile_type
			capture_budget = PIERCING_INITIAL_BUDGET
		WeaponRuleset.BulletType.HOMING:
			type_id = projectile_type
			speed = 135.0
			collision_mass = 1.2
			capture_budget = HOMING_CAPTURE_LIMIT
		WeaponRuleset.BulletType.INTERCEPTOR:
			type_id = projectile_type
			speed = 162.0
			physical_radius = 4.0
			collision_mass = 0.8
			capture_budget = 0
			interception_energy = INTERCEPTOR_INITIAL_ENERGY
		WeaponRuleset.BulletType.CLUSTER:
			type_id = projectile_type
		WeaponRuleset.BulletType.EXPLOSIVE:
			type_id = projectile_type
			speed = 86.4
			physical_radius = 7.0
			collision_mass = 4.0
			capture_budget = 0
		WeaponRuleset.BulletType.HEAVY:
			type_id = projectile_type
			speed = 75.6
			physical_radius = 10.0
			collision_mass = 6.0
			capture_budget = HEAVY_INITIAL_ENERGY

# The heavy round uses its capture budget as its only energy reserve.
# Return true when the final point has been spent.
func spend_capture_budget() -> bool:
	capture_budget -= 1
	if type_id == WeaponRuleset.BulletType.HEAVY:
		queue_redraw()
	return capture_budget <= 0

func spend_interception_energy() -> bool:
	interception_energy -= 1
	queue_redraw()
	return interception_energy <= 0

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
	set_physics_process(not controlled_by_pool)
	z_index = 30

func deactivate() -> void:
	var previous_segments: int = get_trail_segment_count()
	is_active = false
	visible = false
	set_process(false)
	set_physics_process(false)
	battlefield = null
	target_turrets = {}
	homing_target = null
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
	var restored_faction_id: int = clampi(int(state.get("faction_id", 0)), 0, 3)
	var stored_position: Vector2 = SaveGameCodec.arr_to_vec2(state.get("position", [0, 0]), Vector2.ZERO)
	var has_battlefield_space: bool = is_instance_valid(new_battlefield) and state.get("position_space") == SaveGameCodec.BULLET_BATTLEFIELD_SPACE
	var restored_position: Vector2 = new_battlefield.to_global(stored_position) if has_battlefield_space else stored_position
	var restored_direction: Vector2 = SaveGameCodec.arr_to_vec2(state.get("direction", [1, 0]), Vector2.RIGHT).normalized()
	if restored_direction.length() <= 0.001:
		restored_direction = Vector2.RIGHT

	setup(restored_faction_id, restored_position, restored_direction, new_battlefield, new_target_turrets)
	age = clampf(float(state.get("age", 0.0)), 0.0, GameConfig.BULLET_MAX_LIFETIME)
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

func _despawn() -> void:
	if pool != null and is_instance_valid(pool):
		pool.recycle_bullet(self)
	else:
		queue_free()

func _physics_process(_delta: float) -> void:
	if is_active and not controlled_by_pool and advance_tick():
		resolve_tick()

func advance_tick() -> bool:
	if battlefield == null:
		_despawn()
		return false

	var delta := MatchClock.STEP_SECONDS

	age += delta
	var interceptor_expired := type_id == WeaponRuleset.BulletType.INTERCEPTOR and age + 0.000001 >= INTERCEPTOR_LIFETIME
	if interceptor_expired or age >= GameConfig.BULLET_MAX_LIFETIME:
		if pool != null and is_instance_valid(pool) and pool.has_method("notify_bullet_expired"):
			pool.notify_bullet_expired()
		_despawn()
		return false

	var map_size: float = _cached_map_size
	if map_size <= 0.0 and battlefield != null:
		map_size = float(battlefield.grid_size) * float(battlefield.cell_size)
	if controlled_by_pool or _uses_swept_cells():
		prev_position = global_position
	if type_id == WeaponRuleset.BulletType.HOMING:
		_guide_homing(delta)
	var next_position = global_position + direction * speed * delta
	var local_position = battlefield.to_local(next_position)
	var bounced = false
	if battlefield is Battlefield and battlefield.fortress != null:
		var start: Vector2 = battlefield.to_local(global_position)
		if battlefield.fortress.breakable:
			if battlefield.hit_breakable_wall(start, local_position - start, GameConfig.BULLET_DAMAGE):
				_despawn()
				return false
		elif type_id == WeaponRuleset.BulletType.PIERCING:
			if battlefield.fortress.first_wall_hit(start, local_position - start).has_area():
				_despawn()
				return false
		else:
			var travel: Vector2 = local_position - start
			var motion: Vector4 = battlefield.fortress.reflect_motion(start, travel)
			local_position = Vector2(motion.x, motion.y)
			var heading := Vector2(motion.z, motion.w)
			if not heading.is_zero_approx():
				if type_id != WeaponRuleset.BulletType.HOMING or not heading.is_equal_approx(travel.normalized()):
					direction = heading
					if type_id == WeaponRuleset.BulletType.HOMING:
						queue_redraw()

	if type_id == WeaponRuleset.BulletType.PIERCING:
		if not Rect2(Vector2.ZERO, Vector2.ONE * map_size).has_point(local_position):
			_despawn()
			return false

	if local_position.x < 0.0:
		local_position.x = 0.0
		direction.x = abs(direction.x)
		bounced = true
	elif local_position.x > map_size:
		local_position.x = map_size
		direction.x = -abs(direction.x)
		bounced = true

	if local_position.y < 0.0:
		local_position.y = 0.0
		direction.y = abs(direction.y)
		bounced = true
	elif local_position.y > map_size:
		local_position.y = map_size
		direction.y = -abs(direction.y)
		bounced = true

	if bounced:
		direction = _stabilize_bounce_direction(direction).normalized()
		if type_id == WeaponRuleset.BulletType.VELOCITY or type_id == WeaponRuleset.BulletType.CLUSTER or type_id == WeaponRuleset.BulletType.HOMING:
			queue_redraw()

	global_position = battlefield.to_global(local_position)
	return true

func resolve_tick() -> void:
	var delta := MatchClock.STEP_SECONDS
	_update_visual_trace(delta)
	if type_id == WeaponRuleset.BulletType.INTERCEPTOR:
		return

	turret_hit_check_timer -= delta
	if turret_hit_check_timer <= 0.0:
		turret_hit_check_timer = GameConfig.TURRET_HIT_CHECK_INTERVAL
		if _try_hit_enemy_turret():
			if type_id == WeaponRuleset.BulletType.EXPLOSIVE or type_id == WeaponRuleset.BulletType.CLUSTER:
				_apply_impact_payload(battlefield.world_to_cell(global_position), global_position)
			_despawn()
			return

	if _uses_swept_cells():
		_resolve_swept_cells()
	else:
		_resolve_cell(battlefield.world_to_cell(global_position), global_position)

func _uses_swept_cells() -> bool:
	if type_id == WeaponRuleset.BulletType.PIERCING:
		return true
	return (type_id == WeaponRuleset.BulletType.EXPLOSIVE or type_id == WeaponRuleset.BulletType.CLUSTER or type_id == WeaponRuleset.BulletType.HOMING) and battlefield is Battlefield and battlefield.fortress == null

# These rounds travel less than one cell per step, even on the smallest tiles.
# Visit the intermediate tile on a diagonal unless only its corner was touched.
func _resolve_swept_cells() -> void:
	var start := Vector2(battlefield.to_local(prev_position)) / float(battlefield.cell_size)
	var finish := Vector2(battlefield.to_local(global_position)) / float(battlefield.cell_size)
	var from_cell := Vector2i(start.floor())
	var to_cell := Vector2i(finish.floor())
	if _resolve_cell(from_cell, prev_position):
		return
	var crosses_x := from_cell.x != to_cell.x
	var crosses_y := from_cell.y != to_cell.y
	var x_entry := (maxi(from_cell.x, to_cell.x) - start.x) / (finish.x - start.x) if crosses_x else 0.0
	var y_entry := (maxi(from_cell.y, to_cell.y) - start.y) / (finish.y - start.y) if crosses_y else 0.0
	if crosses_x and crosses_y and not is_equal_approx(x_entry, y_entry):
		var intermediate := Vector2i(to_cell.x, from_cell.y) if x_entry < y_entry else Vector2i(from_cell.x, to_cell.y)
		var entry := prev_position.lerp(global_position, minf(x_entry, y_entry))
		if _resolve_cell(intermediate, entry):
			return
	_resolve_cell(to_cell, prev_position.lerp(global_position, maxf(x_entry, y_entry)))

func _resolve_cell(cell: Vector2i, impact: Vector2) -> bool:
	if cell == last_cell or not battlefield.is_inside(cell):
		return false
	last_cell = cell
	if (type_id == WeaponRuleset.BulletType.EXPLOSIVE or type_id == WeaponRuleset.BulletType.CLUSTER) and battlefield is Battlefield:
		var field: Battlefield = battlefield
		if field.owners[cell.x][cell.y] == faction_id or (field.fortress != null and field.fortress.wall_cells.has(cell)):
			return false
		_apply_impact_payload(cell, impact)
		_despawn()
		return true
	if type_id == WeaponRuleset.BulletType.HOMING and capture_budget == 0:
		return false
	if battlefield.apply_bullet(cell, faction_id) != "HIT_ENEMY_CELL" or not spend_capture_budget():
		return false
	if type_id == WeaponRuleset.BulletType.HOMING:
		return false
	_despawn()
	return true

func _guide_homing(delta: float) -> void:
	if not _is_homing_target(homing_target):
		homing_target = null
		var best_distance := INF
		var best_slot := 0
		for slot in target_turrets:
			var candidate = target_turrets[slot]
			if not _is_homing_target(candidate):
				continue
			var distance := global_position.distance_squared_to(candidate.global_position)
			if distance < best_distance or (distance == best_distance and int(slot) < best_slot):
				homing_target = candidate
				best_distance = distance
				best_slot = int(slot)
	if homing_target == null:
		return

	var aim := homing_target.global_position
	if battlefield is Battlefield and battlefield.fortress != null:
		var local: Vector2 = battlefield.to_local(global_position)
		var waypoint: Vector2 = battlefield.fortress.homing_waypoint(local, battlefield.to_local(aim), HOMING_WALL_CLEARANCE)
		aim = battlefield.to_global(waypoint)
	if aim.is_equal_approx(global_position):
		return
	var angle := direction.angle_to(global_position.direction_to(aim))
	if is_zero_approx(angle):
		return
	var limit := HOMING_TURN_RADIANS * delta
	direction = direction.rotated(clampf(angle, -limit, limit)).normalized()
	queue_redraw()

func _is_homing_target(candidate) -> bool:
	return is_instance_valid(candidate) and candidate is Turret and not candidate.is_destroyed and candidate.faction_id != faction_id

func _apply_impact_payload(cell: Vector2i, impact: Vector2) -> void:
	match type_id:
		WeaponRuleset.BulletType.EXPLOSIVE:
			if battlefield is Battlefield:
				battlefield.apply_projectile_blast(cell, faction_id)
		WeaponRuleset.BulletType.CLUSTER:
			if battlefield is Battlefield and pool is BulletPool:
				pool.queue_cluster_split(faction_id, impact, direction, battlefield, target_turrets)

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
	var changed: bool = simple_draw != new_simple_draw or reduce_visual_effects != new_reduce_visual_effects or trail_max_points != new_trail_max_points
	simple_draw = new_simple_draw
	reduce_visual_effects = new_reduce_visual_effects
	trail_max_points = maxi(0, new_trail_max_points)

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
	var damage := turret_damage
	if damage <= 0:
		return false
	var hit_radius := GameConfig.TURRET_HIT_RADIUS
	if type_id == WeaponRuleset.BulletType.HEAVY:
		hit_radius += physical_radius
	var hit_radius_sq := hit_radius * hit_radius
	for slot in target_turrets:
		var turret = target_turrets[slot]
		if turret == null or turret.faction_id == faction_id:
			continue
		if turret.is_destroyed:
			continue
		if global_position.distance_squared_to(turret.global_position) <= hit_radius_sq:
			if type_id == WeaponRuleset.BulletType.HOMING and battlefield is Battlefield and battlefield.fortress != null:
				var start: Vector2 = battlefield.to_local(global_position)
				if battlefield.fortress.first_wall_hit(start, battlefield.to_local(turret.global_position) - start).has_area():
					continue
			if turret.receive_projectile_hit(faction_id, damage):
				return true
	return false

func _visual_radius() -> float:
	if battlefield != null:
		var large_round := physical_radius > GameConfig.BULLET_RADIUS
		var cell_fraction := 0.8 if large_round else 0.42
		return minf(physical_radius, float(battlefield.cell_size) * cell_fraction)
	return physical_radius

func _draw() -> void:
	BulletRendererScript.draw(self, {
		"color": GameConfig.faction_color(faction_id),
		"radius": _visual_radius(),
		"velocity_round": type_id == WeaponRuleset.BulletType.VELOCITY,
		"piercing_round": type_id == WeaponRuleset.BulletType.PIERCING,
		"explosive_round": type_id == WeaponRuleset.BulletType.EXPLOSIVE,
		"cluster_round": type_id == WeaponRuleset.BulletType.CLUSTER,
		"interceptor_energy": float(interception_energy) / INTERCEPTOR_INITIAL_ENERGY,
		"homing_round": type_id == WeaponRuleset.BulletType.HOMING,
		"heavy_energy": float(capture_budget) / HEAVY_INITIAL_ENERGY if type_id == WeaponRuleset.BulletType.HEAVY else 0.0,
		"heading": direction,
		"simple": simple_draw,
		"reduce": reduce_visual_effects,
	})
