extends Node2D
class_name Turret

# Presentation lives in scripts/render/. Turret keeps ownership of state and
# timing; it only hands a snapshot to the renderer, so art changes never touch
# damage, cadence, rotation or win conditions.
const TurretRendererScript = preload("res://scripts/render/TurretRenderer.gd")
const TurretHudOverlayScript = preload("res://scripts/render/TurretHudOverlay.gd")

signal shot(turret, origin: Vector2, heading: Vector2, weight: int, wave: int)
var presentation_bound := false
var _court_bearing := 0.0
var salvo_kick := 0.0

signal destroyed(faction_id)
signal damaged(faction_id, amount)
signal projectile_landed(attacker: int, victim: int, loss: int)

# Assigned only for the projectile that actually deals lethal damage.
var final_shooter := -1
signal burst_lock_changed(faction_id, locked)
signal burst_progress(faction_id, remaining)
# G4-A: a neutral facility asks the owner (Main) to run the claim transaction.
# Turret never changes ownership on its own; Bullet never mutates the world.
signal neutral_claim_requested(turret, attacker)

# Must match TurretRoster.NEUTRAL_FACTION. Kept here so Turret does not have to
# depend on the roster class just to compare a faction id.
const NEUTRAL_FACTION: int = -1

var faction_id: int = GameConfig.Faction.BLUE
# A facility is a neutral/claimable combat entity. It uses the normal turret
# model and HP; the flag only drives aim, presentation and save-mode checks.
var facility: bool = false
# Presentation-only: true for built/lab auxiliary turrets (secondary piece).
# Never read by simulation, collision, save or telemetry classification.
var is_auxiliary: bool = false
# Tick-local claim protection. A facility claimed at tick T ignores damage at T
# and takes damage normally from T+1. Transient: never saved.
var claim_guard_tick: int = -1
# Telemetry only (not saved, not in the simulation hash). F3 distinguishes
# physical shells from logical fire points fired by this turret.
var shots_fired_total: int = 0
var logical_fire_fired_total: int = 0
var battlefield
var bullet_container
var all_turrets = {}

var sweep_random := RandomNumberGenerator.new()
var projectile_random: RandomNumberGenerator
var sweep_phase: float = 0.0
var sweep_speed: float = 0.95
var center_angle: float = 0.0
var sweep_amplitude: float = deg_to_rad(50.0) # total sweep about 100 degrees
# M1-5: optional map-defined 360-degree ring scan (e.g. a central turret where
# "aim at map centre" is meaningless). Rotation only; no auto-aim, cadence,
# fire-power or instant-turn changes. Deterministic from sweep_phase and saved
# through the existing turret sweep_phase/rotation fields.
var ring_scan: bool = false
var ring_scan_speed: float = 0.95

var max_health: int = GameConfig.TURRET_MAX_HEALTH
var health: int = GameConfig.TURRET_MAX_HEALTH
var is_destroyed: bool = false
var show_lab_aim: bool = false
var shows_next_volley: bool = false
# G4-C: construction turrets are not facilities, but their default aim must
# follow the chosen position toward the map centre rather than the faction
# corner. Persisted implicitly by construction mode; never saved as a flag.
var aim_at_center: bool = false
var damage_flash: float = 0.0
var destroy_anim_time: float = -1.0
# Visual only: drives the muzzle flash in TurretRenderer. Never read by any
# simulation logic.
var muzzle_flash: float = 0.0

var burst_remaining: int = 0
var burst_total: int = 0
var burst_interval: float = GameConfig.BURST_FIRE_INTERVAL
var burst_timer: float = 0.0
var burst_locked: bool = false
var burst_index: int = 0
var burst_origin_angle: float = 0.0
var burst_progress_emit_timer: float = 0.0
var burst_last_reported_remaining: int = -1
# F2-C1: per-entity regular-fire upgrade level (0..GameConfig.TURRET_UPGRADE_MAX_LEVEL)
# and presentation-only one-shot upgrade flash.
var upgrade_level: int = 0
var upgrade_flash: float = 0.0
var _bullet_container_can_spawn: bool = false
# Presentation-only cache for the stockpile ring redraw decision.
var _stockpile_ring_enabled: bool = false
var _stockpile_ring_ratio: float = 0.0
var _stockpile_ring_ready: bool = false
# One-shot presentation flash when the reserve target becomes ready (decays to
# 0; never read by simulation and never saved).
var stockpile_ready_flash: float = 0.0

