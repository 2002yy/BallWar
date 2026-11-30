extends Node2D
class_name BulletBatchLayer

# P4.2 prototype (env-gated, never default): draw bullets and optionally trails
# with MultiMeshInstance2D instead of one CanvasItem per bullet.
#
# Simulation is untouched. The layer only reads Bullet state (global_position,
# faction_id, visual radius, trail_points) and writes instance buffers. Bullet
# nodes stay in the tree with their pool, spawn serial and step order intact;
# their own _draw is skipped only while a batch layer is attached.
#
# Modes:
#   batch        bodies batched, existing BulletTrailLayer still draws trails
#   batch_trail  bodies batched, trails batched by this layer (trail layer draw off)

const BulletSpriteBaker = preload("res://scripts/render/BulletSpriteBaker.gd")
const ArtStyle = preload("res://scripts/render/ArtStyle.gd")

const MODE_BATCH: String = "batch"
const MODE_BATCH_TRAIL: String = "batch_trail"
const TRAIL_SYNC_INTERVAL: float = 0.022
const INITIAL_CAPACITY: int = 256
const MAX_CAPACITY: int = 6000
const FLOATS_PER_INSTANCE: int = 12
const BODY_FLOATS: int = 8
const FACTION_COUNT: int = 4
const VARIANT_COUNT: int = 3
const VARIANTS: Array[String] = [
	BulletSpriteBaker.VARIANT_FULL,
	BulletSpriteBaker.VARIANT_REDUCE,
	BulletSpriteBaker.VARIANT_SIMPLE,
]


class BodyLayer:
	var mm: MultiMesh
	var mmi: MultiMeshInstance2D
	var buffer: PackedFloat32Array
	var capacity: int = INITIAL_CAPACITY
	var count: int = 0
	var faction: int = 0
	var variant: int = 0

	func ensure_capacity(needed: int) -> void:
		if needed <= capacity:
			return
		capacity = mini(MAX_CAPACITY, maxi(needed, capacity * 2))
		mm.instance_count = capacity
		buffer.resize(capacity * BODY_FLOATS)
		buffer.fill(0.0)


class TrailLayer:
	var mm: MultiMesh
	var mmi: MultiMeshInstance2D
	var buffer: PackedFloat32Array
	var capacity: int = INITIAL_CAPACITY

	func ensure_capacity(needed: int) -> void:
		if needed <= capacity:
			return
		capacity = maxi(needed, capacity * 2)
		mm.instance_count = capacity
		buffer.resize(capacity * FLOATS_PER_INSTANCE)
		buffer.fill(0.0)


var bullet_pool
var trail_layer
var mode: String = MODE_BATCH
var rendering_enabled: bool = true

# CPU-side snapshot, only filled while capture_snapshot is on (tests/probe).
var capture_snapshot: bool = false
var snapshot_positions: Array[Vector2] = []
var snapshot_sizes: Array[float] = []
var snapshot_factions: Array[int] = []
var snapshot_variants: Array[int] = []

var body_instances: int = 0
var trail_dot_instances: int = 0
var trail_line_instances: int = 0
var upload_usec_last: int = 0
var body_sync_usec: int = 0
var trail_sync_usec: int = 0
var trail_severity: int = -1
var upload_usec_total: int = 0
# Upload experiment switches (P4.2 supplementary): buffer / instances, and
# skip-unchanged vs forced every-frame upload.
var upload_mode: String = "buffer"
var force_upload: bool = false
var upload_skipped_frames: int = 0
var build_usec: int = 0
var fill_usec: int = 0
var submit_usec: int = 0
var api_usec: int = 0
var _last_signature: int = 0
var _has_signature: bool = false
var upload_samples: int = 0
var sync_count: int = 0
var draw_calls_estimate: int = 0

var _body_layers: Array = []
var _trail_dots: TrailLayer = null
var _trail_lines: TrailLayer = null
var _trail_sync_timer: float = 0.0
var _style: String = BulletSpriteBaker.STYLE_PINBALL


