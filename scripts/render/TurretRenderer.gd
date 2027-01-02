extends RefCounted

# Turret presentation. Same contract as ChamberRenderer: draw(canvas_item, snapshot).
#
# Draws in the turret's local space, where +X is the barrel direction (the node's
# rotation already points the barrel). Nothing here reads or writes simulation
# state - every value comes in through the snapshot.

const CourtArt = preload("res://scripts/render/CourtArt.gd")
const ArtStyle = preload("res://scripts/render/ArtStyle.gd")


static func draw(c: CanvasItem, s: Dictionary) -> void:
	var radius: float = float(s.get("radius", 18.0))
	if bool(s.get("destroyed", false)):
		_draw_wreck(c, s, radius)
		return

	var style: String = ArtStyle.slot_style(ArtStyle.SLOT_TURRET)
	if style == ArtStyle.MINIATURE_MODERN:
		_draw_miniature(c, s, radius)
		_draw_torn_armor(c, s, radius)
		return
	if style == ArtStyle.MECHANIC:
		_draw_mechanic(c, s, radius)
	else:
		_draw_pinball(c, s, radius)

	_draw_stockpile_ring(c, s, radius)
	_draw_upgrade_markers(c, s, radius)
	_draw_torn_armor(c, s, radius)
	_draw_health_bar(c, s, radius)


# Keep the breech, muzzle and upgrade markers readable. Damage follows current
# health, so loading a save or repairing a gun needs no visual state replay.
static func damage_stage(ratio: float) -> int:
	return 2 if ratio <= 1.0 / 3 else (1 if ratio <= 2.0 / 3 else 0)


static func _draw_torn_armor(c: CanvasItem, s: Dictionary, r: float) -> void:
	if s.get("neutral", false):
		return
	var stage := damage_stage(s.get("health_ratio", 1.0))
	for i in stage:
		var a := 3.85 if i == 0 else 1.82
		var n := Vector2.from_angle(a)
		var tangent := n.orthogonal()
		var crater := PackedVector2Array()
		for v in [Vector2(0.92, -0.38), Vector2(1.03, -0.06), Vector2(0.94, 0.38),
				Vector2(0.70, 0.25), Vector2(0.53, 0.1), Vector2(0.64, -0.06), Vector2(0.56, -0.25)]:
			crater.append((n * v.x + tangent * v.y) * r)
		c.draw_colored_polygon(crater, Color("#222129"))
		c.draw_polyline(crater.slice(2), Color("#100f16"), 2.8, true)
		c.draw_polyline(crater.slice(3), Color("#ff9544") if stage == 2 else Color("#b99069"), 1.5, true)
		c.draw_line(crater[4], n * r * 0.25, Color("#1d1a1d"), 2.2)
	if stage == 2:
		c.draw_arc(Vector2.ZERO, r * 0.44, 0.9, 4.6, 20, Color("#e75121"), 2.8, true)
		c.draw_arc(Vector2.ZERO, r * 0.44, 1.3, 3.9, 12, Color("#ffe992"), 1.2, true)


