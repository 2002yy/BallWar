extends RefCounted
## Host only. One active negotiation per seat, plus a sealed replacement per signer.
const Pact = preload("lan_treaty.gd")
const BOTS := [1,3,4,5,6]
const COOLDOWN := 30*60
# Fix the firing tick at signature. A private invitation must never extend it.
const HUMAN_PREP := 20*60
const REPLY_RESERVE := 10*60
const Parley = preload("lan_parley.gd")
var parley := Parley.new()
var active := {}
var contracts := []
var swaps := {}
var lures := {}
var reserved := {}
var waiting := {}
var history := {}
var latest := {}
var contact := {0:2,2:0}
var notices := {}
var versions := {}
var allowance := {}
var broken := {}
var grudge := {}
var cooldown := {}
const JOURNAL_LIMIT := 48
var ledgers := {}
var trace := []
var testing := false
var next_bot := 42*60
var turn := 0


func setup(main, probe: bool) -> void:
	testing = probe
	for f in Pact.SIDES:
		ledgers[f] = {"events":[],"count":0,"honored":0,"wronged":[]}
	var dev = main.runtime.development
	for f in 7:
		history[f] = []
		versions[f] = 0
		broken[f] = 0
		cooldown[f] = 0
		allowance[f] = Pact.OPENING
		dev.reserve.set_initial_balance(f,mini(ReserveEconomy.CAPACITY,dev.reserve_balance(f)+Pact.OPENING))
		main.runtime.turrets[f].shot.connect(_shot.bind(main))


func _shot(gun, pos, heading, weight, wave, main) -> void:
	var f: int = gun.faction_id
	if latest.has(f):
		latest[f]._shot(gun,pos,heading,weight,wave,main)


func _pair(f: int, other: int):
	var p := Pact.new()
	p.members = [f,other]
	if f in Pact.SIDES or other in Pact.SIDES:
		p.preparation = HUMAN_PREP
	p.allowance = allowance
	p.trace = trace
	p.testing = testing
	return p


func _free(f: int) -> bool:
	return not active.has(f) and not reserved.has(f)


func _notice(f: int, text: String) -> void:
	notices[f] = text
	versions[f] += 1


# Store only the recipient's own dealings. Never send the host trace, AI
# grudges, hidden roles or another signer's replacement to a bystander.
func _log(main, f: int, text: String) -> void:
	if not ledgers.has(f):
		return
	var logbook: Dictionary = ledgers[f]
	logbook.count += 1
	logbook.events.push_front([main.match_tick,text])
	if logbook.events.size()>JOURNAL_LIMIT:
		logbook.events.pop_back()


func _entry(main, p, f: int) -> void:
	if not ledgers.has(f):
		return
	var partner := GameConfig.faction_name(p.peer(f))
	var target := GameConfig.faction_name(p.foe)
	match p.stage:
		"pending":
			var mine: bool = p.sender==f
			if p.revision==1:
				var label := "我邀%s" % partner if mine else partner+"邀我"
				_log(main,f,label+"攻"+target+(" · 平摊" if p.payer<0 else " · 发起方付"))
			else:
				var reason := " · 因我失信" if p.sender in BOTS and broken[f]>0 else ""
				_log(main,f,"我请%s全付"%partner if mine else partner+"请我全付"+reason)
		"armed":
			_log(main,f,"与%s签约攻%s · 我付%d"%[partner,target,p._price(f)])
		"firing":
			if p.traitor>=0:
				return
			if p.defector!=f:
				ledgers[f].honored += 1
			var label := "换约" if p.defector>=0 else "履约"
			_log(main,f,"%s · 与%s攻%s · 付%d"%[label,partner,target,p.cost[f]])
		"result":
			if p.cost.is_empty() and p.traitor<0:
				_log(main,f,partner+" · "+p.report)


func _eligible(main, p, f: int, ally: int) -> bool:
	if ally in p.members or not _free(ally):
		return false
	var c = main.runtime.contest
	var victim: int = p.peer(f)
	return not main.runtime.turrets[ally].is_destroyed and c.times[ally]+c.RESET<=p.deadline \
		and c._possible(main.runtime,ally,victim) and c._possible(main.runtime,f,victim) \
		and (ally in Pact.SIDES or (grudge.get(ally,-1)!=f and broken[f]<2))


