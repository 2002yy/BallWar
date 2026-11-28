extends SceneTree

const BLUE := GameConfig.Faction.BLUE
const RED := GameConfig.Faction.RED

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := TestAssert.new()
	var main = load("res://scenes/Main.tscn").instantiate()
	main.match_seed = 7341
	root.add_child(main)
	main.audio_manager.set_enabled(false)
	main._start_game(40, true, false)
	var pool: BulletPool = main.runtime.bullet_pool
	t.eq(pool.collision_resolver, null, "classic continues to use independent projectiles")
	t.that(not pool.is_physics_processing(), "classic does not schedule the collision phase")

	main.collision_lab_enabled = true
	main._start_game(40, true, false)
	var field: Battlefield = main.runtime.battlefield
	pool = main.runtime.bullet_pool
	t.eq(main.runtime.match_config.weapon_ruleset_id, WeaponRuleset.COLLISION_LAB_ID, "the match selects the experimental ruleset")
	t.that(not main._save_game_progress().ok, "experimental games cannot write normal saves")
	var initial_counts := field.count_cells_by_team()

	main._launch_collision_duel()
	t.eq(pool.get_active_count(), 16, "the experiment starts with eight standard shots on each side")
	var starting_shot: Bullet = pool.get_active_bullets()[0]
	t.that(not starting_shot.is_physics_processing(), "pool-owned bullets cannot run their own step")
	pool._physics_process(0.5)
	t.that(is_equal_approx(starting_shot.age, MatchClock.STEP_SECONDS), "pool ignores engine delta and advances one fixed step")
	for step in range(45):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(pool.get_active_count(), 0, "the 8v8 projectiles cancel before crossing into rival territory")
	t.eq(pool.collision_resolver.removed_projectiles, 16, "all sixteen removals came from collisions")
	t.eq(field.count_cells_by_team(), initial_counts, "intercepted shots do not capture tiles")

	# Across two buckets at tick end. The projectiles touch midway through the step.
	var a := _spawn(pool, field, BLUE, Vector2(75, 75), Vector2.RIGHT)
	var b := _spawn(pool, field, RED, Vector2(108, 75), Vector2.LEFT)
	a.speed = 2400.0
	b.speed = 2400.0
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(pool.collision_resolver.removed_projectiles, 18, "a swept crossing between endpoints cancels both fast test shots")

	# Initially touching, then finishing in buckets two apart at standard speed.
	a = _spawn(pool, field, BLUE, Vector2(66.7, 79), Vector2.LEFT)
	b = _spawn(pool, field, RED, Vector2(76.3, 79), Vector2.RIGHT)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(pool.collision_resolver.removed_projectiles, 20, "search includes both shot travel and physical radii across buckets")

	var first := _spawn(pool, field, BLUE, Vector2(78, 80), Vector2.RIGHT)
	var second := _spawn(pool, field, BLUE, Vector2(78, 84), Vector2.RIGHT)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(first.is_active and second.is_active, "same-faction projectiles pass through one another")
	var opposite := _spawn(pool, field, RED, Vector2(85, 82), Vector2.LEFT)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not first.is_active and not second.is_active and not opposite.is_active, "all simultaneous enemy contacts are removed")
	t.eq(pool.collision_resolver.removed_projectiles, 23, "simultaneous removal counts each projectile only once")
	t.eq(field.count_cells_by_team(), initial_counts, "the removed enemy shot cannot capture the landing tile")
	t.eq(pool.inactive_bullets.size(), 16, "reused projectiles return once to the pool")

	_check_velocity(main, t)
	_check_heavy(main, t)
	_check_piercing(main, t)
	main.queue_free()
	await process_frame
	t.report("ProjectileCollisionTestRunner")
	quit(0 if t.failures.is_empty() else 1)

