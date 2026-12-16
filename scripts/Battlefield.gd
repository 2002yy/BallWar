extends Node2D
class_name Battlefield

signal scores_changed(counts)

const BattlefieldDecorLayerScript = preload("res://scripts/BattlefieldDecorLayer.gd")
const FortressRendererScript = preload("res://scripts/render/FortressRenderer.gd")

var grid_size: int = GameConfig.GRID_SIZE
var cell_size: int = GameConfig.CELL_SIZE
var owners: Array = []
# G5-C2: faction counts stay 0-3; owner=4 is territory-only and tracked by a
# scalar counter, not by a second owner grid or a fifth faction entry.
var owner_counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
var neutral_count: int = 0
const NEUTRAL_OWNER: int = 4
# Walls are a separate collision layer. They never write owners and never move
# the score denominator; the match keeps counting the full grid.
var fortress = null
var fortress_renderer = null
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

static func cell_size_for_grid(grid_size: int) -> int:
	match grid_size:
		10:
			return 34
		20:
			return 22
		30:
			return 16
		40:
			return 13
		50:
			return 11
		60:
			return 9
		_:
			return GameConfig.CELL_SIZE


func configure(new_grid_size: int) -> void:
	grid_size = new_grid_size
	cell_size = cell_size_for_grid(grid_size)
	_ensure_decor_layer()
	decor_layer.configure(grid_size, cell_size)
	decor_layer.apply_visual_settings()

func apply_quality_style() -> void:
	_ensure_decor_layer()
	decor_layer.apply_visual_settings()


func attach_fortress(terrain) -> bool:
	# Validation only; this method deliberately does not touch owners/counts.
	if terrain == null or not terrain.has_method("is_valid_layout") or not bool(terrain.is_valid_layout()):
		return false
	fortress = terrain
	_ensure_fortress_renderer()
	if fortress_renderer != null and is_instance_valid(fortress_renderer):
		fortress_renderer.setup(self, terrain)
	queue_redraw()
	return true


func detach_fortress() -> void:
	fortress = null
	if fortress_renderer != null and is_instance_valid(fortress_renderer):
		fortress_renderer.clear()
	queue_redraw()


func _ensure_fortress_renderer() -> void:
	if fortress_renderer != null and is_instance_valid(fortress_renderer):
		return
	fortress_renderer = FortressRendererScript.new()
	fortress_renderer.name = "FortressRenderer"
	# Above territory/decor (1) and below turrets (15) and bullets (30).
	fortress_renderer.z_index = 10
	add_child(fortress_renderer)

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
	neutral_count = 0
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
			owner_counts[f] += 1
		owners.append(col)
	_rebuild_cell_texture()

func rebuild_owner_counts() -> bool:
	if owners.size() != grid_size:
		return false
	for x in range(grid_size):
		if not (owners[x] is Array) or owners[x].size() != grid_size:
			return false
		for y in range(grid_size):
			var raw = owners[x][y]
			if not raw is int:
				return false
			var cell_owner: int = int(raw)
			if cell_owner < 0 or cell_owner > NEUTRAL_OWNER:
				return false
	var new_counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	var new_neutral: int = 0
	for x in range(grid_size):
		for y in range(grid_size):
			var cell_owner: int = int(owners[x][y])
			if cell_owner == NEUTRAL_OWNER:
				new_neutral += 1
			else:
				new_counts[cell_owner] += 1
	owner_counts = new_counts
	neutral_count = new_neutral
	_rebuild_cell_texture()
	return true


func total_cells() -> int:
	return grid_size * grid_size


func count_neutral_cells() -> int:
	return neutral_count


func is_neutral_cell(cell: Vector2i) -> bool:
	return is_inside(cell) and int(owners[cell.x][cell.y]) == NEUTRAL_OWNER


func owner_at(cell: Vector2i) -> int:
	return int(owners[cell.x][cell.y]) if is_inside(cell) else -1


# G5-C1/C2 save seam: accept a full grid only when every cell is a legal owner.
# Unknown owner values are rejected, never clamped into another faction.
func set_owner_grid(grid: Array, allow_neutral: bool) -> bool:
	if grid.size() != grid_size:
		return false
	for x in range(grid_size):
		if not (grid[x] is Array) or grid[x].size() != grid_size:
			return false
		for y in range(grid_size):
			var raw = grid[x][y]
			if not raw is int:
				return false
			var cell_owner: int = int(raw)
			var max_owner: int = NEUTRAL_OWNER if allow_neutral else 3
			if cell_owner < 0 or cell_owner > max_owner:
				return false
	owners = grid.duplicate(true)
	return rebuild_owner_counts()


