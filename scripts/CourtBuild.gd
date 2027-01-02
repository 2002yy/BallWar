extends RefCounted

# The deployment is snapshotted in the match. The local profile only supplies
# defaults for a new deployment, never the rules of a restored game.
const PROFILE := "user://court_training.cfg"
const ASSAULT := 0
const FORTRESS := 1
const ECONOMY := 2
const SKIRMISH := 3
const ENVOY := 4
const SCHOOLS := ["强攻", "堡垒", "发育", "游击", "外交"]
const STYLES := ["铺射", "夺格"]
const BONUS_TICK := 16 * MatchClock.TICKS_PER_SECOND
const MILESTONES := [0, 20, 60, 140, 260, 340, 430, 530, 640, 760, 890, 1030]
const PRICES := [30, 45, 55, 65, 75]
const REQUIRED := [5, 7, 9, 10, 12]
const EXPERT := ["第 16 秒补 4 火力", "初始建材共 +15", "初始储备共 +18", "攻门集火延至 13 秒", "驰援只耗 2 储备"]
const SUPPORT := ["16 秒补给再 +1 火力", "初始建材另 +3", "初始储备另 +3", "攻门集火再延长 1 秒", "驰援再少花 1 储备"]
const PAIRS := [
	["", "攻守兼备", "以战养战", "火力突袭", "联军炮阵"],
	["", "", "厚积高筑", "机动防线", "互保壁垒"],
	["", "", "", "轻装远征", "商路同盟"],
	["", "", "", "", "奇兵驰援"],
]
const MAX_POINTS := 5
const EVOLUTIONS := ["破门急袭", "固守互援", "蓄势筑城"]
const PARTNERS := [SKIRMISH, ENVOY, FORTRESS]


static func evolution_for(plan: Dictionary) -> int:
	var primary: int = plan.points.find(3)
	return primary if primary >= 0 and primary < PARTNERS.size() and plan.points.find(2) == PARTNERS[primary] else -1


static func active(plan: Dictionary) -> int:
	return evolution_for(plan) if plan.get("evolved", false) else -1


static func opening_bonus(plan: Dictionary) -> int:
	return mini(1, plan.points[ASSAULT]) + int(active(plan) >= 0)


static func materials(config: Dictionary) -> int:
	return 5 * rank(config, FORTRESS) + 3 * bonus(config, FORTRESS)


static func reserve(config: Dictionary) -> int:
	return 6 * rank(config, ECONOMY) + 3 * bonus(config, ECONOMY)


static func aid_discount(config: Dictionary) -> int:
	return 2 * rank(config, ENVOY) + bonus(config, ENVOY)


static func valid(build, limit := MAX_POINTS) -> bool:
	if not build is Dictionary or build.size() != 2 + int(build.has("evolved")) or not build.get("style") is int \
			or build.style not in [0, 1] or not build.get("points") is Array or build.points.size() != SCHOOLS.size():
		return false
	var total := 0
	for n in build.points:
		if not n is int or n < 0 or n > (3 if limit == MAX_POINTS else 2):
			return false
		total += n
	if build.has("evolved") and (not build.evolved is bool or not build.evolved or evolution_for(build) < 0):
		return false
	return total <= limit


static func rank(config: Dictionary, school: int) -> int:
	return config.training.points[school] if config.has("training") else 0


static func support(build: Dictionary) -> int:
	return build.points.find(2) if 3 in build.points else -1


static func combo(build: Dictionary) -> String:
	var primary: int = build.points.find(3)
	var other := support(build)
	if other < 0:
		return ""
	return PAIRS[mini(primary, other)][maxi(primary, other)] + " · " + SUPPORT[other]


static func bonus(config: Dictionary, school: int) -> int:
	return int(config.has("training") and support(config.training) == school)


static func resupply(config: Dictionary) -> int:
	var tier := rank(config, ASSAULT)
	if tier < 2:
		return 0
	return 4 if tier == 3 else 2 + bonus(config, ASSAULT)


static func title(build: Dictionary) -> String:
	var names := PackedStringArray()
	for i in SCHOOLS.size():
		if build.points[i]:
			names.append(SCHOOLS[i] + ["", "", "Ⅱ", "Ⅲ"][build.points[i]])
	return "＋".join(names) if names.size() else "未加点"


static func spent(build: Dictionary) -> int:
	return build.points.count(1) + 2 * build.points.count(2) + 3 * build.points.count(3)


static func _mastered(file: ConfigFile) -> bool:
	var value = file.get_value("court", "mastered", false)
	return value is bool and value


static func new_run() -> String:
	# Separate from the simulation RNG. A save carries this key across restores.
	return "%d%d%d" % [int(Time.get_unix_time_from_system() * 1000000), OS.get_process_id(), Time.get_ticks_usec()]