func _armed(main, p) -> void:
	for f in p.members:
		main.runtime.contest.contract_locks[f] = true
		# A threatened AI can offer to pay both shares. Keep this invitation
		# private and stable even if its author subsequently picks another deal.
		if p.foe in BOTS and _eligible(main,p,f,p.foe) and p._balance(main,p.foe)>=4 and broken[f]==0:
			lures[f] = p.foe


func _drop(main, f: int, replaced: bool) -> void:
	lures.erase(f)
	if swaps.has(f) or waiting.has(f):
		var ally: int = waiting[f] if waiting.has(f) else swaps[f].peer(f)
		if not replaced:
			_log(main,f,"与%s换约未执行"%GameConfig.faction_name(ally))
			_log(main,ally,"与%s换约未执行"%GameConfig.faction_name(f))
		reserved.erase(ally)
		main.runtime.contest.contract_locks.erase(ally)
		swaps.erase(f)
		waiting.erase(f)
		if ally in Pact.SIDES:
			_notice(ally,"换约已结束。")


func _changed(main, p, replacements := []) -> void:
	if p.stage=="armed":
		_armed(main,p)
	for f in p.members:
		if active.get(f)!=p:
			continue
		versions[f] += 1
		notices.erase(f)
		if p.stage!="armed":
			_drop(main,f,f in replacements)
			main.runtime.contest.contract_locks.erase(f)
		_entry(main,p,f)
		if p.stage=="idle":
			active.erase(f)
		elif p.stage=="firing":
			history[f].append(p.salvos.back())
			if p.cost.has(f):
				latest[f] = p
				main.runtime.contest.contract_starts[f] = main.match_tick


func view(main, f: int) -> Dictionary:
	var p = active.get(f)
	if p==null:
		p = _pair(f,contact[f])
	var mail: Dictionary = p.view(main,f)
	mail.rev = versions[f]
	mail.peer = p.peer(f)
	mail.defector = p.defector
	mail.mutual = p.mutual
	mail.fallback = f in p.fallback
	mail.salvos = history[f]
	mail.broken = broken[f]
	mail.ledger = ledgers[f]
	mail.cool_until = cooldown[f]
	mail.notice = notices.get(f,"")
	if main.is_game_over or main.is_simulation_frozen() or main.runtime.turrets[f].is_destroyed:
		mail.actions = {}
		return mail
	if reserved.has(f):
		var signer: int = reserved[f]
		var original = active[signer]
		mail.peer = signer
		mail.foe = original.peer(signer)
		mail.until = original.deadline
		mail.actions = {}
		mail.phase = "sealed"
		if waiting.has(signer):
			mail.phase = "invited"
			if main.match_tick<mail.until:
				mail.actions.pass_switch = [mail.foe]
				if mail.balance>=2 and main.runtime.contest.times[f]+main.runtime.contest.RESET<=mail.until and main.runtime.contest._possible(main.runtime,f,mail.foe):
					mail.actions.join_switch = [mail.foe]
	elif p.stage=="idle":
		mail.actions.contact = []
		for id in 7:
			if id!=f and id!=mail.peer and not main.runtime.turrets[id].is_destroyed:
				mail.actions.contact.append(id)
	elif p.stage=="armed" and main.match_tick<p.deadline:
		if waiting.has(f):
			mail.waiting = waiting[f]
			mail.actions = {}
		elif swaps.has(f):
			mail.replacement = swaps[f].peer(f)
			mail.fee = swaps[f]._price(f)
			mail.actions = {}
		elif main.match_tick<cooldown[f]:
			mail.actions.erase("betray")
			mail.cooling = true
			mail.notice = "背约冷却中，还剩 %d 秒。"%ceili((cooldown[f]-main.match_tick)/60.0)
		elif main.runtime.contest._possible(main.runtime,f,mail.peer):
			if broken[f]>=2:
				mail.notice = "已背约两次，电脑不再接换约。"
			if lures.has(f) and mail.balance>=1:
				mail.actions.poach = [lures[f]]
			if mail.balance>=3:
				mail.actions.switch_side = []
				if mail.peer in BOTS:
					mail.invite_until = p.deadline-REPLY_RESERVE
				for ally in 7:
					# Do not expose reservations or another seat's diplomacy.
					if ally in p.members or main.runtime.turrets[ally].is_destroyed:
						continue
					if ally in Pact.SIDES:
						if main.match_tick>=mail.invite_until:
							continue
					elif broken[f]>=2:
						continue
					mail.actions.switch_side.append(ally)
	parley.describe(self,main,f,mail)
	return mail


