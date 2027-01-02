extends Node2D
class_name BoardChassis

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")
const TIDE = preload("res://assets/landscape/sea.png")
const Glass = preload("res://scripts/ui/CourtGlass.gd")
var court_glass: Glass
var glass_mode := Glass.FROST
var _surf: Sprite2D
var _surf_tick := -1


func set_tide_tick(tick: int) -> void:
	if _surf != null and _surf.visible and not _low and tick != _surf_tick:
		_surf_tick = tick
		_surf.material.set_shader_parameter("seconds", float(tick) / MatchClock.TICKS_PER_SECOND)


func refresh_glass(mode: int) -> void:
	glass_mode = mode
	if _layout.has("court_column"):
		if not is_instance_valid(court_glass):
			court_glass = Glass.new()
			add_child(court_glass)
		court_glass.fit(_layout.court_column, mode)
	elif is_instance_valid(court_glass):
		court_glass.hide()
	queue_redraw()


const LEGACY_CHASSIS_ENV: String = "BALLWAR_LEGACY_CHASSIS"

# Full-screen mechanical chassis behind the board. Presentation only.
#
# Cost model: the whole chassis is a static set of draw commands issued once per
# resize. Node2D keeps them cached, so the per-frame cost is the same as any
# static sprite. Nothing here scales with bullet count, and nothing here is
# rebuilt per frame - the earlier plan to draw the chassis from scratch every
# frame would have cost more than the entire board.
#
# It is deliberately NOT a picture of the concept art: the layout comes from the
# real geometry (battlefield rect, chamber positions, control rects) so it frames
# whatever the board actually is at this grid size.
#
# V03.1 adds the assembled structure from the V02 design pack: plinth, load
# beams, side stanchions, chamber clamps, instrument tower and cable runs.
# Every rect below is derived from the authoritative layout dictionary - nothing
# is hand-tuned to one grid size, and no chamber is addressed by array order.
#
# Nothing in this file reads or writes simulation state.

const BASE_TOP := Color(0.055, 0.070, 0.095)
const BASE_BOTTOM := Color(0.028, 0.036, 0.052)
const PANEL := Color(0.085, 0.102, 0.132)
const EDGE := Color(0.30, 0.36, 0.45)
const EDGE_DIM := Color(0.16, 0.20, 0.26)
const ACCENT := Color(0.36, 0.62, 0.86)

# --- V03.1 structure tokens -------------------------------------------------
# Three material roles only, per the V02 contract: body / face / lip. No fourth
# material colour is introduced, so the chassis still reads as one machine.
const STRUCT_BODY := Color(0.062, 0.078, 0.100)
const STRUCT_FACE := Color(0.100, 0.122, 0.152)
const STRUCT_LIP := Color(0.34, 0.42, 0.52)
const STRUCT_CHANNEL := Color(0.035, 0.046, 0.060)
const STRUCT_SHADOW := Color(0.018, 0.024, 0.033, 0.92)
const BOLT_FACE := Color(0.36, 0.42, 0.51)
const GRILLE := Color(0.028, 0.036, 0.048, 0.88)

const BOTTOM_DOCK_H: float = 56.0
const DEFAULT_TOP_DOCK: float = 96.0
const FRAME_INSET: float = 14.0
const REBRACE_MIN_GAP: float = 24.0

var _size: Vector2 = Vector2.ZERO
var _board: Rect2 = Rect2()
var _chambers: Array = []
var _low: bool = false
var _layout: Dictionary = {}

# design -> screen. The board transform is a uniform scale plus a translate, so
# two numbers are enough to place any design-space rect on screen.
var _scale: float = 1.0
var _origin: Vector2 = Vector2.ZERO

# Instrumentation. read-only counters, exposed so a probe can prove the static
# structure is not rebuilt per frame: _draw() must stay at 1 per resize, and
# the only thing that re-enters it is setup() with a changed signature.
var redraw_count: int = 0
var setup_count: int = 0


func instrumentation() -> Dictionary:
	return {
		"redraw_count": redraw_count,
		"setup_count": setup_count,
		"scale": _scale,
		"origin": _origin,
	}


func setup(
	size: Vector2,
	board_rect: Rect2,
	chamber_rects: Array,
	low_effect: bool = false,
	layout: Dictionary = {}
) -> void:
	# Cheap signature. Comparing the whole layout every resize would be wasted
	# work, and the chassis only cares about which grid at which viewport.
	var sig_size: Vector2 = layout.get("viewport_size", Vector2.ZERO)
	var sig_grid: int = int(layout.get("grid_size", 0))
	var same_layout: bool = sig_size == _layout.get("viewport_size", Vector2.ZERO) \
		and sig_grid == int(_layout.get("grid_size", 0))
	if size == _size and board_rect == _board and chamber_rects == _chambers \
			and low_effect == _low and same_layout \
			and layout.get("court_frame") == _layout.get("court_frame"):
		return
	_size = size
	_board = board_rect
	_chambers = chamber_rects.duplicate()
	_low = low_effect
	_layout = layout.duplicate(true)
	if _layout.has("court_frame") and _surf == null:
		_surf = Sprite2D.new()
		_surf.centered = false
		_surf.texture = TIDE
		_surf.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		_surf.region_enabled = true
		add_child(_surf)
	if _surf != null:
		_surf.self_modulate = Color(0.75, 0.75, 0.75) if _low else Color.WHITE
		if _low:
			_surf.material = null
		elif _surf.material == null:
			_surf.material = ShaderMaterial.new()
			_surf.material.shader = preload("res://scripts/render/CourtSurf.gdshader")
			_surf_tick = -1
	refresh_glass(glass_mode)
	setup_count += 1
	_update_transform()
	queue_redraw()


func _update_transform() -> void:
	var design_board: Rect2 = _layout.get("battlefield_rect", Rect2())
	if design_board.size.x > 1.0 and _board.size.x > 1.0:
		_scale = _board.size.x / design_board.size.x
		_origin = _board.position - design_board.position * _scale
	else:
		_scale = 1.0
		_origin = Vector2.ZERO