static func progress(file: ConfigFile) -> Dictionary:
	var value = file.get_value("court", "merit", 0)
	var merit: int = value if value is int and value >= 0 and value <= MILESTONES[-1] else 0
	var level := 2 if _mastered(file) else 1
	while level < MILESTONES.size() and merit >= MILESTONES[level]:
		level += 1
	var learned: Array = []
	var raw = file.get_value("court", "learned", [])
	var remaining := 0
	for cost in PRICES:
		remaining += cost
	if raw is Array:
		for school in raw:
			if not school is int or school < 0 or school >= SCHOOLS.size() or school in learned:
				continue
			if level < REQUIRED[learned.size()]:
				break
			remaining -= PRICES[learned.size()]
			learned.append(school)
	# Give legacy profiles the minimum earnings implied by their old merit.
	var funds = file.get_value("court", "funds", mini(30, merit / 40 * 5) if learned.is_empty() else 0)
	return {"merit": merit, "level": level, "budget": mini(level, MAX_POINTS), "learned": learned,
		"funds": funds if funds is int and funds >= 0 and funds <= remaining else 0, "remaining": remaining}


static func summary(stats: Dictionary) -> String:
	var xp := "%d/%d" % [stats.merit, MILESTONES[stats.level]] if stats.level < MILESTONES.size() else "满级"
	return "Lv.%d  功勋 %s  军资 %d" % [stats.level, xp, stats.funds]


static func can_equip(build, stats: Dictionary) -> bool:
	return valid(build, stats.budget) and (3 not in build.points or build.points.find(3) in stats.learned)


static func profile() -> Dictionary:
	var file := ConfigFile.new()
	file.load(PROFILE)
	var stats := progress(file)
	var build = file.get_value("court", "build", {})
	if not can_equip(build, stats):
		build = {"style": 0, "points": [0, 0, 0, 0, 0]}
	stats.build = build
	return stats


static func _save(file: ConfigFile) -> bool:
	var temp := PROFILE + ".%d.tmp" % OS.get_process_id()
	if file.save(temp) != OK:
		return false
	return DirAccess.rename_absolute(temp, PROFILE) == OK


static func research(file: ConfigFile, school: int, quote: int) -> String:
	var stats := progress(file)
	if school < 0 or school >= SCHOOLS.size() or school in stats.learned:
		return "该路线无法重复研修"
	var n: int = stats.learned.size()
	if PRICES[n] != quote:
		return "费用已变化，请重新确认"
	if stats.level < REQUIRED[n] or stats.funds < quote:
		return "指挥官等级或军资不足"
	stats.learned.append(school)
	file.set_value("court", "learned", stats.learned)
	file.set_value("court", "funds", stats.funds - quote)
	return ""


static func purchase(school: int, quote: int) -> String:
	var file := ConfigFile.new()
	if file.load(PROFILE) != OK:
		return "专长档案读取失败"
	var issue := research(file, school, quote)
	if issue.is_empty() and not _save(file):
		return "研修未保存，请检查存储空间"
	return issue


static func award(file: ConfigFile, run: String, won: bool, held_gate: bool) -> String:
	var before := progress(file)
	if before.merit == MILESTONES[-1] and before.funds == before.remaining:
		return "满级 · 军资已备齐"
	if run.is_empty() or file.has_section_key("settled", run):
		return "本局已结算"
	var goals := int(won) + int(held_gate)
	var xp := mini(MILESTONES[-1] - before.merit, 20 + 10 * goals)
	var income := mini(before.remaining - before.funds, 5 + 2 * goals)
	file.set_value("court", "merit", before.merit + xp)
	file.set_value("court", "funds", before.funds + income)
	file.set_value("settled", run, true)
	var after := progress(file)
	var rank_up := "  ↑" if after.level > before.level else ""
	return "Lv.%d%s  功勋 +%d  军资 +%d" % [after.level, rank_up, xp, income]


static func settle(run: String, won: bool, held_gate: bool) -> String:
	var file := ConfigFile.new()
	if FileAccess.file_exists(PROFILE) and file.load(PROFILE) != OK:
		return "专长档案读取失败，功勋未保存"
	var before := progress(file)
	var message := award(file, run, won, held_gate)
	if progress(file) != before and not _save(file):
		return "功勋保存失败，请检查存储空间"
	return message


static func store_build(build: Dictionary) -> void:
	var file := ConfigFile.new()
	if (FileAccess.file_exists(PROFILE) and file.load(PROFILE) != OK) or not can_equip(build, progress(file)):
		push_warning("未保存配点，请检查专长档案")
		return
	file.set_value("court", "build", build)
	if not _save(file):
		push_warning("本局专长已生效，未能记住配点")


static func unlock() -> bool:
	var file := ConfigFile.new()
	if (FileAccess.file_exists(PROFILE) and file.load(PROFILE) != OK) or progress(file).budget >= 2:
		return false
	file.set_value("court", "mastered", true)
	if not _save(file):
		push_warning("未能保存王城专长进度")
		return false
	return true


static func gate_point(field, origin: Vector2, faction: int, rect: Rect2i, style: int, phase: int) -> Vector2:
	var dest: Vector2 = field.to_global(Rect2(rect).get_center() * field.cell_size)
	if style == 0:
		var step: float = [0.0, -1.05, 1.05, -0.55, 0.55][phase]
		return dest + origin.direction_to(dest).orthogonal() * field.cell_size * step
	var best := INF
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			var owner: int = field.owner_at(Vector2i(x, y))
			if owner == faction:
				continue
			var point: Vector2 = field.to_global(Vector2(x + 0.5, y + 0.5) * field.cell_size)
			var score: float = origin.distance_to(point) / field.cell_size
			if owner != field.neutral_owner_id():
				score -= 5
			if score < best:
				best = score
				dest = point
	return dest
