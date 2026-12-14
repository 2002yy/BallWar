extends RefCounted
class_name FireSystem

# F2 fire pipeline: one shared inventory per faction plus the Fire Flood
# prototype.
#
# Invariants (all enforced in this file or by its only caller, Main):
#   I1 conservation: a shot lives in exactly one place - chamber pending, this
#      inventory, a legacy per-turret burst_remaining, or an active bullet.
#      add() is the only entrance, draw()/cast_flood() the only exits.
#   I2 bounds: inventory[faction] <= GameConfig.get_faction_fire_inventory_cap().
#      The active-bullet ceiling is enforced by BulletPool, not here.
#   I3 determinism: flood angles are a pure function of the cast snapshot and
#      the shot ordinal; the flood consumes no RNG.
#
# The inventory is shared by every live turret of a faction: turrets call
# draw() one shot at a time, so a faction with two turrets fires from both
# without assigning queue ownership to either. Legacy per-turret queues still
# drain first (restored saves and the multi-turret lab).

const FACTION_COUNT: int = 4

var inventory: Array[int] = [0, 0, 0, 0]
# Per-faction flood runtime state. Everything here is part of the save block so
# an interrupted cast resumes with the same shots and the same angles.
var flood_active: Array[bool] = [false, false, false, false]
var flood_shots_left: Array[int] = [0, 0, 0, 0]
var flood_waves_left: Array[int] = [0, 0, 0, 0]
var flood_wave_shots_left: Array[int] = [0, 0, 0, 0]
var flood_wave_index: Array[int] = [0, 0, 0, 0]
var flood_cast_total: Array[int] = [0, 0, 0, 0]
var flood_ordinal: Array[int] = [0, 0, 0, 0]
var flood_timer: Array[float] = [0.0, 0.0, 0.0, 0.0]
var flood_cooldown: Array[float] = [0.0, 0.0, 0.0, 0.0]
var flood_base_angle: Array[float] = [0.0, 0.0, 0.0, 0.0]
var flood_turret_entity: Array[int] = [0, 0, 0, 0]
# Diagnostics only; never read by simulation.
var flood_casts_total: int = 0
var flood_shots_emitted_total: int = 0


func reset() -> void:
	for i in range(FACTION_COUNT):
		inventory[i] = 0
		flood_active[i] = false
		flood_shots_left[i] = 0
		flood_waves_left[i] = 0
		flood_wave_shots_left[i] = 0
		flood_wave_index[i] = 0
		flood_cast_total[i] = 0
		flood_ordinal[i] = 0
		flood_timer[i] = 0.0
		flood_cooldown[i] = 0.0
		flood_base_angle[i] = 0.0
		flood_turret_entity[i] = 0
	flood_casts_total = 0
	flood_shots_emitted_total = 0


func inventory_cap() -> int:
	return GameConfig.get_faction_fire_inventory_cap()


# Adds up to `count` shots. Returns how many were actually accepted; the caller
# keeps the difference in pending (nothing is silently dropped).
func add(faction_id: int, count: int) -> int:
	if faction_id < 0 or faction_id >= FACTION_COUNT or count <= 0:
		return 0
	var accepted: int = mini(count, maxi(0, inventory_cap() - inventory[faction_id]))
	inventory[faction_id] += accepted
	return accepted


func has_inventory(faction_id: int) -> bool:
	return faction_id >= 0 and faction_id < FACTION_COUNT and inventory[faction_id] > 0


# One shot leaves the shared inventory. Returns false when empty.
func draw(faction_id: int) -> bool:
	if faction_id < 0 or faction_id >= FACTION_COUNT:
		return false
	if inventory[faction_id] <= 0:
		return false
	inventory[faction_id] -= 1
	return true


func flood_cooldown_left(faction_id: int) -> float:
	if faction_id < 0 or faction_id >= FACTION_COUNT:
		return 0.0
	return flood_cooldown[faction_id]


func can_cast_flood(faction_id: int) -> Dictionary:
	if faction_id < 0 or faction_id >= FACTION_COUNT:
		return {"ok": false, "reason": "faction"}
	if flood_active[faction_id]:
		return {"ok": false, "reason": "active"}
	if flood_cooldown[faction_id] > 0.0:
		return {"ok": false, "reason": "cooldown"}
	if inventory[faction_id] <= 0:
		return {"ok": false, "reason": "empty"}
	return {"ok": true, "reason": ""}


func flood_plan_amount(faction_id: int) -> int:
	var pool: int = inventory[faction_id]
	if pool <= 0:
		return 0
	var amount: int = pool * GameConfig.FIRE_FLOOD_RATIO_PERCENT / 100
	amount = mini(amount, GameConfig.FIRE_FLOOD_MAX_SHOTS)
	amount = mini(amount, pool)
	return maxi(1, amount)


