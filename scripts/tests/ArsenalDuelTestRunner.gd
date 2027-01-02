extends SceneTree

const Duel = preload("res://scripts/ArsenalDuel.gd")
var t := TestAssert.new()


class PanelHost extends Control:
	func _leave() -> void:
		pass


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	const PanelUI = preload("res://scripts/ui/ArsenalPanel.gd")
	for side in 2:
		t.eq(PanelUI.attack_label(side,side,0),"我方攻北门","north stays north")
		t.eq(PanelUI.attack_label(side,1-side,1),"对方攻南门","south stays south")
		var mine: String = "我方攻右炮" if side == 0 else "我方攻左炮"
		var theirs: String = "对方攻左炮" if side == 0 else "对方攻右炮"
		t.eq(PanelUI.attack_label(side,side,2),mine,"opposite gun")
		t.that(PanelUI.command_text([2,2,0],side,1-side).begins_with(theirs),"rival target in footer")
		t.that(PanelUI.command_text([2,2,0],side).begins_with("敌炮"),"selection stays relative")
	await _check_projections()
	await _check_contest()
	var cases := []
	for target in 3:
		for ammo in 3:
			if ammo == 2 and target != 2:
				continue
			for item in 5:
				var d := Duel.new()
				root.add_child(d)
				var cmd := [target,ammo,item]
				t.that(not d.start(cmd,[0,2,0]),"piercing gate refused")
				t.that(not d.start([0,0,5],cmd) and d.left[0].size()==4,"atomic reject")
				t.that(d.start(cmd,cmd),"legal pairing")
				t.that(not d.start(cmd,cmd),"locked while firing")
				cases.append(d)
	while cases[0].running:
		await physics_frame
	for d in cases:
		var cmd: Array = d.orders[0]
		var item: int = cmd[2]
		t.eq(d.pool.step_calls,300,"one pool step per tick")
		t.eq(d.round_no,2,"settled once")
		t.that(not d.running and d.pool.active_bullets.is_empty(),"volley cleared")
		for f in 2:
			t.eq(d.stock.accepted_total[f],18 if item==2 else 16,"grant")
			t.eq(d.reserve.balance(f),0 if item==2 else 10,"reserve")
			t.eq(d.stock.emission_gap(f),0,"emission")
			t.eq(d.stock.conservation_gap(f),0,"conservation")
			t.eq(d.stock.regular_emitted_total[f],d.stock.accepted_total[f],"debit")
			t.that(not d.guns[f].charge,"no stranded payment")
			t.eq(d.effects[f].pierce,2 if cmd[1]==2 else 0,"two payments per shot")
			if cmd[1]==1 and cmd[0]<2:
				t.that(d.effects[f].split>0 and d.effects[f].split<=12,"bounded split")
			if cmd[1]==2:
				t.eq(d.guns[f].absorbed,6 if item==3 else 0,"shield")
				t.eq(d.guns[f].health,Duel.HP-8+d.guns[f].absorbed,"damage")
		if item != 0:
			t.that(not d.start(cmd,cmd),"cannot reuse")
		d.queue_free()
	await process_frame
	var match_test := Duel.new()
	root.add_child(match_test)
	var gun = match_test.guns[0]
	gun.block = 6
	gun.receive_projectile_hit(1,1,200)
	gun.receive_projectile_hit(1,1,235)
	gun.receive_projectile_hit(1,1,236)
	t.eq(gun.absorbed,2,"36 ticks from first hit")
	t.eq(gun.health,Duel.HP-1,"expired")
	match_test.queue_free()
	await process_frame
	match_test = Duel.new()
	root.add_child(match_test)
	for i in 4:
		t.that(match_test.start([0,1,0],[2,2,0]),"next round")
		while match_test.running:
			await physics_frame
	t.that(match_test.finished() and not match_test.start([0,0,0],[0,0,0]),"terminal")
	t.eq(match_test.scores,[32,32],"gate control and cannon damage")
	t.eq(match_test.pool.step_calls,1200,"four volleys")
	match_test.queue_free()
	await process_frame
	t.report("ArsenalDuelTest")
	quit(0 if t.failures.is_empty() else 1)