func _seal(main, p, f: int, ally: int, sponsored: bool, confirmed := false) -> bool:
	if swaps.has(f) or not _eligible(main,p,f,ally):
		return false
	if ally in Pact.SIDES and not confirmed:
		waiting[f] = ally
		reserved[ally] = f
		_notice(f,"")
		_notice(ally,"")
		_log(main,f,"邀%s反攻%s"%[GameConfig.faction_name(ally),GameConfig.faction_name(p.peer(f))])
		_log(main,ally,"%s邀我反攻%s"%[GameConfig.faction_name(f),GameConfig.faction_name(p.peer(f))])
		return true
	var q = _pair(f,ally)
	q.defector = f
	q.payer = ally if sponsored else -1
	q.foe = p.peer(f)
	q.deadline = p.deadline
	if not q._funded(main):
		return false
	swaps[f] = q
	reserved[ally] = f
	main.runtime.contest.contract_locks[ally] = true
	_notice(f,"")
	_log(main,f,"与%s密签 · 待执行"%GameConfig.faction_name(ally))
	_log(main,ally,"与%s密签 · 待执行"%GameConfig.faction_name(f))
	return true


func _record(main, f: int, victim: int) -> void:
	broken[f] += 1
	cooldown[f] = main.match_tick+COOLDOWN
	grudge[victim] = f
	if victim in BOTS and f in Pact.SIDES and victim not in ledgers[f].wronged:
		ledgers[f].wronged.append(victim)
	_log(main,f,"我背弃%s · 失信%d次"%[GameConfig.faction_name(victim),broken[f]])
	_log(main,victim,GameConfig.faction_name(f)+"背弃了我")


func _open(main, p, f: int, kind: String, target: int) -> bool:
	if not _free(f) or not _free(p.peer(f)) or not p.act(main,f,kind,target,p.revision):
		return false
	for id in p.members:
		active[id] = p
	contracts.append(p)
	_changed(main,p)
	return true


func act(main, f: int, kind: String, target: int, version: int) -> bool:
	if f not in Pact.SIDES or versions[f]!=version or target not in view(main,f).actions.get(kind,[]):
		return false
	if kind in Parley.KINDS:
		return parley.act(self,main,f,kind)
	if kind=="contact":
		contact[f] = target
		_notice(f,"")
		return true
	if kind in ["offer","sponsor"]:
		if not _open(main,_pair(f,contact[f]),f,kind,target):
			_notice(f,"对方暂不接约，请换搭档。")
			_log(main,f,GameConfig.faction_name(contact[f])+"暂不接约")
		return true
	if kind in ["join_switch","pass_switch"]:
		var signer: int = reserved[f]
		reserved.erase(f)
		waiting.erase(signer)
		_notice(f,"")
		if kind=="pass_switch" or not _seal(main,active[signer],signer,f,false,true):
			_notice(signer,"换约未成，原约仍有效。")
			_notice(f,"本次换约未签。")
			_log(main,signer,"与%s换约未成"%GameConfig.faction_name(f))
			_log(main,f,"与%s换约未成"%GameConfig.faction_name(signer))
		return true
	var p = active[f]
	if kind in ["switch_side","poach"]:
		if not _seal(main,p,f,target,kind=="poach"):
			lures.erase(f)
			_notice(f,"换约未成，原约仍有效。")
			_log(main,f,"与%s换约未成"%GameConfig.faction_name(target))
		return true
	if not p.act(main,f,kind,target,p.revision):
		return false
	if kind=="betray":
		_record(main,f,p.peer(f))
	_changed(main,p)
	return true


