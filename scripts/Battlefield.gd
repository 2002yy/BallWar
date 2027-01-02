extends Node2D
class_name Battlefield

signal captured(cell: Vector2i, faction: int)
signal neutral_captured(cell: Vector2i, faction: int)
signal scores_changed(counts)

const BattlefieldDecorLayerScript = preload("res://scripts/BattlefieldDecorLayer.gd")
const FortressRendererScript = preload("res://scripts/render/FortressRenderer.gd")
const HIGHLAND = preload("res://assets/landscape/highland.png")
const CourtGround = preload("res://scripts/render/CourtGround.gdshader")
const ArtStyleScript = preload("res://scripts/render/ArtStyle.gd")

var grid_size: int = GameConfig.GRID_SIZE
var cell_size: int = GameConfig.CELL_SIZE
var owners: Array = []
# M1: dynamic faction count and map shape. Classic maps leave shape_id empty
# (all cells effective, historical quadrant layout); polygon maps use the
# effective mask + MapDefinition partition and bounce off the polygon boundary.
var faction_count: int = 4
var shape_id: String = ""
var map_id: String = MapRules.DEFAULT_MAP
# Local visual comparison only. Never written to FormalMatchConfig or a save.
var court_study := OS.has_feature("android") or OS.get_environment("BALLWAR_COURT_STUDY") == "1"
var _court_ground: ShaderMaterial
var _court_plate: Polygon2D
var effective_mask: Array = []
var effective_cell_count: int = 0
var owner_counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
var neutral_count: int = 0
const NEUTRAL_OWNER: int = 4
const CELL_EXCLUDED: int = -1


func neutral_owner_id() -> int:
	return MapDefinition.neutral_owner_for_faction_count(faction_count)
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
# V07-2: true ownership frontier cache. Keys are Vector2i edge coordinates:
# _frontier_h(x, y) is the horizontal edge above cell (x, y); _frontier_v(x, y)
# is the vertical edge left of cell (x, y). Updated incrementally with each
# cell paint, never rescanned per frame. Presentation only.
var local_player := -1
# Keys include all borders for gameplay. Values indicate two playable sides.
var _frontier_h: Dictionary = {}
var _frontier_v: Dictionary = {}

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
		60, 72:
			return 9
		_:
			return GameConfig.CELL_SIZE


func configure(new_grid_size: int, new_shape_id: String = "", new_faction_count: int = 4, new_map_id: String = MapRules.DEFAULT_MAP) -> void:
	grid_size = new_grid_size
	cell_size = cell_size_for_grid(grid_size)
	shape_id = new_shape_id
	faction_count = clampi(new_faction_count, 2, 8)
	map_id = new_map_id
	_rebuild_effective_mask()
	_ensure_decor_layer()
	decor_layer.configure(grid_size, cell_size, shape_id)
	decor_layer.apply_visual_settings()


func _rebuild_effective_mask() -> void:
	effective_mask = []
	effective_cell_count = 0
	if shape_id != "":
		effective_mask = MapDefinition.effective_mask(shape_id, grid_size)
	else:
		for x in range(grid_size):
			var column: Array[bool] = []
			for y in range(grid_size):
				column.append(true)
			effective_mask.append(column)
	for x in range(grid_size):
		for y in range(grid_size):
			if bool(effective_mask[x][y]):
				effective_cell_count += 1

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
	if effective_mask.is_empty():
		_rebuild_effective_mask()
	if shape_id != "":
		reset_polygon_territory()
	elif MapRules.has_initial_territory_regions(map_id):
		reset_defined_territory()
	else:
		reset_quadrants()
	queue_redraw()
	scores_changed.emit(count_cells_by_team())


func _empty_owner_counts() -> Dictionary:
	var counts: Dictionary = {}
	for f in range(faction_count):
		counts[f] = 0
	return counts


func reset_quadrants() -> void:
	owners.clear()
	owner_counts = _empty_owner_counts()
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
			owner_counts[f] = int(owner_counts.get(f, 0)) + 1
		owners.append(col)
	apply_initial_neutral_regions()
	_rebuild_cell_texture()


