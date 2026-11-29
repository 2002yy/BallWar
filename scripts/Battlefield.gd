extends Node2D
class_name Battlefield

signal scores_changed(counts)

const NEUTRAL_OWNER: int = -1
const PROJECTILE_BLAST_RADIUS: int = 3
const PROJECTILE_BLAST_CELL_LIMIT: int = 9
static var _projectile_blast_offsets: Array[Vector2i] = _build_projectile_blast_offsets()
const BattlefieldDecorLayerScript = preload("res://scripts/BattlefieldDecorLayer.gd")

var grid_size: int = GameConfig.GRID_SIZE
var cell_size: int = GameConfig.CELL_SIZE
var owners: Array = []
var owner_counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
var redraw_pending: bool = false
var score_emit_pending: bool = false
var redraw_elapsed: float = 0.0
var score_emit_elapsed: float = 0.0
var changed_cells_since_draw: int = 0

var cell_image: Image
var cell_texture: ImageTexture
var cell_texture_dirty: bool = false
var debug_elapsed: float = 0.0
var redraw_calls_this_second: int = 0
var redraw_calls_per_second: int = 0
var cell_changes_this_second: int = 0
var cell_changes_per_second: int = 0
var decor_layer: BattlefieldDecorLayer
var fortress: FortressTerrain

const LOW_CHANGE_REDRAW_INTERVAL: float = 0.016
const MID_CHANGE_REDRAW_INTERVAL: float = 0.033
const HIGH_CHANGE_REDRAW_INTERVAL: float = 0.050
const SCORE_EMIT_INTERVAL: float = 0.080

func _process(delta: float) -> void:
	if redraw_pending:
		redraw_elapsed += delta
		if redraw_elapsed >= _current_redraw_interval():
			_upload_cell_texture()
			queue_redraw()
			redraw_pending = false
			redraw_elapsed = 0.0
			changed_cells_since_draw = 0

	if score_emit_pending:
		score_emit_elapsed += delta
		if score_emit_elapsed >= SCORE_EMIT_INTERVAL:
			scores_changed.emit(count_cells_by_team())
			score_emit_pending = false
			score_emit_elapsed = 0.0

	debug_elapsed += delta
	if debug_elapsed >= 1.0:
		redraw_calls_per_second = redraw_calls_this_second
		cell_changes_per_second = cell_changes_this_second
		redraw_calls_this_second = 0
		cell_changes_this_second = 0
		debug_elapsed = 0.0

func configure(new_grid_size: int) -> void:
	grid_size = new_grid_size
	match grid_size:
		10:
			cell_size = 34
		20:
			cell_size = 22
		30:
			cell_size = 16
		40:
			cell_size = 13
		50:
			cell_size = 11
		60:
			cell_size = 9
		_:
			cell_size = GameConfig.CELL_SIZE
	_ensure_decor_layer()
	decor_layer.configure(grid_size, cell_size)
	decor_layer.apply_visual_settings()

func apply_quality_style() -> void:
	_ensure_decor_layer()
	decor_layer.apply_visual_settings()

func mark_decor_dirty() -> void:
	_ensure_decor_layer()
	decor_layer.mark_dirty()

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_ensure_decor_layer()
	decor_layer.configure(grid_size, cell_size)
	decor_layer.apply_visual_settings()
	reset_quadrants()
	queue_redraw()
	scores_changed.emit(count_cells_by_team())

func reset_quadrants() -> void:
	owners.clear()
	owner_counts = {0: 0, 1: 0, 2: 0, 3: 0}
	var half_grid: int = grid_size >> 1
	for x in range(grid_size):
		var col: Array = []
		for y in range(grid_size):
			var f: int = GameConfig.Faction.BLUE
			if x >= half_grid and y < half_grid:
				f = GameConfig.Faction.RED
			elif x < half_grid and y >= half_grid:
				f = GameConfig.Faction.GREEN
			elif x >= half_grid and y >= half_grid:
				f = GameConfig.Faction.YELLOW
			col.append(f)
			if fortress == null or not fortress.wall_cells.has(Vector2i(x, y)):
				owner_counts[f] += 1
		owners.append(col)
	_rebuild_cell_texture()

func rebuild_owner_counts() -> void:
	owner_counts = {0: 0, 1: 0, 2: 0, 3: 0}
	for x in range(grid_size):
		for y in range(grid_size):
			var cell_owner: int = int(owners[x][y])
			if fortress != null and fortress.breakable and cell_owner == NEUTRAL_OWNER:
				continue
			cell_owner = clampi(cell_owner, 0, 3)
			owners[x][y] = cell_owner
			if fortress == null or not fortress.wall_cells.has(Vector2i(x, y)):
				owner_counts[cell_owner] += 1
	_rebuild_cell_texture()

