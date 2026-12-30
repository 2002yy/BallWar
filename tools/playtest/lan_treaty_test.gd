extends "council.gd"
## Isolated boundary checks. No generated shots are used as evidence of a volley.
const Treaty = preload("lan_treaty.gd")
var pact := Treaty.new()
var checks := 0
var failures := 0


func _check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error(label)


func _act(f: int, kind: String, want := true) -> void:
	_check(pact.act(game,f,kind,4,pact.revision)==want,kind)


func _advance() -> void:
	game.match_tick = pact.deadline
	pact.tick(game)


func _check_unfired(expected: String) -> void:
	var board := {"seats":[]}
	for f in 7:
		board.seats.append({"name":GameConfig.faction_name(f)})
	for f in Treaty.SIDES:
		var mail: Dictionary = JSON.parse_string(JSON.stringify(pact.view(game,f)))
		var data := {"seat":f,"mail":mail,"public":board}
		var text := preload("lan_mail.gd").summary(data,mail.salvos.back())
		_check(text.count(expected)==2,"both first shots on seat %d: %s"%[f,expected])


func _run() -> void:
	if not await _setup_table():
		return
	court.network_orders = true
	pact.setup(game,false)
	var rt = game.runtime
	var fs = rt.fire_system
	fs.opening_ticks_left = 0
	var initial := pact.view(game,0)
	_check(initial.balance==8,"start")
	for target in [0,2,7,8,9]:
		_check(not pact.act(game,0,"offer",target,0),"invalid target")
	_act(0,"offer")
	_act(0,"accept",false)
	_act(2,"withdraw",false)
	var old := pact.revision
	_act(2,"counter")
	_check(not pact.act(game,0,"accept",4,old),"stale answer")
	_act(0,"counter",false)
	_act(0,"decline")
	_advance()
	_act(2,"sponsor")
	_act(2,"withdraw")
	_advance()
	_act(0,"offer")
	game.match_tick = pact.deadline
	_act(2,"accept",false)
	pact.tick(game)
	_check(pact.stage=="result","expiry")
	_advance()
	_act(0,"offer")
	_act(2,"accept")
	_act(2,"accept",false)
	var previous: int = fs.inventory[2]
	fs.inventory[2] = fs.inventory_cap()
	_advance()
	_check(pact.stage=="result" and pact.cost.is_empty(),"full magazine")
	_check(pact.view(game,0).balance==8 and pact.view(game,2).balance==8,"no partial charge")
	fs.inventory[2] = previous
	_advance()
	_act(0,"offer")
	_act(2,"accept")
	rt.turrets[2].is_destroyed = true
	_advance()
	rt.turrets[2].is_destroyed = false
	_check(pact.cost.is_empty(),"elimination")
	_advance()
	rt.development.reserve.set_initial_balance(2,100)
	_check(pact.view(game,2).balance==8,"income cap")
	for i in 2:
		_act(2,"sponsor")
		_act(0,"accept")
		_advance()
		_check(pact.stage=="firing" and pact.cost[2]==4,"payment")
		_advance()
		_check(pact.report!="双炮齐射","no false volley")
		_check(pact.report=="前 3 秒未开火" and pact.salvos.back().sample<0,"observation only")
		_check_unfired("等待首弹")
		_advance()
		_check(pact.salvos.back().sample>=0 and pact.salvos.back().shots.is_empty(),"no shot until end")
		_check_unfired("本轮未开火")
	_act(2,"sponsor",false)
	_act(2,"offer",false)
	_act(0,"sponsor")
	_act(2,"accept")
	_act(2,"betray",false)
	_advance()
	_check(pact.cost[0]==4 and pact.cost[2]==0,"sponsored guest")
	_check(rt.development.reserve_balance(2)==92,"actual debits")
	print("TREATY checks ",checks," failures ",failures)
	if failures==0:
		root.close_requested.emit()
	else:
		quit(1)
