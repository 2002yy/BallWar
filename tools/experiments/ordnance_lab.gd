extends SceneTree
# External V14-31 probe only. No autoload, production changes, or artificial resupply.
const Trial = preload("res://scripts/CourtTrial.gd")
const Court = preload("res://scripts/RoyalCourt.gd")
const SHELLS = ["sweep", "fan4", "fan6", "fan12", "cluster", "fork45", "fork90", "finish"]
const ITEMS = ["one", "two", "half", "late", "take1", "take2", "take3"]
var main
var rt
var me: int
var gate: Rect2i
var kind: String
var sample: Dictionary
var armed := {}
var errors := 0

func _initialize():
	call_deferred("run")

func check(ok, why):
	if not ok:
		errors += 1
		push_error(why)

func points() -> int:
	var owned := 0
	for x in range(gate.position.x, gate.end.x):
		for y in range(gate.position.y, gate.end.y):
			if rt.battlefield.owner_at(Vector2i(x,y)) == me:
				owned += 1
	return owned

# Split a live shell without changing the gun's timing, aim phase or debit.
# Child entities are physical only. Production already recorded the parent.
func split(b, arc: float):
	var pool = rt.bullet_pool
	var count: int = b.remaining_fire
	if count < 2 or pool.active_headroom() < count - 1:
		sample.skipped += 1
		return
	var direction = b.direction
	var origin = b.global_position
	var last_cell = b.last_cell
	var age = b.age
	var sink = pool.production_shot_sink
	pool.production_shot_sink = Callable()
	pool.recycle_bullet(b)
	var emitted := 0
	for i in count:
		var angle := lerpf(-arc, arc, float(i)/(count - 1))
		var child = pool.spawn_bullet(me, origin, direction.rotated(deg_to_rad(angle)),
				rt.battlefield, rt.turrets[me].all_turrets, 1)
		if child != null:
			child.last_cell = last_cell
			child.age = age
			emitted += child.remaining_fire
	pool.production_shot_sink = sink
	check(emitted == count, "split budget")
	sample.children += emitted
	sample.changed += count

func fired(_gun, origin, _heading, weight, _wave):
	sample.fire += weight
	if sample.start < 0:
		sample.start = main.match_tick
	if kind not in SHELLS:
		return
	if kind == "finish":
		# One late spread after the player has reached the objective.
		if weight < 2 or sample.changed or points() == 0 or points() >= 5:
			return
	elif sample.fire > 8:
		return
	var b = rt.bullet_pool.active_bullets.back()
	check(b.fire_weight == weight and b.faction_id == me and b.global_position.distance_to(origin) < 0.1, "shot order")
	if kind == "sweep":
		var angle := -3.0 if sample.rounds % 2 == 0 else 3.0
		b.direction = b.direction.rotated(deg_to_rad(angle))
		sample.changed += weight
	elif kind == "finish":
		split(b, 3.0)
	elif kind in ["cluster", "fork45", "fork90"] and weight >= 3:
		armed[b.spawn_serial] = b
	elif kind.begins_with("fan") and weight >= 2:
		split(b, float(kind.trim_prefix("fan")))
	sample.rounds += 1

func burst_at_front():
	for serial in armed.keys():
		var b = armed[serial]
		if not b.is_active or b.spawn_serial != serial:
			armed.erase(serial)
		elif b.remaining_fire < b.fire_weight:
			armed.erase(serial)
			split(b, 55.0 if kind == "cluster" else float(kind.trim_prefix("fork")))

func load_ready() -> bool:
	var ch = rt.chambers[me]
	var fs = rt.fire_system
	if ch.pending_count < 2 or ch.is_locked or ch.is_damaged or ch.jammed_time_left > 0 \
			or ch.is_submit_blocked() or ch.release_ball != null or fs.is_stockpiling(me) \
			or fs.inventory[me] != 0 or fs.emit_accum[me] != 0 or not rt.turrets[me].can_accept_shots():
		return false
	return true