func setup(new_faction_id: int, new_position: Vector2, new_battlefield, new_bullet_container) -> void:
	faction_id = new_faction_id
	global_position = new_position
	battlefield = new_battlefield
	bullet_container = new_bullet_container
	_bullet_container_can_spawn = bullet_container != null and bullet_container.has_method("spawn_bullet")
	if battlefield != null:
		max_health = GameConfig.get_turret_max_health(battlefield.grid_size)
		health = max_health

func set_all_turrets(turret_map: Dictionary) -> void:
	all_turrets = turret_map

func _ready() -> void:
	if ring_scan:
		center_angle = 0.0
		sweep_speed = ring_scan_speed if is_finite(ring_scan_speed) and ring_scan_speed > 0.0 else 0.95
		sweep_phase = sweep_random.randf_range(0.0, TAU)
		rotation = center_angle + sweep_phase
	else:
		center_angle = _facility_aim_angle() if (facility or aim_at_center) else _inward_center_angle()
		sweep_phase = sweep_random.randf_range(0.0, TAU)
		rotation = center_angle
	z_index = 15
	# V07-2: axis-aligned health bar overlay. top_level ignores this node's
	# barrel rotation; presentation-only, never part of simulation/save state.
	var overlay := TurretHudOverlayScript.new()
	overlay.name = "HealthOverlay"
	overlay.setup(self)
	add_child(overlay)
	queue_redraw()

func _physics_process(_delta: float) -> void:
	var delta: float = MatchClock.STEP_SECONDS
	if not is_destroyed:
		sweep_phase += delta * sweep_speed
		if ring_scan:
			rotation = center_angle + sweep_phase
		else:
			rotation = center_angle + sin(sweep_phase) * sweep_amplitude
		if bullet_container is BulletPool and bullet_container.diplomacy != null:
			var orders: Dictionary = bullet_container.diplomacy.orders
			if orders.has(faction_id):
				var order: Dictionary = orders[faction_id]
				if order.gun == get_instance_id():
					rotation = lerp_angle(rotation, order.angle, order.weight)

	if burst_remaining > 0 and not is_destroyed:
		burst_timer -= delta
		burst_progress_emit_timer -= delta
		var shots_this_step: int = 0
		var step_budget: int = _max_shots_this_step()
		while burst_remaining > 0 and burst_timer <= 0.0 and shots_this_step < step_budget:
			# F2-B: a shot only leaves the queue when the pool accepted it.
			if not _spawn_bullet():
				break
			muzzle_flash = 1.0 # visual only
			burst_remaining -= 1
			burst_index += 1
			shots_this_step += 1
			if burst_remaining > 0:
				burst_timer += _next_burst_interval()
			else:
				burst_total = 0
				burst_timer = 0.0
				_emit_burst_progress(true)
				_set_burst_locked(false)

		if shots_this_step > 0 and burst_remaining > 0:
			_emit_burst_progress(false)

		if burst_remaining > 0 and burst_timer < -0.10:
			burst_timer = 0.0
	elif not is_destroyed:
		_tick_inventory_fire(delta)


# F2-A2/F3: the faction's shared inventory is drawn one logical fire point at a
# time. Legacy per-turret queues (burst_remaining) drain first, so restored saves
# and the multi-turret lab keep their meaning. W=1 keeps the original single-shot
# path byte-for-byte; W>1 accumulates logical fire per faction in FireSystem and
# spawns one physical shell per W points (tail remainder flushes when no drawable
# fire is left, so no fire is lost or stuck).
func _tick_inventory_fire(delta: float) -> void:
	if bullet_container is BulletPool and bullet_container.diplomacy is DiplomacyState \
			and (bullet_container.diplomacy.preparing_gun == get_instance_id() \
			or bullet_container.diplomacy.holding.get(faction_id) == get_instance_id()):
		return
	var fs = _fire_system()
	if fs == null:
		if burst_timer < 0.0:
			burst_timer = 0.0
		return
	var weight: int = int(fs.aggregation_weight)
	if weight <= 1:
		_tick_inventory_fire_single(delta, fs)
		return
	_tick_inventory_fire_aggregated(delta, fs, weight)


