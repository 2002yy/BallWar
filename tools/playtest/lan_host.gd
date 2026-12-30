extends "council.gd"
## Private simulation driver. Only the local referee can reach this pipe.
const Treaty = preload("lan_treaty.gd")
var pact = Treaty.new()
var traced := 0
var link := StreamPeerTCP.new()
var pending_bytes := PackedByteArray()
var receipts := []
var started := false
var closing := false
var milestones := []
var previous_board := {}


func _history(board: Dictionary) -> void:
	if previous_board.is_empty():
		milestones.append([board.tick,"七方入场"])
	else:
		var breaches := 0
		for i in board.walls.size():
			if previous_board.walls[i]>0 and board.walls[i]==0:
				breaches += 1
		if breaches:
			milestones.append([board.tick,"王城破墙  ·  新增 %d 处缺口"%breaches])
		for i in board.gates.size():
			if board.gates[i] != previous_board.gates[i]:
				var owner := int(board.gates[i])
				var name := GameConfig.faction_name(owner) if owner>=0 else "中立"
				milestones.append([board.tick,["甲门","乙门","丙门"][i]+"易手  ·  "+name])
		for i in board.seats.size():
			if previous_board.seats[i].alive and not board.seats[i].alive:
				milestones.append([board.tick,board.seats[i].name+"炮塔被摧毁"])
	previous_board = board
	while milestones.size()>59:
		milestones.remove_at(1)
	if board.finished:
		milestones.append([board.tick,board.result])
		board.timeline = milestones


func _allowed(f: int) -> Dictionary:
	var options := _options(f)
	if f in Treaty.SIDES and not pact is Treaty and pact.parley.peaceful(game.match_tick):
		options.focus.erase(2-f)
		options.say.erase(2-f)
	if court.contract_locks.has(f) or (pact is Treaty and f in Treaty.SIDES and pact.stage=="armed"):
		options.focus = [-1]
	return options


func _apply(order: Dictionary) -> void:
	var f := int(order.seat)
	var target := int(order.target)
	var kind: String = order.kind
	var ok: bool = started and f in players and target >= 0
	if ok and kind not in ["focus","say"]:
		ok = pact.act(game,f,kind,target,int(order.get("rev",-1)))
	elif ok and target in _allowed(f)[kind]:
		if kind == "focus":
			# All network commanders use exactly the same clock and commit path.
			court._commit(f, target, game.match_tick)
		else:
			ok = court.diplomacy.announce(f, target, game.match_tick)
	else:
		ok = false
	receipts.append([f, int(order.id), ok, game.match_tick, kind, target])


func _receive() -> bool:
	link.poll()
	if link.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	var n := link.get_available_bytes()
	if n > 0:
		pending_bytes.append_array(link.get_data(n)[1])
	var end := pending_bytes.find(10)
	while end >= 0:
		var msg = JSON.parse_string(pending_bytes.slice(0, end).get_string_from_utf8())
		pending_bytes = pending_bytes.slice(end+1)
		if msg is String:
			if msg == "start":
				started = true
			if msg == "stop":
				closing = true
		elif msg is Dictionary:
			_apply(msg)
		end = pending_bytes.find(10)
	return not closing


func _frame() -> Dictionary:
	var rt = game.runtime
	var field = rt.battlefield
	var view := _public()
	var data := PackedByteArray()
	for col in field.owners:
		for value in col:
			data.append(int(value) + 65)
	view.palette = GameConfig.get_palette_name()
	view.land = data.get_string_from_ascii()
	view.walls = field.fortress.export_wall_health()
	view.shots = []
	for b in rt.bullet_pool.active_bullets:
		if b.is_active:
			var point: Vector2 = field.to_local(b.global_position)
			view.shots.append([b.faction_id, roundi(point.x), roundi(point.y), b.fire_weight, roundi(b.direction.angle()*1000), b.spawn_serial])
	for row in view.seats:
		var f: int = row.id
		var gun = rt.turrets[f]
		var pos: Vector2 = field.to_local(gun.global_position)
		row.gun = [pos.x, pos.y, gun.global_rotation - field.global_rotation, gun.muzzle_flash, gun.damage_flash]
		row.color = GameConfig.faction_color(f).to_html(false)
		row.name = GameConfig.faction_name(f)
		row.remaining = maxi(0, court.times[f] + court.RESET - game.match_tick)
		row.call = court.diplomacy.statement(f) if court.diplomacy.speaking(f, game.match_tick) else ""
		if game.is_game_over:
			row.role = court.roles[f]
	var private := {}
	for f in players:
		private[str(f)] = {"role":court.roles[f], "mission":court.mission(f), "options":_allowed(f)}
		if f in Treaty.SIDES:
			private[str(f)].mail = pact.view(game,f)
	view.result = game.final_verdict.get("sub_text", "")
	view.finished = game.is_game_over
	if game.is_game_over:
		view.winners = game.final_verdict.get("winners",[]).duplicate()
		view.draw = game.final_verdict.get("draw",false)
		for seat in private.values():
			seat.options = {"focus":[],"say":[]}
	view.started = started
	if started:
		_history(view)
	return {"public": view, "private": private, "receipts": receipts}


func _send(value) -> bool:
	return link.put_data((JSON.stringify(value) + "\n").to_utf8_buffer()) == OK


func _run() -> void:
	if not await _setup_table():
		return
	court.network_orders = true
	pact = preload("lan_diplomacy.gd").new()
	pact.setup(game,OS.get_environment("BW_AUDIT")=="1")
	paused = true
	if link.connect_to_host("127.0.0.1", int(OS.get_environment("BW_PIPE"))) != OK:
		quit(4)
		return
	for i in 180:
		link.poll()
		if link.get_status() != StreamPeerTCP.STATUS_CONNECTING:
			break
		await process_frame
	if link.get_status() != StreamPeerTCP.STATUS_CONNECTED or not _send(OS.get_environment("BW_KEY")):
		quit(5)
		return
	link.set_no_delay(true)
	while not started:
		if not _receive() or not _send(_frame()):
			quit()
			return
		OS.delay_msec(90)
		await process_frame
	paused = false
	var next := 0
	while not closing:
		await physics_frame
		if not _receive():
			break
		pact.tick(game)
		if pact.trace.size() > traced:
			traced = pact.trace.size()
			_put("contract-%02d.json" % traced,pact.trace)
		if game.match_tick >= next or game.is_game_over or not receipts.is_empty():
			if not _send(_frame()):
				break
			receipts.clear()
			next = game.match_tick + 6
		if game.is_game_over:
			break
	paused = true
	link.disconnect_from_host()
	quit()