func setup(pool, new_mode: String = MODE_BATCH) -> void:
	bullet_pool = pool
	mode = new_mode
	rendering_enabled = DisplayServer.get_name() != "headless"
	_style = ArtStyle.slot_style(ArtStyle.SLOT_BULLET)
	z_index = 0
	_body_layers.resize(FACTION_COUNT * VARIANT_COUNT)
	for i in _body_layers.size():
		_body_layers[i] = null
	_bucket_lists.resize(FACTION_COUNT * VARIANT_COUNT)
	for i in _bucket_lists.size():
		_bucket_lists[i] = []
	if pool != null and pool.trail_layer != null and is_instance_valid(pool.trail_layer):
		trail_layer = pool.trail_layer
	if mode == MODE_BATCH_TRAIL and trail_layer != null:
		trail_layer.set("batch_owner", self)
	if rendering_enabled:
		_ensure_trail_layers()
	var requested: String = OS.get_environment("BALLWAR_MM_UPLOAD").strip_edges().to_lower()
	upload_mode = "instances" if requested == "instances" else "buffer"
	force_upload = OS.get_environment("BALLWAR_MM_FORCE_UPLOAD").strip_edges() == "1"
	set_process(true)


func _process(delta: float) -> void:
	if bullet_pool == null or not is_instance_valid(bullet_pool):
		return
	var started: int = Time.get_ticks_usec()
	var signature: int = _visual_signature()
	if not force_upload and _has_signature and signature == _last_signature:
		# Nothing moved, spawned, recycled or changed visual tier: the instance
		# data already on the GPU is still correct, trails included.
		upload_skipped_frames += 1
		body_sync_usec = Time.get_ticks_usec() - started
		_finish_sample(started)
		return
	_last_signature = signature
	_has_signature = true
	var build_started: int = Time.get_ticks_usec()
	_sync_bodies()
	body_sync_usec = Time.get_ticks_usec() - started
	build_usec = Time.get_ticks_usec() - build_started - fill_usec - submit_usec - api_usec
	if build_usec < 0:
		build_usec = 0
	_advance_trails(delta)
	_finish_sample(started)

func _advance_trails(delta: float) -> void:
	if mode != MODE_BATCH_TRAIL:
		return
	_trail_sync_timer -= delta
	if _trail_sync_timer <= 0.0:
		_trail_sync_timer = TRAIL_SYNC_INTERVAL
		var trail_started: int = Time.get_ticks_usec()
		_sync_trails()
		trail_sync_usec = Time.get_ticks_usec() - trail_started


func _finish_sample(started: int) -> void:
	upload_usec_last = Time.get_ticks_usec() - started
	upload_usec_total += upload_usec_last
	upload_samples += 1
	sync_count += 1


func _visual_signature() -> int:
	var profile_hash: int = hash(str(bullet_pool.last_visual_profile))
	return hash([
		int(bullet_pool.step_calls),
		int(bullet_pool.next_spawn_serial),
		int(bullet_pool.recycled_bullets_total),
		int(bullet_pool.expired_bullets_total),
		int(bullet_pool.active_bullets.size()),
		profile_hash,
	])


func invalidate() -> void:
	# Force the next _process to rebuild instance data (visual tier changes that
	# do not move the pool, e.g. fixtures or an external profile pin).
	_has_signature = false
	_trail_sync_timer = 0.0


func _variant_index(bullet) -> int:
	if bullet.simple_draw:
		return 2
	if bullet.reduce_visual_effects:
		return 1
	return 0


func _sync_bodies() -> void:
	fill_usec = 0
	submit_usec = 0
	api_usec = 0
	var bucket_lists: Array = _bucket_lists
	for list in bucket_lists:
		list.clear()
	var active: Array = bullet_pool.active_bullets
	for bullet in active:
		if bullet == null or not is_instance_valid(bullet) or not bullet.is_active:
			continue
		var faction: int = clampi(int(bullet.faction_id), 0, FACTION_COUNT - 1)
		bucket_lists[faction * VARIANT_COUNT + _variant_index(bullet)].append(bullet)

	for layer in _body_layers:
		if layer != null:
			layer.count = 0

	body_instances = 0
	if capture_snapshot:
		snapshot_positions.clear()
		snapshot_sizes.clear()
		snapshot_factions.clear()
		snapshot_variants.clear()

	for key in range(bucket_lists.size()):
		var items: Array = bucket_lists[key]
		var count: int = items.size()
		if count == 0:
			continue
		var faction: int = key / VARIANT_COUNT
		var variant: int = key % VARIANT_COUNT
		if capture_snapshot:
			for bullet in items:
				snapshot_positions.append(bullet.global_position)
				snapshot_sizes.append(float(bullet.get_visual_radius()))
				snapshot_factions.append(faction)
				snapshot_variants.append(variant)
		if not rendering_enabled:
			body_instances += count
			continue
		var layer: BodyLayer = _ensure_body_layer(faction, variant)
		if upload_mode == "instances":
			var api_started: int = Time.get_ticks_usec()
			_upload_body_layer_instances(layer, items, count)
			api_usec += Time.get_ticks_usec() - api_started
		else:
			_upload_body_layer(layer, items, count)
		body_instances += count

	# A bucket that went empty must stop drawing: otherwise the last instance
	# buffer of that faction/tier keeps rendering after its bullets are gone.
	for layer in _body_layers:
		if layer != null and layer.count <= 0:
			layer.mm.visible_instance_count = 0
			layer.mmi.visible = false

	draw_calls_estimate = _count_visible_body_layers()
	if mode == MODE_BATCH_TRAIL:
		draw_calls_estimate += (1 if trail_dot_instances > 0 else 0) + (1 if trail_line_instances > 0 else 0)


