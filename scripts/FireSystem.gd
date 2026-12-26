extends RefCounted
class_name FireSystem

# F2 fire pipeline: one shared inventory per faction plus the Fire Flood
# prototype.
#
# Invariants (all enforced in this file or by its only caller, Main):
#   I1 conservation: a shot lives in exactly one place - chamber pending, this
#      inventory (free or reserved for a running cast), a legacy per-turret
#      burst_remaining, or an active bullet. add() is the only entrance,
#      draw()/flood emission the only exits.
#   I2 bounds: inventory[faction] <= inventory_cap() at all times. A cast does
#      NOT remove shots from the inventory up front; it only reserves part of
#      the existing inventory (`flood_shots_left`), so cancelling a cast can
#      never overflow the cap and never needs to add anything back.
#   I3 determinism: flood angles are a pure function of the wave snapshot and
#      the shot ordinal inside the wave; the flood consumes no RNG.
#
# The inventory is shared by every live turret of a faction: turrets call
# draw() one shot at a time (reserved shots are not drawable), so a faction
# with two turrets fires from both without assigning queue ownership to
# either. Legacy per-turret queues still drain first (restored saves and the
# multi-turret lab).

const FACTION_COUNT: int = 4
const MAX_FACTION_COUNT: int = 8

signal flood_shot(turret, origin: Vector2, heading: Vector2, weight: int, wave: int)

var faction_count: int = FACTION_COUNT
# Derived from the saved match clock, never a second grant on restore.
var opening_ticks_left := 0
var inventory: Array[int] = [0, 0, 0, 0]
# Per-faction flood runtime state. Everything here is part of the save block so
# an interrupted cast resumes with the same shots and the same angles.
# flood_shots_left counts shots reserved for the cast that still sit in
# `inventory`; they are emitted (removed from inventory) one at a time.
var flood_active: Array[bool] = [false, false, false, false]
var flood_shots_left: Array[int] = [0, 0, 0, 0]
var flood_waves_left: Array[int] = [0, 0, 0, 0]
var flood_wave_shots_left: Array[int] = [0, 0, 0, 0]
var flood_wave_shots_total: Array[int] = [0, 0, 0, 0]
var flood_wave_index: Array[int] = [0, 0, 0, 0]
var flood_wave_ordinal: Array[int] = [0, 0, 0, 0]
var flood_cast_total: Array[int] = [0, 0, 0, 0]
var flood_timer: Array[float] = [0.0, 0.0, 0.0, 0.0]
var flood_cooldown: Array[float] = [0.0, 0.0, 0.0, 0.0]
var flood_base_angle: Array[float] = [0.0, 0.0, 0.0, 0.0]
var flood_turret_entity: Array[int] = [0, 0, 0, 0]
# F2-C0 fire reserve target per faction: 0 = continuous fire (only the running
# flood reserve is withheld); >0 = stockpile, meaning regular turrets may only
# draw inventory ABOVE this floor (and above any running flood reserve). The
# floor is what the player keeps for emergencies; the flood may spend it.
var reserve_target: Array[int] = [0, 0, 0, 0]
# F3 fire aggregation. inventory is always logical fire. Turrets draw logical
# fire one point per pulse into emit_accum (per faction, held in FireSystem so a
# destroyed turret can never strand it); a regular shell is spawned when the
# gear weight is accumulated, and any remainder is flushed as a lower-weight
# tail shell once no drawable fire remains. emit_accum is already counted in
# drawn_total, so the logical-fire conservation gap stays valid.
var aggregation_weight: int = GameConfig.FIRE_AGGREGATION_WEIGHT_DEFAULT
var emit_accum: Array[int] = [0, 0, 0, 0]
# F3 flood pacing: per-tick logical budget accumulated while assembling a
# heavier flood shell. Persisted so mid-cast restore keeps the same release rate.
var flood_emit_budget: Array[int] = [0, 0, 0, 0]

# Read-only cumulative metrics (never read by simulation, never saved).
var accepted_total: Array[int] = [0, 0, 0, 0]
var drawn_total: Array[int] = [0, 0, 0, 0]
var flood_emitted_total: Array[int] = [0, 0, 0, 0]
# F3 diagnostics: logical fire emitted in regular shells / physical entities.
var regular_emitted_total: Array[int] = [0, 0, 0, 0]
var regular_entities_total: Array[int] = [0, 0, 0, 0]
var flood_entities_total: Array[int] = [0, 0, 0, 0]
var inventory_peak: Array[int] = [0, 0, 0, 0]
var inventory_positive_ticks: Array[int] = [0, 0, 0, 0]
var flood_casts: Array[int] = [0, 0, 0, 0]
# Diagnostic epoch baselines. Counters stay cumulative in a process; after a
# restore they are not rolled back, so conservation is checked relative to the
# epoch baseline captured at the last import (or zeroes for a fresh match):
#   gap = (accepted - base_acc) - (drawn - base_drawn) - (flood - base_flood)
#         - (inventory - base_inv)
var epoch_base_accepted: Array[int] = [0, 0, 0, 0]
var epoch_base_drawn: Array[int] = [0, 0, 0, 0]
var epoch_base_flood: Array[int] = [0, 0, 0, 0]
var epoch_base_inventory: Array[int] = [0, 0, 0, 0]
var epoch_base_regular_emitted: Array[int] = [0, 0, 0, 0]
var epoch_base_emit_accum: Array[int] = [0, 0, 0, 0]
var epoch_index: int = 0
# Optional presentation/ledger callback: func(faction_id, phase, payload).
# Never read by simulation and never saved; the war review uses it to log
# reserve / fired / cancel phases at the exact tick they happen.
var event_sink: Callable


