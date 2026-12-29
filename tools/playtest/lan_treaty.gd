extends RefCounted
## One private contract between network seats. No changes to the solo save or role deck.
const SIDES := [0,2]
const OPENING := 8
const OFFER := 15*60
const AIM := 5*60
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
	if target not in [1,3,4,5,6] or main.is_game_over:
		return false
	var rt = main.runtime
	for f in SIDES:
		if rt.turrets[f].is_destroyed or not rt.contest._possible(rt,f,target):
			return false
	return true


func _price(f: int) -> int:
	return 2 if payer < 0 else (4 if f == payer else 0)


func _balance(main, f: int) -> int:
	# A network guest still inherits the native AI economy. Its automatic
	# gate income cannot expand the amount it can bargain with.
	return mini(allowance[f], main.runtime.development.reserve_balance(f))


func _funded(main) -> bool:
	for f in SIDES:
		if _balance(main,f) < _price(f):
			return false
	return true


func choices(main, f: int) -> Dictionary:
	var actions := {}
	if f not in SIDES or main.is_game_over or main.is_simulation_frozen():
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
		elif stage == "armed" and balance >= 2 and rt.contest.ready(main,f) and rt.contest._possible(rt,f,2-f):
			actions.betray = [foe]
	return actions


func view(main, f: int) -> Dictionary:
	return {"rev":revision,"phase":stage,"sender":sender,"foe":foe,"payer":payer,
		"traitor":traitor,"until":deadline,"report":report,"fired":fired.size(),
		"balance":_balance(main,f),"spent":cost.get(f,0),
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
			var ready: int = maxi(c.times[0],c.times[2])+c.RESET
			_advance(main,"armed",maxi(now+AIM,ready+120))
		"betray":
			traitor = f
			if not _release(main):
				traitor = -1
				return false
		_:
			return false
	return true


func _release(main) -> bool:
	var rt = main.runtime
	var fs = rt.fire_system
	var c = rt.contest
	var sides := [traitor] if traitor >= 0 else SIDES
	var target := 2-traitor if traitor >= 0 else foe
	# Single simulation tick, no yielding. Preflight every debit and both
	# receiving inventories before spending anything or touching cooldowns.
	if fs.opening_ticks_left > 0:
		return false
	for f in sides:
		var amount := 2 if traitor >= 0 else _price(f)
		if _balance(main,f)<amount or fs.inventory[f]+2>fs.inventory_cap() \
				or not c.ready(main,f) or not c._possible(rt,f,target) or fs.is_stockpiling(f):
			return false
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
	salvos.append({"rev":revision,"target":target,"traitor":traitor,"shots":[]})
	return true


func _shot(gun, _pos, heading: Vector2, _weight, _wave, main) -> void:
	var f: int = gun.faction_id
	if stage != "firing" or fired.has(f) or (traitor >= 0 and traitor != f):
		return
	var rt = main.runtime
	var order: Dictionary = rt.diplomacy.orders.get(f,{})
	var target := 2-traitor if traitor >= 0 else foe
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
	fired[f] = main.match_tick
	var shot := {"side":f,"serial":bullet.spawn_serial,"kind":"flying"}
	salvos.back().shots.append(shot)
	if "impact_feedback" in bullet:
		bullet.impact_feedback = _impact.bind(shot,main,bullet)
	else:
		shot.kind = "unknown" # Pre-PT-19 development pack.
	if testing:
		trace.append([main.match_tick,"shot",f,target,gun.shots_fired_total+1,shot.serial])


func _impact(serial: int, kind: StringName, subject: int, loss: int, destroyed: bool, shot: Dictionary, main, bullet) -> void:
	if shot.serial != serial or bullet.spawn_serial != serial or shot.kind != "flying":
		return
	# Every capture consumes one fire point. The callback runs before any
	# leftover fire is discarded by a wall, turret, or lifetime limit.
	shot.cells = bullet.fire_weight - bullet.remaining_fire
	shot.kind = String(kind)
	shot.subject = subject
	shot.loss = loss
	shot.destroyed = destroyed
	if testing:
		trace.append([main.match_tick,"impact",shot.side,serial,kind,subject,loss,destroyed,shot.cells])


func tick(main) -> void:
	var now: int = main.match_tick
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
				var paired: bool = absi(fired[0]-fired[2])<=PAIR
				_advance(main,"result",now+8*60,"双炮齐射" if paired else "双方先后开火")
			elif now>=deadline:
				_advance(main,"result",now+8*60,"仅一方开火" if fired.size()==1 else "未观察到开火")
		"result":
			if now >= deadline:
				_advance(main,"idle",0)
