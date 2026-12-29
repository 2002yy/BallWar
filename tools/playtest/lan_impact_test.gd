extends "lan_treaty_test.gd"
## Controlled contacts in an isolated packed match. Move the real shells,
## never synthesize impact callbacks or infer credit from a frame's HP delta.
const Mail = preload("lan_mail.gd")


func _pair(a: int, b: int) -> Array:
	var rt = game.runtime
	if pact.stage == "result":
		_advance()
	_act(0,"offer")
	_act(2,"accept")
	_advance()
	_check(pact.stage=="firing","release")
	var rounds := []
	rt.diplomacy.orders.clear()
	court.aim(game)
	for f in [0,2]:
		var gun = rt.turrets[f]
		gun.rotation = rt.diplomacy.orders[f].angle
		_check(gun._spawn_bullet(a if f==0 else b),"spawn")
		rounds.append(rt.bullet_pool.active_bullets.back())
		gun.rotation += 0.2
		gun._spawn_bullet(1)
		var extra = rt.bullet_pool.active_bullets.back()
		_check(not extra.impact_feedback.is_valid(),"off-axis follow-up ignored")
		rt.bullet_pool.recycle_bullet(extra)
	pact.tick(game)
	_check(pact.report=="双炮齐射" and pact.salvos.back().shots.size()==2,"paired")
	return rounds


func _turret(bullet, f: int) -> void:
	bullet.global_position = game.runtime.turrets[f].global_position
	bullet.turret_hit_check_timer = 0
	bullet.step_tick(0.0)


func _run() -> void:
	if not await _setup_table():
		return
	court.network_orders = true
	pact.setup(game,true)
	var rt = game.runtime
	rt.fire_system.opening_ticks_left = 0
	var field = rt.battlefield
	var board := _public()
	for row in board.seats:
		row.name = GameConfig.faction_name(row.id)
	var terrain = field.fortress
	var wall: int = terrain.active_wall_ids().filter(terrain.is_wall_breakable).front()
	var pair := _pair(1,4)
	var first: Dictionary = pact.salvos.back()
	var old_serial: int = pair[1].spawn_serial
	var rect: Rect2 = terrain.wall_rect(wall)
	var normal := Vector2.DOWN if rect.size.x>rect.size.y else Vector2.RIGHT
	for bullet in pair:
		bullet.direction = normal
		bullet.global_position = field.to_global(rect.get_center()-normal*(rect.size*0.5+Vector2.ONE))
		bullet.step_tick(1.0/60)
	var hits: Array = first.shots
	_check(hits[0].kind=="wall" and hits[0].subject==wall and hits[0].loss==1 and not hits[0].destroyed,"wall absorbed")
	_check(hits[1].kind=="wall" and hits[1].loss==2 and hits[1].destroyed and terrain.wall_hp(wall)==0,"actual breach")
	_check("拦截" in Mail.outcome(hits[0],first,board) and "击破" in Mail.outcome(hits[1],first,board),"wall labels")
	_check(first.totals["0"].wall==1 and first.totals["2"].wall==2 and first.totals["2"].breaches==1,"wall rollup")
	var recycled = pair[1]
	pair = _pair(2,1)
	_check(pair[0]==recycled and pair[0].spawn_serial!=old_serial,"pool reuse")
	var second: Dictionary = pact.salvos.back()
	_turret(pair[0],3)
	var blocked: Dictionary = second.shots[0]
	_check(blocked.kind=="turret" and blocked.subject==3 and blocked.loss==2 and not blocked.destroyed,"other turret")
	_check("拦截" in Mail.outcome(blocked,second,board),"interception label")
	_check(second.totals["0"].hp==0 and second.totals["0"].other==2,"interception excluded from target")
	_check(hits[1].serial==old_serial and hits[1].kind=="wall","old credit unchanged")
	var late = pair[1]
	pair = _pair(1,1)
	var third: Dictionary = pact.salvos.back()
	_turret(late,4)
	_check(second.shots[1].kind=="turret" and second.shots[1].subject==4 and third.shots[1].kind=="flying","late impact stays with prior deal")
	_check(second.totals["2"].hp==1 and second.totals["2"].air==0 and third.totals["2"].hp==0,"late rollup stays with prior deal")
	_check("命中" in Mail.outcome(second.shots[1],second,board),"target label")
	board.finished = true
	_check("未落弹" in Mail.outcome(third.shots[1],third,board),"unresolved at verdict")
	pair[0].age = pair[0].lifetime
	pair[0].step_tick(1.0/60)
	rt.bullet_pool.recycle_bullet(pair[1])
	_check(third.shots[0].kind=="expired" and third.shots[1].kind=="recycled","no fake interceptions")
	_test_tail(third,rt)
	pair = _pair(2,4)
	rt.turrets[4].health = 3
	_turret(pair[0],4)
	_turret(pair[1],4)
	var last: Dictionary = pact.salvos.back()
	_check(last.shots[0].loss==2 and not last.shots[0].destroyed,"nonlethal hit")
	_check(last.shots[1].loss==1 and last.shots[1].destroyed and rt.turrets[4].health==0,"lethal overkill clipped")
	_check("击溃" in Mail.outcome(last.shots[1],last,board),"kill label")
	_check(last.totals["2"].kill and last.totals["2"].hp==1 and not last.totals["0"].kill,"only lethal side credited")
	_check("击溃" in Mail.contribution("我方",last.totals["2"],false),"rollup kill label")
	for f in [0,2]:
		var data := {"seat":f,"mail":pact.view(game,f),"public":board}
		var frame: Dictionary = JSON.parse_string(JSON.stringify(data))
		var lines := Mail.summary(frame,frame.mail.salvos.back()).split("\n")
		_check(lines[0].begins_with("我方") and ("击溃" in lines[0])==(f==2) and ("击溃" in lines[1])==(f==0),"viewer credit")
	_check(pact.view(game,0).salvos==pact.view(game,2).salvos,"identical reports")
	_put("controlled.json",pact.salvos)
	print("IMPACT checks ",checks," failures ",failures)
	if failures==0:
		root.close_requested.emit()
	else:
		quit(1)


