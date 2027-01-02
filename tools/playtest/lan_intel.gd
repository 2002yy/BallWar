extends Control
## Read-only. The public tab uses the same focus interval and declarations as the field.
const PAGE := 5
const GATES := ["甲门","乙门","丙门"]
const MINT := Color("#90ecdb")
const SOFT := Color("#bdccda")
const GOLD := Color("#ffdc95")
var tabs := []
var heading: Label
var note: Label
var lines := []
var status: Label
var older: Button
var newer: Button
var inbox: Button
var back: Button
var archive := true
var cursor := -1
var frame := {}
var letter: Button


func _attach(node: Control) -> Control:
	node.reparent(self,false)
	return node


func setup(client) -> void:
	hide()
	letter = client.letter
	for i in 2:
		var x := 728+180*i
		tabs.append(_attach(client._button(Rect2(x,164,170,46),["外交记录","公开战况"][i],_tab.bind(i))))
	heading = _attach(client._label(Vector2(728,222),350,19,GOLD))
	note = _attach(client._label(Vector2(728,257),350,16,SOFT))
	for i in PAGE:
		lines.append(_attach(client._label(Vector2(728,302+i*43),350,16,Color.WHITE)))
	status = _attach(client._label(Vector2(728,523),350,16,MINT))
	older = _attach(client._button(Rect2(728,561,170,46),"较早记录",_page.bind(1)))
	newer = _attach(client._button(Rect2(908,561,170,46),"较新记录",_page.bind(-1)))
	back = _attach(client._button(Rect2(728,619,170,49),"返回战场",client._show_mail.bind(false)))
	inbox = _attach(client._button(Rect2(908,619,170,49),"查看密约",client._toggle_mail))


func open(data: Dictionary) -> void:
	frame = data
	show()
	_tab(0)


func _tab(i: int) -> void:
	archive = i==0
	cursor = -1
	for j in 2:
		tabs[j].theme_type_variation = &"PrimaryButton" if i==j else &"SecondaryButton"
	refresh(frame)


func _page(delta: int) -> void:
	if not archive:
		cursor += delta*PAGE
		refresh(frame)
		return
	var total := int(frame.mail.ledger.count)
	var next := (total if cursor<0 else cursor)-delta*PAGE
	cursor = -1 if next>=total else next
	refresh(frame)


static func _focus(board: Dictionary, id: int) -> int:
	var row: Dictionary = board.seats[id]
	var target := int(row.last)
	if not row.alive or row.remaining<=360 or target not in range(10):
		return -1
	if target<7 and not board.seats[target].alive:
		return -1
	return target


static func public_lines(board: Dictionary) -> Array:
	var result := []
	var groups := {}
	for id in 7:
		var target := _focus(board,id)
		if target<0:
			continue
		if target<7 and id<target and _focus(board,target)==id:
			result.append("%s、%s正在相互集火"%[board.seats[id].name,board.seats[target].name])
		if not groups.has(target):
			groups[target] = []
		groups[target].append(board.seats[id].name)
	for target in groups:
		var names: Array = groups[target]
		var dest: String = board.seats[target].name if target<7 else GATES[target-7]
		if names.size()>1:
			var who := "、".join(names) if names.size()<=3 else "%s等%d方"%[names[0],names.size()]
			result.append(who+"同时集火"+dest)
	for row in board.seats:
		if row.alive and row.call!="":
			result.append("%s宣言 · %s"%[row.name,row.call])
	if result.is_empty():
		result.append("暂未观察到互攻、同向集火或宣言")
	return result


func refresh(data: Dictionary) -> void:
	frame = data
	var board: Dictionary = data.public
	var mail: Dictionary = data.mail
	var ledger: Dictionary = mail.ledger
	var total := int(ledger.count)
	var rows: Array = []
	if archive:
		var start := 0 if cursor<0 else clampi(total-cursor,0,maxi(0,ledger.events.size()-1))
		if cursor>=0:
			cursor = total-start
		heading.text = "本局履约 %d 次   /   背约 %d 次"%[ledger.honored,mail.broken]
		note.text = "电脑可接受平摊或全额出资。"
		if mail.broken>=2:
			note.text = "多次背约，电脑不再接受新约。"
		elif mail.broken==1:
			note.text = "失信后，电脑会要求你全付或拒绝。"
		for i in range(start,mini(start+PAGE,ledger.events.size())):
			var event: Array = ledger.events[i]
			var seconds := int(event[0])/60
			rows.append("%02d:%02d   %s"%[seconds/60,seconds%60,event[1]])
		if rows.is_empty():
			rows.append("暂无往来，点「密约」发起提案。")
		var left := ceili((mail.cool_until-board.tick)/60.0)
		status.text = "仅自己可见 · 本局最近 %d 条"%ledger.events.size()
		if left>0 and not board.finished:
			status.text = "背约冷却还剩 %d 秒"%left
		var past := PackedStringArray()
		for id in ledger.wronged:
			if _focus(board,int(id))==int(data.seat):
				past.append(board.seats[int(id)].name)
		if not past.is_empty():
			status.text = "曾背弃的%s正集火我方"%("、".join(past))
		older.disabled = start+PAGE>=ledger.events.size()
		newer.disabled = start==0
	else:
		heading.text = "终局时的公开动向" if board.finished else "当前集火与宣言"
		note.text = "同向集火可能只是巧合，不能确认结盟。"
		var facts := public_lines(board)
		var offset := clampi(cursor,0,((facts.size()-1)/PAGE)*PAGE)
		cursor = offset
		rows = facts.slice(offset,offset+PAGE)
		older.disabled = offset+PAGE>=facts.size()
		newer.disabled = offset==0
		status.text = "公开观察  ·  %d / %d 页"%[1+offset/PAGE,ceili(facts.size()/float(PAGE))]
	older.text = "较早记录" if archive else "下一页"
	newer.text = "较新记录" if archive else "上一页"
	for i in PAGE:
		lines[i].text = rows[i] if i<rows.size() else ""
	inbox.text = letter.text
	back.text = "返回结算" if board.finished else "返回战场"
	inbox.disabled = letter.disabled
	inbox.theme_type_variation = letter.theme_type_variation