func _tick_inventory_fire_single(delta: float, fs) -> void:
	if not fs.has_inventory(faction_id):
		if burst_timer < 0.0:
			burst_timer = 0.0
		return
	burst_timer -= delta
	var shots_this_step: int = 0
	var step_budget: int = _max_shots_this_step()
	while burst_timer <= 0.0 and shots_this_step < step_budget:
		if not fs.draw(faction_id):
			burst_timer = 0.0
			break
		if not _spawn_bullet(1):
			# Pool full: give the shot back, nothing was fired.
			fs.add(faction_id, 1)
			burst_timer = 0.0
			break
		fs.note_regular_entity(faction_id, 1)
		muzzle_flash = 1.0
		burst_index += 1
		shots_this_step += 1
		burst_timer += _next_burst_interval()
	if burst_timer < 0.0:
		burst_timer = 0.0


func _tick_inventory_fire_aggregated(delta: float, fs, weight: int) -> void:
	var fid: int = faction_id
	var held: int = int(fs.emit_accum[fid])
	if not fs.has_inventory(fid) and held <= 0:
		if burst_timer < 0.0:
			burst_timer = 0.0
		return
	burst_timer -= delta
	var shots_this_step: int = 0
	var step_budget: int = _max_shots_this_step()
	while burst_timer <= 0.0 and shots_this_step < step_budget:
		var accum: int = int(fs.emit_accum[fid])
		if accum >= weight:
			# Pending full shell (e.g. pool was full last tick). Keeping the
			# accumulated fire here loses nothing and never re-draws inventory.
			if not _spawn_bullet(weight):
				burst_timer = 0.0
				break
			fs.emit_accum[fid] = accum - weight
			fs.note_regular_entity(fid, weight)
			muzzle_flash = 1.0
			burst_index += 1
			shots_this_step += 1
			burst_timer += _next_burst_interval()
			continue
		if fs.has_inventory(fid):
			if not fs.draw(fid):
				burst_timer = 0.0
				break
			accum += 1
			fs.emit_accum[fid] = accum
			if accum >= weight:
				if not _spawn_bullet(weight):
					# Hold the accumulated fire until the pool has room.
					burst_timer = 0.0
					break
				fs.emit_accum[fid] = accum - weight
				fs.note_regular_entity(fid, weight)
				muzzle_flash = 1.0
				burst_index += 1
				shots_this_step += 1
			burst_timer += _next_burst_interval()
			continue
		# No drawable fire but a partial budget remains: explicit tail rule.
		if accum <= 0:
			burst_timer = 0.0
			break
		if not _spawn_bullet(accum):
			burst_timer = 0.0
			break
		fs.emit_accum[fid] = 0
		fs.note_regular_entity(fid, accum)
		muzzle_flash = 1.0
		burst_index += 1
		shots_this_step += 1
		burst_timer = 0.0
		break
	if burst_timer < 0.0:
		burst_timer = 0.0


func _fire_system():
	if bullet_container != null and is_instance_valid(bullet_container) and "fire_system" in bullet_container:
		return bullet_container.fire_system
	return null


func _stockpile_view() -> Dictionary:
	var fs = _fire_system()
	if fs == null or faction_id < 0 or faction_id >= int(fs.get("faction_count")) or is_destroyed:
		return {"enabled": false, "ratio": 0.0, "ready": false}
	var target: int = fs.get_reserve_target(faction_id)
	if target <= 0:
		return {"enabled": false, "ratio": 0.0, "ready": false}
	var held: int = int(fs.inventory[faction_id])
	return {
		"enabled": true,
		"ratio": clampf(float(held) / float(maxi(1, target)), 0.0, 1.0),
		"ready": held >= target,
	}

