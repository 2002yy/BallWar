extends Node2D
class_name PreviewBoard

# V07-2 menu preview board: four muted territory quadrants on a soft board
# plate, one strong dark-ink frontier cross with a light rim, and subtle tile
# grain. No dense grid, no glass sheen, no mechanical bezel. Faction colours
# are still resolved live from GameConfig.faction_color() via the shared corner
# order injected by PreviewSceneView, so palette switching redraws correctly.

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")

@export var corner_faction_ids: Array = []

@export var board_size: float = 340.0
@export var grid_cells: int = 40
@export var recess: float = 12.0


func _draw() -> void:
	if board_size <= 8.0:
		return
	var half: float = board_size * 0.5
	var board := Rect2(Vector2(-half, -half), Vector2(board_size, board_size))

	# Quiet plate under the board (visible as the rounded rim).
	var plate := board.grow(8.0)
	draw_rect(Rect2(plate.position + Vector2(0.0, 4.0), plate.size), Color(0.0, 0.0, 0.0, 0.28), true)
	draw_rect(plate, ArtStyle.BOARD_BASE, true)
	draw_rect(plate, ArtStyle.BOARD_EDGE, false, 1.6)

	_draw_quadrants(board)
	_draw_frontier(board)


func _corner_ids() -> Array:
	if corner_faction_ids.size() == 4:
		return corner_faction_ids
	return LayoutCoordinator.corner_faction_order()


func faction_color_at(corner_index: int) -> Color:
	var ids := _corner_ids()
	return GameConfig.faction_color(int(ids[clampi(corner_index, 0, 3)]))


func _territory_at(corner_index: int) -> Color:
	return ArtStyle.territory_color(faction_color_at(corner_index))


func _draw_quadrants(board: Rect2) -> void:
	# Order matches LayoutCoordinator.CORNER_KEYS: top-left, top-right,
	# bottom-left, bottom-right.
	var half: float = board.size.x * 0.5
	draw_rect(Rect2(board.position, Vector2(half, half)), _territory_at(0), true)
	draw_rect(Rect2(board.position + Vector2(half, 0.0), Vector2(half, half)), _territory_at(1), true)
	draw_rect(Rect2(board.position + Vector2(0.0, half), Vector2(half, half)), _territory_at(2), true)
	draw_rect(Rect2(board.position + Vector2(half, half), Vector2(half, half)), _territory_at(3), true)


func _draw_frontier(board: Rect2) -> void:
	var half: float = board.size.x * 0.5
	var mid_v: float = board.position.x + half
	var mid_h: float = board.position.y + half
	var ink := Color(0.065, 0.090, 0.115, 0.68)
	var rim := Color(0.96, 0.94, 0.88, 0.36)
	draw_line(Vector2(mid_v, board.position.y), Vector2(mid_v, board.position.y + board.size.y), ink, 3.0, true)
	draw_line(Vector2(board.position.x, mid_h), Vector2(board.position.x + board.size.x, mid_h), ink, 3.0, true)
	draw_line(Vector2(mid_v + 1.6, board.position.y + 2.0), Vector2(mid_v + 1.6, board.position.y + board.size.y - 2.0), rim, 1.0, true)
	draw_line(Vector2(board.position.x + 2.0, mid_h + 1.6), Vector2(board.position.x + board.size.x - 2.0, mid_h + 1.6), rim, 1.0, true)
	# Outer perimeter of the playable board: same two-pass frontier language.
	var outer_ink := [board.position, Vector2(board.end.x, board.position.y), board.end, Vector2(board.position.x, board.end.y)]
	for i in range(4):
		draw_line(outer_ink[i], outer_ink[(i + 1) % 4], ink, 2.6, true)
