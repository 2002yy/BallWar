extends Node2D

# Production fortress visuals. Read-only over FortressTerrain: this node never
# writes HP, collision, owners, RNG or bullet order. Shards and sparks are pure
# presentation objects that live only in this renderer.
#
# Language: permanent walls are cold steel/energy cores (no HP); breakable walls
# are warm segmented armour with visible HP. Both stay distinct from faction
# colours (saturated blue/red/green/yellow) by using desaturated steel and a
# hazard orange, plus different silhouettes.

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")

# V07-2 calm tabletop masonry: permanent walls are cool slate blocks, breakable
# walls are warm terracotta blocks. No neon glow; separation is silhouette,
# colour and cracks/HP pips.
const COLD_FRAME := Color("#5D6B7A")
const COLD_EDGE := Color("#B8C6D3")
const COLD_DARK := Color("#27323D")
const COLD_MID := Color("#566473")
const COLD_GLOW := Color("#A9C0D1")

const WARM_FRAME := Color("#B78257")
const WARM_EDGE := Color("#F1D1A2")
const WARM_DARK := Color("#3E2B20")
const WARM_MID := Color("#986947")
const WARM_GLOW := Color("#E2B37A")

const FLASH_SECONDS: float = 0.16
const OPEN_SECONDS: float = 0.65

const CourtArt = preload("res://scripts/render/CourtArt.gd")
var battlefield = null
var terrain = null

var _low: bool = false
var _pulse: float = 0.0
var _hit_flash: Dictionary = {}
var _open_pulse: Dictionary = {}
var _known_rects: Dictionary = {}
var _sparks: Array = []
var _shards: Array = []
var _cracks: Dictionary = {}
var _rng := RandomNumberGenerator.new()


func setup(bf, new_terrain) -> void:
	_disconnect()
	battlefield = bf
	terrain = new_terrain
	_rng.seed = 90210
	_hit_flash.clear()
	_open_pulse.clear()
	_known_rects.clear()
	_sparks.clear()
	_shards.clear()
	_build_cracks()
	if terrain != null:
		terrain.wall_damaged.connect(_on_wall_damaged)
		terrain.wall_destroyed.connect(_on_wall_destroyed)
		terrain.wall_reflected.connect(_on_wall_reflected)
	set_process(true)
	queue_redraw()


func clear() -> void:
	_disconnect()
	terrain = null
	battlefield = null
	_hit_flash.clear()
	_open_pulse.clear()
	_known_rects.clear()
	_sparks.clear()
	_shards.clear()
	set_process(false)
	queue_redraw()


func _disconnect() -> void:
	if terrain == null:
		return
	if terrain.wall_damaged.is_connected(_on_wall_damaged):
		terrain.wall_damaged.disconnect(_on_wall_damaged)
	if terrain.wall_destroyed.is_connected(_on_wall_destroyed):
		terrain.wall_destroyed.disconnect(_on_wall_destroyed)
	if terrain.wall_reflected.is_connected(_on_wall_reflected):
		terrain.wall_reflected.disconnect(_on_wall_reflected)


func _on_wall_damaged(wall_id: int, hp: int) -> void:
	_hit_flash[wall_id] = FLASH_SECONDS
	if not _low_effect():
		var rect: Rect2 = _rect_for(wall_id)
		if hp > 0 and battlefield is Battlefield and battlefield.court_art_enabled():
			# The first lost tile sits one third of a wall length off centre.
			var axis := Vector2.RIGHT * rect.size.x if rect.size.x > rect.size.y else Vector2.DOWN * rect.size.y
			rect.position += axis * ((hp - 1) / 3.0)
		_spawn_hit_sparks(rect, wall_id)


func _on_wall_destroyed(wall_id: int) -> void:
	_hit_flash.erase(wall_id)
	_open_pulse[wall_id] = OPEN_SECONDS
	if not _low_effect():
		_spawn_shards(_rect_for(wall_id), wall_id)


