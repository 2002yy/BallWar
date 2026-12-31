extends Control

const Presets = preload("res://scripts/CourtPresets.gd")
const A = Presets.Academy
const B = Presets.Build
var host
var slots: Array[Button] = []
var selected := 0
var armed := false
var title := LineEdit.new()
var code := LineEdit.new()
var note := ""
var apply := Button.new()
var save := Button.new()
var copy := Button.new()
var close := Button.new()
var proposed := {}
var reduced := {}
var offered := -1


func setup(parent) -> void:
	host = parent
	hidden.connect(func():
		for control in host.board.get_children():
			if control is Button:
				control.focus_mode = control.get_meta("library_focus",control.focus_mode))
	hide()
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	for i in Presets.COUNT:
		var btn := Button.new()
		slots.append(btn)
		_action(btn,"",_select.bind(i),false)
		btn.position = Vector2(32,114+i*73)
		btn.size = Vector2(285,60)
	for field in [title,code]:
		add_child(field)
		field.add_theme_font_override("font",A.BODY)
		field.add_theme_font_size_override("font_size",19)
		field.add_theme_color_override("font_color",A.TEXT)
		field.clear_button_enabled = true
	title.max_length = 10
	title.placeholder_text = "预设名（本机）"
	code.placeholder_text = "输入 BW1 分享码"
	code.text_changed.connect(func(_s): _preview())
	_action(save,"存入当前配点",_save,false)
	_action(copy,"复制分享码",_copy,false)
	_action(close,"返回加点",hide,false)
	_action(apply,"载入草案",_apply,true)
	resized.connect(_layout)
	_layout()


func _action(btn: Button, caption: String, cb: Callable, major: bool) -> void:
	add_child(btn)
	A.dress(btn,major)
	btn.text = caption
	btn.pressed.connect(cb)


func _layout() -> void:
	var w := size.x
	title.position = Vector2(350,115)
	title.size = Vector2(w-572,50)
	save.position = Vector2(w-209,115)
	save.size = Vector2(171,50)
	code.position = Vector2(350,181)
	code.size = title.size
	copy.position = Vector2(w-209,181)
	copy.size = save.size
	close.position = Vector2(32,593)
	close.size = Vector2(144,52)
	apply.position = Vector2(w-253,593)
	apply.size = Vector2(215,52)
	queue_redraw()


func open() -> void:
	for control in host.board.get_children():
		if control is Button:
			control.set_meta("library_focus",control.focus_mode)
			control.focus_mode = FOCUS_NONE
	show()
	_select(selected)


func _select(index: int) -> void:
	selected = index
	for i in slots.size():
		var row := Presets.read_slot(i)
		slots[i].text = "%02d    %s" % [i+1,row.get("title","空位")]
		A.dress(slots[i],i == selected)
	var entry := Presets.read_slot(index)
	title.text = entry.get("title","")
	code.text = entry.get("code",Presets.encode(host.draft,host.card))
	_preview()


func _save() -> void:
	if not armed and not Presets.read_slot(selected).is_empty():
		armed = true
		save.text = "确认覆盖 %02d" % (selected+1)
		return
	var label := title.text.strip_edges()
	if label.is_empty():
		label = B.title(host.draft)
	if Presets.store(selected,label,Presets.encode(host.draft,host.card)):
		_select(selected)
		note = "已保存当前配点和普通锦囊偏好"
	else:
		note = "保存失败，请检查存储空间"
	queue_redraw()


func _preview() -> void:
	armed = false
	save.text = "存入当前配点"
	proposed = Presets.decode(code.text.strip_edges().to_upper())
	reduced = Presets.preview(proposed.get("plan",{}),host.stats)
	apply.disabled = reduced.is_empty()
	copy.disabled = proposed.is_empty()
	offered = -1
	note = "分享码无效或版本不兼容"
	if not proposed.is_empty():
		var id: int = proposed.card
		if host.seed_value >= 0 and id in Presets.Cards.deal(host.seed_value):
			offered = id
		note = "载入后返回加点页，点「应用方案」才会生效"
		if reduced.is_empty():
			note = "自定义配点超出点数或未研修，请返回手动调整"
		elif reduced != proposed.plan:
			note = "已按本档降阶，保留射法" + ("，进化失效" if proposed.plan.has("evolved") else "")
	queue_redraw()


func _copy() -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(code.text.strip_edges().to_upper())
		note = "分享码已复制"
	else:
		code.grab_focus()
		code.select_all()
		note = "请手动复制选中的分享码"
	queue_redraw()


func _apply() -> void:
	_preview()
	if reduced.is_empty():
		return
	host.card = offered
	host.card_changed = true
	host.edit(reduced,host.budget,host.merit,host.stats,host.seat)
	hide()


func _draw() -> void:
	var w := size.x
	draw_texture_rect_region(A.DAWN,Rect2(0,0,w,668),Rect2(20,390,748,360))
	draw_rect(Rect2(0,0,w,668),Color("#061120ef"))
	A.frame(self,Rect2(4,4,w-8,660),A.BRASS)
	A.emblem(self,5,65,51,82)
	A.ink(self,"流派典藏",114,62,31,A.GOLD,240,HORIZONTAL_ALIGNMENT_LEFT,true)
	A.ink(self,"当前草案    "+B.title(host.draft)+"  ·  "+B.STYLES[host.draft.style],350,61,19,A.TEXT,w-390)
	A.rule(self,26,w-26,93,A.BRASS)
	A.rule(self,26,w-26,570,A.BRASS)
	A.ink(self,note,204,627,17,A.MINT,w-478)
	if proposed.is_empty():
		return
	var plan: Dictionary = proposed.plan
	var card := "无"
	if proposed.card >= 0:
		card = str(Presets.Cards.CARDS[proposed.card][0]) + (" · 本局可用" if offered >= 0 else " · 未发到，留空")
	A.ink(self,"普通锦囊    "+card,350,265,17,A.DIM,w-384)
	var col := (w-390)/6.0
	for j in 2:
		var p := plan if j == 0 else reduced
		var y := 316+j*144
		A.rule(self,350,w-38,y-32,A.BRASS)
		if p.is_empty():
			A.ink(self,"本档缺少点数或三阶研修   ·   需要 %d 点，现有 %d 点" % [B.spent(plan),host.budget],350,y,17,A.GOLD,w-380)
			continue
		var row: String = ("原版" if j==0 else "本档") + "    " + B.title(p)+"   /   "+B.STYLES[p.style]
		if p.has("evolved"):
			row += "   /   "+str(B.EVOLUTIONS[B.active(p)])
		A.ink(self,row,350,y,19,A.GOLD if j==0 else A.MINT,w-380)
		var values := A.values(p)
		for i in 6:
			A.center(self,A.METRICS[i],350+(i+0.5)*col,y+38,15,A.DIM,col)
			A.center(self,str(values[i]),350+(i+0.5)*col,y+76,25,A.TEXT,col)