# M1-3: map-defined initial neutral regions (independent from the legacy
# territory_rule neutral experiment). Applies to effective cells after the
# classic quadrant fill; ownership denominator stays grid_size * grid_size.
func apply_initial_neutral_regions() -> int:
	var regions: Array = MapRules.initial_neutral_regions(map_id)
	if regions.is_empty():
		return 0
	var changed: int = 0
	for raw in regions:
		if not raw is Dictionary:
			continue
		var origin = raw.get("origin", null)
		var size = raw.get("size", null)
		var ox: int = 0
		var oy: int = 0
		var sx: int = 0
		var sy: int = 0
		if origin is Vector2i and size is Vector2i:
			ox = origin.x
			oy = origin.y
			sx = size.x
			sy = size.y
		elif origin is Array and size is Array and origin.size() == 2 and size.size() == 2:
			if not (origin[0] is int and origin[1] is int and size[0] is int and size[1] is int):
				continue
			ox = int(origin[0])
			oy = int(origin[1])
			sx = int(size[0])
			sy = int(size[1])
		else:
			continue
		if sx <= 0 or sy <= 0 or ox < 0 or oy < 0 or ox + sx > grid_size or oy + sy > grid_size:
			continue
		for x in range(ox, ox + sx):
			for y in range(oy, oy + sy):
				if not is_effective_cell(Vector2i(x, y)):
					continue
				var old: int = int(owners[x][y])
				if old == neutral_owner_id():
					continue
				if not owner_counts.has(old):
					continue
				owner_counts[old] = maxi(0, int(owner_counts[old]) - 1)
				neutral_count += 1
				owners[x][y] = neutral_owner_id()
				changed += 1
	return changed


# M1-4: map-defined asymmetric initial territory. Geometry comes only from the
# map definition; walls stay an independent layer and the denominator remains
# the full grid area.
func reset_defined_territory() -> bool:
	var regions: Array = MapRules.initial_territory_regions(map_id)
	var filled: Dictionary = MapDefinition.fill_region_owners(regions, grid_size, faction_count)
	if not bool(filled.get("ok", false)):
		push_error("[Battlefield] invalid map initial territory: %s" % str(filled.get("error", "unknown")))
		reset_quadrants()
		return false
	owners = (filled.get("owners", []) as Array).duplicate(true)
	owner_counts = _empty_owner_counts()
	neutral_count = 0
	for x in range(grid_size):
		for y in range(grid_size):
			var owner: int = int(owners[x][y])
			if owner >= 0 and owner < faction_count:
				owner_counts[owner] = int(owner_counts.get(owner, 0)) + 1
	apply_initial_neutral_regions()
	_rebuild_cell_texture()
	return true


# M1 polygon initial territory: balanced connected sectors from MapDefinition.
# Excluded cells carry CELL_EXCLUDED (-1), never a neutral owner (4 classic / 8 5+).
func reset_polygon_territory() -> bool:
	if shape_id == "":
		return false
	var polygon_spec: Dictionary = MapRules.initial_polygon_partition(map_id)
	var partition: Dictionary = {}
	if map_id == MapRules.BRIDGEHEADS:
		partition = MapDefinition.bridgeheads(grid_size)
	elif not polygon_spec.is_empty():
		# M1-5: polygon shape with map-defined inner region + outer sectors
		# (faction count is independent from polygon side count).
		partition = MapDefinition.partition_cells_inner_region(
			shape_id, grid_size, int(polygon_spec.get("inner_faction", -1)),
			float(polygon_spec.get("inner_scale", 0.0)),
			polygon_spec.get("outer_factions", []), faction_count
		)
	else:
		partition = MapDefinition.partition_cells(shape_id, grid_size, faction_count)
	if not bool(partition.get("ok", false)):
		push_error("[Battlefield] invalid polygon initial territory: %s" % str(partition.get("error", "unknown")))
		return false
	owners = (partition.get("owners", []) as Array).duplicate(true)
	owner_counts = _empty_owner_counts()
	neutral_count = 0
	for x in range(grid_size):
		for y in range(grid_size):
			var owner: int = int(owners[x][y])
			if owner >= 0:
				owner_counts[owner] = int(owner_counts.get(owner, 0)) + 1
	apply_initial_neutral_regions()
	_rebuild_cell_texture()
	return true

