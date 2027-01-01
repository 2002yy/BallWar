extends SceneTree
# Controlled shooting range, never registered in the game. Actual turret, pool,
# field, wall and projectile code, with only the test arm applied between ticks.
const DT = 1.0 / 60.0
const MID = 30
var main
var rt
var field
var pool
var fs
var cs
var left
var right
var arm
var stage
var tick
var result
var replay = {}
var state
var locks
var target
var well
var shield
var uses
var aim
var failed = false

func _initialize():
	call_deferred("run")

func require(ok, reason):
	if not ok:
		push_error(reason)
		failed = true

func pos(x,y):
	return field.to_global(Vector2(x+0.5,y+0.5)*cs)

func hit(side,amount):
	if side == 0:
		result.taken += amount
		if result.incoming < 0:
			result.incoming = tick
	else:
		result.damage += amount
		if result.hit < 0:
			result.hit = tick

func rows():
	var cells = 0
	for x in range(29,32):
		for y in range(29,32):
			if field.owner_at(Vector2i(x,y)) == 0:
				cells += 1
	return cells

func prepare(layout,variant):
	arm = variant
	stage = layout
	pool.match_random = MatchRandom.new(731)
	state = {}
	locks = {}
	well = null
	darts.clear()
	uses = 0
	shield = 8
	result = {"arm":arm,"stage":stage,"damage":0,"taken":0,"hit":-1,"incoming":-1,
		"blocked":0,"healed":0,"fired":0,"enemy":0,"procs":0,"peak":0,"held":0,"initial":0}
	pool.clear_active()
	fs.reset()
	fs.set_aggregation_weight(4)
	rt.diplomacy.orders.clear()
	field.fortress = null
	for g in [left,right]:
		g.health = g.max_health
		g.burst_index = 0
		g.burst_timer = 0.0
		g.sweep_phase = 0.0
		g.rotation = 0.0
		require(not g.is_destroyed, "destroyed fixture")
	left.global_position = pos(17,MID)
	right.global_position = pos(43,MID)
	if stage in ["bank","breach","single"]:
		field.fortress = FortressTerrain.new(60,cs)
		var wall = field.fortress.wall_rect(1)
		var face = field.to_global(Vector2(wall.position.x,wall.get_center().y))
		left.global_position = face + Vector2(-9,0)*cs
		right.global_position = face + Vector2(5,0)*cs
		if stage == "breach":
			right.global_position = field.to_global(Vector2(field.fortress.wall_rect(3).end.x+5*cs,wall.get_center().y))
		if stage == "bank":
			left.global_position = face + Vector2(-8,-5)*cs
			right.global_position = face + Vector2(-8,5)*cs
		target = face
	else:
		target = right.global_position
	aim = left.global_position.direction_to(target)
	if stage == "aim":
		aim = aim.rotated(deg_to_rad(6.0))
	for x in range(60):
		for y in range(60):
			var owner = 0
			if stage in ["push","retake","dense","aim","flank"]:
				owner = int(x >= (23 if stage=="dense" else (40 if stage=="aim" else 29)))
			if stage == "flank":
				owner = int(x >= 34 or (x < 32 and y != MID))
			if stage in ["attack","stagger","diagonal"]:
				owner = 1
			if field.owner_at(Vector2i(x,y)) != owner:
				field.claim_cell(Vector2i(x,y),owner)
	result.initial = field.owner_counts[0]
	if stage == "diagonal":
		right.global_position = pos(43,34)
		aim = left.global_position.direction_to(right.global_position)
	if stage in ["attack","stagger","diagonal"]:
		left.health -= 6
	result.hp = left.health
	if stage in ["attack","diagonal","stagger"]:
		require(rt.development.reserve.set_initial_balance(0,20), "reserve fixture")
		if arm in ["heal1","heal2","instant","mixed"]:
			require(rt.development.spend_reserve(0,20), "repair cost")
		result.reserve = rt.development.reserve_balance(0)

