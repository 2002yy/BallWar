extends RefCounted

# Bullet presentation. Same contract as the other renderers: draw(canvas_item, snapshot).
#
# Bullets are the highest-count object in the game (pool caps at 6000), so the
# budget here is deliberately tight: at most five primitives per bullet, and the
# `simple` path stays a single filled circle. Anything that reads as "material"
# has to come from the arrangement of those few shapes, not from more layers.

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")


# Shared radial ink for high density fire. One quad replaces three overlapping
# discs per shell. The colour comes from the active palette at draw time.
static var _beads: Dictionary = {}


static func _bead(c: CanvasItem, color: Color, r: float, hot: bool) -> void:
	if not _beads.has(hot):
		var gradient := Gradient.new()
		gradient.offsets = PackedFloat32Array([0, 0.39, 0.49, 0.70, 0.78, 0.90, 1.0])
		var core := Color(1.65, 1.65, 1.5, 1) if hot else Color.WHITE
		gradient.colors = PackedColorArray([core, core, Color.WHITE, Color.WHITE,
			Color("#434956"), Color("#252b31"), Color(0.1, 0.1, 0.1, 0)])
		var tex := GradientTexture2D.new()
		tex.width = 32
		tex.height = 32
		tex.use_hdr = true
		tex.fill = GradientTexture2D.FILL_RADIAL
		tex.fill_from = Vector2(0.5, 0.5)
		tex.fill_to = Vector2(1, 0.5)
		tex.gradient = gradient
		_beads[hot] = tex
	c.draw_texture_rect(_beads[hot], Rect2(-r, -r, r * 2, r * 2), false, color)


static func draw(c: CanvasItem, s: Dictionary) -> void:
	var color: Color = s.get("color", Color.WHITE)
	var radius: float = float(s.get("radius", 5.0))
	var weight: int = maxi(1, int(s.get("weight", 1)))
	var remaining: int = clampi(int(s.get("remaining", weight)), 1, weight)
	if weight > 1:
		# F3: brightness/intensity fades as remaining fire is spent; W=1 keeps
		# the exact historical colour.
		var ratio: float = float(remaining) / float(weight)
		color = color.lightened(0.08 + 0.20 * ratio)

	var style: String = ArtStyle.slot_style(ArtStyle.SLOT_BULLET)
	var court := bool(s.get("court", false)) and style == ArtStyle.MINIATURE_MODERN
	if style == ArtStyle.MINIATURE_MODERN:
		color = ArtStyle.bullet_color(color)
	if court:
		# A narrow dark rim separates a shot from its own territory.
		# Salvo spacing and the one-quad pressure path stay intact.
		radius *= 1.04 if s.get("salvo", false) else 1.10
		color = color.lightened(0.08)

	if style == ArtStyle.MINIATURE_MODERN and (s.get("reduce", false) or s.get("simple", false)):
		var salvo := bool(s.get("salvo", false))
		_bead(c, color, radius * (0.99 if salvo else 1.09), salvo or remaining >= 2)
		return
	if style == ArtStyle.MINIATURE_MODERN and bool(s.get("salvo", false)):
		# Smaller silhouette separates neighboring shots in a tightly spaced fan.
		var r := radius * 0.78
		c.draw_circle(Vector2.ZERO, r + 0.95, Color("#1b2630"))
		c.draw_circle(Vector2.ZERO, r, color)
		c.draw_circle(Vector2.ZERO, r * (0.42 if remaining < 3 else 0.61), Color("#fff5c8"))
		return
	if bool(s.get("simple", false)):
		c.draw_circle(Vector2.ZERO, radius, color)
		return

	var reduce: bool = bool(s.get("reduce", false)) or ArtStyle.low_effect()
	if style == ArtStyle.MINIATURE_MODERN:
		if remaining >= 2 and not reduce:
			c.draw_circle(Vector2.ZERO, radius * (1.4 + 0.12 * remaining), Color(color, 0.28))
		_miniature(c, color, radius, reduce, weight, remaining, court)
	elif style == ArtStyle.MECHANIC:
		_mechanic(c, color, radius, reduce, weight, remaining)
	else:
		_pinball(c, color, radius, reduce, weight, remaining)


# One shared gradient per palette colour and fire tint. Keep the dark
# silhouette inside a translucent fringe so a shot crosses both rock and grass.
static var _court_shells: Dictionary = {}


static func _court_shell(color: Color) -> GradientTexture2D:
	if not _court_shells.has(color):
		var gradient := Gradient.new()
		gradient.offsets = PackedFloat32Array([0, 0.43, 0.59, 0.67, 0.71, 0.84, 0.87, 1.0])
		var ink := Color("#101624")
		gradient.colors = PackedColorArray([color.lightened(0.28), color, color.darkened(0.23),
			color, ink, ink, Color(color.lightened(0.65), 0.62), Color(color, 0.0)])
		var shell := GradientTexture2D.new()
		shell.width = 32
		shell.height = 32
		shell.fill = GradientTexture2D.FILL_RADIAL
		shell.fill_from = Vector2(0.5, 0.5)
		shell.fill_to = Vector2(1, 0.5)
		shell.gradient = gradient
		_court_shells[color] = shell
	return _court_shells[color]