func rebuild_owner_counts() -> bool:
	if owners.size() != grid_size:
		return false
	if effective_mask.size() != grid_size:
		_rebuild_effective_mask()
	for x in range(grid_size):
		if not (owners[x] is Array) or owners[x].size() != grid_size:
			return false
		for y in range(grid_size):
			var raw = owners[x][y]
			if not raw is int:
				return false
			var cell_owner: int = int(raw)
			if not bool(effective_mask[x][y]):
				if cell_owner != CELL_EXCLUDED:
					return false
			elif cell_owner < 0 or (cell_owner >= faction_count and cell_owner != neutral_owner_id()) or cell_owner > 8:
				return false
	var new_counts: Dictionary = _empty_owner_counts()
	var new_neutral: int = 0
	for x in range(grid_size):
		for y in range(grid_size):
			if not bool(effective_mask[x][y]):
				continue
			var cell_owner: int = int(owners[x][y])
			if cell_owner == neutral_owner_id():
				new_neutral += 1
			else:
				new_counts[cell_owner] = int(new_counts.get(cell_owner, 0)) + 1
	owner_counts = new_counts
	neutral_count = new_neutral
	_rebuild_cell_texture()
	return true


func total_cells() -> int:
	return effective_cell_count if effective_cell_count > 0 else grid_size * grid_size


func is_effective_cell(cell: Vector2i) -> bool:
	if not is_inside(cell):
		return false
	if effective_mask.size() != grid_size:
		return true
	return bool(effective_mask[cell.x][cell.y])


func count_neutral_cells() -> int:
	return neutral_count


func is_neutral_cell(cell: Vector2i) -> bool:
	return is_effective_cell(cell) and int(owners[cell.x][cell.y]) == neutral_owner_id()


func owner_at(cell: Vector2i) -> int:
	if not is_inside(cell) or not is_effective_cell(cell):
		return CELL_EXCLUDED
	return int(owners[cell.x][cell.y])


# G5-C1/C2 save seam: accept a full grid only when every cell is a legal owner.
# Unknown owner values are rejected, never clamped into another faction.
func set_owner_grid(grid: Array, allow_neutral: bool) -> bool:
	if grid.size() != grid_size:
		return false
	if effective_mask.size() != grid_size:
		_rebuild_effective_mask()
	for x in range(grid_size):
		if not (grid[x] is Array) or grid[x].size() != grid_size:
			return false
		for y in range(grid_size):
			var raw = grid[x][y]
			if not raw is int:
				return false
			var cell_owner: int = int(raw)
			if not bool(effective_mask[x][y]):
				if cell_owner != CELL_EXCLUDED:
					return false
				continue
			var max_owner: int = neutral_owner_id() if allow_neutral else faction_count - 1
			if cell_owner < 0 or cell_owner > max_owner:
				return false
	owners = grid.duplicate(true)
	return rebuild_owner_counts()


