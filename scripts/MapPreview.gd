extends Control
class_name MapPreview

# C5 setup preview. It is a schematic, not the in-match renderer: four faction
# quadrants, the chosen facility layout or wall layout, and a light grid. It
# never mutates the map or the rules.
const ArtStyle = preload("res://scripts/render/ArtStyle.gd")
const PlayerView = preload("res://scripts/render/PlayerView.gd")
const Contest = preload("res://scripts/Contest.gd")

var map_id: String = MapRules.CLASSIC_PLAINS
var grid_size: int = 40

signal seat_selected(id: int)
var selectable := false
var seat := -1
var hover := -1
var p_owners: Array = []
var p_mask: Array = []
var palette: Dictionary = {}
var capitals := false


func preview_color(id: int) -> Color:
	if not palette.is_empty() and id >= 0 and id < palette.colors.size():
		return palette.colors[id]
	return GameConfig.faction_color(id)


func mark_seat(id: int) -> void:
	selectable = id >= 0
	seat = id
	hover = -1
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	mouse_filter = Control.MOUSE_FILTER_STOP if selectable else Control.MOUSE_FILTER_IGNORE
	if selectable and not mouse_exited.is_connected(_leave):
		mouse_exited.connect(_leave)
	queue_redraw()


func _leave() -> void:
	hover = -1
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	queue_redraw()


func positions() -> Array[Vector2]:
	var points := _map_positions()
	var xf := _view_transform(points)
	for i in points.size():
		points[i] = xf * points[i]
	return points


func _view_transform(points: Array[Vector2]) -> Transform2D:
	if not selectable or seat < 0 or seat >= points.size():
		return Transform2D.IDENTITY
	var center := size * 0.5
	var angle := PlayerView.camera_angle(points[seat] - center, MapRules.shape_id(map_id) == "")
	if map_id == MapRules.ROYAL_COURT and seat == 0:
		angle = -PI / 6.0
	return Transform2D(angle, center - center.rotated(angle))


func _map_positions() -> Array[Vector2]:
	var side := minf(size.x, size.y) - 8.0
	var offset := (size - Vector2.ONE * side) * 0.5
	var out: Array[Vector2] = []
	var custom := MapRules.turret_spawns(map_id)
	var shape := MapRules.shape_id(map_id)
	if not custom.is_empty():
		out.resize(MapRules.faction_count(map_id))
		for entry in custom:
			out[entry.faction] = offset + Vector2(entry.cell) * (side / grid_size)
	elif not shape.is_empty():
		for point in MapDefinition.edge_midpoints_local(shape, side, 0.08):
			out.append(offset + point)
	else:
		for id in 4:
			out.append(offset + side * Vector2(0.93 if id % 2 else 0.07, 0.93 if id >= 2 else 0.07))
	return out


func _gui_input(event: InputEvent) -> void:
	if not selectable or not (event is InputEventMouseMotion or event is InputEventMouseButton):
		return
	var found := -1
	var points := positions()
	for i in points.size():
		if points[i].distance_to(event.position) <= 23:
			found = i
			break
	if found < 0:
		var side := minf(size.x, size.y) - 8.0
		var origin := (size - Vector2.ONE * side) * 0.5
		var local: Vector2 = _view_transform(_map_positions()).affine_inverse() * event.position
		if side > 0 and Rect2(origin, Vector2.ONE * side).has_point(local):
			var c := Vector2i((local - origin) * (float(grid_size) / side)).clampi(0, grid_size - 1)
			if not p_mask.is_empty() and not p_mask[c.x][c.y]:
				_leave()
				return
			if not p_owners.is_empty():
				found = int(p_owners[c.x][c.y])
			else:
				found = int(c.x >= grid_size / 2) + 2 * int(c.y >= grid_size / 2)
				for region in MapRules.initial_neutral_regions(map_id):
					var bounds := Rect2i(region.origin[0], region.origin[1], region.size[0], region.size[1])
					if bounds.has_point(c):
						found = -1
			if found < 0 or found >= MapRules.faction_count(map_id):
				found = -1
	if hover != found:
		hover = found
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if hover >= 0 else Control.CURSOR_ARROW
		queue_redraw()
	if found >= 0 and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		seat_selected.emit(found)
		accept_event()


