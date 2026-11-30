extends RefCounted

# P4.2 prototype only: bake the existing BulletRenderer look into a texture so
# a MultiMesh can draw a bullet as one instanced quad.
#
# The bake reproduces scripts/render/BulletRenderer.gd primitive by primitive at
# BASE_RADIUS, with analytic edge coverage. Instance scale = 3 * radius, so a
# 5 px bullet uses the same shapes at the same screen size as the node path.
# Nothing here reads or writes simulation state.

const BASE_RADIUS: float = 10.0
const HALF_EXTENT: float = 15.0
const IMAGE_SIZE: int = 120 # 4 samples per world pixel
const SAMPLES_PER_PIXEL: float = float(IMAGE_SIZE) / (2.0 * HALF_EXTENT)

const STYLE_PINBALL: String = "pinball"
const STYLE_MECHANIC: String = "mechanic"

const VARIANT_FULL: String = "full"
const VARIANT_REDUCE: String = "reduce"
const VARIANT_SIMPLE: String = "simple"

static var _cache: Dictionary = {}


static func texture_for(color: Color, style: String, variant: String) -> ImageTexture:
	var key: String = "%s|%s|%s" % [style, variant, color.to_html(true)]
	if _cache.has(key):
		return _cache[key]
	var tex: ImageTexture = ImageTexture.create_from_image(_bake(color, style, variant))
	_cache[key] = tex
	return tex


static func cache_size() -> int:
	return _cache.size()


static func clear_cache() -> void:
	_cache.clear()


static func _bake(color: Color, style: String, variant: String) -> Image:
	var img: Image = Image.create(IMAGE_SIZE, IMAGE_SIZE, false, Image.FORMAT_RGBA8)
	if variant == VARIANT_SIMPLE:
		for y in IMAGE_SIZE:
			for x in IMAGE_SIZE:
				var p: Vector2 = _pixel_center(x, y)
				var c: Color = Color(0, 0, 0, 0)
				c = _over(c, color, _disc_coverage(p, Vector2.ZERO, BASE_RADIUS))
				img.set_pixel(x, y, c)
		return img

	var reduce: bool = variant == VARIANT_REDUCE
	if style == STYLE_MECHANIC:
		_bake_mechanic(img, color, reduce)
	else:
		_bake_pinball(img, color, reduce)
	return img


static func _bake_pinball(img: Image, color: Color, reduce: bool) -> void:
	var light: Color = color.lightened(0.12)
	var dot_color: Color = color.darkened(0.35)
	for y in IMAGE_SIZE:
		for x in IMAGE_SIZE:
			var p: Vector2 = _pixel_center(x, y)
			var c: Color = Color(0, 0, 0, 0)
			c = _over(c, Color(0.10, 0.12, 0.16, 0.9), _disc_coverage(p, Vector2.ZERO, BASE_RADIUS + 1.0))
			c = _over(c, light, _disc_coverage(p, Vector2.ZERO, BASE_RADIUS))
			if not reduce:
				c = _over(c, Color(1.0, 1.0, 1.0, 0.55), _arc_coverage(p, Vector2.ZERO, BASE_RADIUS * 0.80, 0.6, 0.55, 3.30))
				c = _over(c, Color(1.0, 1.0, 1.0, 0.95), _disc_coverage(p, Vector2(-BASE_RADIUS * 0.30, -BASE_RADIUS * 0.34), BASE_RADIUS * 0.34))
				c = _over(c, Color(dot_color.r, dot_color.g, dot_color.b, 0.65), _disc_coverage(p, Vector2(BASE_RADIUS * 0.26, BASE_RADIUS * 0.30), BASE_RADIUS * 0.20))
			img.set_pixel(x, y, c)


static func _bake_mechanic(img: Image, color: Color, reduce: bool) -> void:
	var rim: Color = color.lightened(0.55)
	for y in IMAGE_SIZE:
		for x in IMAGE_SIZE:
			var p: Vector2 = _pixel_center(x, y)
			var c: Color = Color(0, 0, 0, 0)
			if not reduce:
				c = _over(c, Color(0.0, 0.0, 0.0, 0.26), _disc_coverage(p, Vector2(1.4, 1.6), BASE_RADIUS + 1.1))
			c = _over(c, Color(0.07, 0.08, 0.11, 0.95), _disc_coverage(p, Vector2.ZERO, BASE_RADIUS + 0.9))
			c = _over(c, color, _disc_coverage(p, Vector2.ZERO, BASE_RADIUS))
			if not reduce:
				c = _over(c, Color(rim.r, rim.g, rim.b, 0.75), _arc_coverage(p, Vector2.ZERO, BASE_RADIUS * 0.62, 0.55, 2.35, 5.05))
				c = _over(c, Color(1.0, 1.0, 1.0, 0.88), _disc_coverage(p, Vector2(-BASE_RADIUS * 0.34, -BASE_RADIUS * 0.36), BASE_RADIUS * 0.30))
			img.set_pixel(x, y, c)


static func _pixel_center(x: int, y: int) -> Vector2:
	return Vector2((float(x) + 0.5) / SAMPLES_PER_PIXEL - HALF_EXTENT, (float(y) + 0.5) / SAMPLES_PER_PIXEL - HALF_EXTENT)


static func _disc_coverage(p: Vector2, center: Vector2, radius: float) -> float:
	return clampf(radius - p.distance_to(center) + 0.28, 0.0, 1.0)


static func _arc_coverage(p: Vector2, center: Vector2, radius: float, half_width: float, from_angle: float, to_angle: float) -> float:
	var d: Vector2 = p - center
	var distance: float = absf(d.length() - radius)
	var radial: float = clampf(half_width - distance + 0.28, 0.0, 1.0)
	if radial <= 0.0:
		return 0.0
	var angle: float = atan2(d.y, d.x)
	if angle < 0.0:
		angle += TAU
	var lo: float = from_angle
	var hi: float = to_angle
	var span: float = hi - lo
	var rel: float = angle - lo
	if rel < 0.0:
		rel += TAU
	if rel > span:
		return 0.0
	return radial


static func _over(dst: Color, src: Color, coverage: float) -> Color:
	var a: float = src.a * coverage
	if a <= 0.0001:
		return dst
	var out_a: float = a + dst.a * (1.0 - a)
	if out_a <= 0.0001:
		return Color(0, 0, 0, 0)
	var r: float = (src.r * a + dst.r * dst.a * (1.0 - a)) / out_a
	var g: float = (src.g * a + dst.g * dst.a * (1.0 - a)) / out_a
	var b: float = (src.b * a + dst.b * dst.a * (1.0 - a)) / out_a
	return Color(r, g, b, out_a)