func _draw() -> void:
	if _surf != null:
		_surf.hide()
	if _size.x <= 1.0 or _size.y <= 1.0:
		return
	redraw_count += 1
	var legacy_env: String = OS.get_environment(LEGACY_CHASSIS_ENV).strip_edges().to_lower()
	if ArtStyle.legacy_style_enabled() or legacy_env == "1" or legacy_env == "true":
		_draw_legacy()
		return
	if ArtStyle.miniature_enabled():
		_draw_miniature()
		if _layout.has("court_column") and glass_mode == Glass.MATTE:
			var paper := StyleBoxFlat.new()
			paper.bg_color = Color("#101e29")
			paper.set_corner_radius_all(7)
			draw_style_box(paper, _layout.court_column)
		return
	_draw_legacy()


# V07-2 miniature sandbox chassis. One calm background ramp, a soft rounded
# table mat, one board well and quiet trays behind the chambers. No stanchions,
# vents, bolts, cable runs or instrument tower: the battlefield is the subject.
func _draw_miniature() -> void:
	var bands: int = 16
	var h: float = _size.y / float(bands)
	for i in bands:
		var t: float = float(i) / float(maxi(1, bands - 1))
		draw_rect(Rect2(0.0, float(i) * h, _size.x, h + 1.0), ArtStyle.BG_TOP.lerp(ArtStyle.BG_BOTTOM, t))
	if _low:
		_draw_miniature_flat()
		return

	# Fine survey grid engraved on the outer desk, under the playing surface.
	for x in range(0, int(_size.x), 24):
		draw_line(Vector2(x, 0), Vector2(x, _size.y), Color(0.63, 0.74, 0.78, 0.047))
	for y in range(0, int(_size.y), 24):
		draw_line(Vector2(0, y), Vector2(_size.x, y), Color(0.63, 0.74, 0.78, 0.047))
		for x in range(24, int(_size.x), 96):
			if y % 96 == 0:
				draw_line(Vector2(x - 3, y), Vector2(x + 3, y), Color(0.75, 0.8, 0.84, 0.21))
				draw_line(Vector2(x, y - 3), Vector2(x, y + 3), Color(0.75, 0.8, 0.84, 0.21))
	var mat: Rect2 = _miniature_mat_rect()
	if mat.size.x > 40.0 and mat.size.y > 40.0:
		var mat_style := StyleBoxFlat.new()
		mat_style.bg_color = ArtStyle.TABLE_MAT
		mat_style.border_color = Color(ArtStyle.TABLE_EDGE, 0.85)
		mat_style.set_border_width_all(1)
		mat_style.set_corner_radius_all(12)
		mat_style.shadow_color = Color(0.0, 0.0, 0.0, 0.30)
		mat_style.shadow_size = 18
		mat_style.shadow_offset = Vector2(0.0, 8.0)
		draw_style_box(mat_style, mat)
		_draw_fittings(mat)

	# Quiet rounded trays under the two chamber columns. These only group the
	# side devices; they never frame the board like machinery.
	for side in 2:
		var tray: Rect2 = _miniature_side_tray_rect(side)
		if tray.size.x <= 30.0 or tray.size.y <= 40.0:
			continue
		var tray_style := StyleBoxFlat.new()
		tray_style.bg_color = Color(0.105, 0.140, 0.180, 0.72)
		tray_style.border_color = Color(0.20, 0.26, 0.33, 0.85)
		tray_style.set_border_width_all(1)
		tray_style.set_corner_radius_all(9)
		draw_style_box(tray_style, tray)

	# Board well: soft recessed plate. Its rounded rim stays visible around a
	# square board and reads as the dark base outside polygon map masks.
	var well: Rect2 = _board.grow(7.0)
	if well.size.x > 20.0 and well.size.y > 20.0:
		var well_style := StyleBoxFlat.new()
		well_style.bg_color = ArtStyle.BOARD_BASE
		well_style.border_color = ArtStyle.BOARD_EDGE
		well_style.set_border_width_all(2)
		well_style.set_corner_radius_all(13)
		well_style.shadow_color = Color(0.0, 0.0, 0.0, 0.42)
		well_style.shadow_size = 14
		well_style.shadow_offset = Vector2(0.0, 6.0)
		draw_style_box(well_style, well)
		if _layout.has("court_frame"):
			_draw_coast(_layout.court_frame)
		else:
			_draw_well_ticks()

	# Bottom scrim keeps the war-event line readable without a metal dock.
	draw_rect(Rect2(0.0, _size.y - 46.0, _size.x, 46.0), Color(0.03, 0.05, 0.07, 0.22))


func _draw_coast(frame: Rect2) -> void:
	# The square frame and the fitted recess have different aspect ratios.
	# Crop in board space to keep the shoreline registered at any window size.
	var ratio := frame.size.x / TIDE.get_width()
	var span := TIDE.get_size() * ratio
	var image := Rect2(frame.get_center() - span * 0.5, span)
	var visible_area := image.intersection(_board)
	if visible_area.has_area():
		var uv := Rect2((visible_area.position - image.position) / ratio, visible_area.size / ratio)
		_surf.region_rect = uv
		_surf.position = visible_area.position
		_surf.scale = Vector2.ONE * ratio
		_surf.show()


func _draw_well_ticks() -> void:
	for i in range(1, 80):
		var t := i / 80.0
		var length := 4.0 if i % 5 == 0 else 1.8
		var color := Color("#c9ac77") if i % 5 == 0 else Color("#667883")
		for side in [-1, 1]:
			var a := _board.get_center() + _board.size * Vector2(t - 0.5, side * 0.5)
			var b := _board.get_center() + _board.size * Vector2(side * 0.5, t - 0.5)
			draw_line(a + Vector2(0, side), a + Vector2(0, side * (length + 1)), color)
			draw_line(b + Vector2(side, 0), b + Vector2(side * (length + 1), 0), color)


