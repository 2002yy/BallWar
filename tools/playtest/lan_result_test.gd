extends "lan_treaty_test.gd"
const Results = preload("lan_result.gd")


class ResultClient extends Control:
	const PANEL := Vector2(704,18)
	const GATES := ["甲门","乙门","丙门"]
	var data := {}
	var status_file := "connection"
	var letter := {"disabled":false}
	var clock := {"text":"04:35"}
	var action := ""

	func _button(box: Rect2, text: String, callback: Callable, _primary := false) -> Button:
		var button := Button.new()
		button.position = box.position
		button.size = box.size
		button.text = text
		button.pressed.connect(callback)
		add_child(button)
		return button

	func _name(owner: int) -> String:
		return "中立" if owner<0 else data.public.seats[owner].name

	func _open_intel():
		action = "intel"

	func _toggle_mail():
		action = "history"

	func quit():
		action = "exit"


func _check_panel(data: Dictionary, won: bool, empty: bool) -> void:
	var client := ResultClient.new()
	root.add_child(client)
	client.data = data.duplicate(true)
	client.data.public.gates = [-1,2,3]
	client.data.mail = {"ledger":{"honored":0},"broken":0,"salvos":[] if empty else [{}]}
	client.letter.disabled = empty
	var panel := Results.new()
	client.add_child(panel)
	panel.setup(client)
	client.data.public.timeline = [[0,"开局"],[400,"甲门易手"]]
	panel.fill(client)
	panel.review.pressed.emit()
	_check(panel.history.visible and not panel.tableau.visible,"timeline opened")
	panel.review.pressed.emit()
	_check(not panel.history.visible and panel.tableau.visible,"timeline returned")
	var labels := panel.find_children("*","Label",true,false).map(func(node): return node.text)
	_check(("胜利" if won else "落败") in labels,"outcome on panel")
	_check(labels.count("胜方")==data.public.winners.size() and labels.count("我方")==1,"winning standards")
	_check(labels.count("出局")==data.public.seats.filter(func(row): return not row.alive).size(),"survival")
	_check("中立" in labels and "用时  04:35" in labels,"neutral gate and time")
	_check(panel.reports.disabled==empty,"report availability")
	if not empty:
		panel.reports.pressed.emit()
		_check(client.action=="history","reports")
	panel.archive.pressed.emit()
	_check(client.action=="intel","archive")
	panel.leave.pressed.emit()
	_check(client.action=="exit","exit")
	client.free()


func _verdict(fallen: bool, live: Array, expected: Array) -> void:
	var verdict: Dictionary = court.decide(fallen,live)
	_check(verdict.ended and verdict.winners==expected,"actual referee winners")
	var board := {"seats":[],"tick":16530,"result":verdict.sub_text,
		"winners":verdict.winners,"draw":verdict.draw,"finished":true}
	for f in 7:
		board.seats.append({"name":GameConfig.faction_name(f),"role":court.roles[f],"alive":f in live})
	for f in [0,2]:
		var data := {"seat":f,"role":court.roles[f],"public":board,"mail":{"ledger":"private"}}
		var receipt := Results.summary(JSON.parse_string(JSON.stringify(data)))
		_check(receipt.outcome==("胜利" if f in expected else "落败"),"team verdict over survival")
		_check(receipt.name==GameConfig.faction_name(f) and receipt.role==court.roles[f],"own identity")
		_check(receipt.tick==16530 and receipt.result==verdict.sub_text,"same time and verdict")
		_check(not receipt.has("mail") and not receipt.has("ledger"),"no dossier in lobby")
		_check_panel(data,f in expected,f==0)


func _run() -> void:
	if not await _setup_table():
		return
	court.roles = ["君主","禁卫","叛军","叛军","叛军","野心家","禁卫"]
	court.owners = [0,5,6]
	_verdict(true,[1,3,5,6],[2,3,4])
	_verdict(false,[0,1,5],[0,1,6])
	court.owners = [5,5,2]
	_verdict(true,[1,2,3,5],[5])
	_verdict(true,[1,2,3],[2,3,4])
	print("RESULT checks ",checks," failures ",failures)
	if failures==0:
		root.close_requested.emit()
	else:
		quit(1)
