extends ColorRect

const D = preload("res://scripts/ArsenalDuel.gd")
const A = preload("res://scripts/ui/CourtAcademy.gd")
const NAMES := ["左炮","右炮"]
const AMMO_NOTE := ["逐格推进，余力伤炮", "首占后分成三路，适合抢门", "8 火力穿地打 4 点，尾弹直射"]
const ITEM_NOTE := ["本轮不用道具", "提前装入本轮的 2 点火力", "消耗 10 储备，额外加 2 火力", "首击起 0.6 秒，最多挡 6 点", "1.5倍速0.5秒，再半速0.67秒"]
var sheet := Control.new()
var overlay := Control.new()
var duel
var buttons := [[],[],[]]
var order := [0,0,0]
var launch := Button.new()
var back := Button.new()
# Both sets of moves were submitted before each volley in the first live match.
# Re-simulate the inputs, never play back a precomputed score.
const REPLAY := [[[1,1,1],[1,1,2]],[[0,1,2],[1,1,3]],[[1,1,4],[2,2,0]],[[2,2,3],[2,2,4]]]
var watch := Button.new()
var replay := false
var external := false
var me := 0
# The four lanes track north, south, damage by the left gun and damage by the right.
var _sources := Vector4i.ZERO
var _accent_until := Vector4i.ZERO
const ACCENT_TICKS := 48
const TRAIL_LIMIT := 5
var _contested := -1
var _gate_trail: Array[int] = []
var _last_leader := -1
var _swaps := 0
var _truncated := false


func _ready() -> void:
	color = A.INK
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(sheet)
	sheet.size = Vector2(1120,720)
	resized.connect(_layout)
	_layout()
	sheet.draw.connect(_paint)
	overlay.mouse_filter = MOUSE_FILTER_IGNORE
	overlay.z_index = 30
	sheet.add_child(overlay)
	overlay.draw.connect(_marks)
	for group in 3:
		var labels: Array = [D.TARGET,D.AMMO,D.ITEM][group]
		for i in labels.size():
			var b := Button.new()
			buttons[group].append(b)
			if group == 0:
				_add(b,labels[i],40+84*i,173,80,52)
			elif group == 1:
				_add(b,labels[i],40,297+i*64,247,56)
			else:
				_add(b,labels[i],833,176+i*61,247,53)
			b.pressed.connect(_select.bind(group,i))
	_add(launch,"下令开火",833,547,247,60)
	launch.pressed.connect(_go)
	_add(watch,"观战复盘",825,30,120,46)
	watch.pressed.connect(_watch)
	_add(back,"退出对决",955,30,125,46)
	back.pressed.connect(get_parent()._leave)
	reset()


func _layout() -> void:
	sheet.position = ((size-sheet.size)*0.5).round()


func _add(b: Button, label: String, x: int, y: int, w: int, h: int) -> void:
	sheet.add_child(b)
	b.position = Vector2(x,y)
	b.text = label
	b.size = Vector2(w,h)
	A.dress(b,b==launch)


func _watch() -> void:
	replay = not replay
	reset()


func reset() -> void:
	if is_instance_valid(duel):
		duel.free()
	duel = D.new()
	duel.position = Vector2(320,119)
	sheet.add_child(duel)
	duel.settled.connect(_settled)
	# Sample after the duel, even when several physics steps share one draw.
	process_physics_priority = duel.process_physics_priority + 1
	order = REPLAY[0][0].duplicate() if replay else [0,0,0]
	_refresh()


func _select(group: int, index: int) -> void:
	order[group] = index
	if group == 1 and index == 2:
		order[0] = 2
	elif group == 0 and index != 2 and order[1] == 2:
		order[1] = 0
	_refresh()


func _settled() -> void:
	if not duel.finished():
		order[2] = 0
		if replay:
			order = REPLAY[duel.round_no-1][0].duplicate()
	_refresh()