# Territory-only region neutralization for C2 and fallen court factions.
# Validates every target first, deduplicates, commits in stable x/y order, then
# refreshes rendering/scoring once. Invalid input changes nothing.
func neutralize_region(cells: Array) -> int:
	var target: Dictionary = {}
	for raw in cells:
		if not raw is Vector2i:
			return 0
		var cell: Vector2i = raw
		if not is_inside(cell) or not is_effective_cell(cell):
			return 0
		var current: int = int(owners[cell.x][cell.y])
		if current < 0 or (current >= faction_count and current != neutral_owner_id()):
			return 0
		if current == neutral_owner_id():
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
		owners[cell.x][cell.y] = neutral_owner_id()
		owner_counts[old] -= 1
		neutral_count += 1
		_paint_cached_cell(cell, neutral_owner_id())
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
	if from_faction < 0 or to_faction < 0 or from_faction >= faction_count or to_faction >= faction_count:
		return 0
	if from_faction == to_faction:
		return 0
	var unique: Dictionary = {}
	var ordered: Array = []
	for raw in cells:
		if not raw is Vector2i:
			return 0
		var cell: Vector2i = raw
		if not is_inside(cell) or not is_effective_cell(cell):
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
	if not is_effective_cell(cell):
		return "OUTSIDE"
	if faction_id < 0 or faction_id >= faction_count:
		return "INVALID_FACTION"
	var old: int = owners[cell.x][cell.y]
	if old == faction_id:
		return "SAME_CELL"
	if old < 0 or (old >= faction_count and old != neutral_owner_id()):
		return "OUTSIDE"
	owners[cell.x][cell.y] = faction_id
	if old == neutral_owner_id():
		neutral_count -= 1
	else:
		owner_counts[old] = maxi(0, int(owner_counts.get(old, 0)) - 1)
	owner_counts[faction_id] = int(owner_counts.get(faction_id, 0)) + 1
	_paint_cached_cell(cell, faction_id)
	_request_visual_update()
	_request_score_emit()
	if old == neutral_owner_id():
		neutral_captured.emit(cell, faction_id)
	captured.emit(cell, faction_id)
	return "HIT_NEUTRAL_CELL" if old == neutral_owner_id() else "HIT_ENEMY_CELL"


# Territory-only ownership change for the reserve economy. It never damages a
# turret, never claims a facility and never touches walls; returns 1 if the
# cell actually changed owner.
func claim_cell(cell: Vector2i, faction_id: int) -> int:
	if not is_inside(cell) or not is_effective_cell(cell) or faction_id < 0 or faction_id >= faction_count:
		return 0
	var old: int = owners[cell.x][cell.y]
	if old == faction_id or old < 0 or (old >= faction_count and old != neutral_owner_id()):
		return 0
	owners[cell.x][cell.y] = faction_id
	if old == neutral_owner_id():
		neutral_count -= 1
	else:
		owner_counts[old] = maxi(0, int(owner_counts.get(old, 0)) - 1)
	owner_counts[faction_id] = int(owner_counts.get(faction_id, 0)) + 1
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
	if owner_id < 0:
		return Color(0, 0, 0, 0)
	if owner_id == neutral_owner_id():
		if ArtStyleScript.miniature_enabled():
			return ArtStyleScript.NEUTRAL_TERRITORY
		var neutral := Color(0.30, 0.32, 0.36)
		neutral.a = 0.94
		return neutral
	if ArtStyleScript.miniature_enabled():
		var pigment := ArtStyleScript.territory_color(GameConfig.faction_color(owner_id))
		return pigment.lerp(Color("#acbaca"), 0.19) if court_art_enabled() or _field_terrain else pigment
	var c: Color = GameConfig.faction_color(owner_id).darkened(0.08)
	c.a = 0.94
	return c

# Cached cell colour. The tiny deterministic value variation gives large flat
# territory fields a hand-made miniature grain without a dense grid overlay;
# ownership remains exactly one cell per pixel of the cached texture.
func _territory_pixel_color(owner_id: int, x: int, y: int) -> Color:
	var c: Color = _owner_draw_color(owner_id)
	if owner_id < 0 or not ArtStyleScript.miniature_enabled():
		return c
	# CourtGround supplies its own grain. Adjacent cells of the same owner
	# need identical texels or the bevel shader would etch a false grid.
	if court_art_enabled() or _field_terrain:
		return Color(c, 1.0)
	# Gentle top-lit tabletop gradient + tiny deterministic per-cell grain.
	# Both are baked into the cached 1-px-per-cell texture, so runtime cost is
	# unchanged; ownership is still exactly one pixel per cell (no smoothing).
	var row_t: float = (float(y) + 0.5) / float(maxi(1, grid_size))
	var lift: float = (0.5 - row_t) * 0.040
	var h: int = absi((x * 73856093) ^ (y * 19349663) ^ (x * 83492791 + y * 297121507))
	var shade: int = (h % 5) - 2
	var delta: float = lift + float(shade) * 0.0045
	if delta > 0.0:
		c = c.lightened(delta)
	elif delta < 0.0:
		c = c.darkened(-delta)
	c.a = 1.0
	return c