func world_to_cell(world_position: Vector2) -> Vector2i:
	var lp: Vector2 = to_local(world_position)
	return Vector2i(floori(lp.x / float(cell_size)), floori(lp.y / float(cell_size)))

func is_inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < grid_size and cell.y < grid_size

func configure_fortress(walls_breakable: bool = false) -> void:
	fortress = FortressTerrain.new(grid_size, cell_size, walls_breakable)
	rebuild_owner_counts()
	queue_redraw()
	flush_score_emit()

func hit_breakable_wall(start: Vector2, movement: Vector2, damage: int) -> bool:
	var wall := fortress.first_wall_hit(start, movement)
	if not wall.has_area():
		return false
	var opened := fortress.damage_wall(wall, damage)
	for cell in opened:
		owners[cell.x][cell.y] = NEUTRAL_OWNER
		_paint_cached_cell(cell, NEUTRAL_OWNER)
	if not opened.is_empty():
		_request_score_emit()
	_request_visual_update()
	return true

func wall_between(from: Vector2, to: Vector2) -> bool:
	if fortress == null:
		return false
	var start := to_local(from)
	return fortress.first_wall_hit(start, to_local(to) - start).has_area()

func claimable_cell_count() -> int:
	return grid_size * grid_size - (fortress.wall_cells.size() if fortress != null else 0)

func apply_bullet(cell: Vector2i, faction_id: int) -> String:
	if not is_inside(cell):
		return "OUTSIDE"
	if fortress != null and fortress.wall_cells.has(cell):
		return "WALL"
	return "HIT_ENEMY_CELL" if _claim_inside_cell(cell, faction_id) else "SAME_CELL"

func claim_cell(cell: Vector2i, faction_id: int) -> bool:
	if fortress != null and fortress.wall_cells.has(cell):
		return false
	return owner_counts.has(faction_id) and is_inside(cell) and _claim_inside_cell(cell, faction_id)

func apply_projectile_blast(center: Vector2i, faction_id: int) -> int:
	if not is_inside(center) or not owner_counts.has(faction_id):
		return 0
	if fortress != null and fortress.wall_cells.has(center):
		return 0

	var changed := 0
	var origin := (Vector2(center) + Vector2(0.5, 0.5)) * cell_size
	for offset in _projectile_blast_offsets:
		var cell := center + offset
		if not is_inside(cell) or owners[cell.x][cell.y] == faction_id:
			continue
		if fortress != null and fortress.first_wall_hit(origin, Vector2(offset) * cell_size).has_area():
			continue
		if claim_cell(cell, faction_id):
			changed += 1
			if changed == PROJECTILE_BLAST_CELL_LIMIT:
				break
	_show_projectile_blast(origin, faction_id)
	return changed

static func _build_projectile_blast_offsets() -> Array[Vector2i]:
	var offsets: Array[Vector2i] = []
	for y in range(-PROJECTILE_BLAST_RADIUS, PROJECTILE_BLAST_RADIUS + 1):
		for x in range(-PROJECTILE_BLAST_RADIUS, PROJECTILE_BLAST_RADIUS + 1):
			var offset := Vector2i(x, y)
			if offset.length_squared() <= PROJECTILE_BLAST_RADIUS * PROJECTILE_BLAST_RADIUS:
				offsets.append(offset)
	offsets.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.length_squared() != b.length_squared():
			return a.length_squared() < b.length_squared()
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)
	return offsets

func _show_projectile_blast(origin: Vector2, faction_id: int) -> void:
	if DisplayServer.get_name() == "headless" or not is_inside_tree():
		return
	var ring := Line2D.new()
	ring.closed = true
	ring.width = 2.0
	ring.default_color = GameConfig.faction_color(faction_id).lightened(0.65)
	ring.position = origin
	ring.scale = Vector2.ONE * 0.2
	ring.z_index = 30
	for point in range(24):
		ring.add_point(Vector2.RIGHT.rotated(TAU * point / 24.0) * cell_size * PROJECTILE_BLAST_RADIUS)
	add_child(ring)
	var fade := ring.create_tween().set_parallel()
	fade.tween_property(ring, "scale", Vector2.ONE, 0.26)
	fade.tween_property(ring, "modulate:a", 0.0, 0.26)
	fade.chain().tween_callback(ring.queue_free)