func _go() -> void:
	if duel.finished():
		replay = false
		reset()
	elif replay:
		var pair: Array = REPLAY[duel.round_no-1]
		if duel.start(pair[0],pair[1]):
			_refresh()
	elif not external and duel.start(order,duel.rival()):
		_refresh()


func _refresh() -> void:
	if not duel.running or duel.tick == 0:
		_contested = -1
		_gate_trail.clear()
		_last_leader = -1
		_swaps = 0
		_truncated = false
	if duel.running and duel.tick == 0:
		_sources = score_sources(duel)
		_accent_until = Vector4i.ZERO
		var target: int = duel.orders[0][0]
		_contested = target if target < 2 and target == duel.orders[1][0] else -1
		if _contested >= 0:
			_record_lead(_sources[_contested])
	for group in 3:
		for i in buttons[group].size():
			var b: Button = buttons[group][i]
			var used: bool = group == 2 and i != 0 and not i in duel.left[me]
			var label: String = [D.TARGET,D.AMMO,D.ITEM][group][i]
			if group == 2:
				label += ["  ·  不使用","  ·  提前 2 点","  ·  火力 +2","  ·  抵挡 6 点","  ·  先快后慢"][i]
				if used:
					label = D.ITEM[i] + "  ·  已用"
			elif group == 1:
				label += ["  ·  沿线推进","  ·  三路抢门","  ·  穿地打炮"][i]
			b.text = label
			b.disabled = duel.running or duel.finished() or used or replay
			b.visible = not duel.running and not duel.finished()
			_dress_choice(b,order[group]==i and not used)
			if group == 0:
				b.add_theme_font_size_override("font_size",17)
	watch.visible = not external and (replay or duel.history.is_empty() or duel.finished()) and not duel.running and not (replay and duel.finished())
	watch.text = "自己上阵" if replay else "观战复盘"
	launch.visible = not duel.running
	launch.disabled = duel.running
	launch.text = "再来一局" if duel.finished() else ("交火中" if duel.running else "下令开火")
	if replay and not duel.running:
		launch.text = "自己上阵" if duel.finished() else "播放第 %d 轮" % duel.round_no
	sheet.queue_redraw()
	overlay.queue_redraw()


func _dress_choice(b: Button, selected: bool) -> void:
	A.dress(b,false)
	for mode in ["normal","pressed","hover","disabled"]:
		var box: StyleBoxTexture = b.get_theme_stylebox(mode)
		box.modulate_color = Color("#43e6ff") if selected else Color("#738aa3")
		if mode == "hover":
			box.modulate_color = box.modulate_color.lightened(0.3)
		if mode == "disabled" and not selected:
			box.modulate_color = Color("#4c5865")
		var key: String = "font_color" if mode=="normal" else "font_"+mode+"_color"
		b.add_theme_color_override(key,A.MINT if selected else A.TEXT if not b.disabled else A.DIM)
	b.add_theme_font_size_override("font_size",18 if selected else 17)


func _record_lead(leader: int) -> void:
	if not _gate_trail.is_empty() and _gate_trail.back() == leader:
		return
	# A tie is a visible step, but taking the lead back from a tie alone
	# does not transfer the gate. Count only a change of leading side.
	if leader >= 0:
		if _last_leader >= 0 and _last_leader != leader:
			_swaps += 1
		_last_leader = leader
	_gate_trail.append(leader)
	if _gate_trail.size() > TRAIL_LIMIT:
		_truncated = true
		_gate_trail.pop_front()


func _physics_process(_delta: float) -> void:
	if duel.running:
		var current := score_sources(duel)
		if _contested >= 0:
			_record_lead(current[_contested])
		for i in 4:
			if current[i] != _sources[i]:
				_accent_until[i] = duel.tick + ACCENT_TICKS
		_sources = current
		sheet.queue_redraw()
		overlay.queue_redraw()


# A gun target is relative to the shooter, even in the rival's summary.
static func attack_label(viewer: int, side: int, target: int) -> String:
	var place: String = NAMES[1-side] if target == 2 else D.TARGET[target]
	return ("我方攻" if side == viewer else "对方攻") + place


