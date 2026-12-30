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
const MILESTONES := [0, 20, 60, 140, 260]
const MAX_POINTS := 5


static func valid(build, limit := MAX_POINTS) -> bool:
	if not build is Dictionary or build.size() != 2 or not build.get("style") is int \
			or build.style not in [0, 1] or not build.get("points") is Array or build.points.size() != SCHOOLS.size():
		return false
	var total := 0
	for n in build.points:
		if not n is int or n < 0 or n > 2:
			return false
		total += n
	return total <= limit


static func rank(config: Dictionary, school: int) -> int:
	return config.training.points[school] if config.has("training") else 0


static func title(build: Dictionary) -> String:
	var names := PackedStringArray()
	for i in SCHOOLS.size():
		if build.points[i]:
			names.append(SCHOOLS[i] + ("Ⅱ" if build.points[i] == 2 else ""))
	return "＋".join(names) if names.size() else "未加点"


static func spent(build: Dictionary) -> int:
	return build.points.count(1) + 2 * build.points.count(2)


static func _mastered(file: ConfigFile) -> bool:
	var value = file.get_value("court", "mastered", false)
	return value is bool and value


static func new_run() -> String:
	# Separate from the simulation RNG. A save carries this key across restores.
	return "%d%d%d" % [int(Time.get_unix_time_from_system() * 1000000), OS.get_process_id(), Time.get_ticks_usec()]


static func progress(file: ConfigFile) -> Dictionary:
	var value = file.get_value("court", "merit", 0)
	var merit: int = value if value is int and value >= 0 and value <= MILESTONES[-1] else 0
	var budget := 2 if _mastered(file) else 1
	while budget < MAX_POINTS and merit >= MILESTONES[budget]:
		budget += 1
	return {"merit": merit, "budget": budget}


static func summary(stats: Dictionary) -> String:
	if stats.budget == MAX_POINTS:
		return "功勋 %d · 专长已满" % stats.merit
	return "功勋 %d/%d · 升级得 1 点" % [stats.merit, MILESTONES[stats.budget]]


static func profile() -> Dictionary:
	var file := ConfigFile.new()
	file.load(PROFILE)
	var stats := progress(file)
	var build = file.get_value("court", "build", {})
	if not valid(build, stats.budget):
		build = {"style": 0, "points": [0, 0, 0, 0, 0]}
	stats.build = build
	return stats


static func _save(file: ConfigFile) -> bool:
	var temp := PROFILE + ".%d.tmp" % OS.get_process_id()
	if file.save(temp) != OK:
		return false
	return DirAccess.rename_absolute(temp, PROFILE) == OK


static func award(file: ConfigFile, run: String, won: bool, held_gate: bool) -> String:
	var before := progress(file)
	if before.budget == MAX_POINTS:
		return "专长已满 · 可免费重配"
	if run.is_empty() or file.has_section_key("settled", run):
		return "本局功勋已结算"
	var amount := 20 + 10 * int(won) + 10 * int(held_gate)
	var total := mini(MILESTONES[-1], before.merit + amount)
	file.set_value("court", "merit", total)
	file.set_value("settled", run, true)
	var after := progress(file)
	var hint := "下局可用 %d 点" % after.budget if after.budget > before.budget else "累计 %d/%d" % [total, MILESTONES[after.budget]]
	return "功勋 +%d · %s" % [total - before.merit, hint]


static func settle(run: String, won: bool, held_gate: bool) -> String:
	var file := ConfigFile.new()
	if FileAccess.file_exists(PROFILE) and file.load(PROFILE) != OK:
		return "专长档案读取失败，功勋未保存"
	var before: int = progress(file).merit
	var message := award(file, run, won, held_gate)
	if progress(file).merit != before and not _save(file):
		return "功勋保存失败，请检查存储空间"
	return message


static func store_build(build: Dictionary) -> void:
	var file := ConfigFile.new()
	if (FileAccess.file_exists(PROFILE) and file.load(PROFILE) != OK) or not valid(build, progress(file).budget):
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
