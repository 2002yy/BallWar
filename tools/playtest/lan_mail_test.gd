extends SceneTree
## Run with --main-pack BallWar.pck --headless --script .../lan_mail_test.gd.
const Mail = preload("lan_mail.gd")
var checks := 0
var failures := 0
var sent := []


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	for me in [0,2]:
		var drawer := Mail.new()
		root.add_child(drawer)
		drawer.show()
		sent.clear()
		drawer.request.connect(func(kind,id,rev): sent.append([kind,id,rev]))
		var seats := []
		for i in 7:
			seats.append({"name":"席%d"%i,"alive":true})
		# At tick 12270 both seats can share the same targets, only seat 0 can sponsor.
		var data: Dictionary = JSON.parse_string(JSON.stringify({
			"seat":me,"public":{"finished":false,"tick":12270,"seats":seats},"online":[0,2],
			"mail":{"phase":"idle","rev":9,"balance":8 if me==0 else 2,"payer":-1,"salvos":[],"until":0,
				"actions":{"offer":[1,5,6],"sponsor":[1,5,6]} if me==0 else {"offer":[1,5,6]}}}))
		var mail: Dictionary = data.mail
		for id in [3,4]:
			drawer.update(data,id)
			_check(drawer.main.disabled and drawer.other.disabled,"blocked prices")
			_check(drawer.terms.text.contains("暂不能合击") and drawer.note.text.contains("席1、席5、席6"),"public alternatives")
			drawer._pressed(drawer.main)
			drawer._pressed(drawer.other)
			_check(sent.is_empty(),"no blocked request")
		drawer.update(data,1)
		_check(not drawer.main.disabled and drawer.other.disabled==(me==2),"different prices after switching")
		_check(not drawer.terms.text.contains("暂不能合击") and not drawer.note.text.contains("席5"),"clear stale advice")
		for id in [-1,2-me,7]:
			drawer.update(data,id)
			_check(drawer.terms.text.contains("第三方") and drawer.main.disabled and drawer.other.disabled,"need third party")
		data.online = [me]
		drawer.update(data,1)
		_check(drawer.note.text.contains("离线") and drawer.main.disabled and drawer.other.disabled,"offline")
		data.online = [0,2]
		drawer.update(data,1)
		_check(not drawer.main.disabled and drawer.other.disabled==(me==2) and not drawer.note.text.contains("离线"),"reconnected")
		data.online = [me]
		mail.balance = 0
		mail.actions = {}
		drawer.update(data,4)
		_check(drawer.note.text.contains("离线"),"offline priority")
		data.online = [0,2]
		drawer.update(data,4)
		_check(drawer.note.text.contains("额度不足") and not drawer.terms.text.contains("暂不能合击"),"funds")
		mail.balance = 2
		mail.actions = {"offer":[]}
		drawer.update(data,4)
		_check(drawer.note.text.contains("暂无") and drawer.main.disabled and drawer.other.disabled,"no options")
		mail.actions = {"offer":[1.0]}
		drawer.update(data,4)
		_check(drawer.note.text.contains("席1") and not drawer.note.text.contains("席5"),"new choices, same rev")
		drawer.update(data,1)
		_check(not drawer.main.disabled and drawer.other.disabled and drawer.note.text.contains("平摊"),"share only")
		data.public.seats[2-me].alive = false
		drawer.update(data,1)
		_check(drawer.note.text.contains("出局") and drawer.main.disabled and drawer.other.disabled,"peer eliminated")
		data.public.seats[2-me].alive = true
		mail.balance = 4
		mail.actions = {"offer":[1.0,4.0],"sponsor":[1.0,4.0]}
		drawer.update(data,4)
		_check(not drawer.main.disabled and not drawer.other.disabled and not drawer.terms.text.contains("暂不能合击"),"target recovered")
		drawer._pressed(drawer.main if me==0 else drawer.other)
		_check(sent==[["offer" if me==0 else "sponsor",4,9]],"restored request")
		mail.rev += 1
		mail.phase = "pending"
		mail.foe = 1
		mail.sender = 2-me
		mail.balance = 0
		mail.actions = {"counter":[1.0]}
		drawer.update(data,4)
		_check(drawer.main.disabled and drawer.note.text.contains("还价") and drawer.other.visible,"unfunded counter")
		mail.actions = {}
		drawer.update(data,4)
		_check(drawer.main.disabled and drawer.note.text.contains("拒绝") and not drawer.other.visible,"unfunded decline")
		mail.payer = 2-me
		mail.actions = {"accept":[1.0]}
		drawer.update(data,4)
		_check(not drawer.main.disabled and not drawer.note.text.contains("额度不足"),"zero cost")
		mail.rev += 1
		mail.phase = "invited"
		mail.balance = 2
		mail.actions = {"join_switch":[1.0],"pass_switch":[1.0]}
		drawer.update(data,4)
		_check(not drawer.main.disabled and not drawer.other.disabled,"personal consent")
		mail.rev += 1
		mail.phase = "sealed"
		mail.actions = {}
		drawer.update(data,4)
		_check(not drawer.main.visible and not drawer.other.visible,"sealed")
		mail.rev += 1
		mail.phase = "armed"
		mail.peer = 3
		mail.balance = 8
		mail.invite_until = data.public.tick+1
		mail.until = mail.invite_until+600
		mail.actions = {"switch_side":[float(2-me),4.0],"betray":[1.0]}
		drawer.update(data,2-me)
		drawer._pressed(drawer.main)
		drawer.update(data,2-me)
		_check(drawer.switching and not drawer.other.disabled and drawer.note.text.contains("还剩 1 秒"),"last invitation tick")
		data.public.tick += 1
		mail.actions.switch_side = [4.0]
		drawer.update(data,2-me)
		_check(drawer.other.disabled and drawer.other.text.contains("已截止") and drawer.title.text.contains("10 秒后执行"),"separate clocks")
		drawer.update(data,4)
		_check(not drawer.other.disabled,"AI still selectable")
		mail.actions.switch_side = []
		drawer.update(data,2-me)
		_check(drawer.switching and drawer.other.disabled and drawer.other.get_meta("kind")=="switch_side","no surprise betrayal button")
		mail.rev += 1
		mail.phase = "invited"
		mail.actions = {"join_switch":[1.0],"pass_switch":[1.0]}
		data.public.tick = mail.until-300
		drawer.update(data,4)
		_check(not drawer.main.disabled and drawer.title.text.contains("5 秒答复") and drawer.title.get_theme_color("font_color")==Mail.RED,"reply warning")
		drawer.free()
	print("MAIL checks ",checks," failures ",failures)
	quit(1 if failures else 0)