static func command_text(a: Array, viewer: int, side := -1) -> String:
	var target: String = D.TARGET[a[0]] if side < 0 else attack_label(viewer,side,a[0])
	return "%s  ·  %s  ·  %s" % [target,D.AMMO[a[1]],D.ITEM[a[2]]]


# Projectiles and terrain use fixed seat colors, including in the right-hand view.
func _side_color(side: int) -> Color:
	return Color("#a6daff") if side == 0 else Color("#ffad91")


func _paint() -> void:
	var area := Rect2(0,0,1120,720)
	sheet.draw_texture_rect_region(A.DAWN,area,Rect2(0,180,768,494))
	sheet.draw_rect(area,Color("#041022dc"))
	A.frame(sheet,area.grow(-8),A.BRASS,2)
	A.emblem(sheet,5,65,56,62)
	A.ink(sheet,"军械对决",105,56,30,A.GOLD,186,HORIZONTAL_ALIGNMENT_LEFT,true)
	A.ink(sheet,"DeepSeek 对战复盘" if replay else ("双人试桩" if external else "离线试桩  ·  电脑对手"),107,81,16,A.DIM,188)
	var phase := "第 %d / 4 轮" % duel.round_no
	if duel.finished():
		var diff: int = duel.scores[me]-duel.scores[1-me]
		phase = "平局" if diff == 0 else ("胜利" if diff > 0 else "落败")
	elif duel.running:
		phase = "剩余  %.1f 秒" % ((D.TICKS-duel.tick)/60.0)
	A.center(sheet,phase,560,53,23,A.GOLD,154,true)
	A.center(sheet,"终局" if duel.finished() else ("第 %d / 4 轮" % duel.round_no if duel.running else "等待下令"),560,82,16,A.TEXT,145)
	for f in 2:
		var x := 396 + f*328
		var label: String = "已结算" if duel.running else NAMES[f]
		var score := "%s  %s %d 分" % ["我方" if me==f else "对方",label,duel.scores[f]]
		A.center(sheet,score,x,54,23,_side_color(f),188)
		A.center(sheet,"耐久 %d   %s +%d" % [duel.guns[f].health,"末轮" if duel.finished() else "上轮",duel.last[f]],x,83,16,A.TEXT,180)
	A.rule(sheet,35,1085,100,A.BRASS)
	A.frame(sheet,Rect2(316,115,488,488),A.BRASS,2)
	if duel.running or duel.finished():
		_report()
		return
	A.ink(sheet,"一   选择目标",41,151,22,A.GOLD,247)
	A.ink(sheet,"二   选择弹药",41,274,22,A.GOLD,247)
	A.ink(sheet,"三   道具可选",834,151,22,A.GOLD,165)
	A.ink(sheet,"各限一次",1008,150,16,A.DIM,76)
	A.center(sheet,AMMO_NOTE[order[1]],163,519,17,A.MINT,257)
	A.center(sheet,"每轮 16 火力   ·   储备 %d" % duel.reserve.balance(me),163,566,18,A.TEXT,260)
	A.center(sheet,"四轮累计得分高者胜",163,599,18,A.GOLD,260)
	A.center(sheet,ITEM_NOTE[order[2]],956,505,17,A.MINT,256)
	A.center(sheet,command_text(order,me),956,535,17,A.GOLD,252)
	A.rule(sheet,35,1085,623,A.BRASS)
	if not duel.history.is_empty():
		_scoreline(Vector2i(duel.scores[0],duel.scores[1]),false)
		A.center(sheet,"占格保留  ·  每轮重算门分",560,691,18,A.MINT,310)
		for f in 2:
			A.center(sheet,"上轮 "+_summary(f),218+684*f,691,16,_side_color(f),356)
		return
	A.center(sheet,"每轮结算   /   门内占格领先 +8 分，平手 0 分     ·     击伤敌炮每点 +1 分",560,656,19,A.TEXT,1030)
	var footer := "先选目标和弹药，可加一件道具。双方同时开火 5 秒，领地保留到下一轮。"
	if replay:
		footer = "两名 DeepSeek 玩家的首局实战记录  ·  以左炮视角逐轮重演  ·  离线播放"
	A.center(sheet,footer,560,690,18,A.MINT,1040)


