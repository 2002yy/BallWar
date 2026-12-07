extends SceneTree

# G4-A1: neutral facility ownership, rotation and tick-local claim protection.
# Integration-level: uses the real Main/Battlefield/BulletPool/TurretRoster but
# never relies on wall-clock frames for simulation order.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const STEP: float = 1.0 / 60.0

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[FacilityTurretTest] neutral facility claim, rotation and protection")
	_main = MainScene.new()
	_main.name = "G4FacilityMain"
	_main.selected_grid_size = 40
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	for i in range(4):
		await process_frame

	_test_constants(t)
	await _test_structure(t)
	await _test_claim_and_protection(t)
	await _test_claimed_friendly_fire(t)
	await _test_eliminated_attacker(t)
	await _test_rotation_and_fire_conservation(t)
	await _test_claim_with_volley_in_flight(t)
	await _test_survival_zero_territory(t)
	await _test_all_turrets_destroyed(t)
	await _test_guards(t)
	await _test_switch_and_labels(t)

	_main._cleanup_game_layer()
	await process_frame
	_main.queue_free()
	# Let the banner/claim audio playback and its Ogg resources release before
	# the SceneTree exits; otherwise the runner exits 1 on leaked audio objects.
	for i in range(40):
		await process_frame
	t.report("FacilityTurretTest")
	quit(0 if t.failures.is_empty() else 1)


func _test_constants(t: TestAssert) -> void:
	t.eq(Turret.NEUTRAL_FACTION, TurretRoster.NEUTRAL_FACTION, "G4A neutral faction constant matches the roster")


func _start(t: TestAssert, layout: String = "lr") -> bool:
	var ok: bool = _main.start_facility_lab(40, layout)
	t.that(ok, "G4A facility lab starts (%s)" % layout)
	return ok


func _facilities() -> Array:
	var out: Array = []
	var roster: TurretRoster = _main.runtime.turret_roster
	for entity_id in _main.runtime.combat_turrets:
		var turret = _main.runtime.combat_turrets[entity_id]
		if turret != null and is_instance_valid(turret) and turret.facility:
			out.append(turret)
	out.sort_custom(func(a, b): return int(roster.id_of(a)) < int(roster.id_of(b)))
	return out


func _hit(turret: Turret, faction_id: int) -> bool:
	# Real projectile path without adding the bullet to the tree or the pool.
	var bullet := Bullet.new()
	bullet.pool = _main.runtime.bullet_pool
	bullet.setup(faction_id, turret.global_position, Vector2.RIGHT, _main.runtime.battlefield, _main.runtime.combat_turrets)
	var consumed: bool = bullet._try_hit_enemy_turret()
	bullet.free()
	return consumed


func _step() -> void:
	_main.runtime.bullet_pool.step_controlled(STEP)


func _fire_blue(count: int) -> ControlChamber:
	var chamber: ControlChamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	chamber.pending_count = count
	_main._on_chamber_release_requested(GameConfig.Faction.BLUE, count, chamber)
	return chamber


func _burst_sum(faction_id: int) -> int:
	var total: int = 0
	for entity_id in _main.runtime.combat_turrets:
		var turret = _main.runtime.combat_turrets[entity_id]
		if turret != null and is_instance_valid(turret) and int(turret.faction_id) == faction_id:
			total += int(turret.burst_remaining)
	return total


func _test_structure(t: TestAssert) -> void:
	await _start(t)
	var roster: TurretRoster = _main.runtime.turret_roster
	var facilities: Array = _facilities()
	t.eq(_main.runtime.combat_turrets.size(), 6, "G4A entity view holds four primaries and two facilities")
	t.eq(_main.runtime.turrets.size(), 4, "G4A representative map stays at four factions")
	t.eq(facilities.size(), 2, "G4A two facilities exist")
	t.eq(roster.next_id(), 7, "G4A next entity id is seven")
	t.that(bool(_main.runtime.facility_lab), "G4A facility mode flag is set")
	var expected_hp: int = GameConfig.get_turret_max_health(40)
	for turret in facilities:
		t.that(int(turret.faction_id) == Turret.NEUTRAL_FACTION, "G4A facility starts neutral")
		t.that(int(roster.id_of(turret)) >= 5, "G4A facility id is a stable extra slot")
		t.eq(int(turret.max_health), expected_hp, "G4A facility uses full turret HP")
		t.eq(int(turret.health), expected_hp, "G4A facility starts at full HP")
		t.eq(int(turret.burst_remaining), 0, "G4A neutral facility has no queued fire")
		t.eq(int(turret.shots_fired_total), 0, "G4A neutral facility has not fired")
		t.that(turret.is_neutral(), "G4A is_neutral helper agrees")
	var first_cell: Vector2i = _main.runtime.battlefield.world_to_cell(facilities[0].global_position)
	var second_cell: Vector2i = _main.runtime.battlefield.world_to_cell(facilities[1].global_position)
	t.eq(first_cell, Vector2i(10, 20), "G4A left layout anchors on the blue/green front")
	t.eq(second_cell, Vector2i(29, 20), "G4A left layout mirrors on the red/yellow front")
	_step()
	_step()
	t.eq(int(facilities[0].shots_fired_total), 0, "G4A neutral facility still does not fire after ticks")
	t.eq(int(facilities[1].shots_fired_total), 0, "G4A second neutral facility still does not fire")