func _process(delta: float) -> void:
	# Godot caches local draw commands as the node turns. Refresh the
	# stationary plinth whenever the barrel turns, including very slow sweeps.
	if battlefield is Battlefield and battlefield.court_study and not is_auxiliary and not is_destroyed \
			and rotation != _court_bearing and battlefield.court_art_enabled():
		_court_bearing = rotation
		queue_redraw()
	# F2-C0 presentation: the stockpile ring only redraws when its enabled state
	# or fill ratio changes, so a quiet battlefield keeps zero extra redraws.
	var stockpile_view: Dictionary = _stockpile_view()
	var ring_enabled: bool = bool(stockpile_view.get("enabled", false))
	var ring_ratio: float = float(stockpile_view.get("ratio", 0.0))
	var ring_ready: bool = bool(stockpile_view.get("ready", false))
	if ring_ready and not _stockpile_ring_ready and ring_enabled:
		stockpile_ready_flash = 1.0
	if ring_enabled != _stockpile_ring_enabled or absf(ring_ratio - _stockpile_ring_ratio) > 0.004 \
		or ring_ready != _stockpile_ring_ready:
		_stockpile_ring_enabled = ring_enabled
		_stockpile_ring_ratio = ring_ratio
		_stockpile_ring_ready = ring_ready
		queue_redraw()
	if stockpile_ready_flash > 0.0:
		stockpile_ready_flash = maxf(0.0, stockpile_ready_flash - delta * 1.8)
		queue_redraw()
	if damage_flash > 0.0:
		damage_flash = maxf(0.0, damage_flash - delta * 3.0)
		queue_redraw()

	if salvo_kick > 0.0:
		salvo_kick = maxf(0.0, salvo_kick - delta * 6.5)
		queue_redraw()
	if muzzle_flash > 0.0:
		muzzle_flash = maxf(0.0, muzzle_flash - delta * 9.0)
		queue_redraw()

	if upgrade_flash > 0.0:
		upgrade_flash = maxf(0.0, upgrade_flash - delta * 2.2)
		queue_redraw()

	if is_destroyed and destroy_anim_time >= 0.0 and destroy_anim_time < 0.75:
		destroy_anim_time += delta
		queue_redraw()

func _inward_center_angle() -> float:
	# Polygon maps: aim from the continuous spawn point toward map center.
	if battlefield != null and battlefield.get("shape_id") != null and str(battlefield.get("shape_id")) != "":
		return _facility_aim_angle()
	match faction_id:
		GameConfig.Faction.BLUE:
			return PI * 0.25
		GameConfig.Faction.RED:
			return PI * 0.75
		GameConfig.Faction.GREEN:
			return -PI * 0.25
		GameConfig.Faction.YELLOW:
			return PI * 1.25
		_:
			return 0.0


# Facilities are placed on the front line, not at the geometric centre, so the
# faction-corner angle would point off the board. Aim at the map centre instead;
# the result depends only on position, so it is deterministic across restore.
func _facility_aim_angle() -> float:
	if battlefield == null:
		return center_angle
	var map_size: float = float(battlefield.grid_size * battlefield.cell_size)
	var center_world: Vector2 = battlefield.to_global(Vector2.ONE * map_size * 0.5)
	var offset: Vector2 = center_world - global_position
	if offset.length_squared() <= 0.0001:
		return center_angle
	return offset.angle()


func is_neutral() -> bool:
	return faction_id == NEUTRAL_FACTION


# Single hit entry point for projectiles. Returns true when the bullet is
# consumed by the hit.
#   neutral facility -> ask for a claim, do NOT consume the bullet
#   claimed this tick -> consume the bullet, skip HP loss (claim protection)
#   owned turret      -> consume the bullet, apply damage
func receive_projectile_hit(attacker: int, damage: int, tick: int) -> bool:
	if is_neutral():
		neutral_claim_requested.emit(self, attacker)
		return false
	if tick >= 0 and claim_guard_tick == tick:
		return true
	if damage > 0 and not is_destroyed:
		projectile_landed.emit(attacker, faction_id, mini(damage, health))
		if not is_destroyed and damage >= health:
			final_shooter = attacker
	take_damage(damage)
	return true


# Runs only after the roster accepted the claim. Ownership, aim and the tick
# guard change here; the caller owns the anchor cell, UI and randomness bindings.
func apply_capture(new_faction_id: int, tick: int) -> void:
	faction_id = new_faction_id
	center_angle = _facility_aim_angle()
	rotation = center_angle
	claim_guard_tick = tick
	# A neutral facility never fired, so there is no queue to cancel. Keep the
	# sweep phase as-is: claiming must not reset the scan random state.
	queue_redraw()

func can_fire_burst() -> bool:
	return not is_destroyed and not is_neutral() and battlefield != null \
		and bullet_container != null and burst_remaining <= 0

# Returns whether the queue actually accepted the burst. Reserve conversion
# commits the diverted balance only after this returns true; a caller that
# ignores the result still sees the old behavior.
func fire_burst(count: int) -> bool:
	if not can_fire_burst():
		return false
	burst_remaining = clampi(count, 1, GameConfig.get_max_pending_count())
	burst_total = burst_remaining
	burst_timer = 0.0
	burst_index = 0
	burst_origin_angle = rotation
	burst_progress_emit_timer = 0.0
	burst_last_reported_remaining = burst_remaining
	burst_progress.emit(faction_id, burst_remaining)
	_set_burst_locked(true)
	return true