func _draw_fittings(mat: Rect2) -> void:
	var brass := Color("#ad9264")
	for x in [-1, 1]:
		for y in [-1, 1]:
			var corner := mat.get_center() - mat.size * Vector2(x, y) * 0.5
			var dx := Vector2(x, 0)
			var dy := Vector2(0, y)
			var rail := PackedVector2Array([corner + dx * 4 + dy * 54, corner + dx * 4 + dy * 11,
				corner + dx * 11 + dy * 4, corner + dx * 58 + dy * 4])
			draw_polyline(rail, Color("#10171b"), 5)
			draw_polyline(rail, brass, 2)
			_bolt(corner + (dx + dy) * 11, 2.8)
		var spine := mat.get_center() - Vector2(x * (mat.size.x * 0.5 - 5), 0)
		draw_line(spine + Vector2.UP * (mat.size.y * 0.5 - 60), spine + Vector2.DOWN * (mat.size.y * 0.5 - 60), Color("#485660"), 1.0)


func _draw_miniature_flat() -> void:
	var mat: Rect2 = _miniature_mat_rect()
	if mat.size.x > 40.0 and mat.size.y > 40.0:
		draw_style_box(_flat_style(ArtStyle.TABLE_MAT, ArtStyle.TABLE_EDGE, 22), mat)
	var well: Rect2 = _board.grow(6.0)
	if well.size.x > 20.0 and well.size.y > 20.0:
		draw_style_box(_flat_style(ArtStyle.BOARD_BASE, ArtStyle.BOARD_EDGE, 12), well)
		if _layout.has("court_frame"):
			_draw_coast(_layout.court_frame)
	for side in 2:
		var tray: Rect2 = _miniature_side_tray_rect(side)
		if tray.size.x > 30.0 and tray.size.y > 40.0:
			draw_rect(tray, Color(0.11, 0.15, 0.19, 0.72), true)