func fire(side,heading,energy,mode="normal"):
	var gun = left if side == 0 else right
	var p = gun.global_position + heading * (GameConfig.TURRET_RADIUS + 17)
	var b = pool.spawn_bullet(side,p,heading,field,{0:left,1:right},energy)
	require(b != null and b.fire_weight == energy, "fire budget")
	state[b.spawn_serial] = {"mode":mode,"from":p,"bounces":0,"wait":0,"turned":false}
	if side == 0:
		result.fired += energy
	else:
		result.enemy += energy

func cancel(b,cost):
	var amount = mini(cost,b.remaining_fire)
	b.remaining_fire -= amount
	if b.remaining_fire == 0:
		pool.recycle_bullet(b)
	return amount

func splash(b,cell):
	var budget = mini(b.remaining_fire,1 if arm == "blast2" else 3)
	for offset in [Vector2i.UP,Vector2i.DOWN,Vector2i.RIGHT,Vector2i.LEFT]:
		if budget == 0:
			break
		if field.apply_bullet(cell+offset,0) == "HIT_ENEMY_CELL":
			result.procs += 1
			budget -= 1
			cancel(b,1)

func intervene(b):
	var info = state[b.spawn_serial]
	if info.wait > 0:
		info.wait -= 1
		return
	var friendly = b.faction_id == 0
	if well != null and tick < well.until:
		var diff = well.p - b.global_position
		if diff.length() < cs * (1 if arm == "well1" else 2) and diff.length() > 0.1:
			b.direction = b.direction.rotated(clampf(b.direction.angle_to(diff),-0.08,0.08))
			result.procs += 1
	if friendly and arm.begins_with("return") and not info.turned:
		if b.global_position.distance_to(info.from) >= cs * (8 if arm == "return8" else 12):
			b.direction = -b.direction.rotated(deg_to_rad(15.0))
			info.turned = true
			result.procs += 1
	if friendly and arm.begins_with("drill") and not info.turned:
		var terrain = field.fortress
		var contact = terrain.first_contact(field.to_local(b.global_position),b.direction*b.speed*DT)
		if contact.get("ok",false) and contact.wall_id > 0:
			var wall = terrain.wall_rect(contact.wall_id)
			# The fixture uses normal incidence. Pay traversal time once.
			b.speed *= 0.8 if arm == "drill80" else 0.6
			info.wait = ceili(wall.size.x/(b.speed*DT))
			b.global_position = field.to_global(Vector2(wall.end.x+0.01,wall.get_center().y))
			info.turned = true
			result.procs += 1
			return
	var next = field.world_to_cell(b.global_position+b.direction*b.speed*DT)
	if info.mode == "direct":
		# Fixed clear, straight lane. Only territory is bypassed.
		b.last_cell = next
	if not friendly and locks.get(next,-1) > tick and next != b.last_cell:
		result.procs += 1
		b.last_cell = next
		cancel(b,1)
		if not b.is_active:
			return
	if not friendly and b.global_position.distance_to(left.global_position) <= GameConfig.TURRET_HIT_RADIUS + b.speed*DT:
		if arm in ["shield18","shield36","double","mixed"] and shield > 0:
			var duration = 18 if arm == "shield18" else 36
			if (tick >= guard_start and tick < guard_start+duration) or (arm=="double" and tick >= guard_start+75 and tick < guard_start+111):
				var stopped = cancel(b,shield)
				result.blocked += stopped
				shield -= stopped
				if not b.is_active:
					return
	var before = b.remaining_fire
	var old = b.direction
	var hit_wall = field.fortress != null and field.fortress.first_contact(field.to_local(b.global_position),b.direction*b.speed*DT).get("wall_id",0) > 0
	b.step_tick(DT)
	if not b.is_active or not friendly:
		return
	if arm.begins_with("bounce") and info.bounces < 2 and old.dot(b.direction)<0.99 and hit_wall:
		b.speed *= 1.10 if arm=="bounce10" else 1.25
		info.bounces += 1
		result.procs += 1
	if b.remaining_fire == before:
		return
	var cell = b.last_cell
	if arm.begins_with("blast") and not info.turned:
		info.turned = true
		splash(b,cell)
	elif arm.begins_with("lock") and (arm != "lock2" or locks.size() < 2):
		locks[cell] = tick + (60 if arm!="lock120" else 120)
	elif arm.begins_with("well") and well == null:
		well = {"p":b.global_position,"until":tick+90}

