extends SceneTree
# External V14-31 probe only. No game changes. Only labeled economic arms inject fire.
const Trial = preload("res://scripts/CourtTrial.gd")
const Court = preload("res://scripts/RoyalCourt.gd")
const SHELLS = ["blast2","blast4","fan1","fan2","fan3","fork15","fork30","fork65","sweep", "fan4", "fan6", "fan12", "cluster", "fork45", "fork90", "finish"]
const ITEMS = ["one", "two", "half", "late", "take1", "take2", "take3"]
# Live economic trials. Keep the chamber's fixed-step physics and advance its
# own clock by extra integral ticks; all other clocks run at normal speed.
const ECON = ["fast15","fast30","airQuick","airSmall","airLarge","save10","bank","air8","air12","box4","box8","boxwait","emptybox"]
const BOXES = ["box2", "emptybox", "box4", "box8", "boxwait"]
var shell: String
var purchase: String
var box: String
var item: String
var paid: bool
var crate := false
var pickups := []
var grants := []

func on_capture(cell, faction):
	if not crate or cell != gate.get_center():
		return
	if box == "boxwait":
		var owned := 0
		for x in range(gate.position.x, gate.end.x):
			for y in range(gate.position.y, gate.end.y):
				if rt.battlefield.owner_at(Vector2i(x,y)) == faction:
					owned += 1
		if owned < 3:
			return
	crate = false
	pickups.append([main.match_tick, faction])

func economy(tick):
	if purchase.begins_with("fast") and tick < 1200:
		var rate := int(purchase.trim_prefix("fast"))
		if (tick + 1) * rate / 100 != tick * rate / 100:
			rt.chambers[me]._physics_process(1.0 / 60.0)
	elif purchase in ["air8","air12","airQuick","airSmall","airLarge","save10","bank"] and not paid:
		if tick == 0:
			check(main.set_development_mode(me,1,1), "reserve on")
		var quick := {"save10":0, "airSmall":2, "airQuick":4, "airLarge":6}
		var price := 10 if quick.has(purchase) else 20
		if rt.development.reserve_balance(me) >= price:
			var count: int = quick.get(purchase,0)
			if purchase in ["air8","air12"]:
				count = int(purchase.trim_prefix("air"))
			if count > 0:
				check(rt.development.spend_reserve(me,price), "reserve debit")
				check(rt.fire_system.add(me,count) == count, "reserve delivery")
			grants.append([tick,me,count])
			paid = true
			check(main.set_development_mode(me,0,1), "restore production")
	if box != "":
		if not pickups.is_empty():
			var side: int = pickups.pop_front()[1]
			var amount: int = {"emptybox":0, "box2":2, "box4":4, "boxwait":4, "box8":8}[box]
			check(rt.fire_system.add(side,amount) == amount, "crate overflow")
			grants.append([tick,side,amount])
			if kind.contains("+"):
				sample.boxes.append([tick,side,amount])
		if tick % 960 == 0:
			crate = true # unclaimed boxes do not stack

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
	if shell not in SHELLS:
		return
	if shell == "finish":
		# One late spread after the player has reached the objective.
		if weight < 2 or sample.changed or points() == 0 or points() >= 5:
			return
	elif sample.fire > 8:
		return
	var b = rt.bullet_pool.active_bullets.back()
	check(b.fire_weight == weight and b.faction_id == me and b.global_position.distance_to(origin) < 0.1, "shot order")
	if shell == "sweep":
		var angle := -3.0 if sample.rounds % 2 == 0 else 3.0
		b.direction = b.direction.rotated(deg_to_rad(angle))
		sample.changed += weight
	elif shell.begins_with("blast") and weight >= 2:
		armed[b.spawn_serial] = b
	elif shell == "finish":
		split(b, 3.0)
	elif (shell == "cluster" or shell.begins_with("fork")) and weight >= 3:
		armed[b.spawn_serial] = b
	elif shell.begins_with("fan") and weight >= 2:
		split(b, float(shell.trim_prefix("fan")))
	sample.rounds += 1

