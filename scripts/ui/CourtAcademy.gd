extends RefCounted

const Build = preload("res://scripts/CourtBuild.gd")
const ART = preload("res://assets/ui/court_academy.png")
const DAWN = preload("res://assets/ui/lan_verdict.png")
const FACE = preload("res://assets/ui/fonts/Headline.tres")
const BODY = preload("res://assets/ui/fonts/Strong.tres")
const GOLD := Color("#ffdf98")
const BRASS := Color("#aa8451")
const TEXT := Color("#f3f2df")
const DIM := Color("#b6c5d6")
const MINT := Color("#7ae8c3")
const INK := Color("#07111e")
const NAMES := ["破阵先锋", "坚城铁壁", "厚积高筑", "游骑夺门", "远交近援"]
const TIPS := ["利用首轮火力优势，先压制对手炮塔", "先筑防线，积攒储备后驰援", "先积累储备，为中盘扩张留余地", "延长门楼集火，优先夺回敌方占格", "降低驰援消耗，把储备留给下一次支援"]
const ROUTES := [[0, 3, 2], [1, 4, 2], [2, 1, 0], [3, 2, 0], [4, 2, 1]]
const AIM := [0, 0, 0, 1, 1]
const COMPACT := [
	["首轮火力 +1", "16 秒补 2 火力", "16 秒补 4 火力", "补给再加 1"],
	["建材 +5", "建材共 +10", "建材共 +15", "建材另加 3"],
	["储备 +6", "储备共 +12", "储备共 +18", "储备另加 3"],
	["攻门 11 秒", "攻门 12 秒", "攻门 13 秒", "攻门延长 1 秒"],
	["驰援耗 6", "驰援耗 4", "驰援耗 2", "驰援少耗 1"],
]


static func advice(which: int, stats: Dictionary) -> Dictionary:
	var order: Array = ROUTES[which]
	var seq := [which, order[1], which, order[1], which if which in stats.learned else order[2]]
	var points := [0, 0, 0, 0, 0]
	for j in stats.budget:
		points[seq[j]] += 1
	return {"style": AIM[which], "points": points}


static func preferred(draft: Dictionary, stats: Dictionary, seat: int) -> Dictionary:
	var best := -1
	var index := 0
	var reason := ""
	# Resolve ties by matching the entire recommendation before scoring.
	for i in 5:
		var prior := advice(i, stats)
		if prior.points == draft.points and prior.style == draft.style:
			return {"index": i, "reason": "沿用当前配点和射法"}
	if stats.budget == 5:
		for i in stats.learned:
			var basic := advice(i, {"budget":5, "learned":[]})
			if basic.points == draft.points and basic.style == draft.style:
				return {"index": i, "reason": "当前使用二阶，可预览三阶"}
	for i in 5:
		var match_seat := (i == Build.FORTRESS if seat == 0 else i == Build.SKIRMISH)
		var score: int = 4 * draft.points[i] + 2 * int(i in stats.learned) + int(match_seat)
		if score <= best:
			continue
		best = score
		index = i
		reason = "君主优先加固王城" if seat == 0 else "外圈优先争夺门楼"
		if i in stats.learned:
			reason = "优先使用已研修的三阶"
		if draft.points[i] > 0:
			reason = "沿用当前投入最多的专长"
	return {"index": index, "reason": reason}


static func split(w: float) -> float:
	return floorf(w - clampf(w * 0.303, 290, 378))


static func ink(c: Control, s: String, x: float, y: float, px: int, color: Color, width: float, align := HORIZONTAL_ALIGNMENT_LEFT, serif := false) -> void:
	var font: Font = FACE if serif else BODY
	while px > 12 and font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, px).x > width:
		px -= 1
	var at := Vector2(x, y).round()
	if serif:
		c.draw_string(font, at + Vector2(1,2), s, align, width, px, Color("#000611bd"))
	c.draw_string(font, at, s, align, width, px, color)


static func center(c: Control, s: String, x: float, y: float, px: int, color: Color, width: float, serif := false) -> void:
	ink(c, s, x - width / 2.0, y, px, color, width, HORIZONTAL_ALIGNMENT_CENTER, serif)