var guard_start
var darts := []
func defend():
	if arm == "double" and tick == guard_start + 75:
		shield = 8
	if arm == "instant" and tick == guard_start+28:
		var repair = mini(left.max_health-left.health,6)
		left.health += repair
		result.healed += repair
	if arm in ["heal1","heal2","mixed"]:
		var interval = 300 if arm=="heal1" else 180
		if tick > 0 and tick % interval == 0:
			var restored = mini(left.max_health-left.health,1 if arm=="heal1" else 2)
			left.health += restored
			result.healed += restored
	if arm.begins_with("intercept"):
		var limit = 1 if arm=="intercept1" else 2
		for b in pool.active_bullets.duplicate():
			if b.faction_id != 1:
				continue
			if uses < limit and b.global_position.distance_to(left.global_position)<cs*9:
				uses += 1
				var heading = left.global_position.direction_to(b.global_position)
				var dart = pool.spawn_bullet(0,left.global_position+heading*25,heading,field,{},1)
				dart.speed = 162.0
				darts.append(dart)
			for dart in darts.duplicate():
				if dart.global_position.distance_to(b.global_position) <= 10:
					result.blocked += cancel(b,4)
					darts.erase(dart)
					pool.recycle_bullet(dart)
					break
		for dart in darts.duplicate():
			if dart.age >= 1.0:
				darts.erase(dart)
				pool.recycle_bullet(dart)
			else:
				dart.last_cell = field.world_to_cell(dart.global_position+dart.direction*dart.speed*DT)
				dart.step_tick(DT)
	if arm.begins_with("counter") and uses == 0:
		var cost = 2 if arm=="counter2" else 4
		if result.taken >= (3 if cost==2 else 6):
			fire(0,aim,cost)
			uses = cost

func volley():
	if stage in ["attack","stagger","diagonal"]:
		defend()
		if tick in [0,8,16,24,75,83]:
			var dir = -aim
			if arm.begins_with("smoke") and tick < (60 if arm=="smoke60" else 90):
				# While focus is suppressed the real gun follows its free sweep.
				rt.diplomacy.orders.erase(1)
				right.center_angle = (-aim).angle()
				right.sweep_phase = 0.6 + tick*DT*right.sweep_speed
				right._physics_process(DT)
				dir = Vector2.RIGHT.rotated(right.rotation)
				result.procs += 1
			fire(1,dir,4)
		# Counter draws from a shared four-point return salvo.
		if tick == 240 and uses < 4 and arm.begins_with("counter"):
			fire(0,aim,4-uses)
			uses = 4
		elif tick==240 and not arm.begins_with("counter"):
			fire(0,aim,4)
		return
	if stage == "retake" and tick in [45,75,105,135]:
		fire(1,-aim,4)
	if tick not in [0,8,16,24]:
		return
	if arm.begins_with("siege") or arm.begins_with("load"):
		var batches = 1 if arm=="load8" else 2
		if tick < batches*16:
			if tick % 16 == 0:
				fire(0,aim,2 if arm=="siege2" else 4,"direct")
				result.procs += 1
			return
	var heading = aim
	if arm.begins_with("correct") and tick < (8 if arm=="correct1" else 16):
		heading = left.global_position.direction_to(right.global_position)
		result.procs += 1
	fire(0,heading,4)