func _resolve(main, p) -> bool:
	# Decide both replacements against the same tick before any mutation.
	# Reservations guarantee disjoint payers and guns, even on a double cross.
	var winners := []
	for f in p.members:
		if swaps.has(f):
			var q = swaps[f]
			if q._possible(main,q.foe) and q.can_release(main):
				winners.append(q)
	if winners.is_empty():
		for f in p.members:
			if swaps.has(f) or waiting.has(f):
				p.fallback.append(f)
		return false
	p.traitor = winners[0].defector
	p._advance(main,"result",main.match_tick+8*60,"盟友换约")
	_changed(main,p,winners.map(func(q): return q.defector))
	for q in winners:
		_record(main,q.defector,q.foe)
	# Both seats learn of the other's breach before their new deal settles.
	for q in winners:
		q.mutual = winners.size()==2
		for id in q.members:
			active[id] = q
		contracts.append(q)
		q._release(main)
		_changed(main,q)
	return true


func _bot_reply(main, p) -> void:
	var f: int = p.peer(p.sender)
	if f not in BOTS or main.match_tick<p.deadline-Pact.OFFER+60:
		return
	var actions: Dictionary = p.choices(main,f)
	var old_debt: bool = grudge.get(f,-1)==p.sender
	var kind := "decline"
	if not old_debt and broken[p.sender]<2:
		if actions.has("accept") and (broken[p.sender]==0 or p._price(f)==0):
			kind = "accept"
		elif actions.has("counter"):
			kind = "counter"
	if p.act(main,f,kind,p.foe,p.revision):
		if kind=="decline" and old_debt:
			p.report = "旧怨未消，拒绝合作"
		elif kind=="decline" and broken[p.sender]>=2:
			p.report = "多次背约，拒绝合作"
		_changed(main,p)


func _bots(main) -> void:
	var c = main.runtime.contest
	var first := turn
	var invite_player := turn%2==1
	turn += 1
	# The first sender may still be the recipient of the previous AI pair.
	# Try the next free sender so that every player turn isn't lost to that pair.
	for offset in BOTS.size():
		var f: int = BOTS[(first+offset)%BOTS.size()]
		if not _free(f) or main.runtime.turrets[f].is_destroyed or allowance[f]<2:
			continue
		var pool := Pact.SIDES if invite_player else BOTS
		for i in pool.size():
			var index := int(first/2) if invite_player else first+offset+1
			var other: int = pool[(index+i)%pool.size()]
			if other in Pact.SIDES and parley.peaceful(main.match_tick):
				continue
			if other==f or not _free(other) or grudge.get(f,-1)==other or broken[other]>0:
				continue
			var p = _pair(f,other)
			var ids: Array = p.choices(main,f).get("offer",[])
			if ids.is_empty():
				continue
			var goal: int = grudge.get(f,c.targets[f])
			if goal not in ids:
				goal = ids[turn%ids.size()]
			if _open(main,p,f,"offer",goal):
				return


func tick(main) -> void:
	parley.tick_offers(self,main)
	var now: int = main.match_tick
	for p in contracts.duplicate():
		if p.stage=="pending" and now<p.deadline and not main.is_game_over:
			_bot_reply(main,p)
		if p.stage=="armed" and p._possible(main,p.foe):
			if now>=p.deadline:
				if _resolve(main,p):
					continue
			elif now==p.deadline-90:
				for f in p.members:
					if f in BOTS and lures.has(f) and now>=cooldown[f] and (grudge.get(f,-1)==p.peer(f) or (f+int(now/60))%4==0):
						_seal(main,p,f,lures[f],true)
		var rev: int = p.revision
		p.tick(main)
		if rev!=p.revision:
			_changed(main,p)
		if p.stage=="idle" and (p.salvos.is_empty() or p.salvos.back().sample>=0):
			contracts.erase(p)
	if now>=next_bot and not main.is_game_over:
		next_bot = now+12*60
		_bots(main)