func _draw_seats() -> void:
	var points := positions()
	var ink := Color("#091822")
	var gold := Color("#ffe19b")
	for i in points.size():
		var p := points[i]
		var col := preview_color(i).lightened(0.15)
		var barrel := p.direction_to(size * 0.5)
		if barrel.length_squared() < 0.1:
			barrel = Vector2.UP
		var r := 13.0 if i == seat or i == hover else 10.0
		draw_circle(p + Vector2(0, 2), r + 2.0, Color(0.02, 0.04, 0.07, 0.64))
		draw_circle(p, r + 1.5, ink, true, -1, true)
		draw_circle(p, r, col, true, -1, true)
		draw_circle(p, r - 3, ink, true, -1, true)
		draw_line(p, p + barrel * 17, ink, 7, true)
		draw_line(p, p + barrel * 16, col.lightened(0.35), 3, true)
		draw_circle(p, r - 5, Color("#dce6ec"), true, -1, true)
		if i == seat or i == hover:
			draw_arc(p, 16, 0, TAU, 44, ink, 4, true)
			draw_arc(p, 16, 0, TAU, 44, gold if i == seat else Color.WHITE, 2, true)
		if i == seat:
			var pos := p + barrel * 40
			var caption := "我方"
			draw_rect(Rect2(pos - Vector2(21, 11), Vector2(42, 22)), ink)
			draw_rect(Rect2(pos - Vector2(21, 11), Vector2(42, 22)), gold, false, 1.5)
			draw_string(ThemeDB.fallback_font, pos + Vector2(-21, 5), caption, HORIZONTAL_ALIGNMENT_CENTER, 42, 13, gold)


func set_map(new_map_id: String, new_grid_size: int) -> void:
	if new_map_id == map_id and new_grid_size == grid_size and not p_owners.is_empty():
		return
	map_id = new_map_id
	grid_size = maxi(10, new_grid_size)
	# Build only when map or resolution changes. Hover and seat changes redraw
	# the same topology and use it for hit testing, including detached land.
	var preview_shape := MapRules.shape_id(map_id)
	p_owners = []
	p_mask = []
	if preview_shape != "":
		var fc: int = MapRules.faction_count(map_id)
		var polygon_spec: Dictionary = MapRules.initial_polygon_partition(map_id)
		var partition: Dictionary = {}
		if map_id == MapRules.BRIDGEHEADS:
			partition = MapDefinition.bridgeheads(grid_size)
		elif not polygon_spec.is_empty():
			partition = MapDefinition.partition_cells_inner_region(
				preview_shape, grid_size, int(polygon_spec.get("inner_faction", -1)),
				float(polygon_spec.get("inner_scale", 0.0)),
				polygon_spec.get("outer_factions", []), fc
			)
		else:
			partition = MapDefinition.partition_cells(preview_shape, grid_size, fc)
		if bool(partition.get("ok", false)):
			p_owners = partition.get("owners", [])
			p_mask = partition.get("mask", [])
			for region in MapRules.initial_neutral_regions(map_id):
				for x in range(region.origin[0], region.origin[0] + region.size[0]):
					for y in range(region.origin[1], region.origin[1] + region.size[1]):
						p_owners[x][y] = -1
	elif MapRules.has_initial_territory_regions(map_id):
		var filled: Dictionary = MapDefinition.fill_region_owners(
			MapRules.initial_territory_regions(map_id), grid_size, MapRules.faction_count(map_id)
		)
		if bool(filled.get("ok", false)):
			p_owners = filled.get("owners", [])
	queue_redraw()