# M1: resize every per-faction array for a 2..8 faction match. Called before a
# new match starts or before import into a fresh system; resets runtime arrays.
func set_faction_count(count: int) -> void:
	opening_ticks_left = 0
	var target: int = clampi(count, 2, MAX_FACTION_COUNT)
	faction_count = target
	inventory = []
	flood_active = []
	flood_shots_left = []
	flood_waves_left = []
	flood_wave_shots_left = []
	flood_wave_shots_total = []
	flood_wave_index = []
	flood_wave_ordinal = []
	flood_cast_total = []
	flood_timer = []
	flood_cooldown = []
	flood_base_angle = []
	flood_turret_entity = []
	reserve_target = []
	emit_accum = []
	flood_emit_budget = []
	accepted_total = []
	drawn_total = []
	flood_emitted_total = []
	regular_emitted_total = []
	regular_entities_total = []
	flood_entities_total = []
	inventory_peak = []
	inventory_positive_ticks = []
	flood_casts = []
	epoch_base_accepted = []
	epoch_base_drawn = []
	epoch_base_flood = []
	epoch_base_inventory = []
	epoch_base_regular_emitted = []
	epoch_base_emit_accum = []
	for _i in range(target):
		inventory.append(0)
		flood_active.append(false)
		flood_shots_left.append(0)
		flood_waves_left.append(0)
		flood_wave_shots_left.append(0)
		flood_wave_shots_total.append(0)
		flood_wave_index.append(0)
		flood_wave_ordinal.append(0)
		flood_cast_total.append(0)
		flood_timer.append(0.0)
		flood_cooldown.append(0.0)
		flood_base_angle.append(0.0)
		flood_turret_entity.append(0)
		reserve_target.append(0)
		emit_accum.append(0)
		flood_emit_budget.append(0)
		accepted_total.append(0)
		drawn_total.append(0)
		flood_emitted_total.append(0)
		regular_emitted_total.append(0)
		regular_entities_total.append(0)
		flood_entities_total.append(0)
		inventory_peak.append(0)
		inventory_positive_ticks.append(0)
		flood_casts.append(0)
		epoch_base_accepted.append(0)
		epoch_base_drawn.append(0)
		epoch_base_flood.append(0)
		epoch_base_inventory.append(0)
		epoch_base_regular_emitted.append(0)
		epoch_base_emit_accum.append(0)


func _emit_event(faction_id: int, phase: String, payload: Dictionary) -> void:
	if event_sink.is_valid():
		event_sink.call(faction_id, phase, payload)


