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


static func valid(build) -> bool:
	if not build is Dictionary or build.size() != 2 or not build.get("style") is int \
			or build.style not in [0, 1] or not build.get("points") is Array or build.points.size() != SCHOOLS.size():
		return false
	var total := 0
	for n in build.points:
		if not n is int or n < 0 or n > 2:
			return false
		total += n
	return total <= 2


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


static func profile() -> Dictionary:
	var file := ConfigFile.new()
	file.load(PROFILE)
	var budget := 2 if _mastered(file) else 1
	var build = file.get_value("court", "build", {})
	if not valid(build) or spent(build) > budget:
		build = {"style": 0, "points": [0, 0, 0, 0, 0]}
	return {"budget": budget, "build": build}


static func store_build(build: Dictionary) -> void:
	var file := ConfigFile.new()
	file.load(PROFILE)
	file.set_value("court", "build", build)
	if file.save(PROFILE) != OK:
		push_warning("本局专长已生效，未能记住配点")


static func unlock() -> bool:
	var file := ConfigFile.new()
	file.load(PROFILE)
	if _mastered(file):
		return false
	file.set_value("court", "mastered", true)
	if file.save(PROFILE) != OK:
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