func _check_velocity(main, t: TestAssert) -> void:
	main.velocity_lab_enabled = true
	main._start_game(40, true, false)
	var field: Battlefield = main.runtime.battlefield
	var pool: BulletPool = main.runtime.bullet_pool
	var chamber: ControlChamber = main.runtime.chambers[BLUE]
	var turret: Turret = main.runtime.turrets[BLUE]
	var velocity := WeaponRuleset.BulletType.VELOCITY
	var standard := WeaponRuleset.BulletType.STANDARD
	t.eq(main.runtime.match_config.weapon_ruleset_id, WeaponRuleset.VELOCITY_LAB_ID, "the launch selects the velocity ruleset")
	t.eq(main._build_volley(5), {velocity: 2, standard: 1}, "five firepower buys two velocity and one standard shot")
	t.eq(main._build_volley(1), {standard: 1}, "a single point still produces standard ammunition")

	# Land a real control ball in the release gate, then manually step the turret.
	chamber.pending_count = 5
	var control: ControlBall = chamber.balls[0]
	var release_x := lerpf(chamber._current_x2_width(), chamber.chamber_size.x, 0.25)
	control.position = Vector2(release_x, chamber.chamber_size.y - control.radius - 1.0)
	control.velocity = Vector2(0, 120)
	chamber._physics_process(MatchClock.STEP_SECONDS)
	t.eq(chamber.locked_remaining, 3, "the chamber lock reports physical shots")
	t.eq(turret.remaining_firepower(), 5, "initial burst stores its full firepower value")
	turret._physics_process(MatchClock.STEP_SECONDS)
	t.eq(turret.remaining_firepower(), 4, "one ordinary shot spends one point")
	chamber.cancel_current_burst_with_refund(0.5)
	t.eq(chamber.pending_count, 2, "a jam refunds half the unspent firepower")
	t.eq(turret.burst_remaining, 0, "cancel clears the typed queue")

	main._on_chamber_release_requested(BLUE, 5, chamber)
	for step in range(8):
		turret._physics_process(MatchClock.STEP_SECONDS)
	var rounds: Array = pool.get_active_bullets()
	var types: Array = []
	for bullet in rounds:
		types.append(bullet.type_id)
	t.eq(types, [standard, standard, velocity, velocity], "normal turret fire creates the paid projectile types in stable order")
	t.that(not chamber.is_locked, "the normal burst unlocks the chamber after its three shots")
	pool.clear_active()

	var fast: Bullet = _spawn(pool, field, BLUE, Vector2(258, 91), Vector2.RIGHT, velocity)
	t.eq([fast.speed, fast.physical_radius, fast.turret_damage], [324.0, 3.0, 2], "fast projectile uses the lab profile")
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(fast.is_active and fast.capture_budget == 1, "the first enemy tile spends one of two captures")
	for step in range(3):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not fast.is_active, "the second capture consumes the velocity projectile")
	t.eq([field.owners[20][7], field.owners[21][7]], [BLUE, BLUE], "the shot captures successive enemy tiles")
	var reused := _spawn(pool, field, BLUE, Vector2(253, 189), Vector2.RIGHT)
	t.eq(reused, fast, "the pool reuses the previously fired velocity projectile")
	t.eq([reused.type_id, reused.speed, reused.physical_radius, reused.capture_budget, reused.turret_damage, reused.collision_mass],
		[standard, GameConfig.BULLET_SPEED, GameConfig.BULLET_RADIUS, 1, GameConfig.BULLET_DAMAGE, 1.0], "reuse resets every projectile property")
	var light: Bullet = _spawn(pool, field, RED, Vector2(267, 189), Vector2.LEFT, velocity)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(reused.is_active and not light.is_active, "a normal projectile intercepts a lighter velocity projectile and survives")
	pool.clear_active()

	var left: Bullet = _spawn(pool, field, BLUE, Vector2(257, 201), Vector2.RIGHT, velocity)
	var right: Bullet = _spawn(pool, field, RED, Vector2(263, 206.9), Vector2.LEFT, velocity)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not left.is_active and not right.is_active, "swept grazing velocity shots cancel even though both endpoints miss")

	var target: Turret = main.runtime.turrets[RED]
	var health := target.health
	var attacker: Bullet = pool.spawn_bullet(BLUE, target.global_position, Vector2.LEFT, field, {RED: target}, velocity)
	t.that(attacker._try_hit_enemy_turret(), "a velocity projectile can hit a turret")
	t.eq(target.health, health - 2, "the fast round deals two damage")