# Static fallback for previews without a lighting shader.
var frame_radius := 0


func _draw() -> void:
	var side: float = minf(size.x, size.y) - 8.0
	if side <= 0.0:
		return
	var origin: Vector2 = (size - Vector2(side, side)) * 0.5
	var cell: float = side / float(grid_size)
	var frame := Rect2(origin, Vector2(side, side))
	if frame_radius > 0:
		var backdrop := StyleBoxFlat.new()
		backdrop.set_corner_radius_all(frame_radius)
		backdrop.bg_color = ArtStyle.BOARD_BASE
		draw_style_box(backdrop, frame)
	else:
		draw_rect(frame, ArtStyle.BOARD_BASE, true)
	draw_set_transform_matrix(_view_transform(_map_positions()))
	var preview_shape: String = MapRules.shape_id(map_id)
	var outline := PackedVector2Array()
	if not p_owners.is_empty():
		for px in range(grid_size):
			for py in range(grid_size):
				if not p_mask.is_empty() and not bool(p_mask[px][py]):
					continue
				var owner: int = int(p_owners[px][py])
				if owner < 0:
					continue
				draw_rect(Rect2(origin + Vector2(float(px), float(py)) * cell, Vector2(cell + 0.5, cell + 0.5)),
					_seat_color(owner), true)
				if owner == seat:
					var pos := origin + Vector2(px, py) * cell
					for delta in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP]:
						var adjacent := Vector2i(px, py) + Vector2i(delta)
						if adjacent.x >= 0 and adjacent.x < grid_size and adjacent.y >= 0 and adjacent.y < grid_size and p_owners[adjacent.x][adjacent.y] == seat:
							continue
						var center := pos + (Vector2.ONE + Vector2(delta)) * cell * 0.5
						var tangent := Vector2(delta).orthogonal() * cell * 0.5
						outline.append(center - tangent)
						outline.append(center + tangent)
	elif preview_shape == "":
		var half: int = grid_size / 2
		for qx in range(2):
			for qy in range(2):
				var faction: int = qx + qy * 2
				var rect := Rect2(
					origin + Vector2(float(qx * half) * cell, float(qy * half) * cell),
					Vector2(float(half) * cell, float(half) * cell)
				)
				if frame_radius > 0:
					var tile := StyleBoxFlat.new()
					tile.set_corner_radius([0, 1, 3, 2][faction], frame_radius)
					tile.bg_color = _seat_color(faction)
					if faction == seat:
						tile.border_color = Color("#ffe09a")
						tile.set_border_width_all(2)
					draw_style_box(tile, rect)
				else:
					draw_rect(rect, _seat_color(faction), true)
					if faction == seat:
						draw_rect(rect.grow(-1), Color("#ffe09a"), false, 2)
	if preview_shape != "":
		var center: Vector2 = origin + Vector2(side * 0.5, side * 0.5)
		var half_side: float = side * 0.5
		var poly := PackedVector2Array()
		for v in MapDefinition.polygon_vertices(preview_shape):
			poly.append(center + (v as Vector2) * half_side)
		if poly.size() >= 3:
			poly.append(poly[0])
			draw_polyline(poly, Color(0.07, 0.10, 0.13, 0.70), 3.0, true)
		if MapRules.turret_spawns(map_id).is_empty():
			var spawn_points: Array = MapDefinition.edge_midpoints_local(preview_shape, side, 0.08)
			for sp_idx in range(spawn_points.size()):
				var sp: Vector2 = origin + (spawn_points[sp_idx] as Vector2)
				draw_circle(sp, 3.0, preview_color(sp_idx).lightened(0.30))
	for index in range(1, grid_size):
		if not p_mask.is_empty() or index % 5 != 0:
			continue
		var x: float = origin.x + float(index) * cell
		var y: float = origin.y + float(index) * cell
		draw_line(Vector2(x, origin.y), Vector2(x, origin.y + side), Color(1, 1, 1, 0.035), 1.0)
		draw_line(Vector2(origin.x, y), Vector2(origin.x + side, y), Color(1, 1, 1, 0.035), 1.0)
	# M1-3 initial neutral regions and typed walls (permanent vs breakable).
	for raw in MapRules.initial_neutral_regions(map_id):
		if not raw is Dictionary:
			continue
		var n_origin = raw.get("origin", null)
		var n_size = raw.get("size", null)
		var nox: int = 0
		var noy: int = 0
		var nsx: int = 0
		var nsy: int = 0
		if n_origin is Array and n_size is Array and n_origin.size() == 2 and n_size.size() == 2:
			nox = int(n_origin[0])
			noy = int(n_origin[1])
			nsx = int(n_size[0])
			nsy = int(n_size[1])
		for nx in range(nox, nox + nsx):
			for ny in range(noy, noy + nsy):
				if nx < 0 or ny < 0 or nx >= grid_size or ny >= grid_size:
					continue
				draw_rect(Rect2(origin + Vector2(float(nx), float(ny)) * cell, Vector2(cell + 0.5, cell + 0.5)),
					ArtStyle.NEUTRAL_TERRITORY, true)
	var layout: String = MapRules.facility_layout(map_id)
	if not layout.is_empty():
		for point in MapRules.facility_points_for_layout(grid_size, layout.to_lower()):
			var center: Vector2 = origin + point * cell
			draw_circle(center, maxf(3.0, cell * 0.9), Color("#AAB5BE"))
	var fortress_layout: String = MapRules.fortress_layout(map_id)
	if not fortress_layout.is_empty():
		for spec in MapRules.wall_specs(map_id, grid_size):
			var spec_origin: Vector2i = spec["origin"]
			var spec_size: Vector2i = spec["size"]
			var breakable: bool = bool(spec.get("breakable", false))
			var wall_color: Color = ArtStyle.WARM_WALL if breakable else ArtStyle.NEUTRAL_WALL
			draw_rect(
				Rect2(origin + Vector2(spec_origin) * cell, Vector2(spec_size) * cell),
				wall_color,
				true
			)
	if map_id == MapRules.THRONE:
		var throne := Rect2(origin + Vector2(Contest.COURT.position) * cell, Vector2(Contest.COURT.size) * cell)
		draw_rect(throne, Color("#ffda8b"))
		draw_rect(throne, Color("#152331"), false, 2.0)
	if map_id == MapRules.ROYAL_COURT:
		for gate in MapRules.COURT_GATES:
			var rect := Rect2(origin + Vector2(gate.position) * cell, Vector2(gate.size) * cell)
			draw_rect(rect.grow(1), Color("#172131"), false, 4.0)
			draw_rect(rect, Color("#ffd789"), false, 2.0)
	# M1-4/M1-5: map-defined turret spawns and country names.
	var spawns: Array = MapRules.turret_spawns(map_id)
	for raw_spawn in spawns:
		if not raw_spawn is Dictionary:
			continue
		var spawn: Dictionary = raw_spawn
		var spawn_faction: int = int(spawn.get("faction", -1))
		var spawn_cell: Vector2 = spawn.get("cell", Vector2.ZERO)
		var marker_pos: Vector2 = origin + spawn_cell * cell
		var color: Color = preview_color(clampi(spawn_faction, 0, 7))
		draw_circle(marker_pos, maxf(2.6, cell * 0.95), color.lightened(0.30))
		draw_circle(marker_pos, maxf(1.2, cell * 0.42), Color(0.02, 0.05, 0.07, 0.95))
		var label: String = MapRules.faction_display_name(map_id, spawn_faction) if not MapRules.faction_setup(map_id).is_empty() else ""
		if label != "" and side >= 100.0 and not selectable:
			var font_size: int = 9 if side < 150.0 else 10
			var text_pos: Vector2 = marker_pos + Vector2(cell * 1.1, -font_size * 0.5)
			text_pos.x = clampf(text_pos.x, origin.x + 2.0, origin.x + side - float(font_size * label.length() + 4))
			text_pos.y = clampf(text_pos.y, origin.y + float(font_size), origin.y + side - 3.0)
			draw_string(ThemeDB.fallback_font, text_pos + Vector2(0.5, 0.5), label,
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, Color(0.02, 0.05, 0.07, 0.85))
			draw_string(ThemeDB.fallback_font, text_pos, label,
				HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color.lightened(0.38))
	if map_id == MapRules.RING_MAZE and side >= 100.0:
		_draw_maze_route(origin, side)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	if frame_radius == 0:
		draw_rect(frame, ArtStyle.BOARD_EDGE, false, 1.4)
	if capitals and map_id == MapRules.HEXAGON_6:
		var points := positions()
		for i in [0, 3]:
			var center := points[i]
			var radius := clampf(side * 0.054, 4, 32)
			draw_arc(center, radius, 0, TAU, 40, Color("#0d1d29"), 4.0, true)
			draw_arc(center, radius, 0, TAU, 40, Color("#ffdc90"), 2.0, true)
			if side > 260:
				var pos := center + center.direction_to(size * 0.5).rotated(0.82) * (radius + 34)
				draw_rect(Rect2(pos - Vector2(21, 12), Vector2(42, 24)), Color("#0d1d29"))
				draw_string(ThemeDB.fallback_font, pos + Vector2(-21, 5), "首都", HORIZONTAL_ALIGNMENT_CENTER, 42, 15, Color("#ffdc90"))
	if selectable:
		if not outline.is_empty():
			draw_set_transform_matrix(_view_transform(_map_positions()))
			draw_multiline(outline, Color("#352917"), 3.5)
			draw_multiline(outline, Color("#ffe099"), 1.6)
			draw_set_transform_matrix(Transform2D.IDENTITY)
		_draw_seats()


