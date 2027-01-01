extends SceneTree
# Paired V14-31 combat probe. All arms receive identical supplies; no UI hooks.
const Trial = preload("res://scripts/CourtTrial.gd")
const Court = preload("res://scripts/RoyalCourt.gd")
const WAVE := 300
const DT := 1.0 / 60.0
var main
var rt
var me: int
var rival: int
var arm: String
var out: Dictionary
var shell
var serial := -1
var original_dir := Vector2.ZERO
var ward := 0
var latency := 0
var lead: String
var failures := 0

func _initialize():
	call_deferred("run")

func check(ok, why):
	if not ok:
		failures += 1
		push_error(why)

func damage(attacker, victim, loss):
	var now = main.match_tick
	if attacker == me:
		out.dealt += loss
		if victim == rival:
			out.target += loss
			if out.hit < 0:
				out.hit = now
	if victim == me:
		if out.incoming < 0:
			out.incoming = now
		out.raw += loss
		var since = now - out.incoming - latency
		if ward > 0 and since >= 0 and since < 36:
			var saved = mini(loss,ward)
			# projectile_landed is synchronous and precedes the turret debit.
			# Only net HP is tested here. Other hit observers still see raw damage.
			rt.turrets[me].health += saved
			ward -= saved
			out.blocked += saved

func on_shot(_gun, origin, heading, weight, _wave):
	if main.match_tick <= WAVE:
		return
	out.fire += weight
	if not arm.begins_with("pierce") or out.converted or weight != 4:
		return
	var b = rt.bullet_pool.active_bullets.back()
	check(b.faction_id == me and b.fire_weight == weight and b.global_position.distance_to(origin)<0.1, "parent")
	if not out.paid and arm != "pierce2":
		# Convert two consecutive full shells into one at the later emission.
		rt.bullet_pool.recycle_bullet(b)
		out.paid = 4
		return
	out.paid += weight
	out.converted = true
	b.remaining_fire = int(arm.trim_prefix("pierce"))
	serial = b.spawn_serial
	shell = b
	original_dir = heading
	b.capture_feedback = unexpected_capture

func unexpected_capture(_cell,_side):
	check(false,"piercing shot took territory before reflection")

func steer():
	if serial < 0:
		return
	if not shell.is_active or shell.spawn_serial != serial:
		serial = -1
		return
	if not shell.direction.is_equal_approx(original_dir):
		shell.capture_feedback = Callable()
		serial = -1
		return
	# Clear-flight bypass only. The real solver still tests walls and turrets.
	shell.last_cell = rt.battlefield.world_to_cell(shell.global_position + shell.direction * shell.speed * DT)

func tick_arm(t):
	var fs = rt.fire_system
	if t == WAVE - 60:
		check(rt.contest.command(main,rival), "player order")
		rt.contest._commit(rival,me,t)
	for side in [me,rival]:
		var offset := 0
		if (lead == "attack" and side == rival) or (lead == "defend" and side == me):
			offset = 150
		var age = t - WAVE - offset
		if age == 0 or age == 60:
			var grant := 16 if lead == "clash" else 32
			if age == 60:
				grant = 8
			check(fs.add(side,grant) == grant, "grant overflow")
	if arm.begins_with("rush"):
		var gun = rt.turrets[me]
		var age = t - WAVE
		var end := 90 if arm == "rush15" else (150 if arm == "rush2" else 60)
		if age >= 0 and age < 30 and fs.has_inventory(me):
			gun.burst_timer -= DT * (1.0 if arm == "rush2" else 0.5)
		if arm in ["rushSoft","rush40","rush45"]:
			var recover := {"rushSoft":30,"rush40":40,"rush45":45}
			if age >= 30 and age < 30 + recover[arm] and fs.has_inventory(me):
				gun.burst_timer += DT * 0.5
		elif age == 30 or age == end:
			check(fs.set_stockpile(me,age==30), "stockpile")
	steer()
	if t - WAVE in [15,30,90,150,240]:
		out.timeline.append([t-WAVE,out.fire,out.target,out.raw-out.blocked])

func play(sd,limit):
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
	cfg.fire_aggregation_weight = 4
	if not main.start_formal_match(cfg):
		check(false,"match")
		return
	rt = main.runtime
	serial = -1
	ward = 0
	if arm.begins_with("shield"):
		ward = int(arm.trim_prefix("shield"))
	out = {"kind":arm,"seed":sd,"lead":lead,"me":me,"rival":rival,"delay":latency,"dealt":0,"target":0,
		"raw":0,"blocked":0,"incoming":-1,"hit":-1,"paid":0,"converted":false,"fire":0,"timeline":[]}
	var initial = rt.turrets[me].health
	for f in 7:
		rt.turrets[f].projectile_landed.connect(damage)
	rt.turrets[me].shot.connect(on_shot)
	var last := -1
	while not main.is_game_over and main.match_tick<limit:
		if last != main.match_tick:
			check(main.match_tick==last+1, "gap")
			last=main.match_tick
			tick_arm(last)
		await physics_frame
	out.last = main.match_tick
	out.loss = initial-rt.turrets[me].health
	out.land = rt.battlefield.owner_counts[me]
	check(out.loss == out.raw - out.blocked,"health")
	check(not arm.begins_with("pierce") or out.paid == (4 if arm=="pierce2" else 8),"conversion")
	check(out.last == limit and not main.is_game_over, "duration")
	for f in [me,rival]:
		check(rt.fire_system.conservation_gap(f)==0 and rt.fire_system.emission_gap(f)==0, "ledger")
	print("RESULT ",JSON.stringify(out))
	await main.audio_manager.drain_for_exit()
	main.queue_free()
	for i in 6:
		await process_frame

func run():
	var args = OS.get_cmdline_user_args()
	me = int(args[1])
	rival = int(args[2])
	latency = int(args[3])
	lead = args[4]
	for name in args[5].split(","):
		arm = name
		await play(int(args[0]),900)
		if failures:
			break
	quit(1 if failures else 0)