# Starts a flood: consumes the planned shots from the shared inventory right
# away, so the cast is paid for even if it is interrupted later. The angle
# reference is frozen at cast time; the fan does not follow the turret sweep.
func cast_flood(faction_id: int, base_angle: float, turret_entity: int) -> Dictionary:
	var check: Dictionary = can_cast_flood(faction_id)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "")), "amount": 0}
	var amount: int = flood_plan_amount(faction_id)
	if amount <= 0:
		return {"ok": false, "reason": "empty", "amount": 0}
	inventory[faction_id] -= amount
	flood_active[faction_id] = true
	flood_shots_left[faction_id] = amount
	flood_cast_total[faction_id] = amount
	flood_waves_left[faction_id] = GameConfig.FIRE_FLOOD_WAVES
	flood_wave_shots_left[faction_id] = 0
	flood_wave_index[faction_id] = 0
	flood_ordinal[faction_id] = 0
	flood_timer[faction_id] = 0.0
	flood_cooldown[faction_id] = GameConfig.FIRE_FLOOD_COOLDOWN
	flood_base_angle[faction_id] = base_angle
	flood_turret_entity[faction_id] = turret_entity
	flood_casts_total += 1
	return {"ok": true, "reason": "", "amount": amount}


# Deterministic fan angle for one flood shot. Pure function of its arguments.
static func flood_angle(base_angle: float, ordinal: int, cast_total: int, faction_id: int) -> float:
	var denom: float = float(maxi(1, cast_total))
	var f: float = (float(ordinal) + 0.5) / denom
	var sweep: float = (f * 2.0 - 1.0) * GameConfig.FIRE_FLOOD_HALF_ANGLE_RAD
	var jitter: float = 0.035 * sin(float(ordinal) * 1.7 + float(faction_id) * 0.9)
	return base_angle + sweep + jitter


