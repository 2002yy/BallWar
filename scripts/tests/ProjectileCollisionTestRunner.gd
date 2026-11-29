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
	_check_explosive(main, t)
	_check_cluster(main, t)
	_check_interceptor(main, t)
	_check_homing(main, t)
	_check_mixed(main, t)
	_check_mixed_fortress(main, t)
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

func _check_explosive(main, t: TestAssert) -> void:
	main.piercing_lab_enabled = false
	main.explosive_lab_enabled = true
	main._start_game(40, true, false)
	var explosive := WeaponRuleset.BulletType.EXPLOSIVE
	var standard := WeaponRuleset.BulletType.STANDARD
	var field: Battlefield = main.runtime.battlefield
	var pool: BulletPool = main.runtime.bullet_pool
	var chamber: ControlChamber = main.runtime.chambers[BLUE]
	var turret: Turret = main.runtime.turrets[BLUE]
	t.eq(main.runtime.match_config.weapon_ruleset_id, WeaponRuleset.EXPLOSIVE_LAB_ID, "explosive matches select their own ruleset")
	t.eq(main._build_volley(12), {explosive: 1, standard: 2}, "twelve firepower buys one explosive and two ordinary rounds")
	t.eq(main._build_volley(9), {standard: 9}, "an unaffordable explosive leaves all nine ordinary rounds")
	t.that(not main._save_game_progress().ok, "the explosive lab cannot write normal saves")
	main._on_chamber_release_requested(BLUE, 12, chamber)
	t.eq(turret.remaining_firepower(), 12, "the usual turret queue reserves the full firepower")
	for step in range(9):
		turret._physics_process(MatchClock.STEP_SECONDS)
	var types: Array = []
	for bullet in pool.get_active_bullets():
		types.append(bullet.type_id)
	t.eq(types, [standard, standard, explosive], "the usual release route fires the paid explosive round")
	pool.clear_active()

	var shot := _spawn(pool, field, BLUE, Vector2(257.5, 97.5), Vector2.RIGHT, explosive)
	t.eq([shot.speed, shot.physical_radius, shot.collision_mass, shot.turret_damage], [86.4, 7.0, 4.0, 5], "the round has the explosive profile")
	var counts := field.count_cells_by_team()
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(shot.is_active, "friendly terrain does not trigger the explosion")
	t.eq(field.count_cells_by_team(), counts, "friendly terrain leaves ownership unchanged")
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not shot.is_active, "first enemy territory contact consumes the round")
	t.eq(field.owner_counts[BLUE], int(counts[BLUE]) + 9, "the center is included in the nine-tile cap")
	t.eq(field.owner_counts[RED], int(counts[RED]) - 9, "nine actual changes are charged to the defender")
	t.eq(field.owners[23][8], RED, "a tile outside the circular radius cannot change hands")
	for step in range(3):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(field.owner_counts[BLUE], int(counts[BLUE]) + 9, "the same detonation never repeats")

	var reused := _spawn(pool, field, BLUE, Vector2(259, 123.5), Vector2.RIGHT)
	t.eq(reused, shot, "the pool reuses the spent explosive node")
	t.eq([reused.type_id, reused.capture_budget, reused.turret_damage], [standard, 1, 1], "reuse restores the ordinary projectile profile")
	pool.clear_active()

	var red: Turret = main.runtime.turrets[RED]
	var green: Turret = main.runtime.turrets[GameConfig.Faction.GREEN]
	red.global_position = field.to_global(Vector2(470, 100))
	green.global_position = red.global_position
	var red_hp := red.health
	var green_hp := green.health
	var blue_before: int = field.owner_counts[BLUE]
	shot = pool.spawn_bullet(BLUE, red.global_position, Vector2.LEFT, field, {RED: red, GameConfig.Faction.GREEN: green}, explosive)
	shot.turret_hit_check_timer = 0.0
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not shot.is_active, "a direct tower hit detonates and consumes the shell")
	t.eq([red.health, green.health], [red_hp - 5, green_hp], "five fixed damage goes to the direct target only")
	t.eq(field.owner_counts[BLUE], blue_before + 9, "a direct tower hit can also change nearby land")

	shot = _spawn(pool, field, BLUE, Vector2(254, 150), Vector2.RIGHT, explosive)
	var heavy := _spawn(pool, field, RED, Vector2(266, 150), Vector2.LEFT, WeaponRuleset.BulletType.HEAVY)
	counts = field.count_cells_by_team()
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not shot.is_active and heavy.is_active and heavy.capture_budget == 9, "a heavy round can intercept the explosive")
	t.eq(field.count_cells_by_team(), counts, "an intercepted round has no blast")
	pool.clear_active()

	t.eq(field.apply_projectile_blast(Vector2i(-1, 0), RED), 0, "an off-board center cannot ignite")
	t.eq(field.apply_projectile_blast(Vector2i(39, 39), BLUE), 9, "the area is clipped safely at a map corner")

	field.configure_fortress(true)
	var wall: Rect2 = field.fortress.wall_rects[0]
	var wall_cell := Vector2i(wall.position / field.cell_size)
	var center := wall_cell + Vector2i.LEFT
	var shielded := center + Vector2i.RIGHT * 3
	var exposed := center + Vector2i.UP
	for x in range(center.x - 3, center.x + 4):
		for y in range(center.y - 3, center.y + 4):
			var cell := Vector2i(x, y)
			field.claim_cell(cell, BLUE if cell == shielded or cell == exposed else RED)
	t.eq(field.apply_projectile_blast(center, RED), 1, "nearby exposed enemy territory can change through a sparse blast")
	t.eq(field.owners[shielded.x][shielded.y], BLUE, "a solid wall shields territory directly behind it")
	t.eq(field.fortress.wall_health[wall], FortressTerrain.WALL_HEALTH, "a nearby area blast does not damage a wall")
	var start := wall.end - Vector2(-1.0, field.cell_size * 0.5)
	shot = _spawn(pool, field, BLUE, start, Vector2.LEFT, explosive)
	counts = field.count_cells_by_team()
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not shot.is_active, "the wall absorbs a direct projectile impact")
	t.eq(field.fortress.wall_health[wall], FortressTerrain.WALL_HEALTH - 1, "the direct wall hit chips only one health")
	t.eq(field.count_cells_by_team(), counts, "a wall impact does not trigger a territory blast")
	field.configure_fortress()
	shot = _spawn(pool, field, RED, start, Vector2.LEFT, explosive)
	counts = field.count_cells_by_team()
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(shot.is_active and shot.direction == Vector2.RIGHT, "a mirror wall still reflects the explosive")
	t.eq(field.count_cells_by_team(), counts, "a reflection does not trigger a territory blast")

