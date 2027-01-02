extends Node2D

# Local identification only. Combatants, input, save coordinates and AI stay
# in board space. No player-specific turret art or numeric upgrade is applied.
const Art = preload("res://scripts/render/ArtStyle.gd")
const GOLD := Color("#ffda83")
const IVORY := Color("#fff4ce")
const INK := Color("#101922")
const ALERT := Color("#ff755e")

var faction := -1
var angle := 0.0
var gun
var chamber
var pulse := 0.0
var warning := 0.0
var _clock := 0.0
var _last_hp := 0
var _bearing := 0.0
var _fire
var _active := false
var _label := "我方"
var _motion := true


static func controlled_faction(rt) -> int:
	var mode: String = rt.formal_config.get("play_mode", "")
	if mode == "command":
		return rt.human_faction
	if mode == "lab":
		var kinds: Array = rt.ai_state.controller_kind if rt.ai_state != null else rt.formal_config.get("initial_controllers", [])
		var human := int(FactionAIState.Controller.HUMAN)
		if kinds.count(human) == 1:
			return kinds.find(human)
	return -1


static func camera_angle(offset: Vector2, square: bool) -> float:
	if offset.length_squared() < 0.01:
		return 0.0
	if square:
		# Asymmetric four-nation spawns still need an axis-aligned square.
		return snappedf(offset.angle_to(Vector2(-1, 1)), PI / 2.0)
	return offset.angle_to(Vector2.DOWN)


# Reassign presentation slots without reordering creation or RNG streams.
static func orient_slots(layout: Dictionary, rt) -> void:
	var f := controlled_faction(rt)
	if f < 0:
		return
	var count: int = rt.faction_count
	var slots := {}
	if count == 4:
		var corners := [0, 1, 3, 2]
		var order := [0, 1, 2, 3] if rt.map_id == MapRules.FOUR_NATIONS else corners
		for i in 4:
			slots[order[i]] = corners[posmod(i - order.find(f) + 3, 4)]
	else:
		# Walk the perimeter clockwise from the player's lower-left rail
		# slot. The central citadel occupies the remaining seventh slot.
		var inner := 1 if rt.map_id in [MapRules.CENTRAL_CITADEL, MapRules.ROYAL_COURT] else 0
		var sides := count - inner
		var bottom_left := count + inner - 2
		if inner == 1:
			slots[0] = bottom_left if f == 0 else 0
		for i in sides:
			var id := inner + posmod(maxi(f, inner) - inner + i, sides)
			var slot := bottom_left - 2 * i if 2 * i < sides else 1 + 2 * i - sides
			slots[id] = 0 if f == 0 and inner == 1 and i == 0 else slot
	for key in ["chamber_positions", "add_ball_button_positions"]:
		var original: Dictionary = layout[key].duplicate()
		for id in slots:
			layout[key][id] = original[slots[id]]


# The oriented seven-seat layout always leaves the local gun in slot four
# on the left. Move just that cabinet into the briefing column. The other
# slots keep their clockwise order and the arena keeps its original fit.
static func court_cabinets(slots: Dictionary, me: int, view: Vector2) -> Dictionary:
	if slots.size() != 7 or not slots.has(me):
		return {}
	var local: Rect2 = slots[me]
	var rail := local.size * 1.20
	var left := local.end.x - rail.x
	var top := INF
	for r in slots.values():
		top = minf(top, r.position.y)
	var step := (local.end.y - top - rail.y) * 0.5
	if left < 120 or step < rail.y + 4 or local.end.y > view.y - 110:
		return {}
	var hero := local.size * (LayoutCoordinator.COURT_LOCAL_HEIGHT / local.size.y)
	var center := minf(93, left * 0.5)
	var result := {}
	for id in slots:
		var r: Rect2 = slots[id]
		if id == me:
			result[id] = Rect2(Vector2(roundf(center - hero.x * 0.5), 126), hero)
		else:
			var row := roundi(3.0 * (r.position.y - top) / (local.position.y - top))
			var x := left if is_equal_approx(r.position.x, local.position.x) else r.position.x
			result[id] = Rect2(Vector2(x, top + step * row), rail)
	return result


func bind(rt, player: int, rotation_angle: float, motion: bool) -> void:
	faction = player
	angle = rotation_angle
	gun = rt.turrets.get(faction)
	_fire = rt.fire_system
	chamber = rt.chambers.get(faction)
	_motion = motion
	_active = is_instance_valid(gun) and not gun.is_destroyed
	_last_hp = gun.health if _active else 0
	_clock = 0.0
	warning = 0.0
	z_index = 14
	visible = _active
	set_process(_active)
	confirm("我方")


func confirm(label: String) -> void:
	if not _active:
		return
	_label = label
	pulse = 1.0
	queue_redraw()