# F2-A: append fire to the queue while a previous burst is still draining. The
# chamber submits on its own cooldown, so a second submission lands here instead
# of starting a competing burst. Returns how many shots were actually accepted;
# the caller must keep the difference in pending (no silent loss).
func can_accept_shots() -> bool:
	return not is_destroyed and not is_neutral() and battlefield != null and bullet_container != null


func enqueue_shots(count: int) -> int:
	if count <= 0 or not can_accept_shots():
		return 0
	# Per-turret guard only. The faction-wide ceiling is enforced by Main, which
	# sums every live turret's queue before it submits.
	var room: int = maxi(0, GameConfig.get_faction_fire_inventory_cap() - burst_remaining)
	var accepted: int = mini(count, room)
	if accepted <= 0:
		return 0
	if burst_remaining <= 0:
		burst_remaining = accepted
		burst_total = accepted
		burst_timer = 0.0
		burst_index = 0
		burst_origin_angle = rotation
		burst_progress_emit_timer = 0.0
		burst_last_reported_remaining = accepted
	else:
		burst_remaining += accepted
		burst_total += accepted
	burst_progress.emit(faction_id, burst_remaining)
	_set_burst_locked(true)
	return accepted

func cancel_burst() -> int:
	var remaining: int = burst_remaining
	burst_remaining = 0
	burst_total = 0
	burst_index = 0
	burst_timer = 0.0
	burst_progress_emit_timer = 0.0
	burst_last_reported_remaining = 0
	burst_progress.emit(faction_id, 0)
	_set_burst_locked(false)
	return remaining

func restore_from_state(state: Dictionary) -> void:
	health = clampi(int(state.get("turret_health", GameConfig.TURRET_MAX_HEALTH)), 0, max_health)
	is_destroyed = bool(state.get("turret_destroyed", false))
	damage_flash = 0.0
	destroy_anim_time = -1.0 # Restored wreck, no new explosion.

	sweep_phase = float(state.get("turret_sweep_phase", sweep_phase))
	rotation = float(state.get("turret_rotation", rotation))
	burst_origin_angle = float(state.get("turret_burst_origin_angle", rotation))
	burst_remaining = clampi(int(state.get("turret_burst_remaining", 0)), 0, GameConfig.get_max_pending_count())
	burst_total = clampi(int(state.get("turret_burst_total", burst_remaining)), burst_remaining, GameConfig.get_max_pending_count())
	# burst_index 是连续射击的脉冲下标，可以超过队列上限；它只用于节奏取模。
	burst_index = maxi(0, int(state.get("turret_burst_index", 0)))
	# 负值表示本 tick 已到发射点，是正常追赶状态；长局里也可能更负，不能夹。
	burst_timer = float(state.get("turret_burst_timer", 0.0))
	# 控制仓的 locked_remaining 只在节流信号触发时同步；恢复节流状态，
	# 否则续局后第一次同步会早于/晚于连续局，长局切点立刻分叉。
	burst_progress_emit_timer = float(state.get("turret_burst_progress_emit_timer", 0.0))
	burst_last_reported_remaining = int(state.get("turret_burst_last_reported_remaining", burst_remaining))
	# Faction rows (classic/lab shape) do not carry the per-entity upgrade level:
	# keep the level already restored from combat_entities when the key is absent.
	if state.has("turret_upgrade_level"):
		upgrade_level = clampi(int(state.get("turret_upgrade_level", 0)), 0, GameConfig.TURRET_UPGRADE_MAX_LEVEL)
	upgrade_flash = 0.0

	var should_lock: bool = bool(state.get("turret_burst_locked", false)) and burst_remaining > 0 and not is_destroyed
	# 恢复期间不发 burst_lock_changed：控制仓的 locked 状态已按存档恢复，
	# 信号回调会用新的 turret 状态覆盖它，反而制造切点差异。
	burst_locked = should_lock

	# 已摧毁的炮台在实时逻辑里会清空剩余/总数，但 burst_index 与 burst_timer
	# 会保留最后值；它们仍在模拟哈希里。恢复必须原样保留存档值，
	# 不能在这里二次清零，否则长局中炮台被摧毁后的切点会立刻分叉。
	# 不在这里 emit burst_progress：控制仓的 locked_remaining 已按存档恢复，
	# 强制同步会把“节流后的旧值”改成当前剩余，反而破坏切点一致性。
	queue_redraw()

