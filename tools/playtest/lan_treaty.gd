extends RefCounted
## One private contract. The LAN coordinator can assign any two distinct seats.
const SIDES := [0,2]
var members := SIDES
var defector := -1
var mutual := false
var fallback := []
const OPENING := 8
const OFFER := 15*60
const AIM := 5*60
var preparation := AIM
const PAIR := 60
var revision := 0
var stage := "idle"
var sender := -1
var foe := -1
var payer := -1
var deadline := 0
var traitor := -1
var report := ""
var fired := {}
# Keep paid salvos across offers and reconnects. At most eight (16 total
# reserve, minimum two spent). A ricochet can outlive the result screen.
var salvos := []
# Per-side sets stay on the host. Only counts enter the private view.
var footprints := {}
var cost := {}
var trace := []
var allowance := {0:OPENING, 2:OPENING}
var testing := false


func setup(main, probe: bool) -> void:
	testing = probe
	var dev = main.runtime.development
	for f in SIDES:
		dev.reserve.set_initial_balance(f,mini(ReserveEconomy.CAPACITY,dev.reserve_balance(f)+OPENING))
		main.runtime.turrets[f].shot.connect(_shot.bind(main))


func _advance(main, mode: String, until: int, text := "") -> void:
	stage = mode
	revision += 1
	deadline = until
	report = text
	if testing:
		trace.append([main.match_tick,mode,revision,sender,foe,payer,traitor,text])


func _possible(main, target: int) -> bool:
	if target not in range(7) or target in members or main.is_game_over:
		return false
	var rt = main.runtime
	for f in members:
		if rt.turrets[f].is_destroyed or not rt.contest._possible(rt,f,target):
			return false
	return true


func peer(f: int) -> int:
	return members[1] if f==members[0] else members[0]


func _price(f: int) -> int:
	return (2 if payer < 0 else (4 if f == payer else 0)) + int(f==defector)


func _balance(main, f: int) -> int:
	# A network guest still inherits the native AI economy. Its automatic
	# gate income cannot expand the amount it can bargain with.
	return mini(allowance[f], main.runtime.development.reserve_balance(f))


func _funded(main) -> bool:
	for f in members:
		if _balance(main,f) < _price(f):
			return false
	return true


func choices(main, f: int) -> Dictionary:
	var actions := {}
	if f not in members or main.is_game_over or main.is_simulation_frozen():
		return actions
	var rt = main.runtime
	var balance := _balance(main,f)
	if stage == "idle":
		var ids := []
		for t in 7:
			if _possible(main,t):
				ids.append(t)
		if balance >= 2:
			actions.offer = ids
		if balance >= 4:
			actions.sponsor = ids
	elif main.match_tick < deadline and _possible(main,foe):
		if stage == "pending":
			if sender == f:
				actions.withdraw = [foe]
			else:
				actions.decline = [foe]
				if _funded(main):
					actions.accept = [foe]
				if payer == -1 and _balance(main,sender) >= 4:
					actions.counter = [foe]
		elif stage == "armed" and balance >= 2 and rt.contest.ready(main,f) and rt.contest._possible(rt,f,peer(f)):
			actions.betray = [foe]
	return actions


func view(main, f: int) -> Dictionary:
	return {"rev":revision,"phase":stage,"sender":sender,"foe":foe,"payer":payer,
		"traitor":traitor,"until":deadline,"report":report,"fired":fired.size(),
		"balance":_balance(main,f),"spent":cost.get(f,0),"released":not cost.is_empty(),
		"salvos":salvos,"actions":choices(main,f)}


