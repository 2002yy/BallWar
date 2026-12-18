extends Node2D
class_name LocalGravityRenderer

# D2 lightweight presentation: range ring, curved inward streamlines and a
# gravity core for active fields, plus a placement preview while targeting.
# Pure presentation: reads geometry only and never mutates simulation state,
# bullets or RNG.

var system = null
var preview_faction: int = -1
var preview_center: Vector2 = Vector2.ZERO
var preview_radius: float = 0.0
var preview_valid: bool = false

var _time: float = 0.0


const Art = preload("res://scripts/render/ArtStyle.gd")
var _visible_last := false
var _previous := {}
var _eddies := {}


func _process(delta: float) -> void:
	if get_tree().paused:
		return
	var live := {}
	if system != null:
		for lens in system.fields:
			if lens is LocalGravityField:
				live[lens.faction_id] = lens
	for f in _previous:
		if not live.has(f):
			_eddies[f] = [_previous[f], 0.38]
	_previous = live
	for f in _eddies.keys():
		_eddies[f][1] -= delta
		if _eddies[f][1] <= 0.0 or live.has(f):
			_eddies.erase(f)
	var active := preview_faction >= 0 or not live.is_empty() or not _eddies.is_empty()
	if active or _visible_last:
		_time += delta
		queue_redraw()
	_visible_last = active


func _draw() -> void:
	# A collapsing core only. The range line vanishes on the exact expiry tick.
	for info in _eddies.values():
		var k: float = info[1] / 0.38
		draw_arc(info[0].center, info[0].core_radius * k, 0, TAU, 24, Color(1, 1, 1, k), 2.0)
	if system != null:
		for faction in range(int(system.faction_count)):
			var field = system.fields[faction]
			if field != null and field is LocalGravityField:
				_draw_lens(field.center, float(field.outer_radius), float(field.core_radius),
					field.faction_id, 1.0, _time)
	if preview_faction >= 0:
		var color: Color = GameConfig.faction_color(preview_faction).lightened(0.25)
		if not preview_valid:
			color = Color(1.0, 0.42, 0.34)
		_draw_lens(preview_center, preview_radius, preview_radius * 0.14, preview_faction, 0.65, -_time, color)


func _draw_lens(center: Vector2, radius: float, core_radius: float, faction_id: int, alpha: float, phase: float, override_color = null) -> void:
	var base_color: Color = override_color if override_color != null else GameConfig.faction_color(faction_id).lightened(0.25)
	var fill := Color(base_color.r, base_color.g, base_color.b, 0.08 * alpha)
	draw_circle(center, radius, fill)
	# Range ring + inner falloff ring.
	draw_arc(center, radius, 0.0, TAU, 72, Color(base_color.r, base_color.g, base_color.b, 0.78 * alpha), 2.0, true)
	draw_arc(center, maxf(radius * 0.55, 2.0), 0.0, TAU, 48, Color(base_color.r, base_color.g, base_color.b, 0.22 * alpha), 1.0, true)
	# Gravity core.
	var core: float = maxf(core_radius, 2.0)
	draw_circle(center, core * 1.6, Color(base_color.r, base_color.g, base_color.b, 0.20 * alpha))
	draw_circle(center, core, Color(base_color.r, base_color.g, base_color.b, 0.55 * alpha))
	draw_arc(center, core, 0.0, TAU, 28, Color(1.0, 1.0, 1.0, 0.70 * alpha), 1.4, true)
	if Art.low_effect():
		return
	draw_circle(center, core * 0.86, Color(0.06, 0.12, 0.18, alpha * 0.78))
	draw_arc(center, core * 0.75, phase * 3, phase * 3 + 4.8, 32, Color(base_color, alpha), 2.5)
	# Curved inward streamlines (spiral arms) to read the bend direction.
	for arm in range(5):
		var angle0: float = phase * 0.55 + float(arm) * TAU / 5.0
		var points := PackedVector2Array()
		var steps: int = 10
		for i in range(steps + 1):
			var t: float = float(i) / float(steps)
			var r: float = lerpf(radius * 0.92, core * 0.75, t)
			var a: float = angle0 + t * 1.25
			points.append(center + Vector2(cos(a), sin(a)) * r)
		draw_polyline(points, Color(base_color.r, base_color.g, base_color.b, 0.48 * alpha), 1.5, true)

		if override_color == null:
			for j in 3:
				var u := fposmod(phase * 0.78 + j / 3.0 + arm * 0.18, 1.0)
				var a := angle0 + u * 1.25
				var pos := center + Vector2.from_angle(a) * lerpf(radius * 0.92, core, u)
				draw_circle(pos, 1.0 + u * 1.6, Color(1, 0.98, 0.82, sin(PI * u)))