func _claim_inside_cell(cell: Vector2i, faction_id: int) -> bool:
	var old: int = owners[cell.x][cell.y]
	if old == faction_id:
		return false
	owners[cell.x][cell.y] = faction_id
	if old != NEUTRAL_OWNER:
		owner_counts[old] -= 1
	owner_counts[faction_id] += 1
	_paint_cached_cell(cell, faction_id)
	_request_visual_update()
	_request_score_emit()
	return true

func count_cells_by_team() -> Dictionary:
	return owner_counts.duplicate()

func flush_visual_update() -> void:
	redraw_pending = false
	redraw_elapsed = 0.0
	changed_cells_since_draw = 0
	_upload_cell_texture()
	queue_redraw()

func flush_score_emit() -> void:
	score_emit_pending = false
	score_emit_elapsed = 0.0
	scores_changed.emit(count_cells_by_team())

func _request_visual_update() -> void:
	changed_cells_since_draw += 1
	cell_changes_this_second += 1
	redraw_pending = true

func _request_score_emit() -> void:
	score_emit_pending = true

func _current_redraw_interval() -> float:
	if changed_cells_since_draw >= 48:
		return HIGH_CHANGE_REDRAW_INTERVAL
	if changed_cells_since_draw >= 12:
		return MID_CHANGE_REDRAW_INTERVAL
	return LOW_CHANGE_REDRAW_INTERVAL

func _ensure_decor_layer() -> void:
	if decor_layer != null and is_instance_valid(decor_layer):
		return
	decor_layer = BattlefieldDecorLayerScript.new()
	decor_layer.name = "DecorLayer"
	decor_layer.z_index = 1
	add_child(decor_layer)

func _owner_draw_color(owner_id: int) -> Color:
	if owner_id == NEUTRAL_OWNER:
		return Color(0.23, 0.28, 0.33)
	var c: Color = GameConfig.faction_color(owner_id).darkened(0.08)
	c.a = 0.94
	return c

func _rebuild_cell_texture() -> void:
	if owners.size() != grid_size:
		return
	cell_image = Image.create(grid_size, grid_size, false, Image.FORMAT_RGBA8)
	for x in range(grid_size):
		if not (owners[x] is Array):
			continue
		for y in range(grid_size):
			cell_image.set_pixel(x, y, _owner_draw_color(int(owners[x][y])))
	cell_texture = ImageTexture.create_from_image(cell_image)
	cell_texture_dirty = false

func _paint_cached_cell(cell: Vector2i, faction_id: int) -> void:
	if cell_image == null:
		return
	if not is_inside(cell):
		return
	cell_image.set_pixel(cell.x, cell.y, _owner_draw_color(faction_id))
	cell_texture_dirty = true

func _upload_cell_texture() -> void:
	if not cell_texture_dirty:
		return
	if cell_texture == null or cell_image == null:
		return
	cell_texture.update(cell_image)
	cell_texture_dirty = false

func get_redraw_debug_text() -> String:
	return "%d / %d" % [redraw_calls_per_second, cell_changes_per_second]

func get_debug_metrics() -> Dictionary:
	return {
		"redraw_calls_per_second": redraw_calls_per_second,
		"cell_changes_per_second": cell_changes_per_second,
		"changed_cells_since_draw": changed_cells_since_draw,
		"redraw_pending": redraw_pending,
	}

func _draw() -> void:
	redraw_calls_this_second += 1
	var size: float = grid_size * cell_size

	if cell_texture != null:
		if cell_texture_dirty:
			_upload_cell_texture()
		draw_texture_rect(cell_texture, Rect2(Vector2.ZERO, Vector2(size, size)), false)
	else:
		for x in range(grid_size):
			for y in range(grid_size):
				var c: Color = _owner_draw_color(owners[x][y])
				draw_rect(Rect2(x * cell_size, y * cell_size, cell_size, cell_size), c, true)
	if fortress != null:
		for wall in fortress.wall_rects:
			draw_rect(wall, Color(0.13, 0.18, 0.24))
			if fortress.breakable:
				var amber := Color(1.0, 0.67, 0.27)
				draw_rect(wall, amber, false, 2.0)
				for point in range(FortressTerrain.WALL_HEALTH):
					var x := (point + 1.0) * wall.size.x / (FortressTerrain.WALL_HEALTH + 1.0)
					var color := amber if point < int(fortress.wall_health[wall]) else amber.darkened(0.72)
					draw_circle(wall.position + Vector2(x, wall.size.y * 0.5), 1.6, color)
			else:
				draw_rect(wall, Color(0.68, 0.77, 0.83), false, 2.0)
				draw_line(wall.position + Vector2(4.0, 4.0), wall.end - Vector2(4.0, 4.0), Color(0.39, 0.49, 0.57), 2.0)