static func emblem(c: Control, index: int, x: float, y: float, d: float, tint := Color.WHITE) -> void:
	c.draw_texture_rect_region(ART, Rect2(Vector2(x - d / 2, y - d / 2).round(), Vector2(d,d)),
		Rect2(index * 320, 0, 320, 320), tint)


static func diamond(c: Control, at: Vector2, r: float, color: Color) -> void:
	c.draw_colored_polygon(PackedVector2Array([at+Vector2.UP*r, at+Vector2.RIGHT*r, at+Vector2.DOWN*r, at+Vector2.LEFT*r]), color)


static func rule(c: Control, start: float, end: float, y: float, color: Color) -> void:
	c.draw_line(Vector2(start,y), Vector2(end,y), Color(color,0.58), 1.0, true)
	diamond(c,Vector2(start,y),3.5,color)
	diamond(c,Vector2(end,y),3.5,color)


static func frame(c: Control, rect: Rect2, color: Color, size := 1.0) -> void:
	var x := rect.position.x
	var y := rect.position.y
	var r := rect.end.x
	var b := rect.end.y
	c.draw_polyline(PackedVector2Array([Vector2(x+10,y),Vector2(r-10,y),Vector2(r,y+10),
		Vector2(r,b-10),Vector2(r-10,b),Vector2(x+10,b),Vector2(x,b-10),Vector2(x,y+10),Vector2(x+10,y)]),color,size,true)


static func dress(button: Button, major: bool) -> void:
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var box := StyleBoxTexture.new()
		box.texture = ART
		box.region_rect = Rect2(0 if major and state != "disabled" else 640, 800, 640, 96)
		box.set_texture_margin_all(18)
		box.modulate_color = {"normal": Color.WHITE, "hover": Color(1.22,1.18,1.14),
			"pressed": Color(0.84,0.79,0.68), "disabled": Color(0.52,0.62,0.71),
			"focus": Color(1,1,1,0.26)}[state]
		button.add_theme_stylebox_override(state,box)
		var code: String = "font_color" if state == "normal" else "font_" + state + "_color"
		button.add_theme_color_override(code, DIM if state == "disabled" else (Color("#311b0b") if major else GOLD))
	button.add_theme_font_override("font", BODY)
	button.add_theme_font_size_override("font_size", 19 if major else 16)


