extends RefCounted

const Build = preload("res://scripts/CourtBuild.gd")
const Academy = preload("res://scripts/ui/CourtAcademy.gd")
const Cards = preload("res://scripts/CourtCards.gd")
const PATH := "user://court_presets.cfg"
const COUNT := 6


static func encode(plan: Dictionary, card: int) -> String:
	if not Build.valid(plan):
		return ""
	var code := "BW1-"
	for rank in plan.points:
		code += str(rank)
	return code + "%d%d%02d" % [plan.style, int(plan.get("evolved", false)), card + 1 if card in range(10) else 0]


static func decode(code: String) -> Dictionary:
	if code.length() != 13 or not code.begins_with("BW1-"):
		return {}
	for i in range(4,13):
		if code.unicode_at(i) not in range(48,58):
			return {}
	var plan := {"points":[], "style":int(code[9])}
	for i in range(4,9):
		plan.points.append(int(code[i]))
	if code[10] == "1":
		plan.evolved = true
	var card := int(code.right(2)) - 1
	if encode(plan,card) != code:
		return {}
	return {"plan":plan,"card":card}


static func preview(plan: Dictionary, stats: Dictionary) -> Dictionary:
	if Build.can_equip(plan,stats):
		return plan.duplicate(true)
	if not Build.valid(plan):
		return {}
	var spent := Build.spent(plan)
	for i in Academy.ROUTES.size():
		for learned in [[],[i]]:
			if Academy.advice(i,{"budget":spent,"learned":learned}).points == plan.points:
				var reduced := Academy.advice(i,{"budget":mini(spent,stats.budget),"learned":[]})
				reduced.style = plan.style
				return reduced
	return {}


static func read_slot(i: int) -> Dictionary:
	var cfg := ConfigFile.new()
	if i not in range(COUNT) or cfg.load(PATH) != OK:
		return {}
	var code = cfg.get_value(str(i),"code","")
	var title = cfg.get_value(str(i),"title","")
	if not code is String or not title is String or decode(code).is_empty():
		return {}
	return {"code":code,"title":title.left(10)}


static func store(i: int, title: String, code: String) -> bool:
	if i not in range(COUNT) or decode(code).is_empty():
		return false
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(PATH) and cfg.load(PATH) != OK:
		return false
	cfg.set_value(str(i),"code",code)
	cfg.set_value(str(i),"title",title.strip_edges().left(10))
	var temp := PATH + ".%d.tmp" % OS.get_process_id()
	return cfg.save(temp) == OK and DirAccess.rename_absolute(temp, PATH) == OK
