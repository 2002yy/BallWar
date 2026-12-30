extends "council.gd"
## Force the same first burst phase on opposing turrets. No damage or hit injection.
var headings := {}


func _shot(gun, _pos, direction, _weight, _wave) -> void:
	headings[gun.faction_id] = direction


func _run() -> void:
	if not await _setup_table():
		return
	paused = true
	var rt = game.runtime
	for f in [0, 2, 4]:
		rt.turrets[f].shot.connect(_shot)
		court._commit(f, 2 if f == 0 else 0, game.match_tick)
	var passed := true
	var results := []
	for step in 3:
		var equal := step>0
		if step==2:
			court.contract_starts[4] = game.match_tick
		court.network_orders = equal
		rt.diplomacy.orders.clear()
		court.aim(game)
		headings.clear()
		for f in [0, 2, 4]:
			var gun = rt.turrets[f]
			var target = rt.turrets[2 if f == 0 else 0]
			var exact: Vector2 = gun.global_position.direction_to(target.global_position)
			gun.sweep_phase = 1.3
			gun.burst_remaining = 1
			gun.burst_total = 1
			gun.burst_timer = 0
			gun._physics_process(1.0/60)
			var weight: float = rt.diplomacy.orders[f].weight
			var error := absf(exact.angle_to(headings.get(f, Vector2.ZERO)))
			var expected: bool = f == 0 or (equal and f == 2) or step==2
			passed = passed and headings.has(f) and weight == float(expected) and (error < 0.0001) == expected
			results.append([equal, f, weight, rad_to_deg(error)])
	print("LAN AIM ", passed, " ", results)
	if passed:
		root.close_requested.emit()
	else:
		quit(1)