# Conservation gap within the current diagnostic epoch (see baselines above).
func conservation_gap(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count:
		return 0
	return (accepted_total[faction_id] - epoch_base_accepted[faction_id]) \
		- (drawn_total[faction_id] - epoch_base_drawn[faction_id]) \
		- (flood_emitted_total[faction_id] - epoch_base_flood[faction_id]) \
		- (inventory[faction_id] - epoch_base_inventory[faction_id])


# F3 emission relation within the current diagnostic epoch: logical fire drawn
# from the inventory for regular shells must equal logical fire already placed
# into shells plus the fire still held in emit_accum (pending shell / tail).
func emission_gap(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count:
		return 0
	return (drawn_total[faction_id] - epoch_base_drawn[faction_id]) \
		- (regular_emitted_total[faction_id] - epoch_base_regular_emitted[faction_id]) \
		- (emit_accum[faction_id] - epoch_base_emit_accum[faction_id])


func reset() -> void:
	opening_ticks_left = 0
	for i in range(faction_count):
		inventory[i] = 0
		flood_active[i] = false
		flood_shots_left[i] = 0
		flood_waves_left[i] = 0
		flood_wave_shots_left[i] = 0
		flood_wave_shots_total[i] = 0
		flood_wave_index[i] = 0
		flood_wave_ordinal[i] = 0
		flood_cast_total[i] = 0
		flood_timer[i] = 0.0
		flood_cooldown[i] = 0.0
		flood_base_angle[i] = 0.0
		flood_turret_entity[i] = 0
		reserve_target[i] = 0
		emit_accum[i] = 0
		flood_emit_budget[i] = 0
		accepted_total[i] = 0
		drawn_total[i] = 0
		flood_emitted_total[i] = 0
		regular_emitted_total[i] = 0
		regular_entities_total[i] = 0
		flood_entities_total[i] = 0
		inventory_peak[i] = 0
		inventory_positive_ticks[i] = 0
		flood_casts[i] = 0
		epoch_base_accepted[i] = 0
		epoch_base_drawn[i] = 0
		epoch_base_flood[i] = 0
		epoch_base_inventory[i] = 0
		epoch_base_regular_emitted[i] = 0
		epoch_base_emit_accum[i] = 0
	aggregation_weight = GameConfig.FIRE_AGGREGATION_WEIGHT_DEFAULT
	epoch_index = 0


func inventory_cap() -> int:
	return GameConfig.get_faction_fire_inventory_cap()


# M1-4 T0: map-defined starting fire inventory. It is initial state, not
# production: accepted_total/drawn_total stay untouched and the diagnostic
# inventory baseline moves with it so conservation_gap remains zero.
func grant_initial_inventory(faction_id: int, amount: int) -> bool:
	if faction_id < 0 or faction_id >= faction_count or amount < 0:
		return false
	if inventory[faction_id] + amount > inventory_cap():
		return false
	if amount == 0:
		return true
	inventory[faction_id] += amount
	epoch_base_inventory[faction_id] += amount
	inventory_peak[faction_id] = maxi(inventory_peak[faction_id], inventory[faction_id])
	return true


func get_aggregation_weight() -> int:
	return aggregation_weight


func set_aggregation_weight(value: int) -> bool:
	if not GameConfig.FIRE_AGGREGATION_WEIGHTS.has(value):
		return false
	aggregation_weight = value
	return true


func note_regular_entity(faction_id: int, weight: int) -> void:
	if faction_id < 0 or faction_id >= faction_count:
		return
	regular_entities_total[faction_id] += 1
	regular_emitted_total[faction_id] += maxi(0, weight)


func note_flood_entity(faction_id: int) -> void:
	if faction_id < 0 or faction_id >= faction_count:
		return
	flood_entities_total[faction_id] += 1


func reserved(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count or not flood_active[faction_id]:
		return 0
	return maxi(0, flood_shots_left[faction_id])


# Shots a flood cast may spend right now: total inventory minus a running
# cast's reserve. The stockpile floor is NOT withheld from a flood ("泄洪可以调用积蓄库存").
func castable(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count:
		return 0
	return maxi(0, inventory[faction_id] - reserved(faction_id))


# Shots regular turrets may draw right now. The withheld amount is the larger of
# the stockpile target and a running flood reserve, so the two reservations are
# never double-counted; continuous fire (target 0) withholds only the reserve.
func available(faction_id: int) -> int:
	return 0 if opening_ticks_left > 0 else assignable(faction_id)


# A player may aim the opening rounds before the regular guns unlock.
func assignable(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count:
		return 0
	var withheld: int = maxi(reserved(faction_id), reserve_target[faction_id])
	return maxi(0, inventory[faction_id] - withheld)


# Adds up to `count` shots. Returns how many were actually accepted; the caller
# keeps the difference in pending (nothing is silently dropped).
func add(faction_id: int, count: int) -> int:
	if faction_id < 0 or faction_id >= faction_count or count <= 0:
		return 0
	var accepted: int = mini(count, maxi(0, inventory_cap() - inventory[faction_id]))
	inventory[faction_id] += accepted
	accepted_total[faction_id] += accepted
	inventory_peak[faction_id] = maxi(inventory_peak[faction_id], inventory[faction_id])
	return accepted


func has_inventory(faction_id: int) -> bool:
	return available(faction_id) > 0


func is_stockpiling(faction_id: int) -> bool:
	return faction_id >= 0 and faction_id < faction_count and reserve_target[faction_id] > 0


func get_reserve_target(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count:
		return 0
	return reserve_target[faction_id]


func set_reserve_target(faction_id: int, target: int) -> bool:
	if faction_id < 0 or faction_id >= faction_count:
		return false
	if not GameConfig.FIRE_RESERVE_TARGET_OPTIONS.has(target):
		return false
	reserve_target[faction_id] = target
	return true


# Toggle helper: enabled = default stockpile target (512), disabled = 0.
func set_stockpile(faction_id: int, enabled: bool) -> bool:
	return set_reserve_target(faction_id, GameConfig.FIRE_RESERVE_TARGET_DEFAULT if enabled else 0)


# One shot leaves the shared inventory for a regular turret shot. Only fire
# above the stockpile target (and above the running flood reserve) is drawable.
func draw(faction_id: int) -> bool:
	if faction_id < 0 or faction_id >= faction_count:
		return false
	if available(faction_id) <= 0:
		return false
	inventory[faction_id] -= 1
	drawn_total[faction_id] += 1
	return true


func flood_cooldown_left(faction_id: int) -> float:
	if faction_id < 0 or faction_id >= faction_count:
		return 0.0
	return flood_cooldown[faction_id]


func can_cast_flood(faction_id: int) -> Dictionary:
	if faction_id < 0 or faction_id >= faction_count:
		return {"ok": false, "reason": "faction"}
	if flood_active[faction_id]:
		return {"ok": false, "reason": "active"}
	if flood_cooldown[faction_id] > 0.0:
		return {"ok": false, "reason": "cooldown"}
	if castable(faction_id) <= 0:
		return {"ok": false, "reason": "empty"}
	return {"ok": true, "reason": ""}


func flood_plan_amount(faction_id: int) -> int:
	var pool: int = castable(faction_id)
	if pool <= 0:
		return 0
	var amount: int = pool * GameConfig.FIRE_FLOOD_RATIO_PERCENT / 100
	amount = mini(amount, GameConfig.FIRE_FLOOD_MAX_SHOTS)
	amount = mini(amount, pool)
	return maxi(1, amount)


# Starts a flood: reserves the planned shots inside the existing inventory.
# Nothing leaves the inventory until a shot is actually emitted, so a cancel
# cannot overflow the cap and cannot lose fire. The angle reference is frozen
# at cast time; the fan does not follow the turret sweep.
func cast_flood(faction_id: int, base_angle: float, turret_entity: int) -> Dictionary:
	var check: Dictionary = can_cast_flood(faction_id)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "")), "amount": 0}
	var amount: int = flood_plan_amount(faction_id)
	if amount <= 0:
		return {"ok": false, "reason": "empty", "amount": 0}
	flood_active[faction_id] = true
	flood_shots_left[faction_id] = amount
	flood_cast_total[faction_id] = amount
	flood_waves_left[faction_id] = GameConfig.FIRE_FLOOD_WAVES
	flood_wave_shots_left[faction_id] = 0
	flood_wave_shots_total[faction_id] = 0
	flood_wave_index[faction_id] = 0
	flood_wave_ordinal[faction_id] = 0
	flood_emit_budget[faction_id] = 0
	flood_timer[faction_id] = 0.0
	flood_cooldown[faction_id] = GameConfig.FIRE_FLOOD_COOLDOWN
	flood_base_angle[faction_id] = base_angle
	flood_turret_entity[faction_id] = turret_entity
	flood_casts[faction_id] += 1
	_emit_event(faction_id, "reserve", {"phase": "reserve", "amount": amount, "cast_total": amount})
	return {"ok": true, "reason": "", "amount": amount}


# Deterministic fan angle for one flood shot. Each wave sweeps the full fan in
# the opposite direction of the previous wave (ping-pong), so the cast is a
# stack of expanding sweeps instead of one continuous scan split into pieces.
# Pure function of its arguments.
static func flood_angle(base_angle: float, ordinal_in_wave: int, wave_shots: int, wave_index: int, faction_id: int) -> float:
	var denom: float = float(maxi(1, wave_shots))
	var f: float = (float(ordinal_in_wave) + 0.5) / denom
	var sweep: float = (f * 2.0 - 1.0) * GameConfig.FIRE_FLOOD_HALF_ANGLE_RAD
	if wave_index % 2 == 1:
		sweep = -sweep
	var jitter: float = 0.035 * sin(float(ordinal_in_wave) * 1.7 + float(wave_index) * 0.9 + float(faction_id) * 0.5)
	return base_angle + sweep + jitter


# Cancels the current cast. The unspent shots stay in the inventory because
# they were never removed from it; only the reserve is released.
func cancel_flood(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count or not flood_active[faction_id]:
		return 0
	var unspent: int = flood_shots_left[faction_id]
	flood_active[faction_id] = false
	flood_shots_left[faction_id] = 0
	flood_wave_shots_left[faction_id] = 0
	flood_wave_shots_total[faction_id] = 0
	flood_waves_left[faction_id] = 0
	flood_wave_index[faction_id] = 0
	flood_wave_ordinal[faction_id] = 0
	flood_emit_budget[faction_id] = 0
	flood_timer[faction_id] = 0.0
	flood_turret_entity[faction_id] = 0
	_emit_event(faction_id, "cancel", {
		"phase": "cancel",
		"unspent": unspent,
		"emitted": maxi(0, int(flood_cast_total[faction_id]) - unspent),
		"cast_total": int(flood_cast_total[faction_id]),
	})
	return unspent


# Elimination / match end settlement: an active cast is cancelled (its reserve
# is released back into the reserve-free pool; inventory is untouched). Any
# unspent inventory and emit_accum stay in FireSystem conserved; they are never
# transferred, refunded or deleted, and no live turret can draw them once the
# faction is eliminated or the match is over.
func cancel_all_floods() -> int:
	var canceled: int = 0
	for faction_id in range(faction_count):
		if flood_active[faction_id]:
			cancel_flood(faction_id)
			canceled += 1
	return canceled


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
	if opening_ticks_left > 0:
		opening_ticks_left -= 1
	for faction_id in range(faction_count):
		if flood_cooldown[faction_id] > 0.0:
			flood_cooldown[faction_id] = maxf(0.0, flood_cooldown[faction_id] - delta)
		if inventory[faction_id] > 0:
			inventory_positive_ticks[faction_id] += 1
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
	flood_timer[faction_id] = 0.0
	var pool = main.runtime.bullet_pool
	var battlefield = main.runtime.battlefield
	var gear: int = maxi(1, aggregation_weight)
	# F3: the per-tick budget is LOGICAL fire. A heavy shell (weight up to gear)
	# waits until accumulated budget covers it, so average logical release rate
	# stays at FIRE_FLOOD_LOGIC_PER_TICK per tick for every gear. The physical
	# entity cap is an independent pool-safety limit.
	if pool.active_headroom() <= 0:
		flood_emit_budget[faction_id] = 0
		return
	var budget: int = int(flood_emit_budget[faction_id]) + GameConfig.FIRE_FLOOD_LOGIC_PER_TICK
	var entities_this_tick: int = 0
	while entities_this_tick < GameConfig.FIRE_FLOOD_MAX_ENTITIES_PER_TICK:
		if flood_wave_shots_left[faction_id] <= 0:
			if flood_waves_left[faction_id] <= 0 or flood_shots_left[faction_id] <= 0:
				flood_emit_budget[faction_id] = 0
				_finish_flood(faction_id)
				return
			var remaining_waves: int = flood_waves_left[faction_id]
			var wave_count: int = int(ceil(float(flood_shots_left[faction_id]) / float(remaining_waves)))
			wave_count = mini(wave_count, flood_shots_left[faction_id])
			flood_wave_shots_left[faction_id] = wave_count
			flood_wave_shots_total[faction_id] = wave_count
			flood_wave_ordinal[faction_id] = 0
			flood_waves_left[faction_id] = remaining_waves - 1
		var k: int = flood_wave_ordinal[faction_id]
		# Each entity carries up to `gear` logical points; a wave remainder is a
		# lower-weight (1..gear-1) entity. The fan is spread over the actual
		# entity count so W=1 keeps the old wave shape.
		var weight: int = mini(gear, flood_wave_shots_left[faction_id])
		if budget < weight:
			flood_emit_budget[faction_id] = budget
			return
		if pool.active_headroom() <= 0:
			# Capacity block discards only this tick's pacing credit (never fire).
			flood_emit_budget[faction_id] = 0
			return
		if inventory[faction_id] < weight:
			flood_emit_budget[faction_id] = 0
			return
		var wave_entities: int = maxi(1, int(ceil(float(flood_wave_shots_total[faction_id]) / float(gear))))
		var angle: float = flood_angle(
			flood_base_angle[faction_id], k, wave_entities,
			flood_wave_index[faction_id], faction_id
		)
		var direction: Vector2 = Vector2.RIGHT.rotated(angle).normalized()
		var muzzle_distance: float = GameConfig.TURRET_RADIUS + 17.0
		var spawn_position: Vector2 = turret.global_position + direction * muzzle_distance
		if battlefield is Battlefield:
			spawn_position = battlefield.muzzle_position(spawn_position)
		var bullet = pool.spawn_bullet(faction_id, spawn_position, direction, battlefield, turret.all_turrets, weight)
		if bullet == null:
			flood_emit_budget[faction_id] = 0
			return
		_configure_flood_bullet(bullet, battlefield)
		flood_shot.emit(turret, spawn_position, direction, weight, flood_wave_index[faction_id])
		inventory[faction_id] -= weight
		flood_shots_left[faction_id] -= weight
		flood_wave_shots_left[faction_id] -= weight
		flood_wave_ordinal[faction_id] += 1
		flood_emitted_total[faction_id] += weight
		note_flood_entity(faction_id)
		budget -= weight
		flood_emit_budget[faction_id] = budget
		entities_this_tick += 1
		if flood_wave_shots_left[faction_id] <= 0:
			# Wave finished: pause before the next wave starts.
			if flood_shots_left[faction_id] <= 0 and flood_waves_left[faction_id] <= 0:
				flood_emit_budget[faction_id] = 0
				_finish_flood(faction_id)
				return
			# Wave done: advance the wave index so the NEXT wave starts on the
			# opposite sweep direction (wave 0 sweeps -half to +half, wave 1 the
			# reverse, ...). Imported mid-wave state keeps its current index.
			flood_wave_index[faction_id] += 1
			flood_timer[faction_id] = GameConfig.FIRE_FLOOD_WAVE_INTERVAL
			return
	if flood_shots_left[faction_id] <= 0 and flood_wave_shots_left[faction_id] <= 0 and flood_waves_left[faction_id] <= 0:
		flood_emit_budget[faction_id] = 0
		_finish_flood(faction_id)


func _configure_flood_bullet(bullet, battlefield) -> void:
	bullet.is_flood = true
	# Flood shots ignore LOCAL gravity later (D2). The global gravity lens is an
	# environment event and keeps affecting every bullet, flood included.
	bullet.gravity_immune = true
	var map_size: float = float(GameConfig.GRID_SIZE) * float(GameConfig.CELL_SIZE)
	if battlefield != null:
		map_size = float(battlefield.grid_size) * float(battlefield.cell_size)
	var travel: float = maxf(map_size * GameConfig.FIRE_FLOOD_RANGE_RATIO, float(GameConfig.BULLET_SPEED) * 0.25)
	bullet.lifetime = travel / maxf(1.0, float(GameConfig.BULLET_SPEED))


func _finish_flood(faction_id: int) -> void:
	if not flood_active[faction_id]:
		return
	var cast_total: int = int(flood_cast_total[faction_id])
	var emitted: int = cast_total - int(flood_shots_left[faction_id])
	# Unspent shots are already in the inventory; just drop the reserve.
	flood_active[faction_id] = false
	flood_shots_left[faction_id] = 0
	flood_wave_shots_left[faction_id] = 0
	flood_wave_shots_total[faction_id] = 0
	flood_waves_left[faction_id] = 0
	flood_wave_index[faction_id] = 0
	flood_wave_ordinal[faction_id] = 0
	flood_emit_budget[faction_id] = 0
	flood_timer[faction_id] = 0.0
	flood_turret_entity[faction_id] = 0
	_emit_event(faction_id, "fired", {"phase": "fired", "emitted": maxi(0, emitted), "cast_total": cast_total})


func export_state() -> Dictionary:
	var factions: Array = []
	for i in range(faction_count):
		factions.append({
			"inventory": inventory[i],
			"flood_active": flood_active[i],
			"flood_shots_left": flood_shots_left[i],
			"flood_waves_left": flood_waves_left[i],
			"flood_wave_shots_left": flood_wave_shots_left[i],
			"flood_wave_shots_total": flood_wave_shots_total[i],
			"flood_wave_index": flood_wave_index[i],
			"flood_wave_ordinal": flood_wave_ordinal[i],
			"flood_cast_total": flood_cast_total[i],
			"flood_timer": flood_timer[i],
			"flood_cooldown": flood_cooldown[i],
			"flood_base_angle": flood_base_angle[i],
			"flood_turret_entity": flood_turret_entity[i],
			"reserve_target": reserve_target[i],
			"emit_accum": emit_accum[i],
			"flood_emit_budget": flood_emit_budget[i],
		})
	return {"version": 4, "aggregation_weight": aggregation_weight, "factions": factions}


static func _int_like(value) -> bool:
	if value is int:
		return true
	if value is float:
		return is_finite(value) and value == floor(value)
	return false


static func _finite_number(value) -> bool:
	if value is int:
		return true
	if value is float:
		return is_finite(value)
	return false


# Strict schema/range check shared by the save codec and import_state. Returns
# {"ok": bool, "error": String}; never clamps or repairs, so a corrupted or
# hand-edited block is rejected instead of silently becoming another state.
static func validate_state(data, expected_count: int = FACTION_COUNT) -> Dictionary:
	if expected_count < 2 or expected_count > MAX_FACTION_COUNT:
		return {"ok": false, "error": "faction count"}
	if not (data is Dictionary):
		return {"ok": false, "error": "not a dictionary"}
	var block: Dictionary = data
	if not _int_like(block.get("version")):
		return {"ok": false, "error": "version"}
	var version: int = int(block.get("version"))
	# v1 predates the fire policy; v2 stored a stockpile bool; v3 stores the
	# reserve target in shots (0 = continuous fire); v4 adds the F3 aggregation
	# gear (top-level) and per-faction logical fire awaiting shell assembly.
	if version < 1 or version > 4:
		return {"ok": false, "error": "version"}
	var factions = block.get("factions")
	if not (factions is Array) or factions.size() != expected_count:
		return {"ok": false, "error": "factions"}
	if version >= 4:
		if not block.has("aggregation_weight"):
			return {"ok": false, "error": "aggregation_weight missing"}
		if not _int_like(block.get("aggregation_weight")):
			return {"ok": false, "error": "aggregation_weight type"}
		if not GameConfig.FIRE_AGGREGATION_WEIGHTS.has(int(block.get("aggregation_weight"))):
			return {"ok": false, "error": "aggregation_weight range"}
	var cap: int = GameConfig.get_faction_fire_inventory_cap()
	var max_shots: int = GameConfig.FIRE_FLOOD_MAX_SHOTS
	var max_waves: int = GameConfig.FIRE_FLOOD_WAVES
	for i in range(expected_count):
		var row = factions[i]
		if not (row is Dictionary):
			return {"ok": false, "error": "row %d" % i}
		var keys: Array = [
			"inventory", "flood_active", "flood_shots_left", "flood_waves_left",
			"flood_wave_shots_left", "flood_wave_shots_total", "flood_wave_index",
			"flood_wave_ordinal", "flood_cast_total", "flood_timer", "flood_cooldown",
			"flood_base_angle", "flood_turret_entity",
		]
		if version == 2:
			keys.append("stockpile")
		elif version >= 3:
			keys.append("reserve_target")
		if version >= 4:
			keys.append("emit_accum")
			keys.append("flood_emit_budget")
		for key in keys:
			if not row.has(key):
				return {"ok": false, "error": "missing %s" % key}
		if not (row.get("flood_active") is bool):
			return {"ok": false, "error": "flood_active type"}
		if row.has("stockpile") and not (row.get("stockpile") is bool):
			return {"ok": false, "error": "stockpile type"}
		if row.has("reserve_target"):
			if not _int_like(row.get("reserve_target")):
				return {"ok": false, "error": "reserve_target type"}
			var target: int = int(row.get("reserve_target"))
			if target < 0 or target > GameConfig.get_faction_fire_inventory_cap() or not GameConfig.FIRE_RESERVE_TARGET_OPTIONS.has(target):
				return {"ok": false, "error": "reserve_target range"}
		for key in ["inventory", "flood_shots_left", "flood_waves_left", "flood_wave_shots_left",
			"flood_wave_shots_total", "flood_wave_index", "flood_wave_ordinal",
			"flood_cast_total", "flood_turret_entity"]:
			if not _int_like(row.get(key)):
				return {"ok": false, "error": "%s type" % key}
		if version >= 4:
			if not _int_like(row.get("emit_accum")):
				return {"ok": false, "error": "emit_accum type"}
			if not _int_like(row.get("flood_emit_budget")):
				return {"ok": false, "error": "flood_emit_budget type"}
			var gear_value: int = int(block.get("aggregation_weight"))
			var emit: int = int(row.get("emit_accum"))
			if emit < 0 or emit > gear_value:
				return {"ok": false, "error": "emit_accum range %d" % i}
			var flood_budget: int = int(row.get("flood_emit_budget"))
			if flood_budget < 0 or flood_budget > GameConfig.FIRE_FLOOD_EMIT_BUDGET_MAX:
				return {"ok": false, "error": "flood_emit_budget range %d" % i}
		elif row.has("emit_accum"):
			var emit_old: int = int(row.get("emit_accum"))
			if emit_old < 0 or emit_old > GameConfig.FIRE_AGGREGATION_WEIGHT_MAX:
				return {"ok": false, "error": "emit_accum range %d" % i}
		if not _finite_number(row.get("flood_timer")) or not _finite_number(row.get("flood_cooldown")) \
			or not _finite_number(row.get("flood_base_angle")):
			return {"ok": false, "error": "float type"}
		var inventory: int = int(row.get("inventory"))
		var active: bool = bool(row.get("flood_active"))
		var shots_left: int = int(row.get("flood_shots_left"))
		var waves_left: int = int(row.get("flood_waves_left"))
		var wave_left: int = int(row.get("flood_wave_shots_left"))
		var wave_total: int = int(row.get("flood_wave_shots_total"))
		var wave_index: int = int(row.get("flood_wave_index"))
		var wave_ordinal: int = int(row.get("flood_wave_ordinal"))
		var cast_total: int = int(row.get("flood_cast_total"))
		var timer: float = float(row.get("flood_timer"))
		var cooldown: float = float(row.get("flood_cooldown"))
		var angle: float = float(row.get("flood_base_angle"))
		var entity: int = int(row.get("flood_turret_entity"))
		if inventory < 0 or inventory > cap:
			return {"ok": false, "error": "inventory range %d" % i}
		if shots_left < 0 or shots_left > max_shots or shots_left > inventory:
			return {"ok": false, "error": "flood_shots_left range %d" % i}
		if waves_left < 0 or waves_left > max_waves:
			return {"ok": false, "error": "flood_waves_left range %d" % i}
		if wave_left < 0 or wave_left > max_shots or wave_left > shots_left:
			return {"ok": false, "error": "flood_wave_shots_left range %d" % i}
		if wave_total < 0 or wave_total > max_shots or wave_left > wave_total:
			return {"ok": false, "error": "flood_wave_shots_total range %d" % i}
		if wave_index < 0 or wave_index >= max_waves:
			return {"ok": false, "error": "flood_wave_index range %d" % i}
		if wave_ordinal < 0 or wave_ordinal > wave_total:
			return {"ok": false, "error": "flood_wave_ordinal range %d" % i}
		if cast_total < 0 or cast_total > max_shots or cast_total < shots_left:
			return {"ok": false, "error": "flood_cast_total range %d" % i}
		if timer < 0.0 or timer > 60.0:
			return {"ok": false, "error": "flood_timer range %d" % i}
		if cooldown < 0.0 or cooldown > GameConfig.FIRE_FLOOD_COOLDOWN + 0.001:
			return {"ok": false, "error": "flood_cooldown range %d" % i}
		if absf(angle) > 1000.0:
			return {"ok": false, "error": "flood_base_angle range %d" % i}
		if entity < 0 or entity > 1000000:
			return {"ok": false, "error": "flood_turret_entity range %d" % i}
		if active:
			if shots_left <= 0 and wave_left <= 0 and waves_left <= 0:
				return {"ok": false, "error": "active cast has nothing left %d" % i}
			if wave_index + waves_left > max_waves:
				return {"ok": false, "error": "wave accounting %d" % i}
			if entity <= 0:
				return {"ok": false, "error": "active cast without turret %d" % i}
		else:
			if shots_left != 0 or waves_left != 0 or wave_left != 0 or wave_total != 0 or wave_ordinal != 0 or wave_index != 0:
				return {"ok": false, "error": "inactive cast keeps state %d" % i}
			if version >= 4 and int(row.get("flood_emit_budget")) != 0:
				return {"ok": false, "error": "inactive cast keeps emit budget %d" % i}
	return {"ok": true, "error": ""}


# Restores the simulation fields only. Diagnostic counters stay cumulative in
# this process; the epoch baseline is rebuilt from the imported inventory so
# conservation checks remain valid across a save/restore boundary.
func import_state(data, expected_count: int = -1) -> bool:
	var target_count: int = faction_count if expected_count <= 0 else clampi(expected_count, 2, MAX_FACTION_COUNT)
	if not bool(validate_state(data, target_count).get("ok", false)):
		return false
	var factions: Array = (data as Dictionary).get("factions", [])
	var version: int = int((data as Dictionary).get("version", 0))
	aggregation_weight = int((data as Dictionary).get("aggregation_weight", GameConfig.FIRE_AGGREGATION_WEIGHT_DEFAULT)) if version >= 4 else GameConfig.FIRE_AGGREGATION_WEIGHT_DEFAULT
	if faction_count != target_count or inventory.size() != target_count:
		set_faction_count(target_count)
	for i in range(faction_count):
		var row: Dictionary = factions[i]
		emit_accum[i] = int(row.get("emit_accum", 0)) if version >= 4 else 0
		flood_emit_budget[i] = int(row.get("flood_emit_budget", 0)) if version >= 4 else 0
		inventory[i] = int(row.get("inventory"))
		flood_active[i] = bool(row.get("flood_active"))
		flood_shots_left[i] = int(row.get("flood_shots_left"))
		flood_waves_left[i] = int(row.get("flood_waves_left"))
		flood_wave_shots_left[i] = int(row.get("flood_wave_shots_left"))
		flood_wave_shots_total[i] = int(row.get("flood_wave_shots_total"))
		flood_wave_index[i] = int(row.get("flood_wave_index"))
		flood_wave_ordinal[i] = int(row.get("flood_wave_ordinal"))
		flood_cast_total[i] = int(row.get("flood_cast_total"))
		flood_timer[i] = float(row.get("flood_timer"))
		flood_cooldown[i] = float(row.get("flood_cooldown"))
		flood_base_angle[i] = float(row.get("flood_base_angle"))
		flood_turret_entity[i] = int(row.get("flood_turret_entity"))
		if row.has("reserve_target"):
			reserve_target[i] = int(row.get("reserve_target"))
		elif row.has("stockpile"):
			reserve_target[i] = GameConfig.FIRE_RESERVE_TARGET_DEFAULT if bool(row.get("stockpile")) else 0
		else:
			reserve_target[i] = 0
		epoch_base_accepted[i] = accepted_total[i]
		epoch_base_drawn[i] = drawn_total[i]
		epoch_base_flood[i] = flood_emitted_total[i]
		epoch_base_inventory[i] = inventory[i]
		epoch_base_regular_emitted[i] = regular_emitted_total[i]
		epoch_base_emit_accum[i] = emit_accum[i]
	epoch_index += 1
	return true