func _cell_border_state(x: int, y: int) -> int:
	if x < 0 or y < 0 or x >= grid_size or y >= grid_size:
		return CELL_EXCLUDED
	if effective_mask.size() == grid_size and not bool(effective_mask[x][y]):
		return CELL_EXCLUDED
	if owners.size() != grid_size or not (owners[x] is Array) or y >= owners[x].size():
		return CELL_EXCLUDED
	return int(owners[x][y])

func _refresh_frontier_h(x: int, y: int) -> void:
	var key := Vector2i(x, y)
	var above: int = _cell_border_state(x, y - 1)
	var below: int = _cell_border_state(x, y)
	var edge: bool = above != below and not (above == CELL_EXCLUDED and below == CELL_EXCLUDED)
	if edge:
		_frontier_h[key] = above != CELL_EXCLUDED and below != CELL_EXCLUDED
	else:
		_frontier_h.erase(key)

func _refresh_frontier_v(x: int, y: int) -> void:
	var key := Vector2i(x, y)
	var left: int = _cell_border_state(x - 1, y)
	var right: int = _cell_border_state(x, y)
	var edge: bool = left != right and not (left == CELL_EXCLUDED and right == CELL_EXCLUDED)
	if edge:
		_frontier_v[key] = left != CELL_EXCLUDED and right != CELL_EXCLUDED
	else:
		_frontier_v.erase(key)

func _refresh_frontiers_for_cell(x: int, y: int) -> void:
	# Changing one cell can only affect its four surrounding edges.
	_refresh_frontier_h(x, y)
	_refresh_frontier_h(x, y + 1)
	_refresh_frontier_v(x, y)
	_refresh_frontier_v(x + 1, y)

func _rebuild_frontier_edges() -> void:
	_frontier_h.clear()
	_frontier_v.clear()
	if owners.size() != grid_size:
		return
	for x in range(grid_size):
		for y in range(grid_size + 1):
			_refresh_frontier_h(x, y)
	for y in range(grid_size):
		for x in range(grid_size + 1):
			_refresh_frontier_v(x, y)

func _rebuild_cell_texture() -> void:
	if owners.size() != grid_size:
		return
	cell_image = Image.create(grid_size, grid_size, false, Image.FORMAT_RGBA8)
	for x in range(grid_size):
		if not (owners[x] is Array):
			continue
		for y in range(grid_size):
			var owner_id: int = int(owners[x][y])
			if effective_mask.size() == grid_size and not bool(effective_mask[x][y]):
				owner_id = CELL_EXCLUDED
			cell_image.set_pixel(x, y, _territory_pixel_color(owner_id, x, y))
	cell_texture = ImageTexture.create_from_image(cell_image)
	cell_texture_dirty = false
	if ArtStyleScript.miniature_enabled():
		_rebuild_frontier_edges()

func _paint_cached_cell(cell: Vector2i, faction_id: int) -> void:
	if cell_image == null:
		return
	if not is_inside(cell):
		return
	cell_image.set_pixel(cell.x, cell.y, _territory_pixel_color(faction_id, cell.x, cell.y))
	cell_texture_dirty = true
	if ArtStyleScript.miniature_enabled():
		_refresh_frontiers_for_cell(cell.x, cell.y)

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

func map_pixel_size() -> float:
	return float(grid_size * cell_size)