func _test_claim_and_protection(t: TestAssert) -> void:
	await _start(t)
	var roster: TurretRoster = _main.runtime.turret_roster
	var facilities: Array = _facilities()
	var target: Turret = facilities[0]
	var entity_id: int = roster.id_of(target)
	var hp_before: int = int(target.health)
	t.that(not _hit(target, GameConfig.Faction.BLUE), "G4A claiming bullet is not consumed")
	t.eq(int(target.faction_id), GameConfig.Faction.BLUE, "G4A live faction claims the facility")
	t.eq(int(roster.id_of(target)), entity_id, "G4A claim keeps the entity id")
	t.eq(int(target.health), hp_before, "G4A claim does not damage the facility")
	var cell: Vector2i = _main.runtime.battlefield.world_to_cell(target.global_position)
	t.eq(int(_main.runtime.battlefield.owners[cell.x][cell.y]), GameConfig.Faction.BLUE, "G4A claim assigns the anchor cell")

	# Same tick: an enemy hit is consumed but does no damage.
	t.that(_hit(target, GameConfig.Faction.RED), "G4A same-tick enemy hit is consumed")
	t.eq(int(target.health), hp_before, "G4A same-tick enemy hit deals no damage")
	# Next tick: normal damage.
	_step()
	t.that(_hit(target, GameConfig.Faction.RED), "G4A next-tick enemy hit is consumed")
	t.eq(int(target.health), hp_before - GameConfig.BULLET_DAMAGE, "G4A next-tick enemy hit damages the facility")

	# The guard is tick-local, not a permanent shield.
	_step()
	_hit(target, GameConfig.Faction.RED)
	t.eq(int(target.health), hp_before - GameConfig.BULLET_DAMAGE * 2, "G4A claim protection expires after one tick")


func _test_claimed_friendly_fire(t: TestAssert) -> void:
	await _start(t)
	var facilities: Array = _facilities()
	var target: Turret = facilities[0]
	_hit(target, GameConfig.Faction.BLUE)
	var hp: int = int(target.health)
	var cell: Vector2i = _main.runtime.battlefield.world_to_cell(target.global_position)
	var owner_before: int = int(_main.runtime.battlefield.owners[cell.x][cell.y])
	t.that(not _hit(target, GameConfig.Faction.BLUE), "G4A friendly projectile passes through a claimed facility")
	t.eq(int(target.health), hp, "G4A friendly projectile deals no damage")
	t.eq(int(_main.runtime.battlefield.owners[cell.x][cell.y]), owner_before, "G4A friendly projectile does not change the anchor cell")


func _test_eliminated_attacker(t: TestAssert) -> void:
	await _start(t)
	var roster: TurretRoster = _main.runtime.turret_roster
	var red_primary: Turret = _main.runtime.turrets[GameConfig.Faction.RED]
	red_primary.take_damage(red_primary.health)
	t.that(roster.live_ids(GameConfig.Faction.RED).is_empty(), "G4A eliminated faction has no live turret")
	var target: Turret = _facilities()[0]
	t.that(not _hit(target, GameConfig.Faction.RED), "G4A eliminated faction's projectile cannot claim")
	t.eq(int(target.faction_id), Turret.NEUTRAL_FACTION, "G4A facility stays neutral after a dead faction hit")