func _check_cluster(main, t: TestAssert) -> void:
	main.explosive_lab_enabled = false
	main.cluster_lab_enabled = true
	main._start_game(40, true, false)
	var cluster := WeaponRuleset.BulletType.CLUSTER
	var standard := WeaponRuleset.BulletType.STANDARD
	var field: Battlefield = main.runtime.battlefield
	var pool: BulletPool = main.runtime.bullet_pool
	var chamber: ControlChamber = main.runtime.chambers[BLUE]
	var turret: Turret = main.runtime.turrets[BLUE]
	t.eq(main.runtime.match_config.weapon_ruleset_id, WeaponRuleset.CLUSTER_LAB_ID, "cluster ammunition selects the isolated ruleset")
	t.eq(main._build_volley(14), {cluster: 2, standard: 2}, "14 firepower buys two cluster rounds plus two normal rounds")
	t.eq(main._build_volley(5), {standard: 5}, "below six firepower the ordinary fallback is used")
	t.that(not main._save_game_progress().ok, "cluster experiments cannot save normal progress")
	main._on_chamber_release_requested(BLUE, 14, chamber)
	t.eq(turret.remaining_firepower(), 14, "the normal turret queue accounts for the total cost")
	for step in range(10):
		turret._physics_process(MatchClock.STEP_SECONDS)
	var types: Array = []
	for bullet in pool.get_active_bullets():
		types.append(bullet.type_id)
	t.eq(types, [standard, standard, cluster, cluster], "the normal turret releases the correct paid types")
	pool.clear_active()

	var initial := field.count_cells_by_team()
	var parent := _spawn(pool, field, BLUE, Vector2(257.5, 164.5), Vector2.RIGHT, cluster)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(parent.is_active and parent.type_id == cluster, "friendly territory does not split the mother")
	pool._physics_process(MatchClock.STEP_SECONDS)
	var children := pool.get_active_bullets()
	t.eq(children.size(), 5, "a normal split produces five children")
	t.that(children.has(parent), "one child reuses the recycled mother node")
	t.eq(field.count_cells_by_team(), initial, "the mother itself does not capture the impact tile")
	for index in range(children.size()):
		var child: Bullet = children[index]
		var heading := Vector2.RIGHT.rotated(deg_to_rad(BulletPool.CLUSTER_FAN_DEGREES[index]))
		t.that(child.direction.is_equal_approx(heading), "the child follows its fixed fan angle")
		t.that(field.to_local(child.global_position).is_equal_approx(Vector2(260.0, 164.5)), "the child starts at the shared impact")
		t.eq([child.type_id, child.capture_budget, child.turret_damage, child.age], [standard, 1, 1, 0.0], "the child is ordinary ammo and has not ticked yet")
	for step in range(70):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(pool.get_active_count(), 0, "all five children end as ordinary single-use rounds")
	t.eq(field.owner_counts[BLUE], int(initial[BLUE]) + 5, "only the five children change territory")

	var red: Turret = main.runtime.turrets[RED]
	var red_hp := red.health
	var direct := _spawn(pool, field, BLUE, Vector2(246, 88), Vector2.RIGHT, cluster)
	red.global_position = field.to_global(Vector2(247, 88))
	direct.target_turrets = {RED: red}
	direct.turret_hit_check_timer = 0.0
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(red.health, red_hp - 1, "a direct tower impact deals the mother's ordinary one damage")
	t.eq(pool.get_active_count(), 5, "a turret impact dispatches one fan")
	for child in pool.get_active_bullets():
		t.that(child.age == 0.0 and child.target_turrets.has(RED), "children inherit targets but do not run until the next tick")
	pool.clear_active()

	_spawn(pool, field, BLUE, Vector2(253, 195), Vector2.RIGHT, cluster)
	_spawn(pool, field, RED, Vector2(267, 195), Vector2.LEFT)
	for step in range(2):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(pool.get_active_count(), 0, "an intercepted mother produces no children")

	var original_quality := GameConfig.get_quality_name()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_LOW)
	var cap := GameConfig.get_max_active_bullets()
	var oldest: Bullet
	for index in range(cap - 1):
		var pos := Vector2(10 + (index % 65) * 3, 10 + (index / 65) * 7)
		var filler := _spawn(pool, field, BLUE, pos, Vector2.RIGHT)
		filler.speed = 0.0
		if index == 0:
			oldest = filler
	parent = _spawn(pool, field, BLUE, Vector2(259.5, 228.0), Vector2.RIGHT, cluster)
	var recycled := pool.recycled_bullets_this_second
	t.eq(pool.get_active_count(), cap, "the pressure fixture fills every pool slot")
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(pool.get_active_count(), cap, "a full pool admits only the mother's freed slot")
	t.that(oldest.is_active and oldest.speed == 0.0, "split children never evict an existing projectile")
	t.eq(pool.recycled_bullets_this_second - recycled, 1, "only the mother was recycled")
	t.eq([parent.type_id, parent.direction, parent.age], [standard, Vector2.RIGHT, 0.0], "the single slot goes to the center child")
	t.that(pool._pending_cluster_splits.is_empty(), "overflow is dropped instead of deferred to later ticks")
	GameConfig.set_quality_by_name(original_quality)
	pool.clear_active()