func _seat_color(f: int) -> Color:
	var base := ArtStyle.territory_color(preview_color(f))
	if not selectable:
		return base
	return base.lightened(0.16) if f == seat else base.darkened(0.15)


# Geometric example only. Territory loss, gravity and live gate damage are
# deliberately excluded. Resolve the two banks from the actual initial walls.
static func maze_route() -> Array:
	var grid := MapRules.default_grid_size(MapRules.RING_MAZE)
	var cell := int(LayoutCoordinator.get_cell_size(grid))
	var terrain := FortressTerrain.new(grid, cell, false, [], MapRules.wall_specs(MapRules.RING_MAZE, grid))
	var motion := Vector2.RIGHT.rotated(deg_to_rad(35.0)) * 448.0
	var trace := terrain.reflect_motion(Vector2.ONE * LayoutCoordinator.TURRET_MARGIN, motion)
	for id in trace.get("contacts", []):
		if terrain.is_wall_breakable(id):
			return []
	return trace.get("segments", [])


func _draw_maze_route(origin: Vector2, side: float) -> void:
	var factor := side / (grid_size * LayoutCoordinator.get_cell_size(grid_size))
	var trace := maze_route()
	var ink := Color("#fff1bd")
	for i in trace.size():
		var a: Vector2 = origin + trace[i][0] * factor
		var b: Vector2 = origin + trace[i][1] * factor
		draw_line(a, b, Color(0.04, 0.08, 0.11, 0.68), 3.4, true)
		draw_dashed_line(a, b, ink, 1.6, 3.5, true, true)
		draw_circle(a, 3.0, ArtStyle.BOARD_BASE, true, -1.0, true)
		draw_circle(a, 1.9, ink, true, -1.0, true)
		if i == trace.size() - 1:
			var along := a.direction_to(b)
			var tip := b + along * 2.0
			var wing := along.orthogonal() * 3.4
			draw_colored_polygon(PackedVector2Array([tip, b - along * 6 + wing, b - along * 6 - wing]), ink)
