extends "lan_host.gd"
## One fresh match per target and release tick. No client latency or synthetic
## fire. Replay the two fallback seats at fixed ticks for paired comparisons.


class TrialTreaty extends "lan_treaty.gd":
	var captures := []

	func _capture(cell: Vector2i, f: int, previous: Callable, salvo: Dictionary, main) -> void:
		captures.append([main.match_tick,f,cell.x,cell.y])
		super._capture(cell,f,previous,salvo,main)


func _bot(f: int, board: Dictionary) -> int:
	var options: Array = _options(f).focus
	if options.size() < 2:
		return -1
	match court.roles[f]:
		"叛军":
			return 0
		"野心家":
			for i in 3:
				if board.gates[i] != f:
					return 7+i
		_:
			for row in board.seats:
				if row.last == 0 and row.remaining > 0 and row.id in options:
					return row.id
	return 7


func _run() -> void:
	if not await _setup_table():
		return
	court.network_orders = true
	pact = TrialTreaty.new()
	pact.setup(game,true)
	started = true
	var target := int(config.target)
	var start := int(config.release)
	var before := {}
	var offer := {}
	var sample_land := ""
	var next := 600
	while not game.is_game_over and game.match_tick < start+900:
		await physics_frame
		var tick: int = game.match_tick
		if tick == next:
			var board: Dictionary = _frame().public
			for f in [1,5]:
				var aim := _bot(f,board)
				if aim >= 0:
					_apply({"seat":f,"kind":"focus","id":tick+f,"target":aim})
			next += court.RESET
		if tick == start-Treaty.AIM-30:
			offer = {"choices":pact.choices(game,0),"alive":_public().seats[target].alive,
				"allied":[game.runtime.diplomacy.are_allies(0,target),game.runtime.diplomacy.are_allies(2,target)]}
			_apply({"seat":0,"kind":"offer","id":1,"target":target,"rev":pact.revision})
		if tick == start-Treaty.AIM:
			_apply({"seat":2,"kind":"accept","id":2,"target":target,"rev":pact.revision})
		if tick == start:
			before = _public()
			before.walls = game.runtime.battlefield.fortress.export_wall_health()
			before.land = hash(game.runtime.battlefield.owners)
		pact.tick(game)
		if tick == start+court.DURATION:
			sample_land = _frame().public.land
	_put("trial.json",{"tick":game.match_tick,"before":before,"offer":offer,"salvos":pact.salvos,
		"captures":pact.captures,"land":sample_land,
		"trace":pact.trace,"receipts":receipts,"ended":game.is_game_over})
	print("FOCUS ",start," ",target," ",pact.salvos)
	root.close_requested.emit()