func _test_rotation_and_fire_conservation(t: TestAssert) -> void:
	# Baseline: one volley is one turret's queue.
	await _start(t)
	var chamber: ControlChamber = _fire_blue(10)
	var baseline_queue: int = int(_main.runtime.bullet_pool.get_tracked_queue_total())
	t.eq(baseline_queue, 10, "G4A baseline volley queues exactly ten shots")
	t.eq(_burst_sum(GameConfig.Faction.BLUE), 10, "G4A baseline fire total is ten")

	# Claim both facilities, then fire the same ten shots.
	await _start(t)
	var roster: TurretRoster = _main.runtime.turret_roster
	var facilities: Array = _facilities()
	for turret in facilities:
		_hit(turret, GameConfig.Faction.BLUE)
	t.eq(roster.live_ids(GameConfig.Faction.BLUE).size(), 3, "G4A one faction can hold three turrets")
	t.eq(_burst_sum(GameConfig.Faction.BLUE), 0, "G4A claiming alone creates no queued fire")
	chamber = _fire_blue(10)
	t.eq(int(_main.runtime.bullet_pool.get_tracked_queue_total()), 10, "G4A three-turret faction still queues ten shots")
	t.eq(_burst_sum(GameConfig.Faction.BLUE), 10, "G4A three-turret faction does not duplicate the volley")
	var firing_turrets: int = 0
	for entity_id in _main.runtime.combat_turrets:
		var turret = _main.runtime.combat_turrets[entity_id]
		if turret != null and int(turret.faction_id) == GameConfig.Faction.BLUE and int(turret.burst_remaining) > 0:
			firing_turrets += 1
	t.eq(firing_turrets, 1, "G4A one volley is routed to exactly one turret")

	# Three live entities rotate deterministically.
	_main.runtime.selected_next_turret.erase(GameConfig.Faction.BLUE)
	_main.runtime.last_dispatched_turret[GameConfig.Faction.BLUE] = 0
	var seen: Array = []
	for i in range(3):
		var current: Turret = _main._next_lab_turret(GameConfig.Faction.BLUE)
		seen.append(roster.id_of(current))
		_main.runtime.last_dispatched_turret[GameConfig.Faction.BLUE] = roster.id_of(current)
	t.eq(seen.size(), 3, "G4A rotation visits three slots")
	t.that(seen[0] != seen[1] and seen[1] != seen[2] and seen[0] != seen[2], "G4A rotation covers all three live entities")


func _test_claim_with_volley_in_flight(t: TestAssert) -> void:
	await _start(t)
	var chamber: ControlChamber = _fire_blue(10)
	var linked_before: Turret = chamber.linked_turret
	# The turret spawns during its own physics step; do that explicitly instead
	# of waiting for a frame so the test stays deterministic.
	linked_before._physics_process(STEP)
	_step()
	var remaining_before: int = int(linked_before.burst_remaining)
	var active_before: int = int(_main.runtime.bullet_pool.get_active_count())
	t.gt(active_before, 0, "G4A volley is in flight before the claim")
	var target: Turret = _facilities()[1]
	t.eq(int(target.burst_remaining), 0, "G4A in-flight volley was not routed to the facility")
	t.that(not _hit(target, GameConfig.Faction.BLUE), "G4A claim lands while a volley is in flight")
	t.eq(int(target.faction_id), GameConfig.Faction.BLUE, "G4A facility is claimed during the volley")
	t.eq(chamber.linked_turret, linked_before, "G4A claim does not retarget the active volley")
	t.eq(int(linked_before.burst_remaining), remaining_before, "G4A claim does not change the active turret queue")
	t.eq(int(_main.runtime.bullet_pool.get_active_count()), active_before, "G4A claim does not consume in-flight bullets")
	t.eq(int(target.burst_remaining), 0, "G4A claimed facility does not steal the active volley")


func _test_survival_zero_territory(t: TestAssert) -> void:
	await _start(t)
	var roster: TurretRoster = _main.runtime.turret_roster
	var facilities: Array = _facilities()
	_hit(facilities[0], GameConfig.Faction.BLUE)
	var blue_primary: Turret = _main.runtime.turrets[GameConfig.Faction.BLUE]
	blue_primary.take_damage(blue_primary.health)
	t.that(not _main.runtime.chambers[GameConfig.Faction.BLUE].is_damaged, "G4A captured facility keeps the chamber alive")
	t.that(not roster.live_ids(GameConfig.Faction.BLUE).is_empty(), "G4A captured facility prevents elimination")
	t.eq(bool(_main.runtime.turrets[GameConfig.Faction.BLUE].facility), true, "G4A captured facility becomes the representative")

	# Territory zero: the faction may still fire and take a cell back.
	var field = _main.runtime.battlefield
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			field.owners[x][y] = GameConfig.Faction.RED
	field.rebuild_owner_counts()
	t.eq(int(field.count_cells_by_team().get(GameConfig.Faction.BLUE, 0)), 0, "G4A fixture zeroes blue territory")
	_fire_blue(10)
	t.eq(int(_main.runtime.bullet_pool.get_tracked_queue_total()), 10, "G4A zero-territory faction still fires")
	var start: Vector2 = field.to_global((Vector2(4, 4) + Vector2(0.5, 0.5)) * float(field.cell_size))
	var bullet = _main.runtime.bullet_pool.spawn_bullet(GameConfig.Faction.BLUE, start, Vector2.RIGHT, field, _main.runtime.combat_turrets)
	bullet.turret_hit_check_timer = 999.0
	bullet.spawn_frame = -1
	_step()
	t.gt(int(field.count_cells_by_team().get(GameConfig.Faction.BLUE, 0)), 0, "G4A zero-territory faction can capture cells again")


