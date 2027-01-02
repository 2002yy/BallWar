extends "lan_treaty_test.gd"
const Network = preload("lan_diplomacy.gd")
var net := Network.new()


func _do(f: int, kind: String, id: int, want := true) -> void:
	_check(net.act(game,f,kind,id,net.versions[f])==want,kind+" seat "+str(f))


func _reset() -> void:
	game.match_tick += 1200
	net.next_bot = game.match_tick+3600
	for f in 7:
		net.allowance[f] = 8
		game.runtime.development.reserve.set_initial_balance(f,8)
		game.runtime.fire_system.inventory[f] = 0
	net.tick(game)


func _sign() -> void:
	_do(0,"offer",4)
	_do(2,"accept",4)
	_check(net.active[0].stage=="armed","signed")


func _due() -> void:
	game.match_tick = net.active[0].deadline
	net.tick(game)


func _run() -> void:
	if not await _setup_table():
		return
	court.network_orders = true
	net.setup(game,true)
	game.runtime.fire_system.opening_ticks_left = 0
	_reset()
	_sign()
	_check(net.ledgers.keys()==[0,2] and net.ledgers[0].count==2,"two private journals")
	_check(net.ledgers[2].events[1][1].contains("邀我"),"recipient perspective")
	_check(net.active[0].deadline==game.match_tick+1200,"twenty seconds for human pair")
	var other := JSON.stringify(net.view(game,2))
	var rev: int = net.versions[0]
	_do(0,"poach",4)
	_check(net.ledgers[0].events[0][1].contains("密签"),"private replacement")
	_check(JSON.stringify(net.view(game,2))==other,"no leak to original partner")
	_check(not net.act(game,0,"betray",4,rev),"reject stale rev")
	_do(0,"betray",4,false)
	_check(net.allowance[0]==8 and net.allowance[4]==8,"no early payment")
	_do(2,"switch_side",4)
	_check(not net.swaps.has(2) and net.reserved[4]==0,"no duplicate reservation")
	_due()
	_check(net.allowance[0]==7 and net.allowance[4]==4 and net.allowance[2]==8,"sponsored price")
	_check(court.targets[0]==2 and court.targets[4]==2 and court.times[0]==court.times[4],"turn guns")
	_check(net.history[2].is_empty() and net.view(game,2).traitor==0,"victim sees no private salvo")
	_check(net.grudge[2]==0 and net.broken[0]==1 and net.cooldown[0]>game.match_tick,"reputation")
	_check(net.ledgers[0].honored==0 and net.ledgers[0].wronged.is_empty(),"no AI debt")
	_check(net.ledgers[2].events[0][1]==GameConfig.faction_name(0)+"背弃了我","victim learns only traitor")
	_check(net.reserved.is_empty() and court.contract_locks.is_empty(),"unlock")
	_due()
	_reset()
	_sign()
	_do(0,"switch_side",3,false)
	_do(2,"switch_side",3)
	game.runtime.fire_system.inventory[3] = game.runtime.fire_system.inventory_cap()
	_due()
	_check(net.allowance[3]==8 and net.allowance[2]==6 and net.allowance[0]==6,"invalid substitute falls back")
	_check(net.view(game,2).fallback and not net.view(game,0).fallback,"private fallback")
	_check(net.ledgers[0].honored==1 and net.ledgers[2].honored==1,"original fulfilled once")
	_check(net.ledgers[2].events[1][1].contains("未执行"),"replacement failure")
	_check(court.targets[0]==4 and court.targets[2]==4,"original target retained")
	_due()
	_reset()
	_sign()
	_do(0,"switch_side",1)
	_do(2,"switch_side",5)
	_due()
	_check(court.targets[0]==2 and court.targets[1]==2 and court.targets[2]==0 and court.targets[5]==0,"double cross")
	_check(net.allowance[0]==5 and net.allowance[2]==5 and net.allowance[1]==6 and net.allowance[5]==6,"no double payment")
	_check(net.history[0].back().members==[0,1] and net.history[2].back().members==[2,5],"private reports")
	for f in [0,2]:
		_check(net.ledgers[f].events[0][1].begins_with("换约 ·"),"settlement first on both seats")
	_check(net.reserved.is_empty() and net.swaps.is_empty(),"both released")
	_due()
	_reset()
	_do(2,"contact",6)
	_do(2,"sponsor",3)
	game.match_tick += 60
	net.tick(game)
	_check(net.active[6].stage=="armed" and net.active[6].peer(6)==2,"AI signs")
	var due: int = net.active[2].deadline
	_check(due==game.match_tick+1200,"human and AI get full preparation")
	_check(net.view(game,0).phase=="idle","independent seats")
	net.turn = 0
	net._bots(game)
	_check(net.active[1].peer(1) in Network.BOTS,"bot to bot")
	game.match_tick += 60
	net.tick(game)
	_check(net.active[1].stage=="armed","bot accepts bot")
	_check(net.active[1].deadline==game.match_tick+300,"AI-only cadence")
	_check(net.view(game,0).phase=="idle","bot privacy")
	# Human 2 is aligned with AI 6. Human 0 must accept the replacement personally.
	net.cooldown[2] = 0
	_do(2,"switch_side",0)
	_check(net.view(game,0).phase=="invited" and not net.swaps.has(2),"pending personal consent")
	_do(0,"join_switch",3,false)
	_do(0,"pass_switch",6)
	_check(net.view(game,0).phase=="idle" and net.active[2].peer(2)==6,"refusal keeps old contract")
	game.match_tick = due-601
	_check(net.view(game,2).invite_until==due-600,"separate invitation cutoff")
	_do(2,"switch_side",0)
	_check(net.view(game,0).until==due and net.view(game,2).until==due,"same deadline after invite")
	var pending: int = net.versions[0]
	game.match_tick = due-1
	_do(0,"join_switch",6)
	_check(net.view(game,0).until==due and net.view(game,2).until==due,"late confirmation never delays fire")
	_check(not net.act(game,0,"pass_switch",6,pending),"late refusal")
	_check(net.view(game,0).phase=="sealed" and court.contract_locks.has(0),"co-signer locked")
	game.match_tick = net.active[2].deadline
	net.tick(game)
	_check(net.active[0]==net.active[2] and net.history[0].back().target==6,"human replacement")
	_check(net.allowance[0]==6 and net.allowance[2]==5 and net.allowance[6]==8,"co-signer costs")
	_check(net.grudge[6]==2 and net.reserved.is_empty() and net.waiting.is_empty(),"AI remembers")
	_check(net.ledgers[2].wronged==[6] and net.ledgers[0].wronged.is_empty(),"only signer sees old debt")
	_check(net.ledgers[0].honored==2 and net.ledgers[2].honored==1,"new ally honored")
	_due()
	_reset()
	# After the previous double cross, let all old reports expire.
	_reset()
	_reset()
	net.broken[0] = 0
	_do(0,"contact",3)
	_do(0,"offer",4)
	game.match_tick += 60
	net.tick(game)
	var cutoff: int = net.active[0].deadline-600
	game.match_tick = cutoff-1
	var previous: int = net.versions[0]
	_check(2 in net.view(game,0).actions.switch_side,"can still invite at 601 ticks")
	game.match_tick = cutoff
	_check(not net.act(game,0,"switch_side",2,previous),"reject in-flight invite at cutoff")
	_check(net.reserved.is_empty() and net.waiting.is_empty() and net.active[0].deadline==cutoff+600,"no reservation or delay")
	_check(5 in net.view(game,0).actions.switch_side,"computer remains eligible")
	_due()
	_due()
	_reset()
	_do(0,"offer",4)
	game.match_tick += 60
	net.tick(game)
	_do(0,"switch_side",2)
	var invitation: int = net.versions[2]
	game.match_tick = net.active[0].deadline
	_check(not net.act(game,2,"join_switch",3,invitation),"expired invitation")
	net.tick(game)
	_check(net.allowance[0]==6 and net.allowance[3]==6 and net.allowance[2]==8,"no response keeps original")
	_check(net.waiting.is_empty() and net.reserved.is_empty() and court.contract_locks.is_empty(),"no stale lock")
	_due()
	_reset()
	net.broken[2] = 0
	_do(2,"offer",3)
	game.match_tick += 60
	net.tick(game)
	_check(net.active[2].report.contains("旧怨") and net.ledgers[2].events[0][1].contains("旧怨"),"old debt")
	_reset()
	net.broken[2] = 2
	_do(2,"contact",1)
	_do(2,"sponsor",3)
	game.match_tick += 60
	net.tick(game)
	_check(net.ledgers[2].events[0][1].contains("多次背约"),"repeat betrayal")
	_reset()
	net.broken[2] = 0
	var saved := JSON.stringify(net.ledgers[2])
	for i in 60:
		net._log(game,0,str(i))
	_check(net.ledgers[0].events.size()==48 and net.ledgers[0].events.back()[1]=="12","bounded history")
	_check(saved==JSON.stringify(net.ledgers[2]),"isolated retention")
	net.turn = 0
	net._bots(game)
	net._bots(game)
	_check(net.active.has(0) and net.active[0].sender in Network.BOTS,"busy sender rotates to player")
	print("DIPLOMACY checks ",checks," failures ",failures)
	if failures==0:
		root.close_requested.emit()
	else:
		quit(1)