# Preview from current ownership and cumulative damage. Never bank a gate twice.
static func gate_owner(counts: Array) -> int:
	return -1 if counts[0]==counts[1] else (0 if counts[0]>counts[1] else 1)


static func score_sources(d) -> Vector4i:
	return Vector4i(gate_owner(d.cells(0)),gate_owner(d.cells(1)),D.HP-d.guns[1].health,D.HP-d.guns[0].health)


static func gate_points(sources: Vector4i) -> Vector2i:
	var points := Vector2i.ZERO
	for g in 2:
		if sources[g] >= 0:
			points[sources[g]] += 8
	return points


static func gate_preview(d) -> Vector2i:
	return gate_points(score_sources(d))


static func projected_totals(d, gates: Vector2i) -> Vector2i:
	var totals := Vector2i(d.scores[0],d.scores[1])
	if d.running:
		for f in 2:
			totals[f] = d.control[f] + D.HP - d.guns[1-f].health + gates[f]
	return totals


static func standing(scores: Vector2i, viewer: int) -> String:
	var gap: int = scores[viewer] - scores[1-viewer]
	if gap == 0:
		return "双方平分"
	return ("我方领先 " if gap > 0 else "对方领先 ") + str(absi(gap)) + " 分"


func _report() -> void:
	var final: bool = duel.finished()
	var gates := gate_points(_sources) if not final else Vector2i.ZERO
	var projected := projected_totals(duel,gates)
	for f in 2:
		var x := 163+793*f
		var tint: Color = _side_color(f)
		var shot: Array = duel.orders[f]
		var damage: int = D.HP-duel.guns[1-f].health
		var delta: int = projected[f] - duel.scores[f]
		A.emblem(sheet,1 if f==me else 3,x,169,75)
		A.center(sheet,("我方" if f==me else "对方")+"  ·  "+NAMES[f],x,236,24,tint,250,true)
		A.rule(sheet,x-112,x+112,259,A.BRASS)
		if final:
			A.center(sheet,"总分   %d" % duel.scores[f],x,321,33,A.GOLD,250,true)
			A.center(sheet,"门楼得分   %d" % duel.control[f],x,384,21,A.TEXT,240)
			A.center(sheet,"炮击得分   %d" % damage,x,426,21,A.TEXT,240)
			A.center(sheet,"剩余耐久   %d" % duel.guns[f].health,x,483,18,A.DIM,235)
		else:
			var aim := attack_label(me,f,shot[0])
			A.center(sheet,aim,x,315,31,tint,250,true)
			A.center(sheet,"弹药 "+D.AMMO[shot[1]]+"    道具 "+D.ITEM[shot[2]],x,360,19,A.TEXT,248)
			A.center(sheet,"本轮预计   +%d" % delta,x,415,26,A.GOLD,254,true)
			A.rule(sheet,x-102,x+102,433,A.BRASS)
			for i in 3:
				var points: int = delta-gates[f] if i==2 else (8 if _sources[i]==f else 0)
				var y := 467+36*i
				var tone: Color = tint if points>0 else A.DIM
				if points>0:
					var recent: bool = duel.tick < _accent_until[2+f if i==2 else i]
					sheet.draw_rect(Rect2(x-110,y-24,220,32),Color(tint,0.23 if recent else 0.11))
					if recent:
						A.diamond(sheet,Vector2(x-96,y-8),6,A.GOLD)
				A.ink(sheet,"炮击" if i==2 else D.TARGET[i],x-83,y,20,tone,104)
				A.ink(sheet,"+%d 分" % points,x+8,y,20,tone,75,HORIZONTAL_ALIGNMENT_RIGHT)
			var flight := "在场弹丸   %d" % _in_flight(f)
			if shot[2] == 3:
				flight += "  ·  护盾已挡 %d 点" % duel.guns[f].absorbed
			A.center(sheet,flight,x,580,18,tint,254)
	A.rule(sheet,35,1085,623,A.BRASS)
	if final:
		A.center(sheet,"四轮结算   ·   门楼得分与炮击得分相加",560,656,20,A.TEXT,1040)
		A.center(sheet,"末轮    "+_summary(me)+"        "+_summary(1-me),560,692,17,A.DIM,1040)
		return
	_scoreline(projected,true)
	A.center(sheet,"自动交火，倒计时结束结算    ·    每门 16 格，占格多者得 8 分，平手 0 分    ·    击伤敌炮每点 +1 分",560,693,17,A.DIM,1030)