func _check_interceptor(main, t: TestAssert) -> void:
	main.cluster_lab_enabled = false
	main.interceptor_lab_enabled = true
	main._start_game(40, true, false)
	var interceptor := WeaponRuleset.BulletType.INTERCEPTOR
	var standard := WeaponRuleset.BulletType.STANDARD
	var field: Battlefield = main.runtime.battlefield
	var pool: BulletPool = main.runtime.bullet_pool
	var chamber: ControlChamber = main.runtime.chambers[BLUE]
	var turret: Turret = main.runtime.turrets[BLUE]
	t.eq(main.runtime.match_config.weapon_ruleset_id, WeaponRuleset.INTERCEPTOR_LAB_ID, "interceptor ammo selects the isolated ruleset")
	t.eq(main._build_volley(9), {interceptor: 2, standard: 1}, "nine firepower buys two interceptors and an ordinary shot")
	t.eq(main._build_volley(3), {standard: 3}, "an unaffordable interceptor leaves three ordinary rounds")
	t.that(not main._save_game_progress().ok, "interceptor experiments cannot write normal progress")
	main._on_chamber_release_requested(BLUE, 9, chamber)
	t.eq(turret.remaining_firepower(), 9, "the usual turret queue accounts for the cost")
	for step in range(9):
		turret._physics_process(MatchClock.STEP_SECONDS)
	var types: Array = []
	for bullet in pool.get_active_bullets():
		types.append(bullet.type_id)
	t.eq(types, [standard, interceptor, interceptor], "normal release fires the paid ammo types")
	pool.clear_active()

	var seeker := _spawn(pool, field, BLUE, Vector2(298, 99), Vector2.RIGHT, interceptor)
	t.eq([seeker.speed, seeker.physical_radius, seeker.collision_mass, seeker.interception_energy, seeker.capture_budget, seeker.turret_damage],
		[162.0, 4.0, 0.8, 6, 0, 0], "the interceptor starts with six charges and no terrain or tower damage")
	var first := _spawn(pool, field, RED, Vector2(327, 90), Vector2.LEFT)
	var second := _spawn(pool, field, RED, Vector2(327, 108), Vector2.LEFT)
	var friendly := _spawn(pool, field, BLUE, Vector2(310, 99), Vector2.LEFT, interceptor)
	first.speed = 0.0
	second.speed = 0.0
	friendly.speed = 0.0
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(seeker.direction.is_equal_approx(Vector2(29, -9).normalized()), "the nearest tie uses the earlier launch and ignores a closer ally")
	pool.clear_active()

	seeker = _spawn(pool, field, BLUE, Vector2(300, 110), Vector2.RIGHT, interceptor)
	_spawn(pool, field, RED, Vector2(300, 151), Vector2.LEFT)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(seeker.direction, Vector2.RIGHT, "a shot 41 pixels away does not change the heading this step")
	pool.clear_active()

	var red: Turret = main.runtime.turrets[RED]
	red.global_position = field.to_global(Vector2(303, 110))
	var red_hp := red.health
	var ownership := field.count_cells_by_team()
	seeker = _spawn(pool, field, BLUE, Vector2(300, 110), Vector2.RIGHT, interceptor)
	seeker.target_turrets = {RED: red}
	seeker.turret_hit_check_timer = 0.0
	for step in range(10):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(seeker.is_active, "an interceptor survives when passing through enemy territory and a tower")
	t.eq(field.count_cells_by_team(), ownership, "crossing enemy territory scores nothing")
	t.eq(red.health, red_hp, "crossing a tower deals no damage")
	pool.clear_active()

	seeker = _spawn(pool, field, BLUE, Vector2(300, 110), Vector2.RIGHT, interceptor)
	seeker.speed = 0.0
	var heavy := _spawn(pool, field, RED, Vector2(312, 110), Vector2.LEFT, WeaponRuleset.BulletType.HEAVY)
	heavy.speed = 0.0
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq([seeker.interception_energy, heavy.capture_budget], [5, 9], "heavy contact spends one point on both sides")
	for step in range(4):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq([seeker.interception_energy, heavy.capture_budget], [5, 9], "continuous overlap is charged only once")
	heavy.global_position = field.to_global(Vector2(325, 110))
	pool._physics_process(MatchClock.STEP_SECONDS)
	heavy.global_position = field.to_global(Vector2(312, 110))
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq([seeker.interception_energy, heavy.capture_budget], [4, 8], "separation permits a fresh energy contact")
	pool.clear_active()

	seeker = _spawn(pool, field, BLUE, Vector2(300, 110), Vector2.RIGHT, interceptor)
	seeker.speed = 0.0
	var threats: Array[Bullet] = []
	for index in range(7):
		var threat := _spawn(pool, field, RED, Vector2(307, 110), Vector2.LEFT)
		threat.speed = 0.0
		threats.append(threat)
	var intercepted := pool.collision_resolver.intercepted_projectiles
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(pool.collision_resolver.intercepted_projectiles - intercepted, 6, "six energy removes exactly six incoming bullets")
	t.that(not seeker.is_active and threats[6].is_active, "an exhausted interceptor cannot clear a seventh simultaneous threat")
	t.eq(pool.get_active_count(), 1, "the seventh shot is the only survivor")
	pool.clear_active()

	seeker = _spawn(pool, field, BLUE, Vector2(300, 110), Vector2.RIGHT, interceptor)
	seeker.age = Bullet.INTERCEPTOR_LIFETIME - MatchClock.STEP_SECONDS
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(not seeker.is_active, "an unused interceptor expires at the fifteen-second step")
	var reused := _spawn(pool, field, BLUE, Vector2(150, 110), Vector2.RIGHT)
	t.eq(reused, seeker, "an ordinary projectile can reuse the expired node")
	t.eq([reused.type_id, reused.interception_energy, reused.speed, reused.turret_damage],
		[standard, 0, GameConfig.BULLET_SPEED, GameConfig.BULLET_DAMAGE], "reuse clears guidance energy and restores ordinary stats")