# -------------------------------------------------------------- miniature ---
# V07-2 modern miniature tabletop piece: a compact faction-coloured pedestal,
# warm ivory ring, clear slate barrel with a lit top bevel, bright faction core
# and explicit level pips. Collision radius, muzzle position and rotation are
# untouched - only the visual language changes.
static func _draw_miniature(c: CanvasItem, s: Dictionary, r: float) -> void:
	var color: Color = s.get("color", Color.WHITE)
	var low: bool = ArtStyle.low_effect()
	var neutral: bool = bool(s.get("neutral", false))

	if s.get("court", false):
		_draw_hit_flash(c, s, r)
		CourtArt.draw_gun(c, s, r)
		_draw_miniature_signals(c, s, r, color, low)
		return

	# Soft layered drop shadow gives the piece gentle tabletop height.
	if not low:
		c.draw_circle(Vector2(1.8, 2.4), r * 1.14, Color(0.0, 0.0, 0.0, 0.12))
		c.draw_circle(Vector2(2.2, 2.8), r * 1.06, Color(0.0, 0.0, 0.0, 0.28))
	else:
		c.draw_circle(Vector2(1.8, 2.4), r * 1.06, Color(0.0, 0.0, 0.0, 0.22))
	_draw_hit_flash(c, s, r)

	# Auxiliary turrets get four ivory corner prongs so primary/auxiliary read
	# differently at normal zoom without changing their physical radius.
	if bool(s.get("auxiliary", false)):
		for i in 4:
			var ang: float = PI * 0.25 + float(i) * PI * 0.5
			var p: Vector2 = Vector2.RIGHT.rotated(ang) * (r * 1.10)
			var side: Vector2 = Vector2.RIGHT.rotated(ang + PI * 0.5)
			var radial: Vector2 = Vector2.RIGHT.rotated(ang)
			var prong := PackedVector2Array([
				p + radial * (r * 0.14),
				p + side * (r * 0.17),
				p - radial * (r * 0.05),
				p - side * (r * 0.17),
			])
			c.draw_colored_polygon(prong, Color("#15202A"))
			var inner := PackedVector2Array([
				p + radial * (r * 0.10),
				p + side * (r * 0.12),
				p - radial * (r * 0.03),
				p - side * (r * 0.12),
			])
			c.draw_colored_polygon(inner, ArtStyle.IVORY if not neutral else Color("#C7D0D5"))

	# Pedestal: dark outline, faction-coloured plinth, ivory inner ring.
	var base_col: Color = Color("#7F8B96") if neutral else ArtStyle.accent_color(color)
	c.draw_circle(Vector2.ZERO, r * 1.05, Color("#172029"))
	c.draw_circle(Vector2.ZERO, r * 0.98, base_col)
	if not low:
		c.draw_arc(Vector2.ZERO, r * 0.92, PI * 1.04, PI * 1.72, 14, Color(1.0, 1.0, 1.0, 0.36), maxf(1.0, r * 0.075), true)
		c.draw_arc(Vector2.ZERO, r * 0.92, PI * 0.08, PI * 0.72, 14, Color(0.0, 0.0, 0.0, 0.26), maxf(1.0, r * 0.075), true)
	c.draw_circle(Vector2.ZERO, r * 0.80, Color("#1E2833"))
	c.draw_circle(Vector2.ZERO, r * 0.74, Color("#E3DED2") if not neutral else Color("#C8D0D6"))
	if not low:
		c.draw_arc(Vector2.ZERO, r * 0.74, PI * 1.06, PI * 1.82, 12, Color(1.0, 1.0, 1.0, 0.72), 1.2, true)
		c.draw_arc(Vector2.ZERO, r * 0.74, PI * 0.06, PI * 0.62, 10, Color(0.16, 0.20, 0.24, 0.20), 1.4, true)

	var charge: float = clampf(float(s.get("burst_ratio", 0.0)), 0.0, 1.0)
	var kick := maxf(float(s.get("muzzle_flash", 0)), float(s.get("salvo_kick", 0)))
	charge = maxf(charge, maxf(float(s.get("stockpile_ratio", 0)), float(s.get("salvo_kick", 0))))
	c.draw_set_transform(Vector2.LEFT * kick * kick * 3.6)
	_draw_miniature_barrel(c, color, r, low, neutral, charge)
	c.draw_set_transform(Vector2.ZERO)


	# Faction core: bright bead on the ivory ring, easy to read at 18 px radius.
	var core: Color = Color("#8D98A2") if neutral else ArtStyle.accent_color(color)
	core = core.lerp(Color("#fff2ae"), charge * 0.84)
	if charge > 0.0:
		c.draw_circle(Vector2.ZERO, r * 0.58, Color("#ffd673", charge * 0.4))
	if bool(s.get("locked", false)):
		core = core.lerp(Color.WHITE, 0.26)
	c.draw_circle(Vector2.ZERO, r * 0.43, Color("#18222C"))
	c.draw_circle(Vector2.ZERO, r * 0.36, core)
	if not low:
		c.draw_arc(Vector2.ZERO, r * 0.36, 0.0, TAU, 20, Color(core.lightened(0.45), 0.70 + 0.20 * charge), 1.1, true)
		c.draw_circle(Vector2(-r * 0.11, -r * 0.13), r * 0.15, Color(1.0, 1.0, 1.0, 0.62))
		c.draw_circle(Vector2(-r * 0.15, -r * 0.18), r * 0.06, Color(1.0, 1.0, 1.0, 0.88))

	if neutral:
		_draw_neutral_ring(c, r * 1.13)

	_draw_miniature_signals(c, s, r, color, low)


static func _draw_miniature_signals(c: CanvasItem, s: Dictionary, r: float, color: Color, low: bool) -> void:
	if not s.get("presentation_bound", false):
		_draw_muzzle_flash(c, color, r, low, float(s.get("muzzle_flash", 0.0)))
	_draw_stockpile_ring(c, s, r)
	_draw_miniature_level_markers(c, s, r)