func _scoreline(totals: Vector2i, live: bool) -> void:
	var status := "若现在结算" if live else "上轮结算后"
	A.center(sheet,status+"  ·  "+standing(totals,me),560,659,22,A.GOLD,392,true)
	for f in 2:
		var label := ("我方" if f==me else "对方")+("预计总分" if live else "累计总分")
		A.center(sheet,"%s  %d" % [label,totals[f]],190+740*f,660,28,_side_color(f),292,true)


func _in_flight(f: int) -> int:
	var count := 0
	for b in duel.pool.active_bullets:
		if b.faction_id == f:
			count += 1
	return count


func _summary(f: int) -> String:
	var a: Array = duel.orders[f]
	var feedback := ""
	if a[2] == 3:
		var blocked: int = duel.guns[f].absorbed
		feedback = "  挡下 %d 点" % blocked if blocked else ("  待命" if duel.running else "  未受击")
	return command_text(a,me,f)+feedback


func _show_trail() -> bool:
	return _contested >= 0 and _gate_trail.size() > 1 and duel.tick >= _accent_until[_contested]


func _draw_contest(y: int, counts: Array) -> void:
	var gap: int = absi(counts[0]-counts[1])
	var leader := gate_owner(counts)
	var side_name := "我方" if leader == me else "对方"
	var ink := A.TEXT if leader < 0 else _side_color(leader)
	overlay.draw_rect(Rect2(342,y-25,436,35),Color("#081224f5"))
	# Keep the live readout short for the entire accent. Use the same space
	# for the recent sequence only once the gate has stopped changing hands.
	if not _show_trail():
		var lead := "双方占格持平" if leader < 0 else side_name+"多占 %d 格" % gap
		A.center(overlay,"本轮易手 %d 次    ·    %s" % [_swaps,lead],560,y,20,ink,420)
		return
	A.center(overlay,"易手 %d 次" % _swaps if _swaps else "占格走势",395,y,18,A.GOLD,96)
	A.center(overlay,"占格持平" if leader < 0 else side_name+"多 %d 格" % gap,719,y,18,ink,110)
	if _truncated:
		A.center(overlay,"…",451,y,15,A.DIM,18)
	for j in _gate_trail.size():
		var side := _gate_trail[j]
		var text := "平" if side<0 else ("我" if side==me else "敌")
		var tint := A.TEXT if side<0 else _side_color(side)
		var x := 557 + (2*j-_gate_trail.size()+1)*21
		if j > 0:
			var tip := Vector2(x-16,y-8)
			overlay.draw_line(tip-Vector2(11,0),tip,A.DIM,2,true)
			overlay.draw_polyline(PackedVector2Array([tip-Vector2(5,5),tip,tip-Vector2(5,-5)]),A.DIM,2,true)
		if j == _gate_trail.size()-1:
			overlay.draw_rect(Rect2(x-14,y-21,28,27),Color(tint,0.24))
		A.center(overlay,text,x,y,18,tint,28)