func _next_burst_interval() -> float:
	# F2-B boundary: the decoupled (formal) pipeline fires at the base pulse
	# pattern with no queue-pressure slowdown. Classic/lab matches keep the
	# historical multiplier unchanged.
	var pulse_pattern: Array = [0.028, 0.032, 0.030, 0.038, 0.031, 0.036, 0.033, 0.040]
	var idx: int = burst_index % pulse_pattern.size()
	var base: float = float(pulse_pattern[idx])
	base *= GameConfig.get_turret_upgrade_interval_factor(upgrade_level)
	if _fire_system() == null:
		return base * _burst_interval_multiplier()
	return base

func _burst_interval_multiplier() -> float:
	if _fire_system() != null:
		return 1.0
	var mul: float = 1.0
	var queue_total: int = _current_total_queue()
	if burst_remaining >= 1536:
		mul *= 1.28
	elif burst_remaining >= 768:
		mul *= 1.18
	elif burst_remaining >= 256:
		mul *= 1.08
	if queue_total >= 1000:
		mul *= 1.22
	elif queue_total >= 500:
		mul *= 1.10
	return clampf(mul, 1.0, 4.50)

func _max_shots_this_step() -> int:
	if _fire_system() == null:
		var queue_total: int = _current_total_queue()
		if queue_total >= 1000:
			return 1
		if queue_total >= 500:
			return mini(2, GameConfig.BURST_MAX_SHOTS_PER_FRAME)
		return GameConfig.BURST_MAX_SHOTS_PER_FRAME
	var budget: int = GameConfig.BURST_MAX_SHOTS_PER_FRAME
	if bullet_container != null and is_instance_valid(bullet_container) and bullet_container.has_method("active_headroom"):
		budget = mini(budget, int(bullet_container.active_headroom()))
	return maxi(0, budget)

func _emit_burst_progress(force: bool = false) -> void:
	var gap: int = abs(burst_last_reported_remaining - burst_remaining)
	var step: int = _burst_progress_emit_step()
	if force or burst_progress_emit_timer <= 0.0 or gap >= step:
		burst_last_reported_remaining = burst_remaining
		burst_progress_emit_timer = _burst_progress_emit_interval()
		burst_progress.emit(faction_id, burst_remaining)

func _burst_progress_emit_interval() -> float:
	if burst_remaining >= 1024:
		return 0.14
	if burst_remaining >= 256:
		return 0.10
	return 0.075

func _burst_progress_emit_step() -> int:
	if burst_remaining >= 1024:
		return 32
	if burst_remaining >= 256:
		return 16
	if burst_remaining >= 64:
		return 8
	return 1

func _set_burst_locked(locked: bool) -> void:
	if burst_locked == locked:
		return
	burst_locked = locked
	burst_lock_changed.emit(faction_id, locked)

func _spawn_bullet(fire_weight: int = 1) -> bool:
	if bullet_container == null:
		return false

	var shot_angle: float = _current_burst_shot_angle()
	var shot_direction: Vector2 = Vector2.RIGHT.rotated(shot_angle).normalized()
	# v1.9.27：子弹方向与当前可见炮管方向完全一致。
	# 移除 lateral_wave 出生点横向摆动，避免炮口方向与弹道看起来不一致。
	var muzzle_distance: float = GameConfig.TURRET_RADIUS + 17.0
	var spawn_position: Vector2 = global_position + shot_direction * muzzle_distance
	if battlefield is Battlefield:
		spawn_position = battlefield.muzzle_position(spawn_position)

	if _bullet_container_can_spawn:
		var spawned = bullet_container.spawn_bullet(
			faction_id, spawn_position, shot_direction, battlefield, all_turrets, fire_weight
		)
		if spawned == null:
			return false
		if spawned is Bullet and spawned.diplomacy is DiplomacyState:
			var order: Dictionary = spawned.diplomacy.orders.get(faction_id, {})
			if order.get("gun") == get_instance_id():
				spawned.siege_start = order.get("siege_start", -1)
	else:
		var bullet = Bullet.new()
		bullet.setup(faction_id, spawn_position, shot_direction, battlefield, all_turrets, projectile_random)
		bullet.fire_weight = fire_weight
		bullet.remaining_fire = fire_weight
		if fire_weight > 1:
			bullet.trail_max_points = maxi(0, int(bullet.trail_max_points) + (fire_weight - 1))
		bullet_container.add_child(bullet)
	shot.emit(self, spawn_position, shot_direction, fire_weight, -1)
	shots_fired_total += 1
	logical_fire_fired_total += maxi(1, fire_weight)
	return true