func _process(delta: float) -> void:
	if not is_instance_valid(gun) or gun.is_destroyed:
		_active = false
		visible = false
		set_process(false)
		return
	if _last_hp > gun.health:
		warning = 1.0
	_last_hp = gun.health
	_clock += delta
	# Match the trial carriage on every turn so F7 cannot shift the aim pip.
	var turning: bool = _bearing != gun.rotation and gun.battlefield is Battlefield and gun.battlefield.court_art_enabled()
	if not turning and _clock < 1.0 / 30.0:
		return
	if not turning and pulse <= 0.0 and warning <= 0.0 and absf(angle_difference(_bearing, gun.rotation)) < 0.02:
		_clock = 0.0
		return
	_bearing = gun.rotation
	pulse = maxf(0.0, pulse - _clock / 1.1)
	warning = maxf(0.0, warning - _clock / 0.5)
	_clock = 0.0
	queue_redraw()


var _badge := StyleBoxFlat.new()


func _draw() -> void:
	if not _active or not is_instance_valid(gun) or gun.is_destroyed:
		return
	var animated := _motion and not Art.low_effect()
	var field: Battlefield = gun.battlefield
	var study := field.court_art_enabled()
	var tint := (Color("#d8fff8") if study else GOLD).lerp(ALERT, warning)
	var center: Vector2 = gun.global_position
	draw_set_transform(center, -angle)
	# Interrupted arcs and a hollow diamond express selection, not rank.
	var radius := float(GameConfig.TURRET_RADIUS) + 6.0
	for i in 4:
		var a := i * PI / 2.0 + 0.18
		var b := a + PI / 2.0 - 0.36
		draw_arc(Vector2.ZERO, radius, a, b, 16, INK, 4.5, true)
		draw_arc(Vector2.ZERO, radius, a, b, 16, tint, 2.1, true)
		if animated and pulse > 0.0:
			draw_arc(Vector2.ZERO, radius + 3.0 + (1.0 - pulse) * 17.0, a, b, 16, Color(IVORY, pulse), 2.0, true)
	# Board space rotates with the player. The pip follows the actual barrel,
	# including the sweep and partial turn into a coordinated attack.
	var heading := Vector2.from_angle(gun.rotation + angle)
	var tip := heading * (radius + 21.0)
	var wing := heading.orthogonal() * 6.0
	var chevron := PackedVector2Array([tip - heading * 7.0 + wing, tip, tip - heading * 7.0 - wing])
	draw_polyline(chevron, INK, 5.5, true)
	draw_polyline(chevron, tint, 2.8, true)
	var relative := (center - field.position - Vector2.ONE * field.map_pixel_size() * 0.5).rotated(angle)
	var tag := Vector2(-62 if relative.x > 80.0 else 62, 0)
	var half := Vector2(30, 12)
	if study and faction == 0 and not gun.is_auxiliary:
		# Fit between the bottom of the health bar and the southern gates.
		tag = Vector2(0, 47)
		half.y = 10
	var named: bool = study and faction != 0 and not gun.is_auxiliary and GameConfig.faction_name(faction).length() == 2
	if named:
		half.x += 20
		tag.x += signf(tag.x) * 20
	var rect := Rect2(tag - half, half * 2)
	_badge.set_corner_radius_all(7)
	_badge.bg_color = Color(INK, 0.94)
	var team := GameConfig.faction_color(faction).lightened(0.34).lerp(ALERT, warning) if study else tint
	_badge.set_border_width_all(2 if study else 1)
	_badge.border_color = team
	draw_style_box(_badge, rect)
	var diamond := tag - Vector2(half.x - 11, 0)
	draw_polyline(PackedVector2Array([diamond + Vector2.UP * 4, diamond + Vector2.RIGHT * 4,
		diamond + Vector2.DOWN * 4, diamond + Vector2.LEFT * 4, diamond + Vector2.UP * 4]), team, 1.7, true)
	var resting := "蓄火" if _fire != null and _fire.is_stockpiling(faction) else "我方"
	var caption := _label if pulse > 0.1 else resting
	if named and caption.length() <= 2:
		caption += "·" + GameConfig.faction_name(faction)
	draw_string(ThemeDB.fallback_font, tag + Vector2(20 - half.x, 6), caption,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 16, team if named else IVORY)
	# The court's isolated cabinet already marks the player. Keep the
	# corner cue for damage and confirmed actions instead of a fixed frame.
	if is_instance_valid(chamber) and (not study or warning > 0.0 or pulse > 0.0):
		var xf: Transform2D = get_global_transform_with_canvas().affine_inverse() * chamber.get_global_transform_with_canvas()
		draw_set_transform_matrix(xf)
		var s: Vector2 = chamber.chamber_size
		for p in [Vector2.ZERO, Vector2(s.x, 0), s, Vector2(0, s.y)]:
			var sign_x := 1 if p.x == 0 else -1
			var sign_y := 1 if p.y == 0 else -1
			var cue := Color(tint, maxf(warning, pulse)) if study else tint
			draw_polyline(PackedVector2Array([p + Vector2(20 * sign_x, 0), p, p + Vector2(0, 20 * sign_y)]), cue, 3.0 if study else 4.0, true)
	draw_set_transform_matrix(Transform2D.IDENTITY)