func _flat_style(bg: Color, border: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	return style


func _miniature_mat_rect() -> Rect2:
	# The dock already frames the cabinet and the arena separately.
	if _layout.has("court_column") or _layout.get("field_desk", false):
		return Rect2()
	var union := Rect2(_board.position, _board.size)
	var positions: Dictionary = _layout.get("chamber_positions", {})
	for fid in positions.keys():
		var ch: Rect2 = _chamber_screen(int(fid))
		if ch.size.x > 0.0:
			union = union.merge(ch)
	var btn_positions: Dictionary = _layout.get("add_ball_button_positions", {})
	var btn_size: Vector2 = _layout.get("add_ball_button_size", Vector2.ZERO)
	for fid in btn_positions.keys():
		var pos: Vector2 = btn_positions[fid]
		if btn_size.x > 0.0 and pos != Vector2.ZERO:
			union = union.merge(Rect2(_origin + pos * _scale, btn_size * _scale))
	if union.size.x <= 0.0 or union.size.y <= 0.0:
		union = Rect2(Vector2(_size.x * 0.1, 96.0), Vector2(_size.x * 0.8, _size.y - 150.0))
	var mat: Rect2 = union.grow(20.0)
	mat.position.x = maxf(8.0, mat.position.x)
	mat.position.y = maxf(8.0, mat.position.y)
	mat.end.x = minf(_size.x - 8.0, mat.end.x)
	mat.end.y = minf(_size.y - 8.0, mat.end.y)
	return mat


func _miniature_side_tray_rect(side: int) -> Rect2:
	var fids: Array = _side_factions(side)
	var out := Rect2()
	var first: bool = true
	for fid in fids:
		var ch: Rect2 = _chamber_screen(fid)
		if ch.size.x > 0.0:
			out = ch if first else out.merge(ch)
			first = false
		var btn: Rect2 = _button_screen(fid)
		if btn.size.x > 0.0:
			out = btn if first else out.merge(btn)
			first = false
	if first:
		return Rect2()
	out = out.grow(12.0)
	out.position.x = maxf(6.0, out.position.x)
	out.position.y = maxf(6.0, out.position.y)
	out.end.x = minf(_size.x - 6.0, out.end.x)
	out.end.y = minf(_size.y - 6.0, out.end.y)
	return out


func _draw_legacy() -> void:
	_draw_base()
	# Dock strips first, structure second. The strips are a translucent wash over
	# the whole width; drawing them on top hazed the top 80 px of both
	# stanchions and cut them off with a horizontal seam. Hardware sits in front
	# of the HUD backing, not behind it.
	if not _low:
		_draw_hud_docks()
	else:
		_draw_hud_docks_flat()
	# Structure after the backing: the arena must always read as sitting on it.
	# Load-bearing layers are drawn in both quality tiers; only the hardware
	# detail between them is dropped for low effect.
	_draw_plinth()
	_draw_side_structure()
	_draw_load_beams()
	_draw_support_brackets()
	_draw_instrument_tower()
	_draw_clamps()
	_draw_wiring()
	if not _low:
		_draw_stanchion_hardware()
		_draw_tower_hardware()
		_draw_board_recess()
	else:
		_draw_board_recess_flat()


# ---------------------------------------------------------------- primitives
func _chamfered(r: Rect2, c: float) -> PackedVector2Array:
	var c2: float = minf(c, minf(r.size.x, r.size.y) * 0.45)
	return PackedVector2Array([
		Vector2(r.position.x + c2, r.position.y),
		Vector2(r.end.x - c2, r.position.y),
		Vector2(r.end.x, r.position.y + c2),
		Vector2(r.end.x, r.end.y - c2),
		Vector2(r.end.x - c2, r.end.y),
		Vector2(r.position.x + c2, r.end.y),
		Vector2(r.position.x, r.end.y - c2),
		Vector2(r.position.x, r.position.y + c2),
	])


func _plate(r: Rect2, chamfer: float, body: Color, lip: Color) -> void:
	if r.size.x <= 2.0 or r.size.y <= 2.0:
		return
	var pts: PackedVector2Array = _chamfered(r, chamfer)
	draw_colored_polygon(pts, body)
	var closed: PackedVector2Array = pts.duplicate()
	closed.append(pts[0])
	draw_polyline(closed, lip, 1.0, true)


func _bolt(p: Vector2, radius: float = 2.6) -> void:
	draw_circle(p, radius, BOLT_FACE)
	draw_circle(p + Vector2(radius * 0.22, radius * 0.3), radius * 0.45, Color(0.0, 0.0, 0.0, 0.6))


func _louver(r: Rect2, slats: int) -> void:
	# A vent reads as dark grooves cut into a lit plate, not as a black box.
	# Earlier version filled the block with the groove colour, so both layers
	# were within 4/255 of each other and the whole thing flattened to a slab.
	if r.size.x <= 6.0 or r.size.y <= 6.0:
		return
	draw_rect(r, STRUCT_FACE)
	draw_line(Vector2(r.position.x, r.position.y), Vector2(r.end.x, r.position.y), Color(STRUCT_LIP, 0.45), 1.0)
	draw_rect(r, Color(EDGE, 0.35), false, 1.0)
	var step: float = (r.size.y - 4.0) / float(slats + 1)
	for i in slats:
		var y: float = r.position.y + 2.0 + step * float(i + 1)
		draw_rect(Rect2(r.position.x + 4.0, y, r.size.x - 8.0, 2.0), STRUCT_CHANNEL)
		draw_rect(Rect2(r.position.x + 4.0, y + 2.0, r.size.x - 8.0, 1.0), Color(STRUCT_LIP, 0.18))


# ------------------------------------------------------------------ geometry
func _chamber_design(fid: int) -> Rect2:
	if _layout.has("court_cabinets"):
		return _layout.court_cabinets.get(fid, Rect2())
	# Authoritative: keyed by faction, never by array order.
	var positions: Dictionary = _layout.get("chamber_positions", {})
	var pos: Vector2 = positions.get(fid, Vector2.ZERO)
	if pos == Vector2.ZERO:
		return Rect2()
	return Rect2(pos, _layout.get("chamber_size", Vector2.ZERO))


func _chamber_screen(fid: int) -> Rect2:
	var d: Rect2 = _chamber_design(fid)
	if d.size.x <= 0.0:
		return Rect2()
	return Rect2(_origin + d.position * _scale, d.size * _scale)


func _button_screen(fid: int) -> Rect2:
	if _layout.get("field_desk", false) and _layout.get("hide_add_ball_buttons", false):
		return Rect2()
	# The +ball buttons are re-positioned by the same board transform in Main,
	# so a layout position maps to the screen exactly like a chamber does.
	# Every consumer goes through this helper (recess, socket pad, collision
	# tests) so they can never disagree about where a button actually is.
	var positions: Dictionary = _layout.get("add_ball_button_positions", {})
	var pos: Vector2 = positions.get(fid, Vector2.ZERO)
	var bs: Vector2 = _layout.get("add_ball_button_size", Vector2.ZERO)
	if pos == Vector2.ZERO or bs.x <= 1.0:
		return Rect2()
	return Rect2(_origin + pos * _scale, bs * _scale)


func _side_factions(side: int) -> Array:
	if _layout.get("field_desk", false):
		var column := []
		for id in _layout.chamber_positions:
			if (_chamber_screen(id).get_center().x < _board.get_center().x) == (side == 0):
				column.append(id)
		return column
	if _layout.has("court_cabinets"):
		var ids := []
		for id in _layout.court_cabinets:
			var rect: Rect2 = _layout.court_cabinets[id]
			if id != _layout.docked_faction and (rect.get_center().x < _board.get_center().x) == (side == 0):
				ids.append(id)
		return ids
	# Left stanchion braces the left column, right stanchion the right column.
	if side == 0:
		return [GameConfig.Faction.BLUE, GameConfig.Faction.GREEN]
	return [GameConfig.Faction.RED, GameConfig.Faction.YELLOW]


func _button_rects_on(side: int) -> Array:
	var out: Array = []
	for fid in _side_factions(side):
		var r: Rect2 = _button_screen(fid)
		if r.size.x > 0.0:
			out.append(r)
	return out


func _hits_any_button(r: Rect2, pad: float = 0.0) -> bool:
	# Buttons are interaction, structure is decoration: whenever the two
	# collide, the structure yields. Used to drop vents, bolts and ribs that
	# would otherwise be cut by a button.
	for fid in [GameConfig.Faction.BLUE, GameConfig.Faction.RED,
			GameConfig.Faction.GREEN, GameConfig.Faction.YELLOW]:
		var b: Rect2 = _button_screen(fid)
		if b.size.x > 0.0 and r.intersects(b.grow(pad)):
			return true
	return false


func _top_dock() -> float:
	# Bottom edge of the top HUD panel. Everything structural starts below this
	# so the side panels never run behind the top bar.
	var hud: Dictionary = _layout.get("hud_positions", {})
	var top_panel: Rect2 = hud.get("top_panel_rect", Rect2())
	if top_panel.size.y > 1.0:
		return top_panel.end.y + 6.0
	return DEFAULT_TOP_DOCK


func _bottom_dock() -> float:
	return _size.y - BOTTOM_DOCK_H


func _plinth_rect() -> Rect2:
	# Adaptive base: its top edge follows the battlefield's bottom edge, so a
	# small map (grid 10) gets a deep plinth and a large map gets whatever
	# sliver is left before the bottom HUD. The earlier version used maxf(),
	# which always snapped the plinth to the bottom rail and left the gap under
	# a small arena empty - the opposite of "adapt to the board".
	#
	# Overlap with the arena is harmless: board_root is a CanvasLayer above this
	# node, so anything tucked behind the board is simply not visible.
	var dock: float = _bottom_dock()
	var top: float = minf(_board.end.y + 10.0, dock - 8.0)
	# Ruling: the plinth carries the machine and closes the frame; it must not
	# grow with the arena. Hard ceiling at 84 px, bottom edge fixed, 8 px floor
	# kept. Only grid 10 was ever thicker than that, so nothing else moves.
	top = maxf(top, dock - 84.0)
	return Rect2(Vector2(FRAME_INSET, top), Vector2(_size.x - FRAME_INSET * 2.0, dock - top))


func _panel_width(side: int) -> float:
	# The panel must clear three things: the centred top HUD, the board margin,
	# and the chamber it braces against. The earlier version only checked the
	# first two, so at 1120 the panel ran 9 px into the chamber.
	var hud: Dictionary = _layout.get("hud_positions", {})
	var top_panel: Rect2 = hud.get("top_panel_rect", Rect2())
	var limit: float
	if side == 0:
		limit = _board.position.x - 18.0
		if top_panel.size.x > 1.0:
			limit = minf(limit, top_panel.position.x - 10.0)
		var ch: Rect2 = _chamber_screen(GameConfig.Faction.BLUE)
		if ch.size.x > 0.0:
			limit = minf(limit, ch.position.x)
	else:
		limit = _size.x - _board.end.x - 18.0
		if top_panel.size.x > 1.0:
			limit = minf(limit, _size.x - top_panel.end.x - 10.0)
		var ch: Rect2 = _chamber_screen(GameConfig.Faction.RED)
		if ch.size.x > 0.0:
			limit = minf(limit, _size.x - ch.end.x)
	var band: float = limit - FRAME_INSET
	if band < 24.0:
		return 0.0
	# Corridor stays open on purpose: it is where the brace ribs live, and it
	# keeps small maps from being walled in.
	var corridor: float = clampf(band * 0.20, 12.0, 44.0)
	return maxf(0.0, band - corridor)


func _side_panel_width() -> float:
	return _panel_width(0)


func _structure_thickness() -> float:
	return clampf(_side_panel_width() * 0.08, 10.0, 22.0)


# ------------------------------------------------------------------- drawing
func _draw_base() -> void:
	# Vertical ramp made of a handful of bands: cheap, static, and enough to stop
	# the background reading as flat black.
	var bands: int = 14
	var h: float = _size.y / float(bands)
	for i in bands:
		var t: float = float(i) / float(bands - 1)
		draw_rect(Rect2(0.0, h * float(i), _size.x, h + 1.0), BASE_TOP.lerp(BASE_BOTTOM, t))
	if _low:
		return
	var y: float = 0.0
	while y < _size.y:
		draw_line(Vector2(0.0, y), Vector2(_size.x, y), Color(1.0, 1.0, 1.0, 0.014), 1.0)
		y += 48.0


func _draw_plinth() -> void:
	# The base everything lands on. Its height follows the gap between the board
	# and the bottom dock, so grid 10 gets a deep plinth and grid 50/60 get a
	# rail instead of nothing.
	var r: Rect2 = _plinth_rect()
	if r.size.y < 6.0:
		return
	draw_rect(r, STRUCT_BODY)
	draw_rect(Rect2(r.position.x, r.position.y, r.size.x, 3.0), STRUCT_FACE)
	draw_line(Vector2(r.position.x, r.position.y), Vector2(r.end.x, r.position.y), STRUCT_LIP, 1.0)
	draw_rect(Rect2(r.position.x, r.end.y - 3.0, r.size.x, 3.0), STRUCT_SHADOW)
	if _low:
		return
	var bays: int = 6
	for i in range(1, bays):
		var x: float = r.position.x + r.size.x * float(i) / float(bays)
		draw_line(Vector2(x, r.position.y + 4.0), Vector2(x, r.end.y - 3.0), Color(EDGE_DIM, 0.55), 1.0)
	for i in bays:
		var x: float = r.position.x + r.size.x * (float(i) + 0.5) / float(bays)
		draw_rect(Rect2(x - 9.0, r.end.y - 4.0, 18.0, 4.0), STRUCT_CHANNEL)


func _panel_rect(side: int, w: float) -> Rect2:
	var top: float = FRAME_INSET
	var bottom: float = _plinth_rect().position.y
	var x: float = FRAME_INSET if side == 0 else _size.x - FRAME_INSET - w
	return Rect2(Vector2(x, top), Vector2(w, maxf(0.0, bottom - top)))


func _draw_side_structure() -> void:
	# Two stanchions that carry the machine. The old chassis already had plain
	# armour strips here; this replaces them with a face plate, a recessed
	# channel and a foot that lands on the plinth.
	var w: float = _side_panel_width()
	if w < 40.0:
		return
	for side in 2:
		var panel: Rect2 = _panel_rect(side, w)
		if panel.size.y < 80.0:
			continue
		_plate(panel, 12.0, STRUCT_BODY, Color(EDGE_DIM, 0.85))

		var face := Rect2(
			Vector2(panel.position.x + 8.0, panel.position.y + 10.0),
			Vector2(panel.size.x - 18.0, panel.size.y - 26.0)
		)
		if face.size.x <= 24.0:
			continue
		_plate(face, 8.0, STRUCT_FACE, Color(EDGE, 0.40))
		var ch_w: float = clampf(face.size.x * 0.22, 10.0, 46.0)
		var ch_x: float = face.position.x + (face.size.x - ch_w) * 0.5
		draw_rect(Rect2(ch_x, face.position.y + 12.0, ch_w, face.size.y - 24.0), STRUCT_CHANNEL)
		draw_line(
			Vector2(ch_x, face.position.y + 12.0),
			Vector2(ch_x, face.end.y - 12.0),
			Color(EDGE_DIM, 0.8), 1.0
		)

		# Button socket. At 1120 the +ball button has nowhere else to go and
		# necessarily overlaps the stanchion; instead of pretending the panel is
		# not there, cut a recess for it, so the button reads as docked into a
		# machined socket instead of straddling an edge.
		for b in _button_rects_on(side):
			if not b.intersects(face):
				continue
			# 12 px collar: the button covers the middle, so the reveal ring is the
			# only part that can carry the read. Dark collar + shadow along the
			# top + lit lip along the bottom = a pocket cut into the plate.
			var hole: Rect2 = b.grow(12.0)
			draw_rect(hole, STRUCT_BODY)
			draw_rect(hole, Color(STRUCT_LIP, 0.30), false, 1.0)
			draw_line(
				Vector2(hole.position.x + 1.0, hole.position.y + 2.0),
				Vector2(hole.end.x - 1.0, hole.position.y + 2.0),
				STRUCT_SHADOW, 3.0
			)
			draw_line(
				Vector2(hole.position.x + 1.0, hole.end.y - 1.0),
				Vector2(hole.end.x - 1.0, hole.end.y - 1.0),
				Color(STRUCT_LIP, 0.45), 1.0
			)

		# Foot block where the stanchion meets the base.
		draw_rect(
			Rect2(panel.position.x + 4.0, panel.end.y - 8.0, panel.size.x - 8.0, 8.0),
			STRUCT_FACE
		)
		draw_line(
			Vector2(panel.position.x + 4.0, panel.end.y - 8.0),
			Vector2(panel.end.x - 4.0, panel.end.y - 8.0),
			Color(STRUCT_LIP, 0.7), 1.0
		)


func _draw_stanchion_hardware() -> void:
	var w: float = _side_panel_width()
	if w < 40.0:
		return
	for side in 2:
		var panel: Rect2 = _panel_rect(side, w)
		if panel.size.y < 80.0:
			continue
		var inner: float = panel.position.x + 8.0
		var inner_end: float = panel.end.x - 10.0
		var bay_w: float = minf(inner_end - inner - 12.0, w * 0.62)
		if bay_w > 26.0:
			var bay_x: float = inner + (inner_end - inner - bay_w) * 0.5
			var bay_h: float = clampf(panel.size.y * 0.115, 34.0, 62.0)
			for frac in [0.16, 0.84]:
				var bay_y: float = panel.position.y + panel.size.y * float(frac) - (bay_h * 0.5 if frac > 0.5 else 0.0)
				var vent := Rect2(bay_x, bay_y, bay_w, bay_h)
				# A vent is functional hardware: never let a button cut it.
				if _hits_any_button(vent, 6.0):
					continue
				_louver(vent, 5)
				draw_rect(vent, Color(EDGE, 0.45), false, 1.0)
		for p in [
			Vector2(inner + 6.0, panel.position.y + 22.0),
			Vector2(inner_end - 4.0, panel.position.y + 22.0),
			Vector2(inner + 6.0, panel.end.y - 22.0),
			Vector2(inner_end - 4.0, panel.end.y - 22.0),
		]:
			if _hits_any_button(Rect2(p - Vector2(4.0, 4.0), Vector2(8.0, 8.0)), 2.0):
				continue
			_bolt(p)
		var edge_x: float = panel.end.x - 2.0 if side == 0 else panel.position.x + 2.0
		draw_line(
			Vector2(edge_x, panel.position.y + 26.0),
			Vector2(edge_x, panel.end.y - 26.0),
			Color(STRUCT_LIP, 0.22), 2.0
		)


func _draw_load_beams() -> void:
	# Vertical beams at the chamber columns. They sit behind the chambers, so
	# what shows is the run above the top chamber and below the bottom one -
	# exactly the "frame to base" span the structure was missing.
	var thick: float = _structure_thickness()
	var top: float = _top_dock()
	var bottom: float = _plinth_rect().position.y
	if bottom - top < 60.0:
		return
	var columns: Array = []
	for fid in [GameConfig.Faction.BLUE, GameConfig.Faction.RED]:
		var r: Rect2 = _chamber_screen(fid)
		if r.size.x <= 0.0:
			continue
		var cx: float = r.position.x + r.size.x * 0.5
		if columns.size() == 0 or absf(float(columns[0]) - cx) > 2.0:
			columns.append(cx)
	for cx in columns:
		var r := Rect2(Vector2(float(cx) - thick * 0.5, top), Vector2(thick, bottom - top))
		draw_rect(r, STRUCT_FACE)
		draw_line(Vector2(r.position.x, r.position.y), Vector2(r.position.x, r.end.y), Color(EDGE_DIM, 0.9), 1.0)
		draw_line(Vector2(r.end.x, r.position.y), Vector2(r.end.x, r.end.y), Color(EDGE_DIM, 0.9), 1.0)
		draw_rect(Rect2(float(cx) - thick * 0.95, bottom - 7.0, thick * 1.9, 7.0), STRUCT_FACE)
		if not _low:
			draw_line(
				Vector2(float(cx) - thick * 0.95, bottom - 7.0),
				Vector2(float(cx) + thick * 0.95, bottom - 7.0),
				Color(STRUCT_LIP, 0.55), 1.0
			)


func _draw_support_brackets() -> void:
	# Horizontal bracing between each stanchion and its chamber column: two per
	# chamber, above and below the add-ball button, so the gap reads as a braced
	# span instead of a hole. Skipped when the gap is too small to matter - small
	# maps keep their breathing room on purpose.
	var w: float = _side_panel_width()
	if w < 40.0:
		return
	var thick: float = _structure_thickness()
	var bottom_limit: float = _plinth_rect().position.y
	var top_limit: float = _top_dock()

	for side in 2:
		var panel_edge: float = (FRAME_INSET + w) if side == 0 else (_size.x - FRAME_INSET - w)
		for fid in [GameConfig.Faction.BLUE, GameConfig.Faction.GREEN] if side == 0 \
				else [GameConfig.Faction.RED, GameConfig.Faction.YELLOW]:
			var ch: Rect2 = _chamber_screen(fid)
			if ch.size.x <= 0.0:
				continue
			var chamber_edge: float = ch.end.x if side == 0 else ch.position.x
			var gap: float = absf(chamber_edge - panel_edge)
			if gap < REBRACE_MIN_GAP:
				continue
			var x0: float = minf(panel_edge, chamber_edge)
			for frac in [0.26, 0.74]:
				var y: float = ch.position.y + ch.size.y * float(frac)
				if y < top_limit or y + thick > bottom_limit:
					continue
				var bar := Rect2(Vector2(x0, y - thick * 0.5), Vector2(gap, thick))
				if _hits_any_button(bar, 6.0):
					continue
				draw_rect(bar, STRUCT_FACE)
				draw_line(
					Vector2(bar.position.x, bar.position.y),
					Vector2(bar.end.x, bar.position.y),
					Color(STRUCT_LIP, 0.30), 1.0
				)
				draw_line(
					Vector2(bar.position.x, bar.end.y),
					Vector2(bar.end.x, bar.end.y),
					STRUCT_SHADOW, 1.0
				)
				# Gusset at BOTH ends. With only the chamber-side chord the rib
				# read as a stick poking out of the panel; a matching plate on
				# the stanchion side makes it a braced span between two members.
				var chord: float = minf(thick * 1.6, gap * 0.32)
				for end_x in [bar.position.x, bar.end.x - chord]:
					draw_rect(
						Rect2(float(end_x), y - thick * 0.5 - chord * 0.5, chord, thick + chord),
						STRUCT_BODY
					)
					draw_rect(
						Rect2(float(end_x), y - thick * 0.5 - chord * 0.5, chord, thick + chord),
						Color(EDGE_DIM, 0.85), false, 1.0
					)


func _instrument_tower_rect() -> Rect2:
	var w: float = _side_panel_width()
	if w < 40.0:
		return Rect2()
	var sides: Dictionary = _layout.get("side_button_positions", {})
	var side_size: Vector2 = _layout.get("side_button_size", Vector2.ZERO)
	if side_size.x <= 1.0 or sides.is_empty():
		return Rect2()
	var exit_pos: Vector2 = sides.get("exit", Vector2.ZERO)
	if exit_pos == Vector2.ZERO:
		return Rect2()
	var top: float = _origin.y + (exit_pos.y + side_size.y) * _scale + 10.0
	var bottom: float = _plinth_rect().position.y
	if bottom - top < 60.0:
		return Rect2()
	var x: float = _size.x - FRAME_INSET - w + 8.0
	# Same rule on the right side: the tower's face plate must not be cut by a
	# button, so push its inner edge outward until it clears every button that
	# shares its vertical span. If that leaves no usable body, drop the tower
	# rather than draw a sliver.
	for b in _button_rects_on(1):
		if b.end.y <= top or b.position.y >= bottom:
			continue
		x = maxf(x, b.end.x + 10.0)
	if _size.x - FRAME_INSET - x < 44.0:
		return Rect2()
	return Rect2(Vector2(x, top), Vector2(_size.x - FRAME_INSET - x, bottom - top))


func _draw_instrument_tower() -> void:
	# Body of the tower, drawn in both tiers. It also closes the gap the review
	# flagged: an adapter plate joins it to the bottom of the button dock.
	var tower: Rect2 = _instrument_tower_rect()
	if tower.size.x <= 8.0:
		return
	_plate(tower, 8.0, STRUCT_FACE, Color(EDGE, 0.40))
	draw_rect(Rect2(tower.position.x + 6.0, tower.position.y - 10.0, tower.size.x - 12.0, 10.0), STRUCT_BODY)
	draw_line(
		Vector2(tower.position.x + 6.0, tower.position.y - 10.0),
		Vector2(tower.end.x - 6.0, tower.position.y - 10.0),
		Color(STRUCT_LIP, 0.35), 1.0
	)


func _draw_tower_hardware() -> void:
	# Neutral hardware indicators only - no invented live values.
	var tower: Rect2 = _instrument_tower_rect()
	if tower.size.x <= 8.0 or tower.size.y < 90.0:
		return
	# Narrow towers cannot carry four indicator columns; drop to 3 or 2 rather
	# than let the dots touch.
	var cols: int = 4 if tower.size.x >= 108.0 else (3 if tower.size.x >= 78.0 else 2)
	var head := Rect2(Vector2(tower.position.x + 8.0, tower.position.y + 10.0),
			Vector2(tower.size.x - 16.0, 44.0))
	draw_rect(head, STRUCT_BODY)
	draw_rect(head, Color(EDGE, 0.45), false, 1.0)
	for k in cols:
		var cx: float = head.position.x + head.size.x * (float(k) + 0.5) / float(cols)
		draw_line(Vector2(cx, head.position.y + 6.0), Vector2(cx, head.position.y + 20.0), Color(EDGE, 0.7), 1.5)
		draw_circle(Vector2(cx, head.position.y + 30.0), 2.2, Color(EDGE_DIM, 0.95))

	if tower.size.y > 190.0:
		var rows_y: float = head.end.y + 14.0
		for row in 2:
			for k in cols:
				var cx: float = head.position.x + head.size.x * (float(k) + 0.5) / float(cols)
				draw_circle(Vector2(cx, rows_y + float(row) * 14.0), 2.2, Color(EDGE, 0.55))

	var grille_y: float = head.end.y + 46.0
	if tower.end.y - grille_y > 60.0:
		_louver(Rect2(tower.position.x + 10.0, grille_y, tower.size.x - 20.0, 34.0), 4)
		for k in 2:
			var cx: float = tower.position.x + tower.size.x * (0.36 + 0.28 * float(k))
			draw_line(Vector2(cx, grille_y), Vector2(cx, tower.end.y - 12.0), Color(EDGE_DIM, 0.75), 2.0)

	if tower.size.y > 120.0:
		_louver(Rect2(tower.position.x + 10.0, tower.end.y - 52.0, tower.size.x - 20.0, 40.0), 5)


func _draw_clamps() -> void:
	# Collar on each chamber's outer edge plus a socket pad under each add-ball
	# button. This is what attaches the button to the machine instead of leaving
	# it floating next to the chamber.
	var buttons: Dictionary = _layout.get("add_ball_button_positions", {})
	var button_size: Vector2 = _layout.get("add_ball_button_size", Vector2.ZERO)
	if button_size.x <= 1.0 or buttons.is_empty():
		return

	for fid in [GameConfig.Faction.BLUE, GameConfig.Faction.RED,
			GameConfig.Faction.GREEN, GameConfig.Faction.YELLOW]:
		var ch: Rect2 = _chamber_screen(fid)
		var btn: Rect2 = _button_screen(fid)
		if ch.size.x <= 0.0 or btn.size.x <= 0.0:
			continue
		var left_side: bool = fid == GameConfig.Faction.BLUE or fid == GameConfig.Faction.GREEN

		# Socket pad: the button is bolted to a plate, not hovering.
		var pad := btn.grow(3.0)
		draw_rect(pad, STRUCT_BODY)
		draw_rect(pad, Color(EDGE_DIM, 0.9), false, 1.0)

		var chamber_edge: float = ch.end.x if left_side else ch.position.x
		var button_edge: float = btn.end.x if left_side else btn.position.x
		var x0: float = minf(chamber_edge, button_edge)
		var x1: float = maxf(chamber_edge, button_edge)
		var mid_y: float = btn.position.y + btn.size.y * 0.5
		if x1 - x0 > 2.0:
			draw_rect(Rect2(x0, mid_y - 9.0, x1 - x0, 18.0), STRUCT_FACE)
			draw_line(Vector2(x0, mid_y - 9.0), Vector2(x1, mid_y - 9.0), Color(STRUCT_LIP, 0.35), 1.0)

		var collar_w: float = 15.0
		var collar_x: float = (ch.position.x - collar_w + 3.0) if left_side else (ch.end.x - 3.0)
		var collar := Rect2(collar_x, mid_y - 18.0, collar_w, 36.0)
		draw_rect(collar, STRUCT_FACE)
		draw_rect(collar, Color(EDGE, 0.6), false, 1.0)
		if not _low:
			_bolt(Vector2(collar_x + collar_w * 0.5, mid_y - 12.0), 2.2)
			_bolt(Vector2(collar_x + collar_w * 0.5, mid_y + 12.0), 2.2)


func _draw_wiring() -> void:
	# Four cable runs, one per chamber: leave the chamber base, drop along the
	# column, run to the nearest stanchion foot. Kept in low effect as a single
	# flat stroke - the ruling keeps the base runs and drops only extras.
	var w: float = _side_panel_width()
	if w < 40.0:
		return
	var base_y: float = _plinth_rect().position.y - 5.0
	var colour := Color(EDGE, 0.42) if not _low else Color(EDGE_DIM, 0.55)

	for side in 2:
		var target_x: float = (FRAME_INSET + w * 0.5) if side == 0 else (_size.x - FRAME_INSET - w * 0.5)
		var fids: Array = [GameConfig.Faction.BLUE, GameConfig.Faction.GREEN] if side == 0 \
			else [GameConfig.Faction.RED, GameConfig.Faction.YELLOW]
		for k in fids.size():
			var ch: Rect2 = _chamber_screen(fids[k])
			if ch.size.x <= 0.0:
				continue
			var start := Vector2(ch.position.x + ch.size.x * 0.5, ch.end.y - 2.0)
			if start.y >= base_y - 4.0:
				continue
			var lane: float = -3.0 if k == 0 else 3.0
			draw_polyline(
				PackedVector2Array([start, Vector2(start.x + lane, base_y), Vector2(target_x, base_y)]),
				colour, 1.2, true
			)
			draw_circle(Vector2(target_x, base_y), 1.8, colour)


func _draw_board_recess() -> void:
	# Machinery ring around the battlefield: recessed plate, lit inner lip,
	# corner brackets. The board itself stays the brightest large area.
	var outer: Rect2 = _board.grow(14.0)
	draw_rect(outer, Color(0.045, 0.058, 0.078))
	draw_rect(outer, Color(EDGE_DIM, 0.9), false, 2.0)
	draw_rect(_board.grow(4.0), Color(BASE_BOTTOM), false, 2.0)
	draw_rect(_board.grow(2.0), Color(EDGE, 0.55), false, 1.0)

	var len: float = minf(46.0, outer.size.x * 0.10)
	var fat: float = 3.0
	var corners: Array = [
		[outer.position, Vector2(1, 1)],
		[Vector2(outer.end.x, outer.position.y), Vector2(-1, 1)],
		[Vector2(outer.position.x, outer.end.y), Vector2(1, -1)],
		[outer.end, Vector2(-1, -1)],
	]
	for c in corners:
		var p: Vector2 = c[0]
		var d: Vector2 = c[1]
		draw_line(p, p + Vector2(len * d.x, 0.0), Color(ACCENT, 0.75), fat)
		draw_line(p, p + Vector2(0.0, len * d.y), Color(ACCENT, 0.75), fat)

	for c in corners:
		var p: Vector2 = c[0] + Vector2(-c[1].x, -c[1].y) * 9.0
		draw_circle(p, 2.6, EDGE)
		draw_circle(p + Vector2(0.6, 0.8), 1.2, Color(0.0, 0.0, 0.0, 0.6))


func _draw_board_recess_flat() -> void:
	draw_rect(_board.grow(14.0), Color(0.045, 0.058, 0.078))
	draw_rect(_board.grow(4.0), Color(BASE_BOTTOM), false, 2.0)


func _draw_hud_docks() -> void:
	# Thin dock strips under the top bar and above the bottom bar so the HUD
	# reads as mounted hardware rather than text on the background.
	var top_edge: float = _top_dock() - 6.0
	draw_rect(Rect2(0.0, 0.0, _size.x, top_edge), Color(PANEL, 0.45))
	draw_line(Vector2(0.0, top_edge), Vector2(_size.x, top_edge), Color(EDGE_DIM, 0.9), 2.0)
	var by: float = _size.y - 56.0
	draw_rect(Rect2(0.0, by, _size.x, 56.0), Color(PANEL, 0.45))
	draw_line(Vector2(0.0, by), Vector2(_size.x, by), Color(EDGE_DIM, 0.9), 2.0)


func _draw_hud_docks_flat() -> void:
	var top_edge: float = _top_dock() - 6.0
	draw_rect(Rect2(0.0, 0.0, _size.x, top_edge), Color(PANEL, 0.35))
	draw_line(Vector2(0.0, top_edge), Vector2(_size.x, top_edge), Color(EDGE_DIM, 0.7), 1.0)
	var by: float = _size.y - 56.0
	draw_rect(Rect2(0.0, by, _size.x, 56.0), Color(PANEL, 0.35))
	draw_line(Vector2(0.0, by), Vector2(_size.x, by), Color(EDGE_DIM, 0.7), 1.0)