static func draw(p) -> void:
	var c: Control = p.board
	var w := c.size.x
	var l := split(w)
	var st: Dictionary = p.stats
	var rec: bool = p.recommending
	var learn: bool = p.studying
	c.draw_texture_rect_region(DAWN, Rect2(0,0,w,668), Rect2(20,390,748,360))
	c.draw_rect(Rect2(0,0,w,668),Color("#061120c4"))
	c.draw_texture_rect_region(DAWN, Rect2(0,0,w,101), Rect2(22,55,748,165), Color(1,1,1,0.21))
	c.draw_rect(Rect2(0,576,w,92), Color("#060d18d4"))
	frame(c,Rect2(3,3,w-6,662),BRASS,1.5)
	frame(c,Rect2(8,8,w-16,652),Color("#deb4674c"))
	rule(c,24,w-24,100,BRASS)
	rule(c,24,w-24,576,BRASS)
	emblem(c,5,60,51,84)
	ink(c,"流派推荐" if rec else ("指挥官研修" if learn else "王城专长"),105,51,32,GOLD,220,HORIZONTAL_ALIGNMENT_LEFT,true)
	ink(c,"Lv.%d" % st.level,106,82,17,TEXT,66)
	var limit: int = Build.MILESTONES[st.level] if st.level < Build.MILESTONES.size() else st.merit
	var start: int = Build.MILESTONES[st.level-1]
	var frac := clampf(float(st.merit-start)/maxi(1,limit-start),0,1) if limit > start else 1.0
	c.draw_rect(Rect2(170,73,113,6),Color("#081422"))
	c.draw_rect(Rect2(170,73,113*frac,6),MINT)
	diamond(c, Vector2(170+113*frac,76),4,GOLD)
	ink(c,"功勋 %d / %d" % [st.merit,limit] if st.level < 12 else "功勋已满",298,82,15,DIM,159)
	emblem(c,2,w-475,53,49)
	ink(c,"军资",w-445,59,16,TEXT,42)
	ink(c,str(st.funds),w-399,61,23,GOLD,49)
	if p.inspecting:
		_draw_kit(p, l)
		_draw_details(p,l,w)
		return
	if rec:
		ink(c,"选择打法",30,137,20,GOLD,126)
		ink(c,"推荐「%s」  ·  %s" % [NAMES[p.favorite], p.rationale],149,136,15,DIM,l-182)
	else:
		ink(c,"主修  Ⅲ" if learn else "一阶专长",30,136,19,GOLD,114)
		ink(c,"选择永久研修的路线" if learn else "选择路线，点击已选节点可退点",144,135,15,DIM,l-325)
		ink(c,"已研修  %d / 5" % st.learned.size() if learn else "剩余点数  %d / %d" % [p.budget - Build.spent(p.draft),p.budget],l-168,135,16,MINT,149,HORIZONTAL_ALIGNMENT_RIGHT)
		ink(c,"辅修  Ⅱ" if learn else "二阶专长",30,362,19,GOLD,114)
		ink(c,"选择不同路线，激活组合加成" if learn else "保留一阶效果，可与其他系混搭",144,361,15,DIM,l-176)
		if not learn:
			for i in 5:
				var x: float = p.skills[i*2].get_rect().get_center().x
				var shade: Color = p.TINT[i] if p.draft.points[i]>=2 else Color("#53647a")
				c.draw_line(Vector2(x,321),Vector2(x,341),shade,2)
				diamond(c,Vector2(x,335),4,shade)
	if rec:
		var left := 323 if p.basic.visible else 159
		ink(c,"采用后可调整，点击「应用方案」生效",left,628,16,DIM,l-left-20)
	elif learn:
		var msg: String = "主修永久解锁，辅修免费。装配后点「应用方案」生效" if p.notice.is_empty() else p.notice
		if p.primary in st.learned and p.notice.is_empty():
			msg = "免费装配后，回加点页点「应用方案」"
		if p.quoted:
			msg = "永久解锁%sⅢ后，仍需装配并点击「应用方案」" % Build.SCHOOLS[p.primary]
		ink(c,msg,166,631,17,GOLD if p.quoted else TEXT,l-182)
	else:
		ink(c,"射法",269,629,15,DIM,44)
	_draw_details(p,l,w)

static func effects(plan: Dictionary) -> Array:
	var items := []
	var sub := Build.support(plan)
	for i in 5:
		var v: int = plan.points[i]
		if v == 0:
			continue
		var value: String
		match i:
			0: value = "首轮 7" if v == 1 else "首轮 7   16 秒补 %d" % (4 if v == 3 else 2)
			1: value = "初始建材  +%d" % (5*v)
			2: value = "初始储备  +%d" % (6*v)
			3: value = "攻门集火  %d 秒" % (10+v)
			4: value = "驰援消耗  %d 储备" % (8-2*v)
		items.append([i,Build.SCHOOLS[i]+["","Ⅰ","Ⅱ","Ⅲ"][v],value])
	if sub >= 0:
		items.append([5,"组合",Build.SUPPORT[sub]])
	return items


const METRICS := ["首轮火力", "16 秒补给", "初始建材", "初始储备", "攻门秒数", "首援费用"]
const LOADOUT := [
	[["破阵鼓","开局火力 +1"], ["蓄势发育","第 60 秒储备 +4"], ["固垒札","主炮首次受伤时建材 +4"], ["破门急袭","首次持门时火力 +2"]],
	[["破阵鼓","开局火力 +1"], ["蓄势发育","第 60 秒储备 +4"], ["蓄势囊","第 120 秒储备 +6"], ["固守互援","主炮首次受伤时建材 +5"]],
	[["固垒册","首次持门时建材 +4"], ["首轮压火","开局火力 +2"], ["固垒札","主炮首次受伤时建材 +4"], ["蓄势筑城","第 60 秒储备 +6"]]
]
const COSTS := ["首次持门后 30 秒内，建材生产收入最多扣 2", "本局首次驰援多花 2 储备，之后恢复原价", "开局扣除 1 火力，不返还。合计首轮火力 +1"]


static func values(plan: Dictionary) -> Array:
	var config := {"training":plan}
	return [6 + Build.opening_bonus(plan), Build.resupply(config), Build.materials(config), Build.reserve(config),
		10 + plan.points[Build.SKIRMISH] + Build.bonus(config, Build.SKIRMISH),
		8 - Build.aid_discount(config) + (2 if Build.active(plan) == Build.FORTRESS else 0)]