func _check_homing(main, t: TestAssert) -> void:
	main.interceptor_lab_enabled = false
	main.homing_lab_enabled = true
	main._start_game(40, true, false)
	var homing := WeaponRuleset.BulletType.HOMING
	var standard := WeaponRuleset.BulletType.STANDARD
	var field: Battlefield = main.runtime.battlefield
	var pool: BulletPool = main.runtime.bullet_pool
	var chamber: ControlChamber = main.runtime.chambers[BLUE]
	var turret: Turret = main.runtime.turrets[BLUE]
	var red: Turret = main.runtime.turrets[RED]
	var green: Turret = main.runtime.turrets[GameConfig.Faction.GREEN]
	t.eq(main.runtime.match_config.weapon_ruleset_id, WeaponRuleset.HOMING_LAB_ID, "homing uses its isolated ammunition")
	t.eq(main.runtime.match_config.map_id, MatchConfig.CENTRAL_FORTRESS_ID, "the homing lab uses the actual reflective fortress terrain")
	t.eq(main._build_volley(13), {homing: 2, standard: 1}, "13 firepower produces two homing and one ordinary round")
	t.eq(main._build_volley(5), {standard: 5}, "firepower below six buys ordinary ammunition")
	t.that(not main._save_game_progress().ok, "homing experiments cannot write normal saves")
	main._on_chamber_release_requested(BLUE, 13, chamber)
	for step in range(9):
		turret._physics_process(MatchClock.STEP_SECONDS)
	var types: Array = []
	for bullet in pool.get_active_bullets():
		types.append(bullet.type_id)
	t.eq(types, [standard, homing, homing], "the normal turret fires the purchased combination")
	pool.clear_active()

	red.global_position = field.to_global(Vector2(100, 160))
	green.global_position = field.to_global(Vector2(100, 40))
	var shot: Bullet = pool.spawn_bullet(BLUE, field.to_global(Vector2(100, 100)), Vector2.RIGHT,
		field, {GameConfig.Faction.GREEN: green, RED: red}, homing)
	t.eq([shot.speed, shot.collision_mass, shot.capture_budget, shot.turret_damage], [135.0, 1.2, 3, 6], "the homing profile sets motion and budget")
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(shot.homing_target, red, "equal range prefers the earlier stable turret slot")
	t.that(is_equal_approx(rad_to_deg(shot.direction.angle()), 2.0), "a 90 degree target offset turns only two degrees in one step")
	green.global_position = field.to_global(Vector2(135, 100))
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(shot.homing_target, red, "the round retains a valid lock when another tower moves closer")
	red.is_destroyed = true
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(shot.homing_target, green, "the round reacquires when its tower is destroyed")
	red.is_destroyed = false
	pool.clear_active()

	shot = _spawn(pool, field, BLUE, Vector2(259, 84.5), Vector2.RIGHT, homing)
	for step in range(25):
		pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(shot.is_active and shot.capture_budget == 0, "using all capture budget still permits a tower hit")
	t.eq([field.owners[20][6], field.owners[21][6], field.owners[22][6], field.owners[23][6]], [BLUE, BLUE, BLUE, RED],
		"only the first three tiles can change hands")
	red.global_position = field.to_global(Vector2(440, 84.5))
	shot.target_turrets = {RED: red}
	shot.global_position = red.global_position
	var health := red.health
	t.that(shot._try_hit_enemy_turret(), "an exhausted capture budget still lets the round hit a tower")
	t.eq(red.health, health - 3, "tower damage drops from six to three after three captures")
	pool.clear_active()
	var reused := _spawn(pool, field, BLUE, Vector2(120, 84.5), Vector2.RIGHT)
	t.eq(reused, shot, "the just-spent homing round can be recycled")
	t.eq([reused.type_id, reused.homing_target, reused.capture_budget, reused.turret_damage], [standard, null, 1, 1],
		"reuse clears the target and restores ordinary stats")
	pool.clear_active()

	var wall: Rect2 = field.fortress.wall_rects[0]
	red.global_position = field.to_global(wall.position + Vector2(9, -2))
	shot = pool.spawn_bullet(BLUE, field.to_global(wall.position + Vector2(-2, 11)), Vector2.RIGHT, field, {RED: red}, homing)
	t.that(not shot._try_hit_enemy_turret(), "an obstructed tower inside the hit radius cannot be damaged through the wall")
	pool.clear_active()

	main._launch_homing_demo()
	shot = pool.get_active_bullets()[0]
	var local_start := field.to_local(shot.global_position)
	t.eq(field.fortress.first_wall_hit(local_start, field.to_local(red.global_position) - local_start), wall, "the direct route hits the wall")
	health = red.health
	var crossed_clear_side := false
	var largest_turn := 0.0
	for step in range(245):
		var before := shot.direction
		pool._physics_process(MatchClock.STEP_SECONDS)
		largest_turn = maxf(largest_turn, absf(rad_to_deg(before.angle_to(shot.direction))))
		if not shot.is_active:
			break
		var position := field.to_local(shot.global_position)
		if position.x >= wall.position.x and position.x < wall.end.x and (position.y < wall.position.y or position.y > wall.end.y):
			crossed_clear_side = true
	t.that(crossed_clear_side and largest_turn <= 2.001, "the round goes around the obstacle without a ricochet snap")
	t.that(red.health < health and not shot.is_active, "the round reaches the intended tower through the real pool")