func contains_local_point(point: Vector2, margin: float = 0.0) -> bool:
	var map_size: float = map_pixel_size()
	if not point.is_finite():
		return false
	if shape_id == "":
		return point.x >= margin and point.y >= margin \
			and point.x <= map_size - margin and point.y <= map_size - margin
	var half: float = map_size * 0.5
	var center := Vector2(half, half)
	var rel: Vector2 = (point - center) / half
	var ap: float = MapDefinition.apothem(shape_id) - margin / half
	if ap <= 0.0:
		return false
	for normal in MapDefinition.edge_normals(shape_id):
		if rel.dot(normal) > ap + MapDefinition.GEOMETRY_EPSILON:
			return false
	return true


# Muzzle flashes, trails and new shots share the same position. A corner
# turret's fan may extend past a square board before the first physics step.
func muzzle_position(world: Vector2) -> Vector2:
	if shape_id != "":
		return world
	var local := to_local(world)
	var clipped := local.clamp(Vector2.ZERO, Vector2.ONE * map_pixel_size())
	return world if local == clipped else to_global(clipped)


# M1-3 T0: earliest boundary crossing fraction t in [0, 1] along a local
# movement segment, or INF when the segment stays inside the board/polygon.
# Used by Bullet to order wall and boundary contacts within one tick.
func boundary_contact_fraction(local_start: Vector2, local_end: Vector2) -> float:
	if not local_start.is_finite() or not local_end.is_finite():
		return INF
	var map_size: float = map_pixel_size()
	if shape_id == "":
		# A corner muzzle can already be beyond an edge when a flood fans out.
		# Reuse the normal clamp/bounce unless the step returns inside that edge.
		if maxf(local_start.x, local_end.x) < 0.0 or minf(local_start.x, local_end.x) > map_size \
			or maxf(local_start.y, local_end.y) < 0.0 or minf(local_start.y, local_end.y) > map_size:
			return 0.0
		var best: float = INF
		if local_end.x < 0.0 and local_start.x >= 0.0 and local_end.x != local_start.x:
			best = minf(best, (0.0 - local_start.x) / (local_end.x - local_start.x))
		elif local_end.x > map_size and local_start.x <= map_size and local_end.x != local_start.x:
			best = minf(best, (map_size - local_start.x) / (local_end.x - local_start.x))
		if local_end.y < 0.0 and local_start.y >= 0.0 and local_end.y != local_start.y:
			best = minf(best, (0.0 - local_start.y) / (local_end.y - local_start.y))
		elif local_end.y > map_size and local_start.y <= map_size and local_end.y != local_start.y:
			best = minf(best, (map_size - local_start.y) / (local_end.y - local_start.y))
		if best == INF or best > 1.0:
			return INF
		return maxf(0.0, best)
	var half: float = map_size * 0.5
	var center := Vector2(half, half)
	var rel_start: Vector2 = (local_start - center) / half
	var rel_end: Vector2 = (local_end - center) / half
	var ap: float = MapDefinition.apothem(shape_id)
	var best_poly: float = INF
	for normal in MapDefinition.edge_normals(shape_id):
		var n: Vector2 = normal
		var s0: float = rel_start.dot(n)
		var s1: float = rel_end.dot(n)
		if s1 > ap + MapDefinition.GEOMETRY_EPSILON and s1 > s0:
			var fraction: float = (ap - s0) / (s1 - s0)
			if fraction < best_poly:
				best_poly = fraction
	if best_poly == INF or best_poly > 1.0:
		return INF
	return maxf(0.0, best_poly)