static func _draw_miniature_barrel(c: CanvasItem, color: Color, r: float, low: bool, neutral: bool, charge: float) -> void:
	var body := PackedVector2Array([
		Vector2(r * 0.28, -r * 0.33),
		Vector2(r * 1.46, -r * 0.26),
		Vector2(r * 1.46, r * 0.26),
		Vector2(r * 0.28, r * 0.33),
	])
	ArtStyle.outlined_polygon(c, body, Color("#303C4A"), Color("#131B23"), 1.3)
	if not low:
		# Lit top bevel and shaded lower edge read as a simple painted model.
		c.draw_line(Vector2(r * 0.36, -r * 0.22), Vector2(r * 1.40, -r * 0.17), Color(0.62, 0.71, 0.80, 0.72), maxf(1.0, r * 0.07), true)
		c.draw_line(Vector2(r * 0.38, r * 0.23), Vector2(r * 1.38, r * 0.18), Color(0.05, 0.08, 0.11, 0.55), maxf(1.0, r * 0.06), true)
	# Faction band around the barrel root.
	var band_col: Color = Color("#9CA7B1") if neutral else ArtStyle.accent_color(color)
	c.draw_line(Vector2(r * 0.62, -r * 0.30), Vector2(r * 0.62, r * 0.30), band_col, maxf(2.0, r * 0.14), true)
	c.draw_line(Vector2(r * 0.62, -r * 0.30), Vector2(r * 0.62, r * 0.30), Color(0.07, 0.10, 0.13, 0.50), 1.0, true)

	# Rounded muzzle collar with a dark bore; barrel length stays r*1.6.
	c.draw_circle(Vector2(r * 1.46, 0.0), r * 0.31, Color("#131B23"))
	c.draw_circle(Vector2(r * 1.46, 0.0), r * 0.25, Color("#3D4A59"))
	c.draw_circle(Vector2(r * 1.50, 0.0), r * 0.15, Color("#0C1218"))
	if not low:
		# Warm charge glint deep in the bore while a volley is in flight.
		c.draw_circle(Vector2(r * 1.50, 0.0), r * (0.055 + 0.035 * charge), Color(color.lightened(0.55), 0.65 + 0.30 * charge))


static func _draw_miniature_level_markers(c: CanvasItem, s: Dictionary, r: float) -> void:
	var level: int = clampi(int(s.get("upgrade_level", 0)), 0, GameConfig.TURRET_UPGRADE_MAX_LEVEL)
	var flash: float = clampf(float(s.get("upgrade_flash", 0.0)), 0.0, 1.0)
	var color: Color = s.get("color", Color.WHITE)
	var low: bool = ArtStyle.low_effect()
	var pips: int = level + 1

	# Level pips (I / II / III): 1..3 warm beads along the bottom of the rim.
	for i in pips:
		var ang: float = PI * 0.5 + (float(i) - float(pips - 1) * 0.5) * 0.30
		var p: Vector2 = Vector2.RIGHT.rotated(ang) * (r * 0.96)
		c.draw_circle(p, 2.5, Color("#131C25"))
		c.draw_circle(p, 1.75, Color("#F4D89E") if not low else Color("#E8D5AA"))
	if level >= 1:
		# II: four warm ivory rim clips make the upgraded hull readable.
		for i in 4:
			var center: float = PI * 0.25 + float(i) * PI * 0.5
			c.draw_arc(Vector2.ZERO, r * 1.06, center - 0.30, center + 0.30, 8, Color("#141D26"), 3.2, true)
			c.draw_arc(Vector2.ZERO, r * 1.06, center - 0.30, center + 0.30, 8, Color(0.96, 0.87, 0.68, 0.95), 1.9, true)
	if level >= 2:
		# III: clean full outer ring + bright core collar.
		c.draw_arc(Vector2.ZERO, r * 1.15, 0.0, TAU, 36, Color("#141D26"), 3.2, true)
		c.draw_arc(Vector2.ZERO, r * 1.15, 0.0, TAU, 36, Color(0.98, 0.88, 0.66, 0.95), 1.8, true)
		c.draw_arc(Vector2.ZERO, r * 0.60, 0.0, TAU, 24, Color(1.0, 1.0, 1.0, 0.42), 1.4, true)
	if flash > 0.0:
		var grow: float = 1.0 - flash
		var ring_radius: float = r * (1.26 + 0.92 * grow)
		c.draw_arc(Vector2.ZERO, ring_radius, 0.0, TAU, 32, Color(color.lightened(0.55), 0.72 * flash), 2.4, true)
		c.draw_arc(Vector2.ZERO, r * (1.05 + 0.25 * grow), 0.0, TAU, 24, Color(1.0, 1.0, 1.0, 0.42 * flash), 1.6, true)