var _bucket_lists: Array = []


func _ensure_body_layer(faction: int, variant: int) -> BodyLayer:
	var key: int = faction * VARIANT_COUNT + variant
	var existing = _body_layers[key]
	if existing != null:
		return existing
	var texture: ImageTexture = BulletSpriteBaker.texture_for(
		GameConfig.faction_color(faction), _style, VARIANTS[variant])
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.use_colors = false
	mm.mesh = QuadMesh.new() # 4.7.1 RD: 2D multimesh needs a mesh for its AABB
	mm.instance_count = INITIAL_CAPACITY
	var mmi := MultiMeshInstance2D.new()
	mmi.name = "BulletBatch_%d_%d" % [faction, variant]
	mmi.multimesh = mm
	mmi.texture = texture
	mmi.z_as_relative = false
	mmi.z_index = 30
	mmi.visible = false
	add_child(mmi)
	var layer := BodyLayer.new()
	layer.mm = mm
	layer.mmi = mmi
	layer.buffer = PackedFloat32Array()
	layer.buffer.resize(INITIAL_CAPACITY * BODY_FLOATS)
	layer.capacity = INITIAL_CAPACITY
	layer.faction = faction
	layer.variant = variant
	_body_layers[key] = layer
	return layer


func _upload_body_layer(layer: BodyLayer, items: Array, count: int) -> void:
	layer.ensure_capacity(count)
	var fill_started: int = Time.get_ticks_usec()
	var buffer: PackedFloat32Array = layer.buffer
	var offset: int = 0
	for bullet in items:
		var size: float = float(bullet.get_visual_radius()) * 3.0
		var pos: Vector2 = bullet.global_position
		buffer[offset] = size
		buffer[offset + 1] = 0.0
		buffer[offset + 2] = 0.0
		buffer[offset + 3] = pos.x
		buffer[offset + 4] = 0.0
		buffer[offset + 5] = size
		buffer[offset + 6] = 0.0
		buffer[offset + 7] = pos.y
		offset += BODY_FLOATS
	fill_usec += Time.get_ticks_usec() - fill_started
	var submit_started: int = Time.get_ticks_usec()
	layer.mm.visible_instance_count = count
	layer.mm.buffer = buffer
	layer.mmi.visible = true
	layer.count = count
	submit_usec += Time.get_ticks_usec() - submit_started


func _upload_body_layer_instances(layer: BodyLayer, items: Array, count: int) -> void:
	layer.ensure_capacity(count)
	var mm: MultiMesh = layer.mm
	mm.visible_instance_count = count
	for i in count:
		var bullet = items[i]
		var size: float = float(bullet.get_visual_radius()) * 3.0
		mm.set_instance_transform_2d(i, Transform2D(0.0, Vector2(size, size), 0.0, bullet.global_position))
	layer.mmi.visible = true
	layer.count = count


func _count_visible_body_layers() -> int:
	var visible_count: int = 0
	for layer in _body_layers:
		if layer != null and layer.count > 0:
			visible_count += 1
	return visible_count


func _body_variant_keys() -> Array:
	var keys: Array = []
	for layer in _body_layers:
		if layer != null and layer.count > 0:
			keys.append("%d:%d" % [layer.faction, layer.variant])
	return keys