func _check_heavy(main, t: TestAssert) -> void:
	main.velocity_lab_enabled = false
	main.heavy_lab_enabled = true
	main._start_game(40, true, false)
	var heavy_type := WeaponRuleset.BulletType.HEAVY
	var standard := WeaponRuleset.BulletType.STANDARD
	var field: Battlefield = main.runtime.battlefield
	var pool: BulletPool = main.runtime.bullet_pool
	var chamber: ControlChamber = main.runtime.chambers[BLUE]
	var turret: Turret = main.runtime.turrets[BLUE]
	t.eq(main.runtime.match_config.weapon_ruleset_id, WeaponRuleset.HEAVY_LAB_ID, "heavy rounds have a dedicated experimental ruleset")
	t.eq(main._build_volley(23), {heavy_type: 2, standard: 3}, "23 firepower buys two heavy rounds and three normal rounds")
	t.eq(main._build_volley(9), {standard: 9}, "firepower under the heavy threshold remains standard")
	t.that(not main._save_game_progress().ok, "the heavy lab cannot write normal saves")
	main._on_chamber_release_requested(BLUE, 23, chamber)
	t.eq(chamber.locked_remaining, 5, "the chamber tracks five physical projectiles")
	t.eq(turret.remaining_firepower(), 23, "the queue tracks all 23 firepower")
	for step in range(11):
		turret._physics_process(MatchClock.STEP_SECONDS)
	var types: Array = []
	for bullet in pool.get_active_bullets():
		types.append(bullet.type_id)
	t.eq(types, [standard, standard, standard, heavy_type, heavy_type], "the usual turret burst spawns the correct rounds")
	t.that(not chamber.is_locked, "the heavy volley finishes on the normal burst lifecycle")
	pool.clear_active()

	var heavy := _spawn(pool, field, BLUE, Vector2(259, 84.5), Vector2.RIGHT, heavy_type)
	t.eq([heavy.speed, heavy.physical_radius, heavy.collision_mass, heavy.capture_budget, heavy.turret_damage],
		[75.6, 10.0, 6.0, 10, 20], "the experimental round has a 10-point shared reserve")
	var defender := _spawn(pool, field, RED, Vector2(275, 84.5), Vector2.LEFT)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(heavy.is_active and not defender.is_active, "the heavy projectile destroys one enemy shot")
	t.eq(field.owners[20][6], BLUE, "the surviving heavy projectile captures an enemy tile in the same tick")
	t.eq([heavy.capture_budget, heavy.turret_damage], [8, 16], "collision and capture each spend one point before turret damage")
	var target: Turret = main.runtime.turrets[RED]
	var old_health := target.health
	heavy.target_turrets = {RED: target}
	heavy.global_position = target.global_position - Vector2(GameConfig.TURRET_HIT_RADIUS + 9.0, 0)
	t.that(heavy._try_hit_enemy_turret(), "the heavy radius counts when grazing the tower")
	t.eq(target.health, old_health - 16, "the hit deals twice the current energy")
	pool.clear_active()

	# Deliberately spawn the late contact first. Only the closest hit may spend
	# the last point, even though both swept contacts fall within this tick.
	heavy = _spawn(pool, field, BLUE, Vector2(250, 123.5), Vector2.RIGHT, heavy_type)
	heavy.capture_budget = 1
	var late := _spawn(pool, field, RED, Vector2(266.1, 123.5), Vector2.LEFT)
	var early := _spawn(pool, field, RED, Vector2(265.2, 123.5), Vector2.LEFT)
	late.speed = 0.0
	early.speed = 0.0
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not heavy.is_active and not early.is_active and late.is_active, "the last point goes to the earliest contact")
	t.eq(heavy.capture_budget, 0, "the reserve cannot overspend within a tick")
	t.eq(heavy.turret_damage, 0, "an exhausted round cannot damage a tower")
	pool.clear_active()

	heavy = _spawn(pool, field, BLUE, Vector2(259, 110.5), Vector2.RIGHT, heavy_type)
	heavy.capture_budget = 1
	defender = _spawn(pool, field, RED, Vector2(275, 110.5), Vector2.LEFT)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not heavy.is_active and not defender.is_active, "the last energy point can intercept")
	t.eq(field.owners[20][8], RED, "the exhausted projectile cannot also capture its destination")

	var h1 := _spawn(pool, field, BLUE, Vector2(250, 155), Vector2.RIGHT, heavy_type)
	var h2 := _spawn(pool, field, BLUE, Vector2(249, 155), Vector2.RIGHT, heavy_type)
	defender = _spawn(pool, field, RED, Vector2(263, 155), Vector2.LEFT)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not defender.is_active, "two friendly heavies can share the same target lane")
	t.eq(h1.capture_budget + h2.capture_budget, 19, "only one heavy spends energy to remove a shared target")
	pool.clear_active()

	h1 = _spawn(pool, field, BLUE, Vector2(250, 173), Vector2.RIGHT, heavy_type)
	h2 = _spawn(pool, field, RED, Vector2(270, 173), Vector2.LEFT, heavy_type)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not h1.is_active and not h2.is_active, "opposing heavy rounds annihilate on contact")
	var reused := _spawn(pool, field, BLUE, Vector2(250, 173), Vector2.RIGHT)
	t.eq([reused.type_id, reused.capture_budget, reused.turret_damage, reused.physical_radius],
		[standard, 1, GameConfig.BULLET_DAMAGE, GameConfig.BULLET_RADIUS], "ordinary reuse removes all heavy properties")