# Each overload fixture has 16 points now and 8 one second later.
# Advancing the inventory oscillator preserves the actual draw and tail logic.
func pulse():
	if tick in [0,60]:
		require(fs.add(0,16 if tick==0 else 8) > 0,"add")
	left.rotation = aim.angle()
	if arm=="normal" or tick < 30 or tick >= (90 if arm=="rush15" else 150):
		var rate = 1.0
		if tick<30 and arm!="normal":
			rate = 1.5 if arm=="rush15" else 2.0
		left._tick_inventory_fire(DT*rate)
	result.fired = fs.regular_emitted_total[0]
	if tick in [15,29,89]:
		result[str(tick)] = result.fired

func scenario(layout,variant):
	prepare(layout,variant)
	guard_start = ceili((left.global_position.distance_to(right.global_position)-GameConfig.TURRET_RADIUS-17-GameConfig.TURRET_HIT_RADIUS)/(108.0*DT))-2
	if layout == "stagger":
		guard_start -= 24
	for i in 601:
		tick = i
		if stage=="pulse":
			pulse()
		else:
			volley()
		# Stable creation order, even if recycle swaps active indices.
		for b in pool.step_order.duplicate():
			if b != null and b.is_active and b not in darts:
				if stage=="pulse":
					b.step_tick(DT)
				else:
					intervene(b)
		var n = rows()
		result.peak = maxi(result.peak,n)
		result.held += int(n>=5)
		if i == 179:
			result.hp3 = left.health
	result.end = rows()
	result.land = field.owner_counts[0]-result.initial
	result.hp10 = left.health
	if stage=="pulse":
		require(result.fired == 24 and fs.emission_gap(0)==0 and fs.conservation_gap(0)==0, "overload accounting")
	else:
		require(result.fired <= 16, "overspend")
	require(not left.is_destroyed and not right.is_destroyed,"dead fixture")
	if stage == "breach":
		require(result.damage == 0, "two walls must stop penetration")
	if stage == "single" and arm.begins_with("drill"):
		require(result.damage == 16, "drill failed to reach clear second segment")
	if stage in ["attack","diagonal","stagger"]:
		require(result.enemy == 24 and result.fired == 4, "defense budgets")
		require(result.hp + result.healed - result.taken == result.hp10, "health accounting")
		require(result.taken + result.blocked <= result.enemy, "overblocking")
	var key = layout + "/" + variant
	if replay.has(key):
		require(result == replay[key], "baseline drift")
	else:
		replay[key] = result.duplicate()
		print("RANGE ", JSON.stringify(result))

func run():
	main = load("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	for i in 10:
		await process_frame
	main.audio_manager.set_enabled(false)
	var cfg = FormalMatchConfig.make("command",0,[1,2,2,2],[0,1,2,3],731,60,"elimination",15,0,FactionAIState.PROFILE_VERSION,1,false,MapRules.CLASSIC_PLAINS)
	if not main.start_formal_match(cfg):
		push_error(str(FormalMatchConfig.validate(cfg)))
		quit(1)
		return
	rt = main.runtime
	field = rt.battlefield
	pool = rt.bullet_pool
	fs = rt.fire_system
	cs = field.cell_size
	left = rt.turrets[0]
	right = rt.turrets[1]
	left.damaged.connect(hit)
	right.damaged.connect(hit)
	for layout in ["push","dense","retake","flank","aim","bank","breach","single","pulse","attack","stagger","diagonal"]:
		var variants := ["line"]
		match layout:
			"push","dense","retake","flank","aim":
				variants += ["siege2","siege4","load8","load16","blast2","blast4","well1","well2","lock60","lock120","lock2","return8","return12","correct1","correct2"]
			"pulse":
				variants = ["normal","rush15","rush2"]
			"bank","breach","single":
				variants += ["bounce10","bounce25"]
				if layout != "bank":
					variants += ["drill80","drill60"]
			_:
				variants += ["shield18","shield36","intercept1","intercept2","smoke60","smoke90","counter2","counter4","heal1","heal2","instant","double","mixed"]
		variants.append(variants[0])
		for variant in variants:
			scenario(layout,variant)
			if failed:
				quit(1)
				return
	await main.audio_manager.drain_for_exit()
	main.queue_free()
	for i in 5:
		await process_frame
	quit(0)
