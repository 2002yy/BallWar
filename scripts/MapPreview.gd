extends Control
class_name MapPreview

# C5 setup preview. It is a schematic, not the in-match renderer: four faction
# quadrants, the chosen facility layout or wall layout, and a light grid. It
# never mutates the map or the rules.
const ArtStyle = preload("res://scripts/render/ArtStyle.gd")

var map_id: String = MapRules.CLASSIC_PLAINS
var grid_size: int = 40


func set_map(new_map_id: String, new_grid_size: int) -> void:
	map_id = new_map_id
	grid_size = maxi(10, new_grid_size)
	queue_redraw()


func _draw() -> void:
	var side: float = minf(size.x, size.y) - 8.0
	if side <= 0.0:
		return
	var origin: Vector2 = (size - Vector2(side, side)) * 0.5
	var cell: float = side / float(grid_size)
	draw_rect(Rect2(origin, Vector2(side, side)), ArtStyle.BOARD_BASE, true)
	var preview_shape: String = MapRules.shape_id(map_id)
	var p_owners: Array = []
	var p_mask: Array = []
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
	elif MapRules.has_initial_territory_regions(map_id):
		var filled: Dictionary = MapDefinition.fill_region_owners(
			MapRules.initial_territory_regions(map_id), grid_size, MapRules.faction_count(map_id)
		)
		if bool(filled.get("ok", false)):
			p_owners = filled.get("owners", [])
	if not p_owners.is_empty():
		for px in range(grid_size):
			for py in range(grid_size):
				if not p_mask.is_empty() and not bool(p_mask[px][py]):
					continue
				var owner: int = int(p_owners[px][py])
				if owner < 0:
					continue
				draw_rect(Rect2(origin + Vector2(float(px), float(py)) * cell, Vector2(cell + 0.5, cell + 0.5)),
					ArtStyle.territory_color(GameConfig.faction_color(owner)), true)
	elif preview_shape == "":
		var half: int = grid_size / 2
		for qx in range(2):
			for qy in range(2):
				var faction: int = qx + qy * 2
				var rect := Rect2(
					origin + Vector2(float(qx * half) * cell, float(qy * half) * cell),
					Vector2(float(half) * cell, float(half) * cell)
				)
				draw_rect(rect, ArtStyle.territory_color(GameConfig.faction_color(faction)), true)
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
				draw_circle(sp, 3.0, GameConfig.faction_color(sp_idx).lightened(0.30))
	for index in range(1, grid_size):
		if index % 5 != 0:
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
	# M1-4/M1-5: map-defined turret spawns and country names.
	var spawns: Array = MapRules.turret_spawns(map_id)
	for raw_spawn in spawns:
		if not raw_spawn is Dictionary:
			continue
		var spawn: Dictionary = raw_spawn
		var spawn_faction: int = int(spawn.get("faction", -1))
		var spawn_cell: Vector2 = spawn.get("cell", Vector2.ZERO)
		var marker_pos: Vector2 = origin + spawn_cell * cell
		var color: Color = GameConfig.faction_color(clampi(spawn_faction, 0, 7))
		draw_circle(marker_pos, maxf(2.6, cell * 0.95), color.lightened(0.30))
		draw_circle(marker_pos, maxf(1.2, cell * 0.42), Color(0.02, 0.05, 0.07, 0.95))
		var label: String = MapRules.faction_display_name(map_id, spawn_faction) if not MapRules.faction_setup(map_id).is_empty() else ""
		if label != "" and side >= 100.0:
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
	draw_rect(Rect2(origin, Vector2(side, side)), ArtStyle.BOARD_EDGE, false, 1.4)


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