func _check_mixed(main, t: TestAssert) -> void:
	main.homing_lab_enabled = false
	main.mixed_lab_enabled = true
	main._start_game(40, true, false)
	var cfg: MatchConfig = main.runtime.match_config
	var rules := cfg.weapon_ruleset
	var pool: BulletPool = main.runtime.bullet_pool
	var chamber: ControlChamber = main.runtime.chambers[BLUE]
	var turret: Turret = main.runtime.turrets[BLUE]
	var balanced := WeaponRuleset.MixedRecipe.BALANCED
	var defense := WeaponRuleset.MixedRecipe.DEFENSE
	var standard := WeaponRuleset.BulletType.STANDARD
	var interceptor := WeaponRuleset.BulletType.INTERCEPTOR
	t.eq(cfg.weapon_ruleset_id, WeaponRuleset.MIXED_LAB_ID, "mixed ammo uses the isolated ruleset")
	t.eq(rules.unlocked_types.size(), 8, "all eight types are available in one match")
	t.that(pool.interceptor_guidance_enabled, "the mixed ruleset enables guidance")
	t.that(not main._save_game_progress().ok, "mixed experiments cannot write normal saves")
	for recipe in range(WeaponRuleset.MIXED_RECIPE_NAMES.size()):
		t.that(main.set_mixed_ammo_recipe(recipe), "a known recipe can be selected")
		for fire in [0, 1, 6, 13, 120, GameConfig.get_max_pending_count()]:
			t.eq(rules.fire_cost(main._build_volley(fire)), fire, "each recipe conserves the requested firepower")
	main.set_mixed_ammo_recipe(balanced)
	var planned: Dictionary = main._build_volley(120)
	t.eq(planned.size(), 8, "a 120-point balanced volley includes every type")
	t.eq(planned[standard], 40, "unspent budget falls back to forty ordinary rounds")
	main._on_chamber_release_requested(BLUE, 120, chamber)
	var receipt: Dictionary = main.runtime.mixed_volley_receipts[BLUE]
	t.eq(receipt.planned_fire, 120, "the receipt records the accepted allocation")
	t.eq(receipt.emitted_fire, 0, "queued rounds are not counted as emitted")
	turret._physics_process(MatchClock.STEP_SECONDS)
	t.eq(receipt.emitted, {standard: 1}, "a real turret emission updates the per-type receipt")
	t.eq(receipt.emitted_fire, 1, "emitted firepower uses the projectile cost")
	t.that(main.set_mixed_ammo_recipe(defense), "another recipe can be selected during a burst")
	t.that(not main.set_mixed_ammo_recipe(-1), "invalid recipe leaves the valid selection in place")
	main._on_chamber_release_requested(BLUE, 12, chamber)
	t.eq(main.runtime.mixed_volley_receipts[BLUE].planned, planned, "a duplicate while busy cannot overwrite the receipt")
	for step in range(220):
		turret._physics_process(MatchClock.STEP_SECONDS)
	t.eq([receipt.recipe, receipt.planned, receipt.emitted, receipt.emitted_fire], [balanced, planned, planned, 120],
		"a mid-burst recipe change cannot alter the queued or emitted distribution")
	t.eq(pool.get_active_count(), WeaponRuleset.total_shots(planned), "the receipt agrees with every spawned projectile")

	main._on_chamber_release_requested(BLUE, 60, chamber)
	receipt = main.runtime.mixed_volley_receipts[BLUE]
	t.eq(receipt.recipe, defense, "the new recipe is used for the next burst")
	t.eq(receipt.planned.get(interceptor), 9, "defense allocates 36 of 60 points to interceptors")
	turret._physics_process(MatchClock.STEP_SECONDS)
	var unspent := turret.remaining_firepower()
	chamber.cancel_current_burst_with_refund(0.5)
	t.eq(chamber.pending_count, floori(unspent * 0.5), "cancelling the burst refunds half the actual unspent fire")
	t.eq(receipt.planned_fire - receipt.emitted_fire, unspent, "the receipt preserves planned and emitted counts after cancellation")
	t.eq(cfg.mixed_ammo_recipe, defense, "cancellation does not reset the next recipe")

	main._start_game(40, true, false)
	t.eq(main.runtime.match_config.mixed_ammo_recipe, balanced, "a fresh match resets the recipe")
	t.that(main.runtime.mixed_volley_receipts.is_empty(), "a fresh match clears previous receipts")

