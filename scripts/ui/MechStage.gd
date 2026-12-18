extends Control

# V07-2 menu stage chrome: clean rounded preview card, quiet header rule and a
# warm accent underline. Scanlines, corner brackets, lock ticks and footer
# rulers were removed. Presentation only: geometry comes from StartMenu's
# layout dictionary as before.

const MechThemeScript = preload("res://scripts/ui/MechTheme.gd")

@export var corner_cut: float = 16.0
@export var header_height: float = 34.0
@export var footer_height: float = 12.0
@export var side_pad: float = 10.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)
	queue_redraw()


func _window_rect() -> Rect2:
	return Rect2(
		Vector2(side_pad, header_height),
		Vector2(size.x - side_pad * 2.0, size.y - header_height - footer_height)
	)


func _draw() -> void:
	if size.x < 24.0 || size.y < 24.0:
		return
	var stage := Rect2(Vector2.ZERO, size)
	var radius: float = clampf(corner_cut, 8.0, 18.0)
	var backdrop := StyleBoxFlat.new()
	backdrop.bg_color = Color("#16212B")
	backdrop.border_color = MechThemeScript.EDGE
	backdrop.set_border_width_all(1)
	backdrop.set_corner_radius_all(int(radius))
	backdrop.anti_aliasing = true
	draw_style_box(backdrop, stage)

	var window := _window_rect()
	# Subtle tabletop preview mat behind the actual live preview nodes.
	var mat := StyleBoxFlat.new()
	mat.bg_color = Color("#1E2B37")
	mat.border_color = Color(MechThemeScript.EDGE_LO, 0.85)
	mat.set_border_width_all(1)
	mat.set_corner_radius_all(14)
	mat.anti_aliasing = true
	draw_style_box(mat, window.grow(1.0))

	# Header rule: quiet full-width line + short warm accent underline.
	var y: float = header_height - 1.0
	draw_line(Vector2(side_pad + 2.0, y), Vector2(size.x - side_pad - 2.0, y), Color(MechThemeScript.EDGE, 0.80), 1.0, true)
	draw_line(Vector2(side_pad + 2.0, y), Vector2(side_pad + 2.0 + minf(128.0, window.size.x * 0.30), y), Color(MechThemeScript.GOLD, 0.88), 2.0, true)