func _ensure_trail_layers() -> void:
	if _trail_dots != null:
		return
	_trail_dots = _make_trail_layer("BulletBatchTrailDots", _make_disc_texture())
	_trail_lines = _make_trail_layer("BulletBatchTrailLines", _make_stripe_texture())


func _make_trail_layer(layer_name: String, texture: ImageTexture) -> TrailLayer:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.use_colors = true
	mm.mesh = QuadMesh.new()
	mm.instance_count = INITIAL_CAPACITY
	var mmi := MultiMeshInstance2D.new()
	mmi.name = layer_name
	mmi.multimesh = mm
	mmi.texture = texture
	mmi.z_as_relative = false
	mmi.z_index = 29
	mmi.visible = false
	add_child(mmi)
	var layer := TrailLayer.new()
	layer.mm = mm
	layer.mmi = mmi
	layer.buffer = PackedFloat32Array()
	layer.buffer.resize(INITIAL_CAPACITY * FLOATS_PER_INSTANCE)
	layer.capacity = INITIAL_CAPACITY
	return layer


func _sync_trails() -> void:
	if not rendering_enabled or _trail_dots == null:
		return
	if trail_layer == null or not is_instance_valid(trail_layer):
		trail_layer = bullet_pool.trail_layer if bullet_pool != null else null
		if trail_layer == null or not is_instance_valid(trail_layer):
			return
	if trail_layer.has_method("_update_pressure_cache"):
		trail_layer.call("_update_pressure_cache")
	if trail_layer.has_method("_flush_dirty_trail_bullets"):
		trail_layer.call("_flush_dirty_trail_bullets")
	var severity: int = _trail_severity()
	trail_severity = severity
	if severity >= 3:
		trail_dot_instances = 0
		trail_line_instances = 0
		_trail_dots.mmi.visible = false
		_trail_lines.mmi.visible = false
		return

	var bullet_step: int = 1
	if severity >= 2:
		bullet_step = 3
	elif severity >= 1:
		bullet_step = 2

	var dot_buffer: PackedFloat32Array = _trail_dots.buffer
	var line_buffer: PackedFloat32Array = _trail_lines.buffer
	var dots_needed: int = 0
	var lines_needed: int = 0
	var bullet_index: int = 0
	for bullet in trail_layer.drawable_trail_bullets:
		bullet_index += 1
		if bullet == null or not is_instance_valid(bullet):
			continue
		if not bullet.is_active or bullet.simple_draw or bullet.trail_max_points <= 0:
			continue
		var points: Array = bullet.trail_points
		if points.size() < 2:
			continue
		if bullet_step > 1 and (bullet_index % bullet_step) != 0:
			continue
		var base: Color = GameConfig.faction_color(bullet.faction_id)
		var radius: float = float(bullet.get_visual_radius())
		var alpha_mul: float = 0.70 if bullet.reduce_visual_effects else 1.0
		var trail_count: int = points.size()
		var line_step: int = 1
		var point_step: int = 1
		match severity:
			2:
				line_step = 3
				point_step = 3
			1:
				line_step = 2
				point_step = 2
			_:
				line_step = 2 if bullet.reduce_visual_effects else 1
				point_step = 2 if bullet.reduce_visual_effects or trail_count >= 10 else 1

		if dots_needed + trail_count * 2 > _trail_dots.capacity:
			_trail_dots.ensure_capacity(dots_needed + trail_count * 2)
			dot_buffer = _trail_dots.buffer
		if lines_needed + trail_count > _trail_lines.capacity:
			_trail_lines.ensure_capacity(lines_needed + trail_count)
			line_buffer = _trail_lines.buffer

		for i in range(trail_count - 1, 0, -line_step):
			var p1w: Vector2 = points[i]
			var p2w: Vector2 = points[maxi(i - line_step, 0)]
			var segment: Vector2 = p2w - p1w
			var length: float = segment.length()
			if length <= 0.001:
				continue
			var t_line: float = 1.0 - float(i) / maxf(1.0, float(trail_count))
			var line_alpha: float = (0.12 + 0.40 * t_line) * alpha_mul
			var line_width: float = radius * (0.80 + 0.72 * t_line)
			_write_instance(line_buffer, lines_needed, (p1w + p2w) * 0.5, Vector2(length, line_width), segment.angle(), Color(base.r, base.g, base.b, line_alpha))
			lines_needed += 1

		for i in range(trail_count - 1, -1, -point_step):
			var world_point: Vector2 = points[i]
			var t: float = 1.0 - float(i) / maxf(1.0, float(trail_count))
			var alpha: float = (0.15 + 0.66 * t) * alpha_mul
			var trail_r: float = radius * (0.78 + 0.92 * t)
			_write_instance(dot_buffer, dots_needed, world_point, Vector2(trail_r * 2.0, trail_r * 2.0), 0.0, Color(base.r, base.g, base.b, alpha))
			dots_needed += 1
			if severity <= 0 and not bullet.reduce_visual_effects and trail_count >= 5 and i % 2 == 0:
				_write_instance(dot_buffer, dots_needed, world_point, Vector2(trail_r * 0.96, trail_r * 0.96), 0.0, Color(1.0, 1.0, 1.0, alpha * 0.18))
				dots_needed += 1

	_upload_trail_layer(_trail_dots, dots_needed)
	_upload_trail_layer(_trail_lines, lines_needed)
	trail_dot_instances = dots_needed
	trail_line_instances = lines_needed


