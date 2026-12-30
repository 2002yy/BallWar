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
const TIPS := ["利用首轮火力优势，先压制对手炮塔", "筑起防线，留足驰援的余地", "先积累储备，为中盘扩张留余地", "延长门楼集火，优先夺回敌方占格", "降低驰援消耗，把储备留给下一次支援"]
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
		ink(c,"采用后仍可手动调整，点击「应用方案」生效",159,628,16,DIM,l-180)
	elif learn:
		var msg: String = "每系永久解锁一次，换组合免费" if p.notice.is_empty() else p.notice
		if p.quoted:
			msg = "确认研修%sⅢ？扣除后剩余 %d 军资" % [Build.SCHOOLS[p.primary],st.funds-Build.PRICES[st.learned.size()]]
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


static func _draw_details(p, l: float, w: float) -> void:
	var c: Control = p.board
	var x := l+6
	var span := w-24-x
	var mid := x+span/2
	var rec: bool = p.recommending
	var learn: bool = p.studying
	var plan: Dictionary = advice(p.pick,p.stats) if rec else (p._plan() if learn else p.draft)
	var combo := Build.combo(plan)
	var name: String = NAMES[p.pick] if rec else (combo.get_slice(" · ",0) if not combo.is_empty() else "本局方案")
	var main: int = plan.points.find(3)
	var secondary := Build.support(plan)
	c.draw_rect(Rect2(x,115,span,445), Color("#0a1422"))
	c.draw_texture_rect_region(DAWN,Rect2(x+2,117,span-4,168),Rect2(206,24,564,322))
	c.draw_rect(Rect2(x+2,214,span-4,71),Color("#06101ddc"))
	frame(c,Rect2(x,115,span,445),BRASS,1.5)
	center(c,name,mid,245,26,GOLD,span-20,true)
	var sub := "暂未加点" if not Build.spent(plan) else Build.title(plan)
	if main >= 0 and secondary >= 0:
		sub = "%sⅢ   ×   %sⅡ" % [Build.SCHOOLS[main],Build.SCHOOLS[secondary]]
	center(c,sub,mid,271,16,TEXT,span-22)
	var rows := effects(plan)
	if rows.is_empty():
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
	if rec:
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
			top = "已永久研修"
			bottom = "装配将替换当前的 5 点草案"
		else:
			top = "第 %d 系    Lv.%d    ·    %d 军资" % [n+1, Build.REQUIRED[n], Build.PRICES[n]]
			bottom = "本次消耗只解锁主修，辅修免费"
	else:
		top = "完赛 +20 功勋  ·  +5 军资"
		bottom = "首次占门或驰援解锁第 2 点" if p.budget==1 else "胜利、持门各另得 10 功勋和 2 军资"
	center(c,top,mid,505,16,MINT,span-24)
	center(c,bottom,mid,536,15,DIM,span-24)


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
