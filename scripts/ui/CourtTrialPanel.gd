extends ColorRect

const A = preload("res://scripts/ui/CourtAcademy.gd")
const Trial = preload("res://scripts/CourtTrial.gd")
var main
var trial
var sheet := Control.new()
var primary := Button.new()
var back := Button.new()
var headline := ""
var detail := ""
var foot := ""


func open(battle, result = null) -> void:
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
	primary.pressed.connect(_launch)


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


func _launch() -> void:
	if not main.start_court_trial(Trial.new()):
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
	A.center(sheet,"固定三号位   /   发育Ⅰ + 游击Ⅰ   /   不占存档槽，不计功勋",395,291,16,A.DIM,710)