func burst_at_front():
	for serial in armed.keys():
		var b = armed[serial]
		if not b.is_active or b.spawn_serial != serial:
			armed.erase(serial)
		elif b.remaining_fire < b.fire_weight:
			armed.erase(serial)
			if shell.begins_with("blast"):
				blast(b)
				continue
			split(b, 55.0 if shell == "cluster" else float(shell.trim_prefix("fork")))

# Cardinal splash once after the first capture. No diagonal shortcuts.
func blast(b):
	var field = rt.battlefield
	var cell = b.last_cell
	var budget := mini(b.remaining_fire, 1 if shell == "blast2" else 3)
	for offset in [Vector2i.UP,Vector2i.DOWN,Vector2i.RIGHT,Vector2i.LEFT]:
		if budget <= 0:
			break
		var p = cell + offset
		if not field.is_inside(p) or (field.fortress != null and p in field.fortress.blocked_cells()):
			continue
		if rt.diplomacy.are_allies(me,field.owner_at(p)):
			continue
		if field.apply_bullet(p,me) in ["HIT_ENEMY_CELL","HIT_NEUTRAL_CELL"]:
			budget -= 1
			b.remaining_fire -= 1
			sample.changed += 1
	if b.remaining_fire == 0:
		rt.bullet_pool.recycle_bullet(b)

func load_ready() -> bool:
	var ch = rt.chambers[me]
	var fs = rt.fire_system
	if ch.pending_count < 2 or ch.is_locked or ch.is_damaged or ch.jammed_time_left > 0 \
			or ch.is_submit_blocked() or ch.release_ball != null or fs.is_stockpiling(me) \
			or fs.inventory[me] != 0 or fs.emit_accum[me] != 0 or not rt.turrets[me].can_accept_shots():
		return false
	return true

func try_load(tick):
	if sample.loaded > 0 or item not in ITEMS or not load_ready():
		return
	var ch = rt.chambers[me]
	var fs = rt.fire_system
	var before: int = ch.pending_count
	if item == "late" and before < 4:
		return
	var amount := 1
	if item.begins_with("take"):
		amount = int(item.trim_prefix("take"))
	elif item == "two" or item == "late":
		amount = mini(before - 1, 2)
	elif item == "half":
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
	var contested: bool = args.size() > 8 and args[8] == "contest"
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
	if contested:
		# Choose the closest non-player outlying gun, without consulting roles.
		var center = rt.battlefield.to_global(Rect2(gate).get_center()*rt.battlefield.cell_size)
		var distance := INF
		for side in range(1,7):
			var d: float = rt.turrets[side].global_position.distance_to(center)
			if side != me and d < distance:
				sample.rival = side
				distance = d
		sample.calls = 0
		sample.enemy_ticks = 0
		sample.rival_calls = 0
		sample.leader = -1
		sample.changes = 0
	crate = false
	pickups.clear()
	grants.clear()
	paid = false
	if kind.contains("+"):
		sample.boxes = []
	if purchase != "" or box != "":
		rt.battlefield.captured.connect(on_capture)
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
			if purchase != "" or box != "":
				economy(tick)
			if contested:
				var court = rt.contest
				if court.ready(main,me) and court.pending == court.NONE:
					check(court.command(main,7+idx), "repeat order")
					sample.calls += 1
				if tick % Court.RESET == 0:
					court._commit(sample.rival,7+idx,tick)
					sample.rival_calls += 1
				var owner: int = court.owners[idx]
				if owner == sample.rival:
					sample.enemy_ticks += 1
				if owner >= 0 and sample.leader != owner:
					if sample.leader >= 0:
						sample.changes += 1
					sample.leader = owner
			elif tick == order:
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
	if purchase != "" or box != "":
		sample.grants = grants
		sample.reserve = rt.development.reserve_balance(me)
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
		shell = ""
		purchase = ""
		box = ""
		item = ""
		for option in kind.split("+"):
			if option in SHELLS and shell == "":
				shell = option
			elif option in ITEMS and item == "":
				item = option
			elif option in BOXES and box == "":
				box = option
			elif option in ECON and option not in BOXES and purchase == "":
				purchase = option
			else:
				check(kind == "line", "unknown or duplicate variant")
		await simulate(args)
		if errors:
			break
	quit(1 if errors else 0)