# Territory-only region neutralization for the controlled C2 experiment.
# Validates every target first, deduplicates, commits in stable x/y order, then
# refreshes rendering/scoring once. Invalid input changes nothing.
func neutralize_region(cells: Array) -> int:
	var target: Dictionary = {}
	for raw in cells:
		if not raw is Vector2i:
			return 0
		var cell: Vector2i = raw
		if not is_inside(cell):
			return 0
		var current: int = int(owners[cell.x][cell.y])
		if current < 0 or current > NEUTRAL_OWNER:
			return 0
		if current == NEUTRAL_OWNER:
			continue
		target[cell] = true
	if target.is_empty():
		return 0
	var ordered: Array = target.keys()
	ordered.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.x == b.x:
			return a.y < b.y
		return a.x < b.x
	)
	# Full validation is complete above; commit only now.
	for cell in ordered:
		var old: int = int(owners[cell.x][cell.y])
		owners[cell.x][cell.y] = NEUTRAL_OWNER
		owner_counts[old] -= 1
		neutral_count += 1
		_paint_cached_cell(cell, NEUTRAL_OWNER)
	_request_visual_update()
	_request_score_emit()
	return ordered.size()

func world_to_cell(world_position: Vector2) -> Vector2i:
	var lp: Vector2 = to_local(world_position)
	return Vector2i(floori(lp.x / float(cell_size)), floori(lp.y / float(cell_size)))

func is_inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < grid_size and cell.y < grid_size

# D1 atomic land transfer (alliance compensation / future land deals). Every
# cell must currently belong to `from_faction`; validation completes before any
# write, then counts and cached colors commit together. Returns transferred count.
func transfer_cells(cells: Array, from_faction: int, to_faction: int) -> int:
	if from_faction < 0 or to_faction < 0 or from_faction > 7 or to_faction > 7:
		return 0
	if from_faction == to_faction:
		return 0
	var unique: Dictionary = {}
	var ordered: Array = []
	for raw in cells:
		if not raw is Vector2i:
			return 0
		var cell: Vector2i = raw
		if not is_inside(cell):
			return 0
		if int(owners[cell.x][cell.y]) != from_faction:
			return 0
		if unique.has(cell):
			continue
		unique[cell] = true
		ordered.append(cell)
	if ordered.is_empty():
		return 0
	ordered.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.x == b.x:
			return a.y < b.y
		return a.x < b.x
	)
	if not owner_counts.has(from_faction):
		owner_counts[from_faction] = 0
	if not owner_counts.has(to_faction):
		owner_counts[to_faction] = 0
	for cell in ordered:
		owners[cell.x][cell.y] = to_faction
		owner_counts[from_faction] = maxi(0, int(owner_counts[from_faction]) - 1)
		owner_counts[to_faction] = int(owner_counts[to_faction]) + 1
		_paint_cached_cell(cell, to_faction)
	_request_visual_update()
	_request_score_emit()
	return ordered.size()


func apply_bullet(cell: Vector2i, faction_id: int) -> String:
	if not is_inside(cell):
		return "OUTSIDE"
	if faction_id < 0 or faction_id > 3:
		return "INVALID_FACTION"
	var old: int = owners[cell.x][cell.y]
	if old == faction_id:
		return "SAME_CELL"
	owners[cell.x][cell.y] = faction_id
	if old == NEUTRAL_OWNER:
		neutral_count -= 1
	else:
		owner_counts[old] -= 1
	owner_counts[faction_id] += 1
	_paint_cached_cell(cell, faction_id)
	_request_visual_update()
	_request_score_emit()
	return "HIT_NEUTRAL_CELL" if old == NEUTRAL_OWNER else "HIT_ENEMY_CELL"


# Territory-only ownership change for the reserve economy. It never damages a
# turret, never claims a facility and never touches walls; returns 1 if the
# cell actually changed owner.
func claim_cell(cell: Vector2i, faction_id: int) -> int:
	if not is_inside(cell) or faction_id < 0 or faction_id > 3:
		return 0
	var old: int = owners[cell.x][cell.y]
	if old == faction_id:
		return 0
	owners[cell.x][cell.y] = faction_id
	if old == NEUTRAL_OWNER:
		neutral_count -= 1
	else:
		owner_counts[old] -= 1
	owner_counts[faction_id] += 1
	_paint_cached_cell(cell, faction_id)
	_request_visual_update()
	_request_score_emit()
	return 1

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
		var neutral := Color(0.30, 0.32, 0.36)
		neutral.a = 0.94
		return neutral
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
