extends "lan_diplomacy_test.gd"


func _run() -> void:
	if not await _setup_table():
		return
	court.network_orders = true
	net.setup(game,true)
	game.runtime.fire_system.opening_ticks_left = 0
	_reset()
	net.next_bot = game.match_tick+20000
	_do(0,"aid",2)
	var rev: int = net.versions[2]
	_do(0,"ratify",2,false)
	var fs = game.runtime.fire_system
	fs.inventory[2] = fs.inventory_cap()
	_do(2,"ratify",0,false)
	_check(net.allowance[0]==8,"no charge on full storage")
	fs.inventory[2] = 0
	_do(2,"ratify",0)
	_check(net.allowance[0]==6 and game.runtime.development.reserve_balance(0)==6 and fs.inventory[2]==2,"exchange")
	_check(not net.act(game,2,"ratify",0,rev),"no double payment")
	_check(net.parley.until==game.match_tick+1800,"truce duration")
	_do(0,"offer",4,false)
	_do(2,"contact",3,false)
	game.match_tick = net.parley.until
	net.tick(game)
	_check(not net.parley.peaceful(game.match_tick),"truce end")
	_do(0,"truce",2)
	_do(2,"pass_note",0)
	_do(0,"truce",2,false)
	_do(2,"aid",0)
	game.match_tick += 1200
	net.tick(game)
	_do(0,"ratify",2,false)
	_check(net.allowance[2]==8 and net.parley.proposal=="","expiry")
	game.match_tick += 900
	_do(0,"recruit",2)
	_check(not net.view(game,2).actions.has("ratify"),"not armed")
	var public_before: String = JSON.stringify(net.view(game,0))
	_do(2,"contact",6)
	_do(2,"sponsor",3)
	game.match_tick += 60
	net.tick(game)
	_check(public_before==JSON.stringify(net.view(game,0)),"no leak of eligibility")
	_do(2,"ratify",0)
	_check(net.swaps.has(2) and net.allowance[0]==6 and net.allowance[2]==8,"sealed without charge")
	game.match_tick = net.active[2].deadline
	net.tick(game)
	_check(net.allowance[0]==2 and net.allowance[2]==7,"sponsor and betrayal cost")
	_check(court.targets[2]==6 and court.targets[0]==6 and net.broken[2]==1,"turn against original ally")
	print("PARLEY checks ",checks," failures ",failures)
	if failures==0:
		root.close_requested.emit()
	else:
		quit(1)