func _on_wall_reflected(wall_id: int, point: Vector2, normal: Vector2) -> void:
	if _sparks.size() >= 88:
		return
	var dir: Vector2 = normal if normal != Vector2.ZERO else Vector2.RIGHT
	if _low_effect():
		_sparks.append({
			"pos": point, "dir": dir, "speed": 0.0, "len": 0.0,
			"life": 0.12, "max_life": 0.12, "color": COLD_EDGE, "dot": true,
		})
		return
	var base: float = dir.angle()
	var count: int = 7 + wall_id % 3
	for i in range(count):
		var angle: float = base + _rng.randf_range(-0.75, 0.75)
		var spread: Vector2 = Vector2(cos(angle), sin(angle))
		_sparks.append({
			"pos": point,
			"dir": spread,
			"speed": _rng.randf_range(45.0, 130.0),
			"len": _rng.randf_range(5.0, 15.0),
			"life": _rng.randf_range(0.10, 0.22),
			"max_life": 0.22,
			"color": COLD_GLOW,
			"dot": false,
		})


func _spawn_hit_sparks(rect: Rect2, wall_id: int) -> void:
	if _sparks.size() >= 92:
		return
	var center: Vector2 = rect.get_center()
	for i in range(5):
		var angle: float = _rng.randf_range(0.0, TAU)
		_sparks.append({
			"pos": center,
			"dir": Vector2(cos(angle), sin(angle)),
			"speed": _rng.randf_range(30.0, 80.0),
			"len": _rng.randf_range(3.0, 8.0),
			"life": _rng.randf_range(0.08, 0.16),
			"max_life": 0.16,
			"color": WARM_EDGE if wall_id <= 4 else WARM_GLOW,
			"dot": false,
		})


func _spawn_shards(rect: Rect2, wall_id: int) -> void:
	var center: Vector2 = rect.get_center()
	var count: int = 9 + wall_id % 4
	for i in range(count):
		var p: Vector2 = Vector2(
			_rng.randf_range(rect.position.x, rect.end.x),
			_rng.randf_range(rect.position.y, rect.end.y))
		var outward: Vector2 = (p - center)
		if outward == Vector2.ZERO:
			outward = Vector2.RIGHT
		var velocity: Vector2 = outward.normalized() * _rng.randf_range(25.0, 85.0) + Vector2(0.0, -_rng.randf_range(10.0, 45.0))
		var life: float = _rng.randf_range(0.35, 0.62)
		_shards.append({
			"pos": p,
			"vel": velocity,
			"angle": _rng.randf_range(0.0, TAU),
			"spin": _rng.randf_range(-7.0, 7.0),
			"size": _rng.randf_range(1.8, 3.6),
			"life": life,
			"max_life": life,
			"color": WARM_EDGE if i % 3 != 0 else COLD_EDGE,
		})


func _process(delta: float) -> void:
	if ArtStyle.miniature_enabled() and _hit_flash.is_empty() and _open_pulse.is_empty() and _sparks.is_empty() and _shards.is_empty():
		return
	_pulse += delta
	for wall_id in _hit_flash.keys():
		_hit_flash[wall_id] -= delta
		if _hit_flash[wall_id] <= 0.0:
			_hit_flash.erase(wall_id)
	for wall_id in _open_pulse.keys():
		_open_pulse[wall_id] -= delta
		if _open_pulse[wall_id] <= 0.0:
			_open_pulse.erase(wall_id)

	var alive_sparks: Array = []
	for spark in _sparks:
		spark["life"] -= delta
		if spark["life"] <= 0.0:
			continue
		if not bool(spark.get("dot", false)):
			spark["pos"] += spark["dir"] * float(spark["speed"]) * delta
		alive_sparks.append(spark)
	_sparks = alive_sparks

	var alive_shards: Array = []
	for shard in _shards:
		shard["life"] -= delta
		if shard["life"] <= 0.0:
			continue
		shard["vel"] += Vector2(0.0, 150.0) * delta
		shard["pos"] += shard["vel"] * delta
		shard["angle"] += shard["spin"] * delta
		alive_shards.append(shard)
	_shards = alive_shards
	queue_redraw()