static func _draw_kit(p, l: float) -> void:
	var c: Control = p.board
	var id := Build.evolution_for(p.draft)
	ink(c,"流派进化   /   " + Build.EVOLUTIONS[id],32,151,23,GOLD,l-65,HORIZONTAL_ALIGNMENT_LEFT,true)
	for i in 4:
		var y := 171+i*77
		var shade: Color = [MINT,TEXT,Color("#ceadff"),GOLD][i]
		c.draw_rect(Rect2(27,y,l-45,70),Color("#0a162ad4"))
		c.draw_rect(Rect2(27,y,3,70),shade)
		emblem(c,[0,2,1,id][i],67,y+35,54)
		ink(c,["遗物","指挥官被动","稀有锦囊","进化"][i],106,y+42,16,shade,102)
		ink(c,LOADOUT[id][i][0],215,y+42,20,GOLD,114,HORIZONTAL_ALIGNMENT_LEFT,true)
		ink(c,LOADOUT[id][i][1],343,y+42,17,TEXT,l-375)
	ink(c,"代价",35,518,17,Color("#ffa477"),65)
	ink(c,COSTS[id],113,518,17,TEXT,l-141)
	ink(c,"每项每局触发一次，资源到达上限时溢出作废。原有锦囊仍然生效。",35,550,15,DIM,l-58)
	ink(c,"免费切换，应用并开战后记住选择",155,628,16,DIM,l-181)


static func _compare(c: Control, x: float, span: float, before: Dictionary, after: Dictionary, caption: String) -> void:
	var a := values(before)
	var b := values(after)
	var left := x+span-119
	var right := x+span-43
	ink(c,"属性对照",x+17,308,15,GOLD,97)
	center(c,caption,left,308,14,DIM,68)
	center(c,"预览",right,308,14,MINT,62)
	for i in METRICS.size():
		var y := 333+i*25
		var signed_change: int = (b[i]-a[i]) * (-1 if i==5 else 1)
		var tint := DIM if not signed_change else (MINT if signed_change>0 else Color("#ffa477"))
		if signed_change:
			c.draw_rect(Rect2(x+9,y-19,span-18,24), Color(tint,0.085))
		ink(c,METRICS[i],x+17,y,15,TEXT,98)
		center(c,str(a[i]),left,y,16,DIM,52)
		center(c,"→" if signed_change else "·",left+38,y,16,tint,24)
		center(c,str(b[i]),right,y,17,tint,52)


