extends Node2D
class_name BattlefieldDecorLayer

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")

var grid_size: int = GameConfig.GRID_SIZE
var cell_size: int = GameConfig.CELL_SIZE
var shape_id: String = ""
var grid_alpha: float = 0.0
var emblem_alpha_mul: float = 0.0

var _decor_dirty: bool = true
var _cached_grid_line_alpha: float = -1.0
var _cached_emblem_alpha_mul: float = -1.0


func mark_dirty() -> void:
	_decor_dirty = true
	queue_redraw()


func apply_visual_settings() -> void:
	var new_grid_alpha := GameConfig.get_grid_line_alpha()
	# 大面积阵营水印盖住领土与单位，是战斗画面层级最大的问题。表现层直接停用，
	# 不引入跨模块依赖；徽记改由控制仓标题、顶部阵营卡与结算页承载。
	var new_emblem_alpha: float = 0.0

	if (
		is_equal_approx(new_grid_alpha, _cached_grid_line_alpha)
		and is_equal_approx(new_emblem_alpha, _cached_emblem_alpha_mul)
		and not _decor_dirty
	):
		return

	_cached_grid_line_alpha = new_grid_alpha
	_cached_emblem_alpha_mul = new_emblem_alpha
	_decor_dirty = false

	grid_alpha = new_grid_alpha
	emblem_alpha_mul = new_emblem_alpha
	queue_redraw()


func configure(new_grid_size: int, new_cell_size: int, new_shape_id: String = "") -> void:
	if grid_size == new_grid_size and cell_size == new_cell_size and shape_id == new_shape_id and not _decor_dirty:
		return
	grid_size = new_grid_size
	cell_size = new_cell_size
	shape_id = new_shape_id
	_decor_dirty = false
	queue_redraw()

func _draw() -> void:
	var size: float = grid_size * cell_size

	if emblem_alpha_mul > 0.01 and not ArtStyle.miniature_enabled():
		_draw_emblems(size)

	if ArtStyle.miniature_enabled():
		# V07-2: the dense per-cell grid and the fixed square frame are gone.
		# Real ownership frontiers are drawn by Battlefield from its cached
		# edge table (updated only when territory changes), so nothing static
		# competes with the true country borders here.
		return

	# Legacy A/B path: old polygon outline and dense square grid.
	if shape_id != "":
		var center := Vector2(size * 0.5, size * 0.5)
		var half: float = size * 0.5
		var vertices: Array = MapDefinition.polygon_vertices(shape_id)
		var pts := PackedVector2Array()
		for v in vertices:
			pts.append(center + (v as Vector2) * half)
		if pts.size() >= 3:
			pts.append(pts[0])
			draw_polyline(pts, Color(0.46, 0.78, 0.96, 0.55), 2.0, true)
		return
	draw_rect(Rect2(0, 0, size, size), Color(0, 0, 0, 0.95), false, 4)

	for i in range(grid_size + 1):
		var p: float = i * cell_size
		draw_line(Vector2(p, 0), Vector2(p, size), Color(0, 0, 0, grid_alpha), 1)
		draw_line(Vector2(0, p), Vector2(size, p), Color(0, 0, 0, grid_alpha), 1)

func _draw_emblems(size: float) -> void:
	var q: float = size * 0.25
	var r: float = size * 0.145
	_draw_blue_emblem(Vector2(q, q), r)
	_draw_red_emblem(Vector2(size - q, q), r)
	_draw_green_emblem(Vector2(q, size - q), r)
	_draw_yellow_emblem(Vector2(size - q, size - q), r)

func _draw_blue_emblem(center: Vector2, radius: float) -> void:
	var c: Color = Color(1, 1, 1, 0.11 * emblem_alpha_mul)
	draw_circle(center, radius, c)
	draw_circle(center + Vector2(radius * 0.25, 0), radius * 0.82, Color(0, 0, 0, 0.06))
	draw_arc(center, radius * 1.15, 0.2, TAU - 0.2, 40, Color(1, 1, 1, 0.07 * emblem_alpha_mul), 4.0)

func _draw_red_emblem(center: Vector2, radius: float) -> void:
	var c: Color = Color(1, 1, 1, 0.11 * emblem_alpha_mul)
	draw_circle(center, radius * 0.78, c)
	draw_circle(center + Vector2(-radius * 0.25, -radius * 0.10), radius * 0.14, Color(0, 0, 0, 0.12))
	draw_circle(center + Vector2(radius * 0.25, -radius * 0.10), radius * 0.14, Color(0, 0, 0, 0.12))
	var jaw: PackedVector2Array = PackedVector2Array([
		center + Vector2(-radius * 0.42, radius * 0.12),
		center + Vector2(radius * 0.42, radius * 0.12),
		center + Vector2(radius * 0.28, radius * 0.52),
		center + Vector2(-radius * 0.28, radius * 0.52)
	])
	draw_colored_polygon(jaw, c)

func _draw_green_emblem(center: Vector2, radius: float) -> void:
	var c: Color = Color(1, 1, 1, 0.11 * emblem_alpha_mul)
	draw_circle(center, radius * 0.12, c)
	for i in range(8):
		var ang: float = TAU * float(i) / 8.0
		draw_line(center, center + Vector2.RIGHT.rotated(ang) * radius * 0.72, c, 3.0)
	draw_arc(center, radius * 0.86, 0, TAU, 40, Color(1, 1, 1, 0.09 * emblem_alpha_mul), 4.0)

func _draw_yellow_emblem(center: Vector2, radius: float) -> void:
	var c: Color = Color(1, 1, 1, 0.11 * emblem_alpha_mul)
	var pts: PackedVector2Array = PackedVector2Array()
	for i in range(10):
		var rr: float = radius if i % 2 == 0 else radius * 0.45
		var ang: float = -PI * 0.5 + TAU * float(i) / 10.0
		pts.append(center + Vector2.RIGHT.rotated(ang) * rr)
	draw_colored_polygon(pts, c)