func _draw() -> void:
	if terrain == null or battlefield == null:
		return
	_low = _low_effect()
	var study: bool = battlefield is Battlefield and battlefield.court_art_enabled()
	# The ownership canvas above us in the tree uses nearest for the cell map.
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if study else TEXTURE_FILTER_PARENT_NODE
	for wall_id in terrain.active_wall_ids():
		var rect: Rect2 = terrain.wall_rect(wall_id)
		_known_rects[wall_id] = rect
		if study:
			var hp: int = terrain.wall_hp(wall_id) if terrain.is_wall_breakable(wall_id) else -1
			CourtArt.draw_wall(self, rect, hp, _low, float(_hit_flash.get(wall_id, 0.0)) / FLASH_SECONDS)
		else:
			_draw_wall(wall_id, rect)
	if study:
		CourtArt.draw_towers(self, battlefield.cell_size)
	for wall_id in _open_pulse.keys():
		_draw_open_pulse(wall_id)
	for wall_id in _hit_flash.keys():
		if terrain.is_wall_active(wall_id):
			_draw_flash(_known_rects.get(wall_id, terrain.wall_rect(wall_id)), float(_hit_flash[wall_id]))
	_draw_shards()
	_draw_sparks()


func _low_effect() -> bool:
	return ArtStyle.low_effect()


func _rect_for(wall_id: int) -> Rect2:
	if _known_rects.has(wall_id):
		return _known_rects[wall_id]
	return terrain.wall_rect(wall_id) if terrain != null else Rect2()


func _draw_wall(wall_id: int, rect: Rect2) -> void:
	var breakable: bool = bool(terrain.is_wall_breakable(wall_id))
	if ArtStyle.miniature_enabled():
		_draw_wall_miniature(wall_id, rect, breakable)
		return
	var side: float = minf(rect.size.x, rect.size.y)
	var detail: bool = not _low and side >= 24.0
	var frame: Color = WARM_FRAME if breakable else COLD_FRAME
	var edge: Color = WARM_EDGE if breakable else COLD_EDGE

	if not _low:
		draw_rect(rect.grow(2.0), Color(0.0, 0.0, 0.0, 0.30), true)
	if breakable:
		_draw_breakable(rect, wall_id, int(terrain.wall_hp(wall_id)), detail)
	else:
		_draw_permanent(rect, detail)

	draw_rect(rect, frame, false, 2.0 if detail else 1.5)
	if detail:
		draw_rect(rect.grow(-1.0), Color(edge, 0.35), false, 1.0)
	if breakable:
		_draw_hp_pips(rect, int(terrain.wall_hp(wall_id)))
	else:
		_draw_core_mark(rect)


func _draw_permanent(rect: Rect2, detail: bool) -> void:
	draw_rect(rect, COLD_DARK, true)
	var inner: Rect2 = rect.grow(-3.0)
	if inner.size.x > 4.0 and inner.size.y > 4.0:
		draw_rect(inner, COLD_MID, true)
	var glow: float = 0.78 + 0.22 * sin(_pulse * 2.4)
	var center: Vector2 = rect.get_center()
	var vertical: bool = rect.size.y > rect.size.x * 1.25
	var core_from: Vector2
	var core_to: Vector2
	if vertical:
		core_from = Vector2(center.x, center.y - rect.size.y * 0.28)
		core_to = Vector2(center.x, center.y + rect.size.y * 0.28)
	else:
		core_from = Vector2(center.x - rect.size.x * 0.28, center.y)
		core_to = Vector2(center.x + rect.size.x * 0.28, center.y)
	if not _low:
		draw_line(core_from, core_to, Color(COLD_GLOW, 0.16 * glow), 5.0, true)
	draw_line(core_from, core_to, Color(COLD_EDGE, 0.92), 1.6, true)
	var half: float = 2.6
	draw_colored_polygon(PackedVector2Array([
		center + Vector2(0.0, -half),
		center + Vector2(half, 0.0),
		center + Vector2(0.0, half),
		center + Vector2(-half, 0.0),
	]), Color(COLD_EDGE, 0.95))
	if detail:
		if vertical:
			var seam_y: float = rect.size.y / 3.0
			draw_line(Vector2(rect.position.x + 4.0, rect.position.y + seam_y), Vector2(rect.end.x - 4.0, rect.position.y + seam_y),
				Color(COLD_DARK, 0.9), 1.0, true)
			draw_line(Vector2(rect.position.x + 4.0, rect.end.y - seam_y), Vector2(rect.end.x - 4.0, rect.end.y - seam_y),
				Color(COLD_DARK, 0.9), 1.0, true)
		else:
			var seam: float = rect.size.x / 3.0
			draw_line(Vector2(rect.position.x + seam, rect.position.y + 4.0), Vector2(rect.position.x + seam, rect.end.y - 4.0),
				Color(COLD_DARK, 0.9), 1.0, true)
			draw_line(Vector2(rect.end.x - seam, rect.position.y + 4.0), Vector2(rect.end.x - seam, rect.end.y - 4.0),
				Color(COLD_DARK, 0.9), 1.0, true)
		for corner in [rect.position + Vector2(3.5, 3.5), Vector2(rect.end.x - 3.5, rect.position.y + 3.5),
				Vector2(rect.position.x + 3.5, rect.end.y - 3.5), rect.end - Vector2(3.5, 3.5)]:
			draw_circle(corner, 1.25, Color(COLD_EDGE, 0.8))