# Drawn by the non-rotating TurretHudOverlay child in the turret's canvas-layer
# coordinates, so the bar always stays horizontal below the piece.
static func draw_health_overlay(c: CanvasItem, ratio: float, r: float) -> void:
	var safe_ratio: float = clampf(ratio, 0.0, 1.0)
	var w: float = 42.0
	var h: float = 5.0
	var origin := Vector2(-w * 0.5, r + 12.0)
	c.draw_rect(Rect2(origin - Vector2(1.2, 1.2), Vector2(w + 2.4, h + 2.4)), Color(0.02, 0.03, 0.04, 0.78), true)
	c.draw_rect(Rect2(origin, Vector2(w, h)), Color("#131C25"), true)
	if safe_ratio <= 0.0:
		return
	var fill := Color("#73BE93")
	if safe_ratio < 0.35:
		fill = Color("#D9756C")
	elif safe_ratio < 0.65:
		fill = Color("#E0B35F")
	var fill_w: float = maxf(0.0, (w - 2.0) * safe_ratio)
	if fill_w <= 0.0:
		return
	c.draw_rect(Rect2(origin + Vector2(1.0, 1.0), Vector2(fill_w, h - 2.0)), fill, true)
	if not ArtStyle.low_effect():
		var top_y: float = origin.y + 1.5
		c.draw_line(Vector2(origin.x + 1.5, top_y), Vector2(origin.x + 1.5 + maxf(0.0, fill_w - 1.0), top_y), Color(1.0, 1.0, 1.0, 0.34), 1.0, true)


# ---------------------------------------------------------------- mechanic ---

static func _draw_mechanic(c: CanvasItem, s: Dictionary, r: float) -> void:
	var color: Color = s.get("color", Color.WHITE)
	var low: bool = ArtStyle.low_effect()
	var neutral: bool = bool(s.get("neutral", false))

	c.draw_circle(Vector2(2.8, 3.4), r * 1.05, Color(0.0, 0.0, 0.0, 0.34))
	_draw_hit_flash(c, s, r)

	# Hexagonal armoured base. A hexagon reads as "built" where a circle reads as
	# "token"; the flat edge facing the barrel gives the cannon something to sit on.
	var outer: PackedVector2Array = _hexagon(r * 1.08, r * 0.16)
	c.draw_colored_polygon(outer, ArtStyle.metal_dark())
	c.draw_polyline(_closed(outer), Color(0.0, 0.0, 0.0, 0.9), 1.6, true)

	var inner: PackedVector2Array = _hexagon(r * 0.86, r * 0.16)
	var inner_fill: Color = ArtStyle.metal_mid().lerp(color, 0.22)
	if neutral:
		inner_fill = Color(0.35, 0.40, 0.46).lerp(color, 0.30)
	c.draw_colored_polygon(inner, inner_fill)
	c.draw_polyline(_closed(inner), Color(ArtStyle.metal_light(), 0.55), 1.2, true)

	# Plate seams: short radial cuts from the inner hexagon edge inward.
	for i in 6:
		var a: float = TAU * float(i) / 6.0 + PI / 6.0
		var p0: Vector2 = Vector2.RIGHT.rotated(a) * (r * 0.86)
		var p1: Vector2 = Vector2.RIGHT.rotated(a) * (r * 0.60)
		c.draw_line(p0, p1, Color(0.0, 0.0, 0.0, 0.55), 1.4, true)

	# Corner bolts on the hexagon vertices.
	for i in 6:
		var a: float = TAU * float(i) / 6.0
		var p: Vector2 = Vector2.RIGHT.rotated(a) * (r * 0.98)
		c.draw_circle(p, 1.9, ArtStyle.metal_light())
		c.draw_circle(p + Vector2(0.5, 0.6), 1.0, Color(0.0, 0.0, 0.0, 0.65))

	if neutral:
		# Dashed outer ring reads as "unclaimed" at a glance and stays visible in
		# the low-effects profile (no gradients, no faction clamp arcs).
		_draw_neutral_ring(c, r * 1.16)
	else:
		# Faction energy clamps: two arcs, not a full ring, so it reads as hardware.
		if not low:
			c.draw_arc(Vector2.ZERO, r * 1.02, -0.55, 0.55, 12, Color(color, 0.85), 2.2, true)
			c.draw_arc(Vector2.ZERO, r * 1.02, PI - 0.55, PI + 0.55, 12, Color(color, 0.55), 2.0, true)

	# Core housing and lens.
	var charge: float = clampf(float(s.get("burst_ratio", 0.0)), 0.0, 1.0)
	var core: Color = color
	if bool(s.get("locked", false)):
		core = color.lerp(Color.WHITE, 0.30)
	c.draw_circle(Vector2.ZERO, r * 0.50, Color(0.02, 0.03, 0.045, 0.98))
	c.draw_arc(Vector2.ZERO, r * 0.50, 0.0, TAU, 24, Color(ArtStyle.metal_light(), 0.45), 1.4, true)
	ArtStyle.energy_ring(c, Vector2.ZERO, r * 0.44, core, 0.6 + 0.4 * charge)
	c.draw_circle(Vector2.ZERO, r * 0.26, core.darkened(0.25))
	c.draw_circle(Vector2.ZERO, r * 0.14, Color(core.lightened(0.65), 0.95))
	if not low:
		c.draw_circle(Vector2(-r * 0.06, -r * 0.07), r * 0.06, Color(1.0, 1.0, 1.0, 0.95))

	_draw_barrel(c, color, r, low, charge)
	_draw_muzzle_flash(c, color, r, low, float(s.get("muzzle_flash", 0.0)))