func _test_tail(salvo: Dictionary, rt) -> void:
	# The result screen closes before the ten-second focus does. A new,
	# unrelated offer must not steal the previous target or its last rounds.
	_advance()
	_check(pact.act(game,2,"offer",1,pact.revision),"overlapping offer")
	game.match_tick = salvo.until-1
	var gun = rt.turrets[0]
	gun.rotation = rt.diplomacy.orders[0].angle
	gun._spawn_bullet(2)
	var tail = rt.bullet_pool.active_bullets.back()
	_check(tail.impact_feedback.is_valid() and salvo.shots.size()==2,"tracked beyond result, no extra first")
	var field = rt.battlefield
	var cell: Vector2i = field.world_to_cell(rt.turrets[3].global_position)+Vector2i(4,0)
	var pos: Vector2 = (Vector2(cell)+Vector2(0.5,0.5))*field.cell_size
	tail.global_position = field.to_global(pos)
	tail.turret_hit_check_timer = 1
	tail.step_tick(0.0)
	_check(field.owner_at(cell)==0 and tail.remaining_fire==1,"actual capture")
	field.claim_cell(cell,3)
	game.match_tick = salvo.until
	pact.tick(game)
	var row: Dictionary = salvo.totals["0"]
	_check(row.taken==1 and row.held==0 and row.rounds==2 and row.air==1,"lost cell and late shell at boundary")
	gun._spawn_bullet(1)
	var outside = rt.bullet_pool.active_bullets.back()
	_check(not outside.impact_feedback.is_valid(),"exclusive end tick")
	rt.bullet_pool.recycle_bullet(outside)
	game.match_tick += 1
	_turret(tail,4)
	field.claim_cell(cell,0)
	pact.tick(game)
	_check(row.hp==1 and row.air==0 and row.held==0,"late damage and frozen land sample")
	_check(pact.act(game,2,"withdraw",1,pact.revision),"withdraw overlapping offer")