func act(main, f: int, kind: String, target: int, version: int) -> bool:
	if version != revision or target not in choices(main,f).get(kind,[]):
		return false
	var now: int = main.match_tick
	var c = main.runtime.contest
	match kind:
		"offer","sponsor":
			sender = f
			payer = f if kind == "sponsor" else -1
			foe = target
			traitor = -1
			cost.clear()
			fired.clear()
			_advance(main,"pending",now+OFFER)
		"counter":
			payer = sender
			sender = f
			_advance(main,"pending",now+OFFER)
		"decline","withdraw":
			_advance(main,"result",now+240,"提案已撤回" if kind=="withdraw" else "提案被拒绝")
		"accept":
			var ready: int = maxi(c.times[f],c.times[peer(f)])+c.RESET
			_advance(main,"armed",maxi(now+preparation,ready+120))
		"betray":
			traitor = f
			if not _release(main):
				traitor = -1
				return false
		_:
			return false
	return true


func can_release(main) -> bool:
	var rt = main.runtime
	var fs = rt.fire_system
	var c = rt.contest
	var sides := [traitor] if traitor >= 0 else members
	var target := peer(traitor) if traitor >= 0 else foe
	# Single simulation tick, no yielding. Preflight every debit and both
	# receiving inventories before spending anything or touching cooldowns.
	if fs.opening_ticks_left > 0:
		return false
	for f in sides:
		var amount := 2 if traitor >= 0 else _price(f)
		if _balance(main,f)<amount or fs.inventory[f]+2>fs.inventory_cap() \
				or not c.ready(main,f) or not c._possible(rt,f,target) or fs.is_stockpiling(f):
			return false
	return true


func _release(main) -> bool:
	if not can_release(main):
		return false
	var rt = main.runtime
	var fs = rt.fire_system
	var c = rt.contest
	var sides := [traitor] if traitor >= 0 else members
	var target := peer(traitor) if traitor >= 0 else foe
	for f in sides:
		var amount := 2 if traitor >= 0 else _price(f)
		var balance: int = rt.development.reserve_balance(f)
		var inventory: int = fs.inventory[f]
		if amount and not rt.development.spend_reserve(f,amount):
			push_error("Unexpected reserve mutation")
			return false
		allowance[f] -= amount
		cost[f] = amount
		fs.add(f,2)
		c._commit(f,target,main.match_tick)
		if testing:
			trace.append([main.match_tick,"fund",f,balance,rt.development.reserve_balance(f),inventory,fs.inventory[f],target,allowance[f]])
	_advance(main,"firing",main.match_tick+3*60)
	var totals := {}
	footprints.clear()
	for f in sides:
		footprints[f] = {}
		totals[str(f)] = {"rounds":0,"air":0,"hp":0,"wall":0,"breaches":0,
			"other":0,"kill":false,"taken":0,"held":0}
	salvos.append({"rev":revision,"target":target,"traitor":traitor,"shots":[],"members":members,
		"defector":defector,"mutual":mutual,
		"start":main.match_tick,"until":main.match_tick+c.DURATION,"sample":-1,"totals":totals})
	return true


func _shot(gun, _pos, heading: Vector2, _weight, _wave, main) -> void:
	var f: int = gun.faction_id
	if salvos.is_empty():
		return
	var salvo: Dictionary = salvos.back()
	var rt = main.runtime
	# The next negotiation can begin while this focus still owns the guns.
	if main.match_tick >= salvo.until or not salvo.totals.has(str(f)) \
			or rt.contest.times[f] != salvo.start:
		return
	var order: Dictionary = rt.diplomacy.orders.get(f,{})
	var target: int = salvo.target
	if order.get("gun") != gun.get_instance_id() or not order.get("focus",false) \
			or rt.contest.targets[f] != target or absf(angle_difference(order.angle,heading.angle()))>0.01:
		return
	# Turret emits shot synchronously after the pool appends the new round.
	var pool = rt.bullet_pool
	if gun.bullet_container != pool or pool.active_bullets.is_empty():
		return
	var bullet = pool.active_bullets.back()
	if not bullet.is_active or bullet.faction_id != f or bullet.is_flood \
			or bullet.spawn_serial != pool.next_spawn_serial-1:
		return
	# The volley verdict closes after three seconds. The first real shot can
	# arrive later in the ten-second order, even after a new offer was sent.
	var tally: Dictionary = salvo.totals[str(f)]
	var first: bool = tally.rounds==0
	var shot := {"side":f,"serial":bullet.spawn_serial,"kind":"flying"}
	if first:
		shot.delay = main.match_tick-salvo.start
		shot.late = stage!="firing" or revision!=salvo.rev
		if not shot.late:
			fired[f] = main.match_tick
		salvo.shots.append(shot)
	tally.rounds += 1
	if "impact_feedback" in bullet:
		tally.air += 1
		bullet.impact_feedback = _impact.bind(shot,main,bullet,salvo)
		bullet.capture_feedback = _capture.bind(bullet.capture_feedback,salvo,main)
	else:
		shot.kind = "unknown" # Pre-PT-19 development pack.
		salvo.unknown = true
	if testing:
		trace.append([main.match_tick,"shot" if first else "follow",f,target,gun.shots_fired_total+1,shot.serial,salvo.rev])