static func _draw_barrel(c: CanvasItem, color: Color, r: float, low: bool, charge: float) -> void:
	# Short, thick cannon with a muzzle block. The previous version was long and
	# thin, which read as a pin rather than a weapon at 18px radius.
	var body: PackedVector2Array = PackedVector2Array([
		Vector2(r * 0.34, -r * 0.36),
		Vector2(r * 1.30, -r * 0.30),
		Vector2(r * 1.30, r * 0.30),
		Vector2(r * 0.34, r * 0.36),
	])
	ArtStyle.outlined_polygon(c, body, ArtStyle.metal_mid().lerp(color, 0.10).lightened(0.06), Color(0.0, 0.0, 0.0, 0.9), 1.4)
	c.draw_line(Vector2(r * 0.40, -r * 0.26), Vector2(r * 1.26, -r * 0.21), Color(ArtStyle.metal_light(), 0.80), 1.2, true)

	# Muzzle block, wider than the barrel so the tip has weight.
	var block: PackedVector2Array = PackedVector2Array([
		Vector2(r * 1.28, -r * 0.40),
		Vector2(r * 1.62, -r * 0.40),
		Vector2(r * 1.62, r * 0.40),
		Vector2(r * 1.28, r * 0.40),
	])
	ArtStyle.outlined_polygon(c, block, ArtStyle.metal_mid().lerp(color, 0.20), Color(0.0, 0.0, 0.0, 0.9), 1.3)

	# Bore: a dark slot with the energy channel glowing inside it.
	c.draw_rect(Rect2(r * 1.52, -r * 0.16, r * 0.12, r * 0.32), Color(0.01, 0.01, 0.02, 0.98))
	var glow: float = 0.45 + 0.55 * charge
	c.draw_rect(Rect2(r * 1.545, -r * 0.09, r * 0.09, r * 0.18), Color(color.lightened(0.45), glow))
	if low:
		return

	# Barrel vents on both flanks.
	for i in 3:
		var x: float = r * (0.55 + 0.22 * float(i))
		c.draw_line(Vector2(x, -r * 0.30), Vector2(x + r * 0.06, -r * 0.30), Color(0.0, 0.0, 0.0, 0.75), 1.6)
		c.draw_line(Vector2(x, r * 0.30), Vector2(x + r * 0.06, r * 0.30), Color(0.0, 0.0, 0.0, 0.75), 1.6)

	# Recoil collar where the barrel meets the base.
	c.draw_arc(Vector2(r * 0.42, 0.0), r * 0.34, 1.75, 4.53, 10, Color(ArtStyle.metal_light(), 0.7), 2.0, true)


static func _draw_muzzle_flash(c: CanvasItem, color: Color, r: float, low: bool, flash: float) -> void:
	var f: float = clampf(flash, 0.0, 1.0)
	if f <= 0.01:
		return
	var muzzle: Vector2 = Vector2(r * 1.62, 0.0)
	c.draw_circle(muzzle, r * (0.18 + 0.30 * f), Color(color.lightened(0.55), 0.85 * f))
	if low:
		return
	# Three tapered sparks instead of a symmetric star: asymmetric reads as force.
	c.draw_line(muzzle, muzzle + Vector2(r * (0.55 + 0.5 * f), 0.0), Color(1.0, 0.98, 0.86, 0.9 * f), 3.0, true)
	c.draw_line(muzzle, muzzle + Vector2(r * (0.34 + 0.3 * f), -r * 0.22), Color(1.0, 0.92, 0.70, 0.7 * f), 2.0, true)
	c.draw_line(muzzle, muzzle + Vector2(r * (0.34 + 0.3 * f), r * 0.22), Color(1.0, 0.92, 0.70, 0.7 * f), 2.0, true)