# V07-2 miniature shell: dark clean rim + bright faction bead + crisp white
# specular over a muted territory field. Still <= 5 primitives at W=1.
static func _miniature(c: CanvasItem, color: Color, r: float, reduce: bool, weight: int = 1, remaining: int = 1, court := false) -> void:
	if court:
		var shell := _court_shell(color)
		var extent := r * 1.48
		c.draw_texture_rect(shell, Rect2(-extent, -extent, extent * 2, extent * 2), false)
		c.draw_circle(Vector2(-0.30, -0.34) * r, r * 0.33, Color.WHITE, true, -1, true)
		_heavy_core(c, r, weight, remaining, reduce)
		return
	if reduce:
		c.draw_circle(Vector2.ZERO, r + 0.8, Color(0.085, 0.115, 0.145, 0.90))
		c.draw_circle(Vector2.ZERO, r, color)
		if remaining >= 2:
			c.draw_circle(Vector2.ZERO, r * 0.34, Color(1.0, 1.0, 1.0, 0.55 + 0.20 * float(remaining) / float(maxi(1, weight))))
		return
	c.draw_circle(Vector2(0.9, 1.2), r + 1.1, Color(0.0, 0.0, 0.0, 0.20))
	c.draw_circle(Vector2.ZERO, r + 1.0, Color("#19232C"))
	c.draw_circle(Vector2.ZERO, r, color)
	c.draw_circle(Vector2(-r * 0.30, -r * 0.32), r * 0.27, Color(1.0, 1.0, 1.0, 0.78))
	c.draw_arc(Vector2.ZERO, r * 0.72, 0.45, 2.55, 10, Color(color.darkened(0.32), 0.50), maxf(1.0, r * 0.16), true)
	_heavy_core(c, r, weight, remaining, reduce)


# F3 lightweight remaining-fire read: W=1 keeps the original two shapes exactly;
# heavier shells add layers only while effective remaining fire supports them:
# remaining 4 = double ring + bright core, 3 = ring + core dot, 2 = one ring,
# 1 = plain small shell (fully spent heavy shell looks light again).
static func _heavy_core(c: CanvasItem, r: float, weight: int, remaining: int, reduce: bool) -> void:
	if weight <= 1 or remaining < 2:
		return
	var ratio: float = clampf(float(remaining) / float(weight), 0.0, 1.0)
	c.draw_arc(Vector2.ZERO, r * 0.62, 0.0, TAU, 20, Color(1.0, 1.0, 1.0, 0.38 + 0.24 * ratio), 1.3, true)
	if remaining >= 3:
		c.draw_circle(Vector2.ZERO, r * 0.20, Color(1.0, 1.0, 1.0, 0.35 + 0.30 * ratio))
	if remaining >= 4:
		c.draw_arc(Vector2.ZERO, r * 0.34, 0.0, TAU, 16, Color(1.0, 1.0, 1.0, 0.78), 1.2, true)
		if not reduce:
			c.draw_circle(Vector2.ZERO, r * 0.16, Color(1.0, 1.0, 1.0, 0.95))


static func _mechanic(c: CanvasItem, color: Color, r: float, reduce: bool, weight: int = 1, remaining: int = 1) -> void:
	# Dark casing, then the energy payload inside it.
	if not reduce:
		c.draw_circle(Vector2(1.4, 1.6), r + 1.1, Color(0.0, 0.0, 0.0, 0.26))
	c.draw_circle(Vector2.ZERO, r + 0.9, Color(0.07, 0.08, 0.11, 0.95))
	c.draw_circle(Vector2.ZERO, r, color)
	if reduce:
		if remaining >= 2:
			c.draw_circle(Vector2.ZERO, r * 0.34, Color(1.0, 1.0, 1.0, 0.55 + 0.20 * float(remaining) / float(maxi(1, weight))))
		return
	# Rim light on the lower-right edge reads as a lit sphere, not a flat dot.
	# (A dark crescent disc was tried first and spilled outside the body at this
	# radius, which looked like a blob rather than shading.)
	c.draw_arc(Vector2.ZERO, r * 0.62, 2.35, 5.05, 10, Color(color.lightened(0.55), 0.75), 1.1, true)
	# Specular.
	c.draw_circle(Vector2(-r * 0.34, -r * 0.36), r * 0.30, Color(1.0, 1.0, 1.0, 0.88))
	_heavy_core(c, r, weight, remaining, reduce)


static func _pinball(c: CanvasItem, color: Color, r: float, reduce: bool, weight: int = 1, remaining: int = 1) -> void:
	c.draw_circle(Vector2.ZERO, r + 1.0, Color(0.10, 0.12, 0.16, 0.9))
	c.draw_circle(Vector2.ZERO, r, color.lightened(0.12))
	if reduce:
		if remaining >= 2:
			c.draw_circle(Vector2.ZERO, r * 0.34, Color(1.0, 1.0, 1.0, 0.55 + 0.20 * float(remaining) / float(maxi(1, weight))))
		return
	c.draw_arc(Vector2.ZERO, r * 0.80, 0.55, 3.30, 12, Color(1.0, 1.0, 1.0, 0.55), 1.2, true)
	c.draw_circle(Vector2(-r * 0.30, -r * 0.34), r * 0.34, Color(1.0, 1.0, 1.0, 0.95))
	c.draw_circle(Vector2(r * 0.26, r * 0.30), r * 0.20, Color(color.darkened(0.35), 0.65))
	_heavy_core(c, r, weight, remaining, reduce)
