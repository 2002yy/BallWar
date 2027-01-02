extends RefCounted
## Bilateral offers. Only a recipient may see whether they can turn on a partner.
const PEACE := 30*60
const RESPONSE := 20*60
const KINDS := ["truce","aid","recruit","ratify","pass_note","recall_note"]
var proposal := ""
var sender := -1
var deadline := 0
var until := 0
var next := {0:0,2:0}


func peaceful(tick: int) -> bool:
	return tick < until


func _funds(net, main, f: int) -> int:
	return mini(net.allowance[f],main.runtime.development.reserve_balance(f))


func _eligible(net, main, f: int) -> bool:
	if proposal == "recruit":
		var p = net.active.get(f)
		return p != null and p.stage=="armed" and p.peer(f)!=sender and not net.swaps.has(f) \
			and not net.waiting.has(f) and main.match_tick>=net.cooldown[f] \
			and p.deadline-main.match_tick>=5*60 and net._eligible(main,p,f,sender) \
			and _funds(net,main,f)>=1 and _funds(net,main,sender)>=4
	if not net._free(f) or not net._free(sender):
		return false
	var court = main.runtime.contest
	if court._attacking(f,sender,main.match_tick) or court._attacking(sender,f,main.match_tick):
		return false
	var fs = main.runtime.fire_system
	return proposal=="truce" or (_funds(net,main,sender)>=2 and fs.inventory[f]+2<=fs.inventory_cap())


func describe(net, main, f: int, mail: Dictionary) -> void:
	var tick: int = main.match_tick
	mail.parley = {"kind":proposal,"sender":sender,"until":until if peaceful(tick) else deadline,
		"next":next[f],"free":net._free(f)}
	if peaceful(tick):
		mail.actions = {}
		return
	if main.runtime.turrets[2-f].is_destroyed:
		return
	if proposal=="":
		if net._free(f) and tick>=next[f]:
			mail.actions.truce = [2-f]
			if _funds(net,main,f)>=2:
				mail.actions.aid = [2-f]
			if _funds(net,main,f)>=4:
				mail.actions.recruit = [2-f]
	elif tick<deadline:
		if f==sender:
			mail.actions.recall_note = [2-f]
		else:
			mail.actions.pass_note = [sender]
			if _eligible(net,main,f):
				mail.actions.ratify = [sender]


func _record(net, main, text: String) -> void:
	for f in [0,2]:
		net._notice(f,text)
		net._log(main,f,text)


func _finish(net, main, text: String) -> void:
	proposal = ""
	deadline = 0
	sender = -1
	_record(net,main,text)


func act(net, main, f: int, kind: String) -> bool:
	var tick: int = main.match_tick
	match kind:
		"truce","aid","recruit":
			sender = f
			proposal = kind
			deadline = tick+RESPONSE
			next[f] = tick+PEACE
			var title: String = {"truce":"停火","aid":"援助换停火","recruit":"反间出资"}[kind]
			_record(net,main,GameConfig.faction_name(f)+"提出"+title)
		"pass_note","recall_note":
			_finish(net,main,"提议已拒绝" if kind=="pass_note" else "提议已撤回")
		"ratify":
			if f==sender or tick>=deadline or not _eligible(net,main,f):
				return false
			if proposal=="recruit":
				if not net._seal(main,net.active[f],f,sender,true,true):
					return false
				_finish(net,main,"反间密签，执行时出资方付 4，换约方付 1")
				return true
			if proposal=="aid":
				if not main.runtime.development.spend_reserve(sender,2):
					return false
				net.allowance[sender] -= 2
				main.runtime.fire_system.add(f,2)
			until = tick+PEACE
			_finish(net,main,("援助到账 · " if proposal=="aid" else "")+"双方停火 30 秒")
		_:
			return false
	return true


func tick_offers(net, main) -> void:
	if until>0 and main.match_tick>=until:
		until = 0
		_record(net,main,"停火期满")
	if proposal!="" and (main.match_tick>=deadline or main.is_game_over or not net._free(sender)
			or main.runtime.turrets[0].is_destroyed or main.runtime.turrets[2].is_destroyed):
		_finish(net,main,"提议结束，未扣款")
