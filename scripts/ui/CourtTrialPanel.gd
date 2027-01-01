extends ColorRect

const A = preload("res://scripts/ui/CourtAcademy.gd")
const Trial = preload("res://scripts/CourtTrial.gd")
const Bounty = preload("res://scripts/CourtBounty.gd")
var main
var trial
var bounty := false
var continuing := false
var confirming := false
var sheet := Control.new()
var primary := Button.new()
var back := Button.new()
var alternate: Button
var arsenal: Button
var duel_panel
var series
var caption := "固定三号位   /   发育Ⅰ + 游击Ⅰ   /   不占存档槽，不计功勋"
var headline := ""
var detail := ""
var foot := ""


func open(battle, result = null, expedition := false) -> void:
	main = battle
	trial = result
	color = Color("#020810c9")
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	center.add_child(sheet)
	sheet.custom_minimum_size = Vector2(790,426)
	sheet.draw.connect(_paint)
	headline = "双门坚守"
	detail = "90 秒内，亲自同时控制任意两座门楼，连续守满 20 秒。"
	foot = "开局已控一门，另一门差一格。失守重计，王城战提前结束也会失败。"
	if trial != null:
		headline = "坚守成功" if trial.won else "坚守失败"
		detail = trial.reason
		foot = trial.details()
	_button(back,"返回部署" if trial == null else "返回主菜单",42,184,false)
	_button(primary,"开始挑战" if trial == null else "同条件重试",526,222,true)
	back.pressed.connect(_leave)
	if expedition:
		series = Trial.Series.new()
		series.restore()
	elif trial != null:
		series = trial.series
	if series != null:
		_present_series()
	if trial is Bounty:
		bounty = true
		headline = "撤离成功" if trial.won else "行动失败"
		detail = trial.reason
		foot = trial.details()
		caption = "撤走的赏金仅计本局成绩，不计功勋" if trial.saved else "独立存档未能关闭，请检查可用空间"
	elif trial == null and series == null:
		alternate = Button.new()
		back.size.x = 140
		arsenal = Button.new()
		_button(arsenal,"军械对决",192,157,false)
		arsenal.pressed.connect(_arsenal)
		_button(alternate, "赏金撤离", 359, 157, false)
		alternate.pressed.connect(_select_bounty)
		primary.text = "挑战双门"
	primary.pressed.connect(_launch)


func _arsenal() -> void:
	sheet.hide()
	duel_panel = preload("res://scripts/ui/ArsenalPanel.gd").new()
	add_child(duel_panel)


func _select_bounty() -> void:
	if bounty:
		if not confirming:
			confirming = true
			alternate.text = "确认重开"
			caption = "重开会替换这次赏金行动，普通存档不受影响。"
			sheet.queue_redraw()
			return
		continuing = false
		_launch()
		return
	arsenal.hide()
	alternate.position.x = 270
	alternate.size.x = 212
	bounty = true
	var prepared := Bounty.checkpoint()
	var run := Bounty.new()
	continuing = prepared.get("ok", false) and run.restore(prepared.data)
	headline = "赏金撤离    ·    60 秒"
	detail = "集火不同主炮赚 32 金，点撤离后再撑 4 秒。"
	foot = "每点伤害得 1 金，王城翻倍，每方最多 20 金。主炮累计受伤 15 点或提前终局即失败。"
	caption = "第 5 秒起每 16 秒全场补给 32 发。可冒险冲 40 / 50 金。暂停或退出独立存档。"
	primary.text = "继续 · " + run.clock_text() if continuing else "开始行动"
	alternate.visible = continuing
	alternate.text = "放弃旧局并重开"
	sheet.queue_redraw()


func _present_series() -> void:
	headline = "短线远征    ·    "+series.score()
	caption = "每战限时 90 秒，连续控制两门 20 秒。先胜两场通关，先负两场出局。"
	primary.text = "出征  ·  第 %d 战" % (series.record.length()+1)
	if trial != null:
		detail = ("胜  ·  " if trial.won else "负  ·  ") + trial.reason
	elif series.record.is_empty():
		detail = "三局两胜   /   统一配点   /   战后选择一项临时补给"
		foot = "开局控制甲门，点击乙门集火。失守重新计时，提前终局未达标判负。"
	else:
		detail = "继续远征  ·  退出时保留比分与补给，未完的战斗从头开始"
		foot = "甲门加固已装配" if series.supply == Trial.Series.Supply.FORTIFY else "下场储备 +12"
	if series.finished():
		headline = ("远征凯旋" if series.record.count("W")==2 else "远征失利")+"    ·    "+series.score()
		primary.text = "再开一轮"
		caption = "战绩   " + "    →    ".join(series.record.replace("W","胜").replace("L","负").split(""))
	elif not series.record.is_empty() and series.supply == Trial.Series.Supply.NONE:
		if trial == null:
			foot = "补给只在下一场生效。甲门加固后，开局九格全部归你。"
		caption = "选择下场补给并开战   /   加固甲门至九格，或额外获得 12 储备"
		alternate = Button.new()
		_button(alternate,"加固甲门",270,212,false)
		alternate.pressed.connect(_launch.bind(Trial.Series.Supply.FORTIFY))
		primary.text = "储备 +12"
	if not series.saved:
		caption = "远征存档失败，本次比分仅在当前会话有效"


func _button(btn: Button, label: String, x: int, width: int, major: bool) -> void:
	sheet.add_child(btn)
	btn.text = label
	btn.position = Vector2(x,330)
	btn.size = Vector2(width,58)
	A.dress(btn,major)


func _leave() -> void:
	if trial == null:
		hide()
		queue_free()
	else:
		main._save_and_exit_to_menu()


func _launch(choice := Trial.Series.Supply.STORES) -> void:
	if bounty:
		var started: bool = main.resume_bounty() if continuing else main.start_court_trial(Bounty.new())
		if not started and is_instance_valid(sheet):
			detail = "无法启动赏金行动，请返回重试"
			sheet.queue_redraw()
		return
	var next = series
	if series != null:
		if series.finished():
			next = Trial.Series.new()
		elif not series.record.is_empty() and series.supply == Trial.Series.Supply.NONE:
			next = Trial.Series.new()
			next.record = series.record
			if not next.choose(choice):
				return
		if not next.save():
			caption = "无法保存补给，请检查可用空间后重试"
			sheet.queue_redraw()
			return
	if not main.start_court_trial(Trial.new(next)):
		detail = "未能启动挑战，请返回后重试"
		sheet.queue_redraw()


func _paint() -> void:
	var area := Rect2(0,0,790,426)
	sheet.draw_texture_rect_region(A.DAWN,area,Rect2(0,258,768,414))
	sheet.draw_rect(area,Color("#061120da"))
	A.frame(sheet,area.grow(-4),A.BRASS,2)
	A.frame(sheet,area.grow(-10),Color("#deb46765"))
	A.emblem(sheet,5,395,57,82)
	A.center(sheet,headline,395,139,36,A.GOLD,708,true)
	A.rule(sheet,60,730,163,A.BRASS)
	A.center(sheet,detail,395,207,22,A.TEXT,710)
	A.center(sheet,foot,395,247,17,A.MINT,710)
	A.center(sheet,caption,395,291,16,A.DIM,710)