func _draw_breakable(rect: Rect2, wall_id: int, hp: int, detail: bool) -> void:
	draw_rect(rect, WARM_DARK, true)
	var inner: Rect2 = rect.grow(-2.0)
	if inner.size.x <= 3.0 or inner.size.y <= 3.0:
		return
	var band_h: float = inner.size.y / 3.0
	for band in range(3):
		var band_rect := Rect2(inner.position.x, inner.position.y + band * band_h, inner.size.x, maxf(1.0, band_h - 1.0))
		var lit: bool = band < hp
		draw_rect(band_rect, Color(0.60, 0.32, 0.11) if lit else WARM_DARK.darkened(0.18), true)
		if lit:
			draw_line(Vector2(band_rect.position.x + 1.0, band_rect.position.y + 0.5),
				Vector2(band_rect.end.x - 1.0, band_rect.position.y + 0.5),
				Color(WARM_EDGE, 0.85), 1.0, true)
			draw_line(Vector2(band_rect.position.x + 2.0, band_rect.position.y + band_rect.size.y - 1.0),
				Vector2(band_rect.end.x - 2.0, band_rect.position.y + band_rect.size.y - 1.0),
				Color(0.22, 0.10, 0.03, 0.85), 1.0, true)
		elif detail:
			draw_line(Vector2(band_rect.position.x + 2.0, band_rect.position.y + band_rect.size.y * 0.5),
				Vector2(band_rect.end.x - 2.0, band_rect.position.y + band_rect.size.y * 0.5),
				Color(0.0, 0.0, 0.0, 0.55), 1.0, true)
	if detail and hp < 3:
		var cracks: Array = _cracks.get(wall_id, [])
		var visible: int = mini(cracks.size(), (3 - hp) * 2)
		for index in range(visible):
			var points: PackedVector2Array = cracks[index]
			var mapped := PackedVector2Array()
			for point in points:
				mapped.append(rect.position + point * rect.size)
			draw_polyline(mapped, Color(0.04, 0.02, 0.01, 0.9), 1.2, true)
			draw_polyline(mapped, Color(WARM_EDGE, 0.35), 0.6, true)


func _draw_hp_pips(rect: Rect2, hp: int) -> void:
	var base_w: float = minf(rect.size.x - 4.0, 24.0)
	var pip_w: float = maxf(3.0, base_w / 3.0 - 1.0)
	var pip_h: float = 2.5
	var total_w: float = pip_w * 3.0 + 3.0
	var start_x: float = rect.get_center().x - total_w * 0.5
	var y: float = rect.position.y - 6.0
	draw_rect(Rect2(start_x - 0.5, y - 1.5, total_w, pip_h + 3.0), Color(0.03, 0.04, 0.06, 0.68), true)
	for index in range(3):
		var x: float = start_x + 1.0 + index * (pip_w + 1.5)
		var color: Color = WARM_EDGE if index < hp else Color(0.20, 0.14, 0.09, 0.9)
		draw_rect(Rect2(x, y, pip_w, pip_h), color, true)