static func _draw_neutral_ring(c: CanvasItem, radius: float) -> void:
	# Dashed ring: a shape no faction turret uses, visible in both effect profiles.
	var segments: int = 8
	for i in segments:
		var a0: float = TAU * float(i) / float(segments)
		c.draw_arc(Vector2.ZERO, radius, a0, a0 + 0.26, 8, Color(0.90, 0.95, 1.0, 0.88), 2.4, true)


static func _hexagon(radius: float, rotation_offset: float) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	for i in 6:
		var a: float = TAU * float(i) / 6.0 + rotation_offset
		pts.append(Vector2.RIGHT.rotated(a) * radius)
	return pts


static func _closed(points: PackedVector2Array) -> PackedVector2Array:
	var out: PackedVector2Array = points.duplicate()
	out.append(points[0])
	return out


# ----------------------------------------------------------------- pinball ---

static func _draw_pinball(c: CanvasItem, s: Dictionary, r: float) -> void:
	var color: Color = s.get("color", Color.WHITE)
	var low: bool = ArtStyle.low_effect()
	var neutral: bool = bool(s.get("neutral", false))

	c.draw_circle(Vector2(3.0, 3.6), r * 1.04, Color(0.0, 0.0, 0.0, 0.26))
	_draw_hit_flash(c, s, r)

	# Chrome rail: bright outer ring with a dark inner cut, like a bezel.
	c.draw_circle(Vector2.ZERO, r * 1.06, Color(0.80, 0.85, 0.92))
	c.draw_circle(Vector2.ZERO, r * 0.99, Color(0.13, 0.16, 0.22))

	# Glass dome.
	c.draw_circle(Vector2.ZERO, r * 0.94, color.lightened(0.10))
	if not low:
		c.draw_arc(Vector2.ZERO, r * 0.94, 1.05, 2.30, 16, Color(1.0, 1.0, 1.0, 0.55), 2.4, true)

	# Candy swirl.
	c.draw_arc(Vector2.ZERO, r * 0.55, 0.4, 3.6, 20, Color(color.darkened(0.30), 0.85), 3.2, true)
	c.draw_arc(Vector2.ZERO, r * 0.30, 3.7, 6.1, 16, Color(color.darkened(0.20), 0.70), 2.6, true)

	# Specular highlight, offset up-left like a real glass bead.
	if not low:
		c.draw_circle(Vector2(-r * 0.34, -r * 0.40), r * 0.22, Color(1.0, 1.0, 1.0, 0.92))
		c.draw_circle(Vector2(-r * 0.28, -r * 0.33), r * 0.10, Color(1.0, 1.0, 1.0, 1.0))

	if neutral:
		_draw_neutral_ring(c, r * 1.16)

	_draw_pinball_barrel(c, color, r, low)


static func _draw_pinball_barrel(c: CanvasItem, color: Color, r: float, low: bool) -> void:
	var tube: PackedVector2Array = PackedVector2Array([
		Vector2(r * 0.35, -r * 0.18),
		Vector2(r * 1.60, -r * 0.13),
		Vector2(r * 1.60, r * 0.13),
		Vector2(r * 0.35, r * 0.18),
	])
	ArtStyle.outlined_polygon(c, tube, Color(0.86, 0.90, 0.96), Color(0.10, 0.13, 0.18), 1.2)
	if not low:
		c.draw_line(Vector2(r * 0.40, -r * 0.11), Vector2(r * 1.54, -r * 0.08), Color(1.0, 1.0, 1.0, 0.9), 1.2, true)
	c.draw_circle(Vector2(r * 1.60, 0.0), r * 0.17, color.lightened(0.25))
	c.draw_circle(Vector2(r * 1.60, 0.0), r * 0.17, Color(0.10, 0.13, 0.18), false, 1.2)


# ------------------------------------------------------------------- wreck ---