func _test_all_turrets_destroyed(t: TestAssert) -> void:
	await _start(t)
	var roster: TurretRoster = _main.runtime.turret_roster
	# A projectile already in flight must not claim after its faction dies.
	var target: Turret = _facilities()[0]
	var blue_primary: Turret = _main.runtime.turrets[GameConfig.Faction.BLUE]
	blue_primary.take_damage(blue_primary.health)
	t.that(roster.live_ids(GameConfig.Faction.BLUE).is_empty(), "G4A faction is eliminated without a facility")
	t.that(not _hit(target, GameConfig.Faction.BLUE), "G4A residual projectile cannot claim after elimination")
	t.eq(int(target.faction_id), Turret.NEUTRAL_FACTION, "G4A facility stays neutral after the faction dies")


func _test_guards(t: TestAssert) -> void:
	await _start(t)
	var roster: TurretRoster = _main.runtime.turret_roster
	var target: Turret = _facilities()[0]
	var entity_id: int = roster.id_of(target)
	_main.is_game_over = true
	_main._on_neutral_claim_requested(target, GameConfig.Faction.BLUE)
	t.eq(int(target.faction_id), Turret.NEUTRAL_FACTION, "G4A game over rejects the claim")
	_main.is_game_over = false
	_main._restore_barrier_active = true
	_main._on_neutral_claim_requested(target, GameConfig.Faction.BLUE)
	t.eq(int(target.faction_id), Turret.NEUTRAL_FACTION, "G4A restore barrier rejects the claim")
	_main._restore_barrier_active = false
	t.that(not roster.claim_neutral(entity_id, Turret.NEUTRAL_FACTION), "G4A neutral faction cannot claim")
	t.that(not roster.claim_neutral(entity_id, 4), "G4A out-of-range faction cannot claim")


func _test_switch_and_labels(t: TestAssert) -> void:
	await _start(t)
	var roster: TurretRoster = _main.runtime.turret_roster
	var facilities: Array = _facilities()
	for turret in facilities:
		_hit(turret, GameConfig.Faction.BLUE)
	var primary: Turret = _main.runtime.turrets[GameConfig.Faction.BLUE]
	t.eq(_main._lab_turret_role(primary, GameConfig.Faction.BLUE), "主炮", "G4A route labels the primary")
	t.eq(_main._lab_turret_role(facilities[0], GameConfig.Faction.BLUE), "设施", "G4A route labels a facility")

	_main.runtime.selected_next_turret.erase(GameConfig.Faction.BLUE)
	_main.runtime.last_dispatched_turret[GameConfig.Faction.BLUE] = 0
	var picks: Array = []
	for i in range(3):
		_main._switch_next_turret(GameConfig.Faction.BLUE)
		picks.append(int(_main.runtime.selected_next_turret[GameConfig.Faction.BLUE]))
	t.eq(picks.size(), 3, "G4A manual switch records three picks")
	t.that(picks[0] != picks[1] and picks[1] != picks[2] and picks[0] != picks[2], "G4A manual switch cycles all three entities")

	# Leave a single facility alive and verify the solo label.
	primary.take_damage(primary.health)
	facilities[0].take_damage(facilities[0].health)
	var survivor: Turret = _main.runtime.turrets[GameConfig.Faction.BLUE]
	t.eq(bool(survivor.facility), true, "G4A solo survivor is the facility")
	_main._refresh_lab_route(GameConfig.Faction.BLUE)
	var labels: Dictionary = _main._ui_runtime_ref("top_bar_state_labels", {})
	var label = labels.get(GameConfig.Faction.BLUE, null)
	t.that(label != null and str(label.text).contains("独守"), "G4A solo facility is labelled as holding alone")