func _current_burst_shot_angle() -> float:
	# v1.9.6 修正：
	# 子弹方向直接使用当前炮塔可见 rotation。
	# 之前这里用 fan_start/fan_end 重新计算并混合 rotation，
	# 会导致视觉炮塔摆了 90 度，但实际子弹角度偏小。
	return rotation

func _current_total_queue() -> int:
	if bullet_container != null and is_instance_valid(bullet_container) and bullet_container.has_method("get_tracked_queue_total"):
		return bullet_container.get_tracked_queue_total()
	var total: int = burst_remaining
	for turret in all_turrets.values():
		if turret == null or turret == self:
			continue
		if is_instance_valid(turret):
			total += int(turret.burst_remaining)
	return total

func take_damage(amount: int) -> void:
	if is_destroyed:
		return
	health = max(0, health - amount)
	damage_flash = 1.0
	queue_redraw()
	# Presentation event, not a rule change: emitted after the damage is applied,
	# carries no state back, and is the reason nothing needs to poll the flash
	# timer for "the turret was hit".
	damaged.emit(faction_id, amount)
	if health <= 0:
		_destroy()

func _destroy() -> void:
	if is_destroyed:
		return
	is_destroyed = true
	destroy_anim_time = 0.0
	burst_remaining = 0
	burst_total = 0
	burst_last_reported_remaining = 0
	burst_progress_emit_timer = 0.0
	burst_progress.emit(faction_id, 0)
	_set_burst_locked(false)
	destroyed.emit(faction_id)
	queue_redraw()

func presentation_snapshot() -> Dictionary:
	var neutral: bool = is_neutral()
	var color: Color = Color(0.62, 0.70, 0.78) if neutral else GameConfig.faction_color(faction_id)
	if is_destroyed:
		color = Color(0.28, 0.28, 0.28)
	return {
		"color": color,
		"radius": GameConfig.TURRET_RADIUS,
		"health_ratio": float(health) / float(maxi(1, max_health)),
		"destroyed": is_destroyed,
		"neutral": neutral,
		"damage_flash": damage_flash,
		"destroy_time": destroy_anim_time,
		"muzzle_flash": muzzle_flash,
		"presentation_bound": presentation_bound,
		"salvo_kick": salvo_kick,
		"burst_ratio": float(burst_remaining) / float(maxi(1, burst_total)),
		"locked": burst_locked,
		"stockpile_enabled": bool(_stockpile_ring_enabled),
		"stockpile_ratio": float(_stockpile_ring_ratio),
		"stockpile_ready": bool(_stockpile_ring_ready),
		"stockpile_ready_flash": float(stockpile_ready_flash),
		"upgrade_level": int(upgrade_level),
		"upgrade_flash": float(upgrade_flash),
		"auxiliary": is_auxiliary,
		"court": not is_auxiliary and not neutral and battlefield is Battlefield and battlefield.court_art_enabled(),
	}


func _draw() -> void:
	var snapshot := presentation_snapshot()
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if snapshot.court else TEXTURE_FILTER_PARENT_NODE
	TurretRendererScript.draw(self, snapshot)
	if show_lab_aim and not is_destroyed:
		var r := float(GameConfig.TURRET_RADIUS)
		var muzzle := Vector2.RIGHT * r * 1.8
		var tip := muzzle + Vector2.RIGHT * (24.0 if shows_next_volley else 17.0)
		draw_line(muzzle, tip, Color(0.08, 0.1, 0.14, 0.85), 3.0, true)
		draw_line(muzzle, tip, Color.WHITE if shows_next_volley else snapshot.color.lightened(0.45), 1.5, true)
		if shows_next_volley:
			draw_colored_polygon(PackedVector2Array([tip + Vector2(3, 0), tip + Vector2(-3, -3), tip + Vector2(-3, 3)]), Color.WHITE)