# Polygon-map discrete boundary response: project the post-move local point
# back inside every violated convex edge plane and mirror-reflect the direction,
# preserving speed. Like the historical square-map path (and deliberately not a
# continuous collision-time solve), this does not recompute remaining movement
# distance after the projected contact; that is an accepted M1 limit.
# Classic square maps keep the historical rectangular path in Bullet; this
# helper is only used when shape_id is non-empty.
func bounce_polygon_point(local_position: Vector2, direction: Vector2) -> Dictionary:
	var map_size: float = map_pixel_size()
	var half: float = map_size * 0.5
	var center := Vector2(half, half)
	var rel: Vector2 = (local_position - center) / half
	var dir: Vector2 = direction
	var normals: Array = MapDefinition.edge_normals(shape_id)
	var ap: float = MapDefinition.apothem(shape_id)
	var bounced: bool = false
	for _pass in range(4):
		var hit: bool = false
		for normal in normals:
			var n: Vector2 = normal
			var signed: float = rel.dot(n)
			if signed > ap + 0.000001:
				var overshoot: float = signed - ap
				rel -= n * overshoot
				if dir.dot(n) > 0.0:
					dir = dir - 2.0 * dir.dot(n) * n
				hit = true
				bounced = true
		if not hit:
			break
	for normal in normals:
		var n2: Vector2 = normal
		var signed2: float = rel.dot(n2)
		if signed2 > ap:
			rel -= n2 * (signed2 - ap)
	if dir.length_squared() > 0.0:
		dir = dir.normalized()
	return {"position": center + rel * half, "direction": dir, "bounced": bounced}


var _field_terrain := false


func enable_field_terrain() -> void:
	if ArtStyleScript.miniature_enabled():
		_field_terrain = true
		_rebuild_cell_texture()
		queue_redraw()


func court_art_enabled() -> bool:
	return court_study and map_id == MapRules.ROYAL_COURT and ArtStyleScript.miniature_enabled()


func toggle_court_art() -> void:
	if map_id != MapRules.ROYAL_COURT or not ArtStyleScript.miniature_enabled():
		return
	court_study = not court_study
	_rebuild_cell_texture()
	if is_instance_valid(fortress_renderer):
		fortress_renderer.queue_redraw()
	queue_redraw()


# Low effects use one filtered polygon behind the unfiltered cell canvas.
# The slight inset keeps the smooth coast inside the stepped boundary.
func _sync_court_plate() -> void:
	var span := float(grid_size * cell_size)
	var angle := get_global_transform_with_canvas().get_rotation()
	if _court_plate == null:
		_court_plate = Polygon2D.new()
		_court_plate.texture = HIGHLAND
		_court_plate.self_modulate = Color(0.79, 0.82, 0.87)
		_court_plate.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		_court_plate.show_behind_parent = true
		add_child(_court_plate)
	elif _court_plate.scale.x == span and is_equal_approx(_court_plate.texture_rotation, angle):
		return
	_court_plate.scale = Vector2.ONE * span
	var points := PackedVector2Array()
	for i in 6:
		points.append(Vector2.UP.rotated(i * PI / 3.0) * 0.492 + Vector2.ONE * 0.5)
	_court_plate.polygon = points
	_court_plate.uv = Transform2D(0.0, HIGHLAND.get_size(), 0.0, Vector2.ZERO) * points
	_court_plate.texture_rotation = angle
	var half := HIGHLAND.get_size() * 0.5
	_court_plate.texture_offset = half - half.rotated(angle)


func _sync_court_ground() -> void:
	var study := court_art_enabled()
	var low := ArtStyleScript.low_effect()
	if study and low:
		_sync_court_plate()
	if _court_plate != null:
		_court_plate.visible = study and low
	if (study or _field_terrain) and not low:
		if _court_ground == null:
			_court_ground = ShaderMaterial.new()
			_court_ground.shader = CourtGround
			if _field_terrain:
				_court_ground.set_shader_parameter("field_grid", grid_size)
			_court_ground.set_shader_parameter("landscape", HIGHLAND)
			_court_ground.set_shader_parameter("masonry", preload("res://assets/landscape/citadel.png"))
		if material != _court_ground:
			material = _court_ground
	elif _court_ground != null and material == _court_ground:
		material = null