# ------------------------------------------------------------- miniature ----
func _draw_wall_miniature(wall_id: int, rect: Rect2, breakable: bool) -> void:
	var side: float = minf(rect.size.x, rect.size.y)
	var detail: bool = not _low and side >= 20.0
	if not _low:
		draw_rect(Rect2(rect.position + Vector2(1.8, 2.6), rect.size), Color(0.02, 0.03, 0.04, 0.28), true)
	if breakable:
		_draw_breakable_miniature(rect, wall_id, int(terrain.wall_hp(wall_id)), detail)
	else:
		_draw_permanent_miniature(rect, detail)


func _chamfered_rect(r: Rect2, cut: float) -> PackedVector2Array:
	var c: float = clampf(cut, 0.0, minf(r.size.x, r.size.y) * 0.45)
	return PackedVector2Array([
		Vector2(r.position.x + c, r.position.y),
		Vector2(r.end.x - c, r.position.y),
		Vector2(r.end.x, r.position.y + c),
		Vector2(r.end.x, r.end.y - c),
		Vector2(r.end.x - c, r.end.y),
		Vector2(r.position.x + c, r.end.y),
		Vector2(r.position.x, r.end.y - c),
		Vector2(r.position.x, r.position.y + c),
	])


func _draw_permanent_miniature(rect: Rect2, detail: bool) -> void:
	var body: Color = Color("#536170")
	var inner: Color = Color("#5F6E7E")
	var hi: Color = Color("#93A3B2")
	var lo: Color = Color("#333F4B")
	var cut: float = minf(3.0, minf(rect.size.x, rect.size.y) * 0.18)
	var pts: PackedVector2Array = _chamfered_rect(rect, cut)
	draw_colored_polygon(pts, body)
	var closed: PackedVector2Array = pts.duplicate()
	closed.append(pts[0])
	draw_polyline(closed, COLD_DARK, 1.4, true)
	if not detail:
		draw_rect(rect.grow(-2.0), COLD_EDGE, false, 1.0)
		return
	var inset: Rect2 = rect.grow(-3.0)
	if inset.size.x > 4.0 and inset.size.y > 4.0:
		draw_rect(inset, inner, true)
		draw_line(inset.position, Vector2(inset.end.x, inset.position.y), hi, 1.2, true)
		draw_line(inset.position, Vector2(inset.position.x, inset.end.y), Color(hi, 0.72), 1.2, true)
		draw_line(Vector2(inset.position.x, inset.end.y), inset.end, lo, 1.4, true)
		draw_line(Vector2(inset.end.x, inset.position.y), inset.end, Color(lo, 0.85), 1.2, true)
	# Stone slab seam + small cool stud: reads as sturdy permanent masonry.
	var center: Vector2 = rect.get_center()
	var vertical: bool = rect.size.y > rect.size.x * 1.25
	if vertical:
		draw_line(center + Vector2(-rect.size.x * 0.22, 0.0), center + Vector2(rect.size.x * 0.22, 0.0), Color(COLD_DARK, 0.70), 1.4, true)
		draw_line(center + Vector2(-rect.size.x * 0.22, 1.3), center + Vector2(rect.size.x * 0.22, 1.3), Color(hi, 0.35), 1.0, true)
	else:
		draw_line(center + Vector2(0.0, -rect.size.y * 0.22), center + Vector2(0.0, rect.size.y * 0.22), Color(COLD_DARK, 0.70), 1.4, true)
		draw_line(center + Vector2(1.3, -rect.size.y * 0.22), center + Vector2(1.3, rect.size.y * 0.22), Color(hi, 0.35), 1.0, true)
	var half: float = 2.2
	draw_colored_polygon(PackedVector2Array([
		center + Vector2(0.0, -half), center + Vector2(half, 0.0),
		center + Vector2(0.0, half), center + Vector2(-half, 0.0),
	]), Color(COLD_EDGE, 0.86))