func _marks() -> void:
	for i in 2:
		var box: Rect2i = D.BOXES[i]
		var rect := Rect2(Vector2(box.position)*16+duel.position,Vector2(64,64))
		var c: Array = duel.cells(i)
		var y := 145 if i == 0 else 588
		var active: bool = i == order[0] and not duel.finished()
		if duel.running:
			active = i == duel.orders[0][0] or i == duel.orders[1][0]
		A.frame(overlay,rect.grow(3),A.INK,5)
		A.frame(overlay,rect.grow(2),A.GOLD if active else A.TEXT,3 if active else 1)
		var nameplate: String = D.TARGET[i]
		var tone := A.GOLD if active else A.TEXT
		if active and duel.running:
			var mine: bool = duel.orders[me][0] == i
			var theirs: bool = duel.orders[1-me][0] == i
			if mine and theirs:
				nameplate = "双方攻" + D.TARGET[i]
			else:
				var side := me if mine else 1-me
				tone = _side_color(side)
				nameplate = attack_label(me,side,i)
		var winner := gate_owner(c)
		var value := "平手 0 分"
		if winner>=0:
			value = ("我方" if winner==me else "对方")+("暂得 8 分" if duel.running else "已计 8 分")
		overlay.draw_rect(Rect2(342,y-25,436,34),Color("#081224f5"))
		A.center(overlay,nameplate,407,y,18,tone,122)
		for side in 2:
			A.center(overlay,("我方" if side==me else "对方")+" %d格" % c[side],515+87*side,y,18,_side_color(side),84)
		var award_color := A.TEXT if winner<0 else _side_color(winner)
		if duel.running and duel.tick < _accent_until[i]:
			overlay.draw_rect(Rect2(646,y-24,130,32),Color(award_color,0.19))
		A.center(overlay,value,710,y,18,award_color,130)
		if i == _contested and _gate_trail.size() > 1:
			_draw_contest(y + (36 if i==0 else -36),c)
		for k in range(1,4):
			var line := Color("#10192f99")
			var corner := rect.position
			overlay.draw_line(corner+Vector2(16*k,0),corner+Vector2(16*k,64),line)
			overlay.draw_line(corner+Vector2(0,16*k),corner+Vector2(64,16*k),line)
		var p := Vector2(376+i*368,359)
		var side_color := _side_color(i)
		overlay.draw_arc(p+Vector2(0,3),25,0,TAU,48,Color(A.INK,0.65),6,true)
		overlay.draw_arc(p,28,0,TAU,48,side_color,3,true)
		overlay.draw_rect(Rect2(p.x-25,389,50,7),A.INK)
		overlay.draw_rect(Rect2(p.x-23,391,46.0*duel.guns[i].health/D.HP,3),A.MINT)
		overlay.draw_rect(Rect2(p.x-37,403,74,29),Color("#07111ef0"))
		A.center(overlay,"我方" if me==i else "对方",p.x,424,17,side_color,70)
		var gun = duel.guns[i]
		if duel.running and gun.block > 0 and (gun.protected_until < 0 or duel.pool.step_calls < gun.protected_until):
			overlay.draw_arc(p,38,0,TAU,48,A.MINT,3,true)
	if duel.finished():
		return
	for side in 2:
		if not duel.running and side != me:
			continue
		var target: int = duel.orders[side][0] if duel.running else order[0]
		var src := Vector2(376+side*368,359)
		var dest: Vector2 = [Vector2(560,247),Vector2(560,471),Vector2(744-side*368,359)][target]
		var v := (dest-src).normalized()
		var tint := A.GOLD
		if duel.running:
			tint = _side_color(side)
			if target == 2:
				src.y += 12 if side==0 else -12
		var tip := src+v*(dest.distance_to(src)-47)
		overlay.draw_dashed_line(src+v*42,tip,A.INK,5,8)
		overlay.draw_dashed_line(src+v*42,tip,tint,2.5,8)
		overlay.draw_polyline(PackedVector2Array([tip-v.rotated(0.55)*12,tip,tip-v.rotated(-0.55)*12]),tint,3,true)