static func _draw_wreck(c: CanvasItem, s: Dictionary, r: float) -> void:
	var t: float = float(s.get("destroy_time", -1.0))
	var pulse: float = 0.0 if t < 0.0 else minf(1.0, t / 0.7)

	if t >= 0.0 and not s.get("presentation_bound", false):
		# Impact bloom, then embers. Both fade with the same driver so the effect
		# never outlives the node's own destroy animation window.
		c.draw_circle(Vector2.ZERO, r + 24.0 * pulse, Color(1.0, 0.55, 0.18, 0.30 * (1.0 - pulse)))
		for i in range(8):
			var ang: float = TAU * float(i) / 8.0 + t * 1.2
			c.draw_line(
				Vector2.RIGHT.rotated(ang) * (r * 0.55),
				Vector2.RIGHT.rotated(ang) * (r * 0.55 + 16.0 * (1.0 - pulse) + 10.0),
				Color(1.0, 0.72, 0.20, 0.85 * (1.0 - pulse)), 2.6, true
			)

	c.draw_circle(Vector2.ZERO, r * 1.02, Color(0.10, 0.10, 0.12))
	c.draw_circle(Vector2.ZERO, r * 0.74, Color(0.05, 0.05, 0.06))
	# Torn plating: four broken arc fragments instead of a clean ring.
	for i in 4:
		var a0: float = TAU * float(i) / 4.0 + 0.30
		c.draw_arc(Vector2.ZERO, r * 0.88, a0, a0 + 0.85, 10, Color(0.28, 0.29, 0.32), 3.4, true)
	c.draw_line(Vector2(-r * 0.62, -r * 0.52), Vector2(r * 0.40, r * 0.30), Color(0.0, 0.0, 0.0, 0.8), 3.0, true)
	c.draw_line(Vector2(-r * 0.35, r * 0.58), Vector2(r * 0.58, -r * 0.30), Color(0.0, 0.0, 0.0, 0.8), 2.4, true)


# -------------------------------------------------------------- hit flash ---

# Reads damage_flash straight from the turret's existing state; no extra timer.
static func _draw_hit_flash(c: CanvasItem, s: Dictionary, r: float) -> void:
	var d: float = clampf(float(s.get("damage_flash", 0.0)), 0.0, 1.0)
	if d <= 0.01:
		return
	c.draw_arc(Vector2.ZERO, r * 1.14, 0.0, TAU, 28, Color(1.0, 0.96, 0.90, 0.60 * d), 3.0, true)
	if not ArtStyle.low_effect():
		c.draw_arc(Vector2.ZERO, r * 1.28, 0.0, TAU, 32, Color(1.0, 0.55, 0.35, 0.30 * d), 1.6, true)


# -------------------------------------------------------------- health bar ---

static func _draw_health_bar(c: CanvasItem, s: Dictionary, r: float) -> void:
	var ratio: float = clampf(float(s.get("health_ratio", 1.0)), 0.0, 1.0)
	var w: float = 46.0
	var h: float = 5.0
	var origin: Vector2 = Vector2(-w * 0.5, r + 11.0)

	c.draw_rect(Rect2(origin + Vector2(-1.0, -1.0), Vector2(w + 2.0, h + 2.0)), Color(0.0, 0.0, 0.0, 0.55), true)
	c.draw_rect(Rect2(origin, Vector2(w, h)), Color(0.06, 0.07, 0.09, 0.95), true)

	var fill: Color = Color(0.32, 0.86, 0.42)
	if ratio < 0.35:
		fill = Color(1.0, 0.26, 0.24)
	elif ratio < 0.65:
		fill = Color(1.0, 0.72, 0.16)
	if ratio > 0.0:
		c.draw_rect(Rect2(origin, Vector2(w * ratio, h)), fill, true)
		c.draw_line(origin + Vector2(0.0, 0.5), origin + Vector2(w * ratio, 0.5), Color(1.0, 1.0, 1.0, 0.35), 1.0, true)

	# Quarter ticks so damage is readable without counting pixels.
	for i in range(1, 4):
		var x: float = origin.x + w * float(i) / 4.0
		c.draw_line(Vector2(x, origin.y), Vector2(x, origin.y + h), Color(0.0, 0.0, 0.0, 0.65), 1.0)