func _check_piercing(main, t: TestAssert) -> void:
	main.heavy_lab_enabled = false
	main.piercing_lab_enabled = true
	main._start_game(40, true, false)
	var piercing := WeaponRuleset.BulletType.PIERCING
	var standard := WeaponRuleset.BulletType.STANDARD
	var field: Battlefield = main.runtime.battlefield
	var pool: BulletPool = main.runtime.bullet_pool
	var chamber: ControlChamber = main.runtime.chambers[BLUE]
	var turret: Turret = main.runtime.turrets[BLUE]
	t.eq(main.runtime.match_config.weapon_ruleset_id, WeaponRuleset.PIERCING_LAB_ID, "the piercing mode selects its own ruleset")
	t.eq(main._build_volley(12), {piercing: 2, standard: 2}, "twelve firepower buys two piercing and two ordinary rounds")
	t.eq(main._build_volley(4), {standard: 4}, "four firepower cannot buy a piercing round")
	t.that(not main._save_game_progress().ok, "piercing matches cannot write normal saves")
	main._on_chamber_release_requested(BLUE, 12, chamber)
	t.eq(chamber.locked_remaining, 4, "four shots use the normal chamber lock")
	t.eq(turret.remaining_firepower(), 12, "the volley reserves exactly twelve points")
	for step in range(9):
		turret._physics_process(MatchClock.STEP_SECONDS)
	var types: Array = []
	for bullet in pool.get_active_bullets():
		types.append(bullet.type_id)
	t.eq(types, [standard, standard, piercing, piercing], "the normal turret releases both paid ammunition types")
	pool.clear_active()

	var round := _spawn(pool, field, BLUE, Vector2(259, 97.5), Vector2.RIGHT, piercing)
	t.eq([round.speed, round.physical_radius, round.collision_mass, round.capture_budget],
		[GameConfig.BULLET_SPEED, GameConfig.BULLET_RADIUS, 1.0, 5], "the profile starts with five captures and ordinary motion and mass")
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(round.capture_budget, 4, "first enemy tile consumes one point")
	t.eq(round.direction, Vector2.RIGHT, "enemy territory does not change the heading")
	for step in range(36):
		pool._physics_process(MatchClock.STEP_SECONDS)
	var row: Array = []
	for x in range(20, 26):
		row.append(field.owners[x][7])
	t.eq(row, [BLUE, BLUE, BLUE, BLUE, BLUE, RED], "five consecutive tiles change hands, then the sixth stays enemy")
	t.that(not round.is_active, "the fifth capture consumes the piercing round")

	var reused := _spawn(pool, field, BLUE, Vector2(259, 123.5), Vector2.RIGHT)
	t.eq(reused, round, "the pool reuses the depleted piercing node")
	t.eq([reused.type_id, reused.capture_budget, reused.turret_damage], [standard, 1, 1], "recycling restores ordinary capture and damage")
	pool.clear_active()

	var ally_cell := Vector2i(20, 9)
	field.claim_cell(ally_cell, BLUE)
	round = _spawn(pool, field, BLUE, Vector2(259, 123.5), Vector2.RIGHT, piercing)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(round.capture_budget, 5, "already-owned land does not spend any budget")
	for step in range(15):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(round.capture_budget, 3, "two later captures reduce the budget to three")
	var target: Turret = main.runtime.turrets[RED]
	var health := target.health
	round.target_turrets = {RED: target}
	round.global_position = target.global_position
	t.that(round._try_hit_enemy_turret(), "the piercing round can hit a tower")
	t.eq(target.health, health - 3, "turret damage equals remaining capture budget")
	pool.clear_active()

	# One tick crosses both x=260 and y=143. Only the actual intermediate
	# cell is touched on the way to the diagonal endpoint.
	field.claim_cell(Vector2i(19, 11), RED)
	round = _spawn(pool, field, BLUE, Vector2(259.6, 142.2), Vector2(1, 1), piercing)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq([field.owners[20][10], field.owners[20][11]], [BLUE, BLUE], "diagonal flight visits the intermediary and endpoint in order")
	t.eq(round.capture_budget, 3, "the two traversed enemy tiles each cost one point")
	t.eq(field.owners[19][11], RED, "the tile across the other corner stays enemy")
	pool.clear_active()

	round = _spawn(pool, field, BLUE, Vector2(253, 162.5), Vector2.RIGHT, piercing)
	var defender := _spawn(pool, field, RED, Vector2(267, 162.5), Vector2.LEFT)
	for step in range(2):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not round.is_active and not defender.is_active, "a same-mass ordinary projectile still intercepts a piercing round")
	t.eq(round.capture_budget, 5, "interception did not change territory")
	round = _spawn(pool, field, BLUE, Vector2(0.5, 162.5), Vector2.LEFT, piercing)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not round.is_active and round.direction == Vector2.LEFT, "a piercing projectile ends its flight at the board edge")

	field.configure_fortress()
	var wall: Rect2 = field.fortress.wall_rects[0]
	var start := wall.end - Vector2(-1.0, field.cell_size * 0.5)
	round = _spawn(pool, field, BLUE, start, Vector2.LEFT, piercing)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not round.is_active and round.direction == Vector2.LEFT, "a mirror wall stops the piercing projectile")
	field.configure_fortress(true)
	round = _spawn(pool, field, BLUE, start, Vector2.LEFT, piercing)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not round.is_active, "a destructible wall also blocks the piercing projectile")
	t.eq(field.fortress.wall_health[wall], FortressTerrain.WALL_HEALTH - 1, "a destructible wall takes one normal hit without opening the path")

func _spawn(pool: BulletPool, field: Battlefield, faction: int, position: Vector2, direction: Vector2, type_id: int = WeaponRuleset.BulletType.STANDARD) -> Bullet:
	return pool.spawn_bullet(faction, field.to_global(position), direction, field, {}, type_id)