# Exercise the panel with real physics steps. A one-tick lead must survive
# even if there is no rendered frame between two ties.
func _check_contest() -> void:
	var host := PanelHost.new()
	root.add_child(host)
	var panel := preload("res://scripts/ui/ArsenalPanel.gd").new()
	host.add_child(panel)
	var d = panel.duel
	for round_index in 2:
		t.that(d.start([1,1,0],[1,1,0]),"both attack south")
		panel._refresh()
		if round_index == 1:
			t.eq(panel._gate_trail,[0],"initial lead comes from carried cells")
			var trail := [0,-1,1,-1,0]
			var lengths := {117:2, 122:3, 123:4, 127:5, 174:5, 175:5}
			for tick in lengths:
				while d.running and d.tick < tick:
					await physics_frame
				t.eq(panel._gate_trail,trail.slice(0,lengths[tick]),"lead changes at %d" % tick)
				t.eq(panel._swaps,int(tick>=122)+int(tick>=127),"ties do not count as transfers")
				t.eq(panel._show_trail(),tick>=175,"compact until stable")
		while d.running:
			await physics_frame
		t.that(panel._gate_trail.is_empty() and panel._swaps==0,"settling clears contest")
	t.eq(d.scores,[16,0],"a brief lead is not banked")
	for leader in [-1,0,-1,0,-1,1,1,-1]:
		panel._record_lead(leader)
	t.eq(panel._gate_trail,[-1,0,-1,1,-1],"bounded recent history")
	t.that(panel._truncated and panel._swaps==1,"reclaim after tie keeps the same leader")
	panel.reset()
	t.that(panel._gate_trail.is_empty() and not panel._truncated,"retry clears earlier changes")
	t.that(panel.duel.start([0,1,0],[1,1,0]),"separate gates")
	panel._refresh()
	t.eq(panel._contested,-1,"no shared gate")
	host.queue_free()
	await process_frame


# These second rounds respectively reverse the lead, preserve it and draw.
func _check_projections() -> void:
	const PanelUI = preload("res://scripts/ui/ArsenalPanel.gd")
	var samples := [
		[[1,1,0],[2,1,0],[2,0,0],[1,1,2],[8,1],Vector2i(8,9)],
		[[1,1,2],[1,0,0],[2,0,0],[1,1,2],[8,0],Vector2i(13,8)],
		[[2,2,3],[2,2,0],[2,2,0],[2,2,3],[8,2],Vector2i(10,10)],
	]
	var games := []
	for sample in samples:
		var d := Duel.new()
		root.add_child(d)
		games.append(d)
		t.that(d.start(sample[0],sample[1]),"projection setup")
	while games[0].running:
		await physics_frame
	for i in samples.size():
		var d = games[i]
		var sample: Array = samples[i]
		t.eq(d.scores,sample[4],"banked first round")
		t.that(d.start(sample[2],sample[3]),"projection second round")
	# One south-gate swing crosses a two-tick tie. The last incoming shot
	# in the shield fixture changes the lead in a single physics step.
	var frames := {
		122: [0,Vector4i(-1,0,0,1),Vector2i(16,1)],
		126: [0,Vector4i(-1,-1,0,1),Vector2i(8,1)],
		128: [0,Vector4i(-1,1,0,1),Vector2i(8,9)],
		218: [2,Vector4i(-1,-1,8,10),Vector2i(8,10)],
		219: [2,Vector4i(-1,-1,10,10),Vector2i(10,10)],
	}
	for tick in frames:
		while games[0].running and games[0].tick < tick:
			await physics_frame
		var row: Array = frames[tick]
		var game = games[row[0]]
		var sources := PanelUI.score_sources(game)
		t.eq(sources,row[1],"gate leaders and net damage at tick %d" % tick)
		t.eq(PanelUI.projected_totals(game,PanelUI.gate_points(sources)),row[2],"live total at tick %d" % tick)
		t.eq(game.scores,samples[row[0]][4],"preview is not banked at tick %d" % tick)
	t.eq(PanelUI.gate_points(Vector4i(1,1,0,0)),Vector2i(0,16),"both gates can score for one seat")
	while games[0].running and games[0].tick < 224:
		await physics_frame
	for i in samples.size():
		var d = games[i]
		var projected := PanelUI.projected_totals(d,PanelUI.gate_preview(d))
		t.eq(projected,samples[i][5],"current gate control plus damage")
		t.eq(d.scores,samples[i][4],"preview never banks points")
		t.eq(PanelUI.standing(projected,1),["我方领先 1 分","对方领先 5 分","双方平分"][i],"right seat")
		t.eq(PanelUI.standing(projected,0),["对方领先 1 分","我方领先 5 分","双方平分"][i],"left seat")
	while games[0].running:
		await physics_frame
	for i in samples.size():
		var d = games[i]
		var actual := Vector2i(d.scores[0],d.scores[1])
		t.eq(actual,samples[i][5],"no later change in these three fixtures")
		t.eq(PanelUI.projected_totals(d,PanelUI.gate_preview(d)),actual,"no double count after settlement")
		d.queue_free()
	await process_frame