func _draw_breakable_miniature(rect: Rect2, wall_id: int, hp: int, detail: bool) -> void:
	var cut: float = clampf(4.0, 0.0, minf(rect.size.x, rect.size.y) * 0.24)
	var pts: PackedVector2Array = _chamfered_rect(rect.grow(-0.5), cut)
	draw_colored_polygon(pts, WARM_DARK)
	var closed: PackedVector2Array = pts.duplicate()
	closed.append(pts[0])
	draw_polyline(closed, Color("#2D1F18"), 1.5, true)
	var inner: Rect2 = rect.grow(-2.5)
	if inner.size.x <= 4.0 or inner.size.y <= 4.0:
		return
	var vertical: bool = box_vertical(rect)
	var count: int = 3
	var gap: float = 1.5
	if vertical:
		var seg_h: float = (inner.size.y - gap * 2.0) / float(count)
		for i in range(count):
			var lit: bool = i < hp
			var seg := Rect2(inner.position.x, inner.position.y + float(i) * (seg_h + gap), inner.size.x, maxf(1.0, seg_h))
			_draw_brick_segment(seg, lit, detail)
	else:
		var seg_w: float = (inner.size.x - gap * 2.0) / float(count)
		for i in range(count):
			var lit2: bool = i < hp
			var seg2 := Rect2(inner.position.x + float(i) * (seg_w + gap), inner.position.y, maxf(1.0, seg_w), inner.size.y)
			_draw_brick_segment(seg2, lit2, detail)
	if detail and hp < 3:
		var cracks: Array = _cracks.get(wall_id, [])
		var visible: int = mini(cracks.size(), (3 - hp) * 2)
		for index in range(visible):
			var line: PackedVector2Array = cracks[index]
			var mapped := PackedVector2Array()
			for point in line:
				mapped.append(rect.position + point * rect.size)
			draw_polyline(mapped, Color("#2A1B14"), 1.5, true)
			draw_polyline(mapped, Color(WARM_EDGE, 0.42), 0.8, true)
	_draw_hp_pips_miniature(rect, hp)


func box_vertical(rect: Rect2) -> bool:
	# Treat near-square blocks as horizontal for brick segmentation.
	return rect.size.y > rect.size.x * 1.25


func _draw_brick_segment(seg: Rect2, lit: bool, detail: bool) -> void:
	if lit:
		draw_rect(seg, WARM_FRAME, true)
		if detail:
			draw_line(seg.position, Vector2(seg.end.x, seg.position.y), WARM_EDGE, 1.2, true)
			draw_line(seg.position, Vector2(seg.position.x, seg.end.y), Color(WARM_EDGE, 0.55), 1.0, true)
			draw_line(Vector2(seg.position.x, seg.end.y), seg.end, Color("#6B4732", 0.85), 1.2, true)
			draw_circle(seg.get_center(), 1.5, Color(WARM_EDGE, 0.80))
	else:
		draw_rect(seg, Color("#6B5144"), true)
		if detail:
			draw_line(Vector2(seg.position.x + 2.0, seg.position.y + seg.size.y * 0.5), Vector2(seg.end.x - 2.0, seg.position.y + seg.size.y * 0.5), Color("#33241D", 0.75), 1.2, true)


func _draw_hp_pips_miniature(rect: Rect2, hp: int) -> void:
	var base_w: float = minf(maxf(rect.size.x - 4.0, 14.0), 28.0)
	var pip_w: float = maxf(3.2, base_w / 3.0 - 1.2)
	var pip_h: float = 3.0
	var total_w: float = pip_w * 3.0 + 3.6
	var start_x: float = rect.get_center().x - total_w * 0.5
	var y: float = rect.position.y - 7.5
	draw_rect(Rect2(start_x - 1.0, y - 1.8, total_w + 2.0, pip_h + 3.6), Color(0.06, 0.08, 0.10, 0.80), true)
	for index in range(3):
		var x: float = start_x + 1.0 + index * (pip_w + 1.6)
		var color: Color = WARM_EDGE if index < hp else Color(0.30, 0.23, 0.19, 0.92)
		draw_rect(Rect2(x, y, pip_w, pip_h), color, true)


func _draw_core_mark(rect: Rect2) -> void:
	var y: float = rect.position.y - 4.0
	var center: Vector2 = Vector2(rect.get_center().x, y)
	draw_colored_polygon(PackedVector2Array([
		center + Vector2(0.0, -2.0),
		center + Vector2(2.0, 0.0),
		center + Vector2(0.0, 2.0),
		center + Vector2(-2.0, 0.0),
	]), Color(COLD_EDGE, 0.85))