static func _draw_details(p, l: float, w: float) -> void:
	var c: Control = p.board
	var x := l+6
	var span := w-24-x
	var mid := x+span/2
	var rec: bool = p.recommending
	var learn: bool = p.studying
	var plan: Dictionary = advice(p.pick,p.stats) if rec else (p._plan() if learn else p.draft)
	if p.inspecting:
		plan = p.toggle_plan()
	elif rec or learn:
		plan = p.keep_evolution(plan)
	var combo := Build.combo(plan)
	var name: String = NAMES[p.pick] if rec else (combo.get_slice(" · ",0) if not combo.is_empty() else "本局方案")
	var main: int = plan.points.find(3)
	var secondary := Build.support(plan)
	c.draw_rect(Rect2(x,115,span,445), Color("#0a1422"))
	c.draw_texture_rect_region(DAWN,Rect2(x+2,117,span-4,168),Rect2(206,24,564,322))
	c.draw_rect(Rect2(x+2,214,span-4,71),Color("#06101ddc"))
	if p.confirm.visible:
		c.draw_rect(Rect2(x+2,117,span-4,40),Color("#081625ed"))
		center(c,p.deployment_label(),mid,144,19,GOLD if p.has_changes() else MINT,span-18)
	frame(c,Rect2(x,115,span,445),BRASS,1.5)
	center(c,name,mid,245,26,GOLD,span-20,true)
	var sub := "暂未加点" if not Build.spent(plan) else Build.title(plan)
	if main >= 0 and secondary >= 0:
		sub = "%sⅢ   ×   %sⅡ" % [Build.SCHOOLS[main],Build.SCHOOLS[secondary]]
	center(c,sub,mid,271,16,TEXT,span-22)
	var comparing: bool = learn or p.inspecting or (rec and p.budget == 5) or plan.has("evolved")
	var rows := [] if comparing else effects(plan)
	if comparing:
		var baseline: Dictionary = p.draft
		var caption := "当前"
		if not p.inspecting and plan.has("evolved") and baseline == plan:
			baseline = p.toggle_plan()
			caption = "未进化"
		elif not p.inspecting and main >= 0 and (Build.spent(baseline) == 0 or baseline == plan):
			baseline = advice(main, {"budget":5, "learned":[]})
			caption = "二阶推荐"
		_compare(c,x,span,baseline,plan,caption)
	elif rows.is_empty():
		emblem(c,5,mid,353,102,Color(1,1,1,0.78))
		center(c,"选择左侧专长查看效果",mid,432,16,DIM,span-32)
	var dy := 34 if rows.size() > 4 else 42
	for j in rows.size():
		var row: Array = rows[j]
		var y := 312 + dy*j
		var tint: Color = p.TINT[row[0]] if row[0] < 5 else GOLD
		diamond(c,Vector2(x+20,y-6),4,tint)
		ink(c,row[1],x+33,y,16,tint,65)
		ink(c,row[2],x+93,y,16,GOLD if row[0]==5 else TEXT,span-112,HORIZONTAL_ALIGNMENT_RIGHT)
		if j+1<rows.size():
			c.draw_line(Vector2(x+18,y+12),Vector2(x+span-18,y+12),Color("#324052"))
	rule(c,x+20,x+span-20,472,BRASS)
	var top := ""
	var bottom := ""
	if p.inspecting:
		top = "卸下整套进化" if p.draft.has("evolved") else "装配整套进化"
		bottom = "返回可保留当前配置"
	elif rec:
		if p.budget < 5:
			var future_stats: Dictionary = p.stats.duplicate()
			future_stats.budget += 1
			var future := advice(p.pick, future_stats)
			for i in 5:
				if future.points[i] > plan.points[i]:
					center(c, "下一点  ·  " + Build.SCHOOLS[i] + ["", "Ⅰ", "Ⅱ", "Ⅲ"][future.points[i]], mid, 451, 15, GOLD, span-20)
		top = TIPS[p.pick]
		bottom = "%d 点可用   ·   %s" % [p.budget, Build.STYLES[plan.style]]
		if p.pick not in p.stats.learned and p.budget == 5:
			var n: int = p.stats.learned.size()
			bottom = "可研修三阶  ·  %d 军资" % Build.PRICES[n] if p.stats.level >= Build.REQUIRED[n] and p.stats.funds >= Build.PRICES[n] else "当前采用免费二阶方案"
	elif learn:
		var n: int = p.stats.learned.size()
		if main in p.stats.learned:
			top = "已永久解锁  ·  装配免费"
			bottom = "装配将替换当前的 5 点草案"
		else:
			var price: int = Build.PRICES[n]
			top = "%sⅢ    Lv.%d   ·   %d 军资" % [Build.SCHOOLS[main], Build.REQUIRED[n], price]
			bottom = "本次只解锁主修，辅修免费"
	elif p.kit.visible:
		center(c,("已进化  ·  " if plan.has("evolved") else "可选进化  ·  ") + Build.EVOLUTIONS[main],mid,497,16,GOLD,span-22)
		return
	else:
		top = "完赛 +20 功勋  ·  +5 军资"
		bottom = "首次占门或驰援解锁第 2 点" if p.budget==1 else "胜利、持门各另得 10 功勋和 2 军资"
		if p.has_changes():
			top = "点下方「应用方案」返回部署"
			bottom = "放弃草案将保留原部署和已解锁主修"
	var bottom_color := DIM
	if comparing:
		var numbers := values(plan)
		var need: int = numbers[5]-numbers[3]
		if need > 0:
			bottom = ("战斗中首次驰援还缺 %d 储备" if learn else "首援还缺 %d 储备") % need
			if rec:
				bottom += "   ·   " + Build.STYLES[plan.style]
			bottom_color = DIM if learn and main in p.stats.learned else Color("#ffa477")
	if learn and p.quoted:
		var price: int = Build.PRICES[p.stats.learned.size()]
		var values_now := [p.stats.funds, price, p.stats.funds - price]
		var labels := ["现有", "扣除", "剩余"]
		var tones := [DIM, Color("#ffaf80"), MINT]
		var step := (span - 24) / 3.0
		center(c, "仅解锁" + Build.SCHOOLS[main] + "Ⅲ  ·  不会自动装配", mid, 502, 17, TEXT, span-24)
		for i in 3:
			var at := x + 12 + step * i
			c.draw_rect(Rect2(at, 511, step-4, 39), Color(tones[i], 0.12))
			center(c, "%s %d" % [labels[i], values_now[i]], at+step*0.5-2, 537, 17, tones[i], step-7)
		return
	center(c,top,mid,505,16,MINT,span-24)
	center(c,bottom,mid,536,15,bottom_color,span-24)