func _check_mixed_fortress(main, t: TestAssert) -> void:
	var siege := WeaponRuleset.MixedRecipe.SIEGE
	t.that(main.set_mixed_ammo_recipe(siege), "a recipe can be selected before switching maps")
	var planned: Dictionary = main._build_volley(120)
	t.that(main.switch_mixed_arena(MatchConfig.CENTRAL_FORTRESS_ID), "the mixed experiment starts on the selected fortress map")
	var cfg: MatchConfig = main.runtime.match_config
	var field: Battlefield = main.runtime.battlefield
	var pool: BulletPool = main.runtime.bullet_pool
	var roster: TurretRoster = main.runtime.turret_roster
	var chamber: ControlChamber = main.runtime.chambers[BLUE]
	var red: Turret = main.runtime.turrets[RED]
	t.eq(cfg.map_id, MatchConfig.CENTRAL_FORTRESS_ID, "the arena uses the actual fortress terrain")
	t.eq(cfg.weapon_ruleset_id, WeaponRuleset.MIXED_LAB_ID, "fortress and mixed ammunition are enabled together")
	t.eq(main._build_volley(120), planned, "switching maps keeps the recipe and resulting allocation")
	t.that(pool.interceptor_guidance_enabled and main.runtime.mixed_volley_receipts.is_empty(), "guidance restarts with a clean receipt ledger")
	t.eq(field.fortress.wall_cells.size(), 16, "four real walls use sixteen tiles")
	var counts := field.count_cells_by_team()
	t.eq(counts.values().reduce(func(total, value): return total + value, 0), 1584, "wall tiles add no territory score")
	t.eq(main._claimable_score_cells(), 1584, "score display and win conditions use the 1584 claimable tiles")
	t.that(WinConditionEvaluator.evaluate_occupation({BLUE: 1188, RED: 396}, main._claimable_score_cells(), 75).ended,
		"1188 tiles meet exactly 75 percent on this map")
	t.that(not main._save_game_progress().ok, "the fortress variant cannot save ordinary progress")
	var wall: Rect2 = field.fortress.wall_rects[0]
	var near := wall.position + Vector2(-2, 5)
	var far := wall.position + Vector2(5, -2)
	var old_position := red.global_position
	red.global_position = field.to_global(far)
	var before_hp := red.health
	for type_id in [WeaponRuleset.BulletType.STANDARD, WeaponRuleset.BulletType.HEAVY, WeaponRuleset.BulletType.EXPLOSIVE, WeaponRuleset.BulletType.CLUSTER]:
		var shell: Bullet = pool.spawn_bullet(BLUE, field.to_global(near), Vector2.RIGHT, field, {RED: red}, type_id)
		t.that(not shell._try_hit_enemy_turret(), "a nearby turret cannot take a direct hit through a solid wall")
	t.eq(red.health, before_hp, "shielded contacts deal no damage")
	red.global_position = old_position
	pool.clear_active()

	var first := _spawn(pool, field, BLUE, near, Vector2.DOWN)
	var second := _spawn(pool, field, RED, far, Vector2.UP)
	for projectile in [first, second]:
		projectile.speed = 0.0
		projectile.last_cell = field.world_to_cell(projectile.global_position)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.that(first.is_active and second.is_active, "ordinary shots within collision radius cannot contact across a wall corner")
	pool.clear_active()
	first = _spawn(pool, field, BLUE, wall.position + Vector2(-1, 4), Vector2.DOWN, WeaponRuleset.BulletType.INTERCEPTOR)
	second = _spawn(pool, field, RED, wall.position + Vector2(4, -1), Vector2.UP)
	first.speed = 0.0
	second.speed = 0.0
	second.last_cell = field.world_to_cell(second.global_position)
	pool._physics_process(MatchClock.STEP_SECONDS)
	t.eq(first.direction, Vector2.DOWN, "the interceptor cannot acquire a target through a wall")
	t.that(second.is_active and first.interception_energy == 6, "the wall blocks interception at a close corner")
	pool.clear_active()

	var neutral := roster.next_live_turret(Turret.NEUTRAL_FACTION)
	var neutral_id := neutral.turret_id
	main._launch_facility_demo_shot()
	for step in range(130):
		pool._physics_process(MatchClock.STEP_SECONDS)
		if neutral.faction_id == BLUE:
			break
	t.eq(neutral.faction_id, BLUE, "a real reflected projectile captures the neutral turret")
	t.eq(roster.live_turret(neutral_id), neutral, "capture keeps the same turret identity")
	var center := field.world_to_cell(neutral.global_position)
	t.eq(field.owners[center.x][center.y], BLUE, "the captured installation assigns its base tile")
	t.eq(field.claimable_cell_count(), 1584, "contesting the installation does not change the denominator")

	main._on_chamber_release_requested(BLUE, 120, chamber)
	var receipt: Dictionary = main.runtime.mixed_volley_receipts[BLUE]
	t.eq(receipt.turret_id, neutral_id, "the captured tower takes the next shared firing turn")
	var primary: Turret = main.runtime.turrets[BLUE]
	main._on_chamber_release_requested(BLUE, 12, chamber)
	t.eq(primary.burst_remaining, 0, "duplicate release cannot rotate to another live turret while a volley is busy")
	t.eq(chamber.linked_turret, neutral, "an attempted duplicate keeps the current chamber link")
	for step in range(220):
		neutral._physics_process(MatchClock.STEP_SECONDS)
	t.eq([receipt.planned, receipt.emitted, receipt.emitted_fire], [planned, planned, 120],
		"actual captured-tower emissions are fully attributed to the current recipe")
	t.that(main.switch_mixed_arena(MatchConfig.CLASSIC_MAP_ID), "the experiment can return to classic")
	t.eq(main.runtime.battlefield.claimable_cell_count(), 1600, "classic terrain restores all claimable tiles")
	t.eq(main._build_volley(120), planned, "the comparison keeps the same siege recipe")

func _spawn(pool: BulletPool, field: Battlefield, faction: int, position: Vector2, direction: Vector2, type_id: int = WeaponRuleset.BulletType.STANDARD) -> Bullet:
	return pool.spawn_bullet(faction, field.to_global(position), direction, field, {}, type_id)
