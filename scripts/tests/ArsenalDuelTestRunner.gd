extends SceneTree

const Duel = preload("res://scripts/ArsenalDuel.gd")
var t := TestAssert.new()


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