static func skill(p, btn: Button, i: int, j: int) -> void:
	var size := btn.size
	var x := size.x * 0.5
	var learn: bool = p.studying
	var active: bool = i == (p.primary if j == 0 else p.partner) if learn else p.draft.points[i] > j
	var hot := not btn.disabled and (btn.is_hovered() or btn.has_focus())
	var locked := btn.disabled and not active
	var tint: Color = p.TINT[i]
	var rect := Rect2(Vector2.ZERO,size)
	var level: int = 2-j if learn else (2 if j == 1 and p.draft.points[i] == 3 else j)
	var shade := 1.16 if active else (1.0 if hot else (0.35 if locked else 0.72))
	btn.draw_texture_rect_region(ART,rect,Rect2(320*i,320,320,480),Color(shade,shade,shade))
	if active or hot:
		frame(btn,rect.grow(-1),GOLD if active else tint,2.4 if active else 1.5)
		if active:
			frame(btn,rect.grow(-5),Color(tint,0.52))
			diamond(btn,Vector2(x,4),6,GOLD)
			btn.draw_circle(Vector2(size.x-18,19),11,Color("#112435"))
			btn.draw_circle(Vector2(size.x-18,19),10,GOLD)
			btn.draw_polyline(PackedVector2Array([Vector2(size.x-23,19),Vector2(size.x-19,23),Vector2(size.x-13,15)]),INK,2.6,true)
	var d := minf(size.x - 12,100) + (6 if hot else 0) + (4 if active else 0)
	if p._lane == i:
		d += sin(p._progress*PI)*9
	emblem(btn,i,x,58,d,Color(0.42,0.49,0.56) if locked else Color.WHITE)
	var label: String = Build.SCHOOLS[i] + ["Ⅰ","Ⅱ","Ⅲ"][level]
	var detail: String = COMPACT[i][3 if learn and j==1 else level]
	if learn and j == 1 and locked:
		detail = "不可同系"
	elif learn and j == 0 and i in p.stats.learned:
		diamond(btn,Vector2(19,20),7,MINT)
	center(btn,label,x,117,20,GOLD if active else (DIM if locked else TEXT),size.x-10,true)
	center(btn,detail,x,154,15,DIM if locked else tint,size.x-12)


static func route(p, btn: Button, i: int) -> void:
	var active: bool = p.pick == i
	var plan := advice(i,p.stats)
	var w := btn.size.x
	var rect := Rect2(Vector2.ZERO,btn.size)
	var tint: Color = p.TINT[i]
	btn.draw_rect(rect,Color("#102338"))
	btn.draw_rect(rect,Color(tint,0.14 if active else (0.08 if btn.is_hovered() else 0.015)))
	frame(btn,rect.grow(-1),GOLD if active else (tint if btn.has_focus() or btn.is_hovered() else Color("#485063")),2 if active else 1)
	emblem(btn,i,43,38,72)
	ink(btn,NAMES[i],89,34,20,GOLD if active else TEXT,127,HORIZONTAL_ALIGNMENT_LEFT,true)
	ink(btn,Build.title(plan),89,60,15,tint,221)
	ink(btn,TIPS[i],238,34,15,TEXT,w-268)
	if i == p.favorite:
		diamond(btn,Vector2(w-17,20),6,GOLD)
	ink(btn,Build.STYLES[plan.style] + ("   ·   已研修" if i in p.stats.learned else "   ·   免费配点"),233,60,14,DIM,w-265,HORIZONTAL_ALIGNMENT_RIGHT)