# F2-C0 stockpile ring: only drawn while the faction is stockpiling. The ring
# fills clockwise from 12 o'clock with the fraction of inventory cap held; it
# is presentation-only (values come from the snapshot) and uses no extra nodes.
static func _draw_stockpile_ring(c: CanvasItem, s: Dictionary, r: float) -> void:
	if not bool(s.get("stockpile_enabled", false)):
		return
	var color: Color = s.get("color", Color.WHITE)
	# Ratio is inventory / reserve target (not inventory / cap), so a finished
	# 512 reserve reads as a full ring even when the cap is 2048.
	var ratio: float = clampf(float(s.get("stockpile_ratio", 0.0)), 0.0, 1.0)
	var ready: bool = bool(s.get("stockpile_ready", false))
	var flash: float = clampf(float(s.get("stockpile_ready_flash", 0.0)), 0.0, 1.0)
	var ring_radius: float = r * 1.36
	c.draw_arc(Vector2.ZERO, ring_radius, 0.0, TAU, 40, Color(0.0, 0.0, 0.0, 0.45), 3.4, true)
	c.draw_arc(Vector2.ZERO, ring_radius, 0.0, TAU, 40, Color(color, 0.18), 1.8, true)
	if ratio > 0.001:
		var start: float = -PI * 0.5
		var fill: Color = color.lightened(0.25) if not ready else color.lightened(0.45)
		c.draw_arc(Vector2.ZERO, ring_radius, start, start + TAU * ratio, 40, Color(0.0, 0.0, 0.0, 0.55), 3.4, true)
		c.draw_arc(Vector2.ZERO, ring_radius, start, start + TAU * ratio, 40, Color(fill, 0.95), 2.0 if not ready else 2.4, true)
		var tip: Vector2 = Vector2.RIGHT.rotated(start + TAU * ratio) * ring_radius
		c.draw_circle(tip, 2.2 if not ready else 2.8, Color(color.lightened(0.55), 0.98))
	if ready:
		# One-shot gentle glow when the reserve target becomes ready.
		if flash > 0.0:
			c.draw_arc(Vector2.ZERO, ring_radius + 3.0, 0.0, TAU, 40, Color(color.lightened(0.6), 0.55 * flash), 3.0, true)
		c.draw_arc(Vector2.ZERO, ring_radius, -PI * 0.5 - 0.12, -PI * 0.5 + 0.12, 8, Color(1.0, 1.0, 1.0, 0.85), 2.0, true)


# F2-C1 turret upgrade feedback: persistent level look (upgrade count 1/2 =
# displayed Lv.2/Lv.3): bright armour trim arcs, an outer ring for Lv.3 and one
# pip per upgrade step at the bottom arc, plus a one-shot expanding ring while
# upgrade_flash decays. Presentation only; collision geometry never changes.
static func _draw_upgrade_markers(c: CanvasItem, s: Dictionary, r: float) -> void:
	var level: int = clampi(int(s.get("upgrade_level", 0)), 0, GameConfig.TURRET_UPGRADE_MAX_LEVEL)
	var flash: float = clampf(float(s.get("upgrade_flash", 0.0)), 0.0, 1.0)
	var color: Color = s.get("color", Color.WHITE)
	if level >= 1:
		# Armour trim: four bright clamps make an upgraded hull readable at a glance.
		var trim: Color = color.lightened(0.55)
		for i in 4:
			var center: float = PI * 0.25 + float(i) * PI * 0.5
			c.draw_arc(Vector2.ZERO, r * 1.08, center - 0.34, center + 0.34, 10, Color(0.0, 0.0, 0.0, 0.6), 3.2, true)
			c.draw_arc(Vector2.ZERO, r * 1.08, center - 0.34, center + 0.34, 10, Color(trim, 0.95), 1.9, true)
	if level >= 2:
		# Lv.3: full outer ring + brighter core collar.
		c.draw_arc(Vector2.ZERO, r * 1.16, 0.0, TAU, 36, Color(0.0, 0.0, 0.0, 0.5), 3.0, true)
		c.draw_arc(Vector2.ZERO, r * 1.16, 0.0, TAU, 36, Color(color.lightened(0.65), 0.9), 1.8, true)
		c.draw_arc(Vector2.ZERO, r * 0.62, 0.0, TAU, 24, Color(color.lightened(0.75), 0.55), 1.6, true)
	if level > 0:
		for i in level:
			var angle: float = PI * 0.5 + (float(i) - float(level - 1) * 0.5) * 0.34
			var p: Vector2 = Vector2.RIGHT.rotated(angle) * (r * 1.24)
			c.draw_circle(p, 3.4, Color(0.0, 0.0, 0.0, 0.75))
			c.draw_circle(p, 2.6, Color(color.lightened(0.55), 0.98))
			c.draw_circle(p + Vector2(-0.6, -0.7), 1.0, Color(1.0, 1.0, 1.0, 0.95))
	if flash > 0.0:
		var grow: float = 1.0 - flash
		var ring_radius: float = r * (1.25 + 0.95 * grow)
		c.draw_arc(Vector2.ZERO, ring_radius, 0.0, TAU, 32, Color(color.lightened(0.65), 0.75 * flash), 2.6, true)
		c.draw_arc(Vector2.ZERO, r * (1.05 + 0.25 * grow), 0.0, TAU, 24, Color(1.0, 1.0, 1.0, 0.45 * flash), 1.6, true)