func try_load(tick):
	if sample.loaded > 0 or kind not in ITEMS or not load_ready():
		return
	var ch = rt.chambers[me]
	var fs = rt.fire_system
	var before: int = ch.pending_count
	if kind == "late" and before < 4:
		return
	var amount := 1
	if kind.begins_with("take"):
		amount = int(kind.trim_prefix("take"))
	elif kind == "two" or kind == "late":
		amount = mini(before - 1, 2)
	elif kind == "half":
		amount = mini(before / 2, 4)
	check(main._on_chamber_release_requested(me, amount, ch), "load rejected")
	check(ch.pending_count == before - amount and ch.pending_count >= 1 and fs.inventory[me] == amount, "load debit")
	sample.loaded = amount
	sample.at = tick
	sample.before = before

func simulate(args):
	var sd := int(args[0])
	me = int(args[1])
	var idx := int(args[2])
	var style := int(args[3])
	var weight := int(args[4])
	var limit := int(args[5])
	var order := int(args[6])
	gate = MapRules.COURT_GATES[idx]
	main = load("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	for i in 10:
		await process_frame
	main.audio_manager.set_enabled(false)
	var cfg := Trial.new().config(1)
	cfg.seed = sd
	cfg.human_faction = me
	cfg.observed_faction = me
	for f in 7:
		cfg.initial_controllers[f] = FactionAIState.Controller.HUMAN if f == me else FactionAIState.Controller.AI
	cfg.initial_personalities = Court.personalities(sd,7)
	cfg.fire_aggregation_weight = weight
	cfg.training.style = style
	if not main.start_formal_match(cfg):
		check(false, str(FormalMatchConfig.validate(cfg)))
		return
	rt = main.runtime
	check(rt.human_faction == me, "seat")
	armed.clear()
	sample = {"seed":sd,"me":me,"gate":idx,"style":style,"weight":weight,"order":order,"kind":kind,
		"start":-1,"fire":0,"changed":0,"children":0,"rounds":0,"skipped":0,
		"held":0,"first":-1,"loaded":0,"at":-1,"before":0,"peak":0,"early":0}
	rt.turrets[me].shot.connect(fired)
	var last := -1
	var waiting := order < 0
	while not main.is_game_over and main.match_tick < limit:
		var tick: int = main.match_tick
		if tick != last:
			check(tick == last + 1, "tick gap")
			last = tick
			if waiting and rt.chambers[me].pending_count >= 4 and load_ready():
				waiting = false
				order = tick
				limit = tick + 1200
				sample.order = tick
				sample.prior = rt.chambers[me].pending_count
				sample.initial = points()
				sample.held = 0
				sample.first = -1
				sample.peak = 0
				sample.fire = 0
				sample.start = -1
			if tick == order:
				check(rt.contest.command(main,7+idx), "command rejected")
			if not waiting and tick >= order:
				try_load(tick)
			if not armed.is_empty():
				burst_at_front()
			var cells := points()
			sample.peak = maxi(sample.peak, cells)
			if tick == order + 600:
				sample.early = cells
			if not waiting and rt.contest.owners[idx] == me:
				if sample.first < 0:
					sample.first = tick
				sample.held += 1
		await physics_frame
	var fs = rt.fire_system
	check(last == limit - 1 and not main.is_game_over, "early exit")
	check(fs.conservation_gap(me) == 0 and fs.emission_gap(me) == 0, "fire ledger")
	sample.end = points()
	sample.land = rt.battlefield.owner_counts[me]
	sample.pending = rt.chambers[me].pending_count
	sample.last = last
	print("RESULT ", JSON.stringify(sample))
	await main.audio_manager.drain_for_exit()
	main.queue_free()
	for i in 6:
		await process_frame

func run():
	var args = OS.get_cmdline_user_args()
	for name in args[7].split(","):
		kind = name
		check(kind == "line" or kind in ITEMS or kind in SHELLS, "unknown variant")
		await simulate(args)
		if errors:
			break
	quit(1 if errors else 0)