func _capture(cell: Vector2i, f: int, previous: Callable, salvo: Dictionary, main) -> void:
	if previous.is_valid():
		previous.call(cell,f)
	if salvo.sample < 0 and main.match_tick <= salvo.until:
		footprints[f][cell] = true


func _sample(main) -> void:
	if salvos.is_empty():
		return
	var salvo: Dictionary = salvos.back()
	if salvo.sample >= 0 or (main.match_tick < salvo.until and not main.is_game_over):
		return
	salvo.sample = main.match_tick
	for f in footprints:
		var tally: Dictionary = salvo.totals[str(f)]
		tally.taken = footprints[f].size()
		for cell in footprints[f]:
			if main.runtime.battlefield.owner_at(cell) == f:
				tally.held += 1
	footprints.clear()
	if testing:
		trace.append([main.match_tick,"snapshot",salvo.rev,salvo.totals.duplicate(true)])


func _impact(serial: int, kind: StringName, subject: int, loss: int, destroyed: bool, shot: Dictionary, main, bullet, salvo: Dictionary) -> void:
	if shot.serial != serial or bullet.spawn_serial != serial or shot.kind != "flying":
		return
	# Every capture consumes one fire point. The callback runs before any
	# leftover fire is discarded by a wall, turret, or lifetime limit.
	shot.cells = bullet.fire_weight - bullet.remaining_fire
	shot.kind = String(kind)
	shot.subject = subject
	shot.loss = loss
	shot.destroyed = destroyed
	var tally: Dictionary = salvo.totals[str(shot.side)]
	tally.air -= 1
	if kind == &"wall":
		tally.wall += loss
		tally.breaches += int(destroyed)
	elif kind == &"turret":
		if subject == salvo.target:
			tally.hp += loss
			tally.kill = tally.kill or destroyed
		else:
			tally.other += loss
	if testing:
		trace.append([main.match_tick,"impact",shot.side,serial,kind,subject,loss,destroyed,shot.cells,salvo.rev])


func tick(main) -> void:
	var now: int = main.match_tick
	_sample(main)
	match stage:
		"pending","armed":
			if not _possible(main,foe):
				_advance(main,"result",now+240,"战况有变 · 未扣储备")
			elif now >= deadline:
				if stage=="pending":
					_advance(main,"result",now+240,"提案超时 · 未扣储备")
				elif not _funded(main) or not _release(main):
					_advance(main,"result",now+300,"未能集结 · 未扣储备")
		"firing":
			if traitor>=0 and fired.size()==1:
				_advance(main,"result",now+16*60,"倒戈开火")
			elif fired.size()==2:
				var paired: bool = absi(fired[members[0]]-fired[members[1]])<=PAIR
				_advance(main,"result",now+8*60,"双炮齐射" if paired else "双方先后开火")
			elif now>=deadline:
				_advance(main,"result",now+8*60,"前 3 秒仅一方开火" if fired.size()==1 else "前 3 秒未开火")
		"result":
			if now >= deadline:
				_advance(main,"idle",0)