func _draw_flash(rect: Rect2, left: float) -> void:
	var strength: float = clampf(left / FLASH_SECONDS, 0.0, 1.0)
	if _low:
		draw_rect(rect.grow(1.0), Color(1.0, 0.92, 0.72, 0.55 * strength), false, 1.5)
		return
	draw_rect(rect, Color(1.0, 0.94, 0.80, 0.30 * strength), true)
	draw_rect(rect.grow(1.0), Color(1.0, 0.86, 0.62, 0.85 * strength), false, 1.5)


func _draw_open_pulse(wall_id: int) -> void:
	var left: float = float(_open_pulse[wall_id])
	var strength: float = clampf(left / OPEN_SECONDS, 0.0, 1.0)
	var rect: Rect2 = _rect_for(wall_id)
	if rect.size == Vector2.ZERO:
		return
	if _low:
		draw_rect(rect.grow(1.0), Color(1.0, 0.86, 0.55, 0.65 * strength), false, 1.5)
		return
	if battlefield is Battlefield and battlefield.court_art_enabled():
		# Leave the lane through the middle clear for the pursuit round.
		var axis := Vector2.RIGHT if rect.size.x > rect.size.y else Vector2.DOWN
		var cross := axis.orthogonal() * 4.0
		for end in [-1, 1]:
			var out := axis * float(end)
			var edge := rect.get_center() + out * maxf(rect.size.x, rect.size.y) * 0.5
			var crack := PackedVector2Array([edge + cross, edge - out * 2.6, edge - cross])
			draw_polyline(crack, Color("#ec5823", strength), 5.5, true)
			draw_polyline(crack, Color("#fff2bb", strength), 2.3, true)
			var dust := edge - out * 2.0 + Vector2.UP.rotated(-0.4) * (1.0 - strength) * 13
			draw_circle(dust, 3.0 + 4.0 * (1.0 - strength), Color("#ecd1ad", 0.47 * strength), true, -1, true)
		return
	var grow: float = (1.0 - strength) * 9.0
	draw_rect(rect.grow(grow), Color(1.0, 0.88, 0.55, 0.75 * strength), false, 2.0)
	draw_rect(rect.grow(grow + 3.0), Color(1.0, 0.96, 0.82, 0.28 * strength), false, 1.0)


func _draw_sparks() -> void:
	for spark in _sparks:
		var alpha: float = clampf(float(spark["life"]) / float(spark["max_life"]), 0.0, 1.0)
		var color: Color = spark["color"]
		if bool(spark.get("dot", false)):
			draw_circle(spark["pos"], 1.6, Color(color, 0.9 * alpha))
			continue
		var tip: Vector2 = spark["pos"] - spark["dir"] * float(spark["len"])
		draw_line(spark["pos"], tip, Color(color, 0.95 * alpha), 1.4, true)
		draw_circle(spark["pos"], 1.0, Color(color, 0.9 * alpha))


func _draw_shards() -> void:
	for shard in _shards:
		var alpha: float = clampf(float(shard["life"]) / float(shard["max_life"]), 0.0, 1.0)
		var size: float = float(shard["size"])
		var angle: float = float(shard["angle"])
		var right: Vector2 = Vector2(cos(angle), sin(angle)) * size
		var up: Vector2 = Vector2(-sin(angle), cos(angle)) * size
		var pos: Vector2 = shard["pos"]
		var points := PackedVector2Array([
			pos + right + up,
			pos + right - up,
			pos - right - up,
			pos - right + up,
		])
		draw_colored_polygon(points, Color(shard["color"], 0.9 * alpha))


func _build_cracks() -> void:
	# Deterministic visual pattern per wall id. Never touches the match RNG.
	for wall_id in range(1, 5):
		var rng := RandomNumberGenerator.new()
		rng.seed = 4100 + wall_id * 17
		var lines: Array = []
		for index in range(4):
			var start := Vector2(rng.randf_range(0.12, 0.88), rng.randf_range(0.10, 0.55))
			var mid: Vector2 = start + Vector2(rng.randf_range(-0.18, 0.18), rng.randf_range(0.12, 0.24))
			var end: Vector2 = mid + Vector2(rng.randf_range(-0.16, 0.16), rng.randf_range(0.10, 0.22))
			lines.append(PackedVector2Array([start, mid, end]))
		_cracks[wall_id] = lines