func _draw() -> void:
	_sync_court_ground()
	redraw_calls_this_second += 1
	var size: float = grid_size * cell_size

	if cell_texture != null:
		if cell_texture_dirty:
			_upload_cell_texture()
		var tint := Color.WHITE
		if _court_plate != null and _court_plate.visible:
			tint.a = 0.56
		draw_texture_rect(cell_texture, Rect2(Vector2.ZERO, Vector2(size, size)), false, tint)
	else:
		for x in range(grid_size):
			for y in range(grid_size):
				if effective_mask.size() == grid_size and not bool(effective_mask[x][y]):
					continue
				var c: Color = _owner_draw_color(owners[x][y])
				draw_rect(Rect2(x * cell_size, y * cell_size, cell_size, cell_size), c, true)
	if ArtStyleScript.miniature_enabled():
		_draw_frontiers(size)


# True faction / neutral / map-mask frontier lines from the cached edge table.
# Drawn in two static passes (ink + soft rim light) so the real border reads
# strongly while internal cell boundaries stay quiet.
func _draw_frontiers(size: float) -> void:
	if _frontier_h.is_empty() and _frontier_v.is_empty():
		return
	var cs: float = float(cell_size)
	var low: bool = ArtStyleScript.low_effect()
	var horizontal := _frontier_h.keys()
	var vertical := _frontier_v.keys()
	var court := court_art_enabled()
	if court:
		# Waves mark the coast. Only playable cells share a front.
		horizontal = horizontal.filter(func(k): return _frontier_h[k])
		vertical = vertical.filter(func(k): return _frontier_v[k])
	var ink := Color(0.065, 0.090, 0.115, 0.66 if not low else 0.55)
	var rim := Color(0.96, 0.94, 0.88, 0.34)
	if court:
		ink.a = 0.63 if low else 0.54
		rim.a = 0.18
	var ink_w: float = 2.5 if not low else 1.8
	var rim_w: float = 1.0
	# Inset into the owned cell. Reuse the incremental frontier cache, including
	# neutral areas and corridors; the opposite side keeps its faction color.
	if local_player >= 0:
		var trim := Color("#d8fff8", 0.79) if court else Color("#ffe099")
		var shadow := Color("#101c2a", 0.18 if court else 0.54)
		for key in horizontal:
			var cell: Vector2i = key
			var side := -1 if _cell_border_state(cell.x, cell.y - 1) == local_player else 1
			if side < 0 or _cell_border_state(cell.x, cell.y) == local_player:
				var start := Vector2(cell) * cs + Vector2(0, side * 2.1)
				draw_line(start, start + Vector2(cs, 0), shadow, 4.0)
				draw_line(start, start + Vector2(cs, 0), trim, 2.0)
		for key in vertical:
			var cell: Vector2i = key
			var side := -1 if _cell_border_state(cell.x - 1, cell.y) == local_player else 1
			if side < 0 or _cell_border_state(cell.x, cell.y) == local_player:
				var start := Vector2(cell) * cs + Vector2(side * 2.1, 0)
				draw_line(start, start + Vector2(0, cs), shadow, 4.0)
				draw_line(start, start + Vector2(0, cs), trim, 2.0)
	for key in horizontal:
		var k: Vector2i = key
		var y: float = float(k.y) * cs
		draw_line(Vector2(float(k.x) * cs, y), Vector2(float(k.x + 1) * cs, y), ink, ink_w, true)
	for key in vertical:
		var k2: Vector2i = key
		var x: float = float(k2.x) * cs
		draw_line(Vector2(x, float(k2.y) * cs), Vector2(x, float(k2.y + 1) * cs), ink, ink_w, true)
	if low:
		return
	for key in horizontal:
		var k3: Vector2i = key
		var y3: float = float(k3.y) * cs
		draw_line(Vector2(float(k3.x) * cs, y3), Vector2(float(k3.x + 1) * cs, y3), rim, rim_w, true)
	for key in vertical:
		var k4: Vector2i = key
		var x4: float = float(k4.x) * cs
		draw_line(Vector2(x4, float(k4.y) * cs), Vector2(x4, float(k4.y + 1) * cs), rim, rim_w, true)