func _write_instance(buffer: PackedFloat32Array, index: int, pos: Vector2, size: Vector2, angle: float, color: Color) -> void:
	var offset: int = index * FLOATS_PER_INSTANCE
	var cos_a: float = cos(angle)
	var sin_a: float = sin(angle)
	buffer[offset] = cos_a * size.x
	buffer[offset + 1] = sin_a * size.x
	buffer[offset + 2] = 0.0
	buffer[offset + 3] = pos.x
	buffer[offset + 4] = -sin_a * size.y
	buffer[offset + 5] = cos_a * size.y
	buffer[offset + 6] = 0.0
	buffer[offset + 7] = pos.y
	buffer[offset + 8] = color.r
	buffer[offset + 9] = color.g
	buffer[offset + 10] = color.b
	buffer[offset + 11] = color.a


func _upload_trail_layer(layer: TrailLayer, count: int) -> void:
	if count <= 0:
		layer.mmi.visible = false
		return
	layer.mm.visible_instance_count = count
	layer.mm.buffer = layer.buffer
	layer.mmi.visible = true


func _trail_severity() -> int:
	if trail_layer == null or not is_instance_valid(trail_layer):
		return 0
	if trail_layer.has_method("_get_pressure_severity"):
		return int(trail_layer.call("_get_pressure_severity"))
	return 0


func _make_disc_texture() -> ImageTexture:
	var size: int = 32
	var img: Image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	var half: float = float(size) * 0.5
	for y in size:
		for x in size:
			var p: Vector2 = Vector2(float(x) + 0.5 - half, float(y) + 0.5 - half)
			var coverage: float = clampf(half - 1.0 - p.length() + 0.5, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, coverage))
	return ImageTexture.create_from_image(img)


func _make_stripe_texture() -> ImageTexture:
	# Soft-edged band for one line segment: white across, alpha fading over ~1 px
	# at the top/bottom edges so short segments keep the same read as draw_line.
	var size: int = 8
	var img: Image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		var edge: float = minf(float(y) + 0.5, float(size - y) - 0.5) / float(size) * 2.0
		var alpha: float = clampf(edge * 1.6, 0.0, 1.0)
		for x in size:
			img.set_pixel(x, y, Color(1, 1, 1, alpha))
	return ImageTexture.create_from_image(img)


func get_metrics() -> Dictionary:
	return {
		"mode": mode,
		"rendering_enabled": rendering_enabled,
		"body_instances": body_instances,
		"body_layers": _count_visible_body_layers(),
		"body_variants": _body_variant_keys(),
		"trail_dot_instances": trail_dot_instances,
		"trail_line_instances": trail_line_instances,
		"upload_usec_last": upload_usec_last,
		"body_sync_usec": body_sync_usec,
		"trail_sync_usec": trail_sync_usec,
		"trail_severity": trail_severity,
		"upload_mode": upload_mode,
		"force_upload": force_upload,
		"upload_skipped_frames": upload_skipped_frames,
		"build_usec": build_usec,
		"fill_usec": fill_usec,
		"submit_usec": submit_usec,
		"api_usec": api_usec,
		"upload_usec_total": upload_usec_total,
		"upload_samples": upload_samples,
		"sync_count": sync_count,
		"draw_calls_estimate": draw_calls_estimate,
	}
