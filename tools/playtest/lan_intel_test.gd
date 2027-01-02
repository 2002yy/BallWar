extends SceneTree
const Intel = preload("lan_intel.gd")
const Mail = preload("lan_mail.gd")
var letter := Button.new()
var checks := 0
var failures := 0


func _button(_rect, _text, callback):
	var button := Button.new()
	root.add_child(button)
	button.pressed.connect(callback)
	return button


func _label(_pos, _width, _size, _tint):
	var label := Label.new()
	root.add_child(label)
	return label


func _toggle_mail():
	pass


func _show_mail(_value):
	pass


func _check(ok: bool, label: String):
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize():
	call_deferred("_run")


func _run():
	var board := {"seats":[],"finished":false,"tick":60}
	for i in 7:
		board.seats.append({"name":GameConfig.faction_name(i),"alive":true,"call":"","last":-1,"remaining":960})
	var seats: Array = board.seats
	seats[0].last = 2
	seats[2].last = 0
	seats[1].last = 2
	seats[3].last = 7
	seats[4].last = 7
	var facts := Intel.public_lines(board)
	_check(facts.size()==3 and facts[0].contains("相互") and facts[2].contains("甲门"),"mutual and shared fire")
	seats[0].role = "secret"
	board.ledger = {"count":12}
	_check(facts==Intel.public_lines(board),"no hidden input")
	seats[0].alive = false
	seats[3].remaining = 360
	_check(Intel.public_lines(board)[0].contains("暂未"),"expired and eliminated")
	seats[0].alive = true
	var ledger := {"events":[],"count":0,"honored":1,"wronged":[2]}
	var data := {"seat":0,"public":board,"mail":{"ledger":ledger,"broken":1,"cool_until":180}}
	var salvo := {"members":[0,2],"traitor":-1,"target":3,"sample":-1,"shots":[]}
	_check(Mail.summary(data,salvo).contains("等待首弹"),"hold verdict")
	salvo.sample = 600
	_check(Mail.summary(data,salvo).contains("本轮未开火"),"no shot")
	salvo.shots = [{"side":0,"subject":3,"late":true,"delay":402,"kind":"wall","loss":2,"destroyed":false},
		{"side":2,"subject":4,"late":true,"delay":450,"kind":"turret","loss":3,"destroyed":false}]
	var result := Mail.summary(data,salvo)
	_check(result.contains("迟发 6.7秒") and result.contains("墙损2") and result.contains("拦截 · 扣血3"),"late impacts")
	root.add_child(letter)
	letter.text = "换约待答  ·  剩 5 秒"
	var panel := Intel.new()
	root.add_child(panel)
	panel.setup(self)
	panel.open(data)
	_check(panel.inbox.text==letter.text and panel.lines[0].text.contains("暂无"),"live invitation")
	_check(panel.status.text.contains("正集火我方") and panel.note.text.contains("全付"),"observable reprisal")
	seats[2].remaining = 0
	data.mail.broken = 2
	for i in 12:
		ledger.events.push_front([i*60,str(i)])
		ledger.count += 1
	panel.refresh(data)
	_check(panel.status.text.contains("2 秒") and panel.note.text.contains("不再接受"),"cooldown and distrust")
	panel.older.pressed.emit()
	_check(panel.lines[0].text.begins_with("00:06"),"older")
	ledger.events.push_front([720,"12"])
	ledger.count += 1
	panel.refresh(data)
	_check(panel.lines[0].text.begins_with("00:06"),"anchor")
	panel.older.pressed.emit()
	_check(panel.older.disabled and panel.lines[2].text=="","oldest")
	for row in seats:
		row.call = "护驾"
	panel.tabs[1].pressed.emit()
	panel.older.pressed.emit()
	_check(panel.older.disabled and panel.status.text.contains("2 / 2") and panel.lines[0].text.contains("宣言"),"public paging")
	for row in seats:
		row.call = ""
	panel.refresh(data)
	_check(panel.newer.disabled and panel.status.text.contains("1 / 1"),"public page shrink")
	panel.tabs[0].pressed.emit()
	_check(panel.newer.disabled and panel.lines[0].text.begins_with("00:12"),"newest")
	print("INTEL checks ",checks," failures ",failures)
	quit(1 if failures else 0)