# Ends the current cast. Unspent shots go back to the inventory so a cancelled
# cast never destroys fire (I1).
func cancel_flood(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= FACTION_COUNT or not flood_active[faction_id]:
		return 0
	var unspent: int = flood_shots_left[faction_id] + flood_wave_shots_left[faction_id]
	flood_active[faction_id] = false
	flood_shots_left[faction_id] = 0
	flood_wave_shots_left[faction_id] = 0
	flood_waves_left[faction_id] = 0
	if unspent > 0:
		# Return directly: the cap cannot reject fire that came from here.
		inventory[faction_id] = mini(inventory_cap(), inventory[faction_id] + unspent)
	return unspent


func _live_turret(main, entity_id: int):
	if main == null or main.runtime == null:
		return null
	var roster = main.runtime.turret_roster
	if roster == null or entity_id <= 0:
		return null
	var turret = roster.entity(entity_id)
	if turret == null or not is_instance_valid(turret):
		return null
	if bool(turret.is_destroyed):
		return null
	return turret


# Advances cooldowns and emits flood shots. Called once per simulation tick from
# Main._physics_process, after match_tick increments and before the children
# (turrets, bullets) process that tick.
func tick(delta: float, main) -> void:
	for faction_id in range(FACTION_COUNT):
		if flood_cooldown[faction_id] > 0.0:
			flood_cooldown[faction_id] = maxf(0.0, flood_cooldown[faction_id] - delta)
		if not flood_active[faction_id]:
			continue
		_tick_flood(faction_id, delta, main)


func _tick_flood(faction_id: int, delta: float, main) -> void:
	if main == null or main.runtime == null or main.runtime.bullet_pool == null:
		return
	var turret = _live_turret(main, flood_turret_entity[faction_id])
	if turret == null:
		cancel_flood(faction_id)
		return
	var timer: float = flood_timer[faction_id] - delta
	if timer > 0.0:
		flood_timer[faction_id] = timer
		return
	var pool = main.runtime.bullet_pool
	var battlefield = main.runtime.battlefield
	var budget: int = GameConfig.FIRE_FLOOD_SHOTS_PER_TICK
	var spawned_any: bool = false
	while budget > 0:
		if flood_wave_shots_left[faction_id] <= 0:
			if flood_waves_left[faction_id] <= 0 or flood_shots_left[faction_id] <= 0:
				_finish_flood(faction_id)
				return
			var remaining_waves: int = flood_waves_left[faction_id]
			var wave_count: int = int(ceil(float(flood_shots_left[faction_id]) / float(remaining_waves)))
			flood_wave_shots_left[faction_id] = mini(wave_count, flood_shots_left[faction_id])
			flood_waves_left[faction_id] = remaining_waves - 1
		if pool.active_headroom() <= 0:
			break
		var ordinal: int = flood_ordinal[faction_id]
		var angle: float = flood_angle(flood_base_angle[faction_id], ordinal, flood_cast_total[faction_id], faction_id)
		var direction: Vector2 = Vector2.RIGHT.rotated(angle).normalized()
		var muzzle_distance: float = GameConfig.TURRET_RADIUS + 17.0
		var spawn_position: Vector2 = turret.global_position + direction * muzzle_distance
		var bullet = pool.spawn_bullet(faction_id, spawn_position, direction, battlefield, turret.all_turrets)
		if bullet == null:
			break
		_configure_flood_bullet(bullet, battlefield)
		flood_ordinal[faction_id] = ordinal + 1
		flood_shots_left[faction_id] -= 1
		flood_wave_shots_left[faction_id] -= 1
		flood_shots_emitted_total += 1
		spawned_any = true
		budget -= 1
		if flood_wave_shots_left[faction_id] <= 0:
			# Wave finished: pause before the next wave starts.
			if flood_shots_left[faction_id] <= 0 and flood_waves_left[faction_id] <= 0:
				_finish_flood(faction_id)
				return
			flood_wave_index[faction_id] += 1
			flood_timer[faction_id] = GameConfig.FIRE_FLOOD_WAVE_INTERVAL
			break
	if not spawned_any and flood_shots_left[faction_id] <= 0 and flood_wave_shots_left[faction_id] <= 0 and flood_waves_left[faction_id] <= 0:
		_finish_flood(faction_id)


func _configure_flood_bullet(bullet, battlefield) -> void:
	bullet.is_flood = true
	bullet.gravity_immune = true
	var map_size: float = float(GameConfig.GRID_SIZE) * float(GameConfig.CELL_SIZE)
	if battlefield != null:
		map_size = float(battlefield.grid_size) * float(battlefield.cell_size)
	var travel: float = maxf(map_size * GameConfig.FIRE_FLOOD_RANGE_RATIO, float(GameConfig.BULLET_SPEED) * 0.25)
	bullet.lifetime = travel / maxf(1.0, float(GameConfig.BULLET_SPEED))


func _finish_flood(faction_id: int) -> void:
	if not flood_active[faction_id]:
		return
	var unspent: int = flood_shots_left[faction_id] + flood_wave_shots_left[faction_id]
	if unspent > 0:
		inventory[faction_id] = mini(inventory_cap(), inventory[faction_id] + unspent)
	flood_active[faction_id] = false
	flood_shots_left[faction_id] = 0
	flood_wave_shots_left[faction_id] = 0
	flood_waves_left[faction_id] = 0
	flood_ordinal[faction_id] = 0
	flood_timer[faction_id] = 0.0


func export_state() -> Dictionary:
	var factions: Array = []
	for i in range(FACTION_COUNT):
		factions.append({
			"inventory": inventory[i],
			"flood_active": flood_active[i],
			"flood_shots_left": flood_shots_left[i],
			"flood_waves_left": flood_waves_left[i],
			"flood_wave_shots_left": flood_wave_shots_left[i],
			"flood_wave_index": flood_wave_index[i],
			"flood_cast_total": flood_cast_total[i],
			"flood_ordinal": flood_ordinal[i],
			"flood_timer": flood_timer[i],
			"flood_cooldown": flood_cooldown[i],
			"flood_base_angle": flood_base_angle[i],
			"flood_turret_entity": flood_turret_entity[i],
		})
	return {"version": 1, "factions": factions}


func import_state(data) -> bool:
	if not (data is Dictionary):
		return false
	var factions = (data as Dictionary).get("factions", [])
	if not (factions is Array):
		return false
	reset()
	var cap: int = inventory_cap()
	for i in range(mini(factions.size(), FACTION_COUNT)):
		var row = factions[i]
		if not (row is Dictionary):
			continue
		inventory[i] = clampi(int(row.get("inventory", 0)), 0, cap)
		flood_active[i] = bool(row.get("flood_active", false))
		flood_shots_left[i] = clampi(int(row.get("flood_shots_left", 0)), 0, GameConfig.FIRE_FLOOD_MAX_SHOTS)
		flood_waves_left[i] = clampi(int(row.get("flood_waves_left", 0)), 0, GameConfig.FIRE_FLOOD_WAVES)
		flood_wave_shots_left[i] = clampi(int(row.get("flood_wave_shots_left", 0)), 0, GameConfig.FIRE_FLOOD_MAX_SHOTS)
		flood_wave_index[i] = clampi(int(row.get("flood_wave_index", 0)), 0, GameConfig.FIRE_FLOOD_WAVES)
		flood_cast_total[i] = clampi(int(row.get("flood_cast_total", 0)), 0, GameConfig.FIRE_FLOOD_MAX_SHOTS)
		flood_ordinal[i] = clampi(int(row.get("flood_ordinal", 0)), 0, GameConfig.FIRE_FLOOD_MAX_SHOTS)
		flood_timer[i] = maxf(0.0, float(row.get("flood_timer", 0.0)))
		flood_cooldown[i] = clampf(float(row.get("flood_cooldown", 0.0)), 0.0, GameConfig.FIRE_FLOOD_COOLDOWN)
		flood_base_angle[i] = float(row.get("flood_base_angle", 0.0))
		flood_turret_entity[i] = maxi(0, int(row.get("flood_turret_entity", 0)))
		# A cast with nothing left to emit is not active.
		if flood_active[i] and flood_shots_left[i] + flood_wave_shots_left[i] <= 0 and flood_waves_left[i] <= 0:
			flood_active[i] = false
	return true
