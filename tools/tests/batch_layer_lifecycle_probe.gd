extends SceneTree

# P4.2 review follow-up: verify the batch body path stops drawing when a
# faction/tier bucket empties, and survives tier switches, full recycle,
# restore-spawn and window resize in a real window (headless has no instances).
#
# Run with BALLWAR_BULLET_LAYOUT=batch.

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const GRID_SIZE: int = 40

var _main: Node = null
var _failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _check(cond: bool, label: String) -> void:
	print("[LIFE] %s %s" % ["PASS" if cond else "FAIL", label])
	if not cond:
		_failures.append(label)


func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 60
	_main = MAIN_SCENE.instantiate()
	get_root().add_child(_main)
	for i in 4:
		await process_frame
	_main.selected_grid_size = GRID_SIZE
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_HIGH
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5
	_main.match_seed = 424242
	_main._start_game(GRID_SIZE, true, false)
	for i in 10:
		await process_frame

	var pool = _main.runtime.bullet_pool
	var batch = _main.game_layer.find_child("BulletBatchLayer", true, false)
	_check(batch != null, "batch layer attached")
	if batch == null:
		quit(2)
		return
	for turret in _main.runtime.turrets.values():
		if turret != null and is_instance_valid(turret):
			turret.set_process(false)
			turret.set_physics_process(false)
	for chamber in _main.runtime.chambers.values():
		if chamber != null and is_instance_valid(chamber):
			chamber.set_process(false)
			chamber.set_physics_process(false)
	pool.match_random = null
	pool.clear_active()
	pool.set_physics_process(false)
	pool.set_process(false)
	pool.last_visual_profile = {
		"simple_draw": false,
		"reduce_visual_effects": false,
		"trail_points": 0,
		"trail_pressure_level": "none",
		"trail_pressure_severity": 0,
		"trail_degrade_reason": "none",
	}
	var bf0 = _main.runtime.battlefield
	for x in bf0.grid_size:
		for y in bf0.grid_size:
			bf0.owners[x][y] = 3
	bf0.rebuild_owner_counts()
	bf0.flush_visual_update()

	var bf = _main.runtime.battlefield
	var span: float = float(bf.grid_size * bf.cell_size)
	var per_faction: int = 8
	for faction in 4:
		for i in per_faction:
			var local := Vector2(40.0 + i * 24.0, 60.0 + faction * 90.0)
			var bullet = pool.spawn_bullet(faction, bf.to_global(local), Vector2.RIGHT, bf, {})
			if bullet != null and is_instance_valid(bullet):
				bullet.set_controlled(true)
				bullet.spawn_frame = -1
				bullet.turret_hit_check_timer = 99.0
	# Spawning resolves the profile from live fps, which can already be the
	# simple tier; force the full tier so the switch below is a real change.
	pool.last_visual_profile["simple_draw"] = false
	for bullet in pool.active_bullets:
		if bullet != null and is_instance_valid(bullet):
			bullet.configure_visuals(false, false, 0)
	batch.invalidate()
	for i in 6:
		await process_frame
	var pre_variants: Array = batch.get_metrics().get("body_variants", [])
	_check(str(pre_variants).contains("1:0"), "red full-tier layer exists before switch (%s)" % str(pre_variants))
	_check(int(batch.get_metrics()["body_instances"]) == 32, "32 bullets drawn before recycle (got %d)" % int(batch.get_metrics()["body_instances"]))
	var red_before: int = _count_faction_pixels(1)
	_check(red_before > 0, "red pixels present before recycle (%d)" % red_before)
	# 1. Recycle every red bullet: the red layer must vanish with them.
	var red_bullets: Array = []
	for bullet in pool.active_bullets:
		if bullet != null and is_instance_valid(bullet) and int(bullet.faction_id) == 1:
			red_bullets.append(bullet)
	for bullet in red_bullets:
		pool.recycle_bullet(bullet)
	batch.invalidate()
	for i in 8:
		await process_frame
	var red_after: int = _count_faction_pixels(1)
	var red_layer_state: Dictionary = _layer_state(batch, 1)
	_check(red_after <= 2, "red pixels gone after recycle (before %d, after %d)" % [red_before, red_after])
	_check(not bool(red_layer_state.get("visible", true)), "red layer hidden after recycle")
	_check(int(red_layer_state.get("visible_instances", -1)) == 0, "red visible_instance_count is 0")

	# 2. Switch every remaining bullet to the simple tier: old layers must hide.
	pool.last_visual_profile["simple_draw"] = true
	for bullet in pool.active_bullets:
		if bullet != null and is_instance_valid(bullet):
			bullet.configure_visuals(true, false, 0)
	batch.invalidate()
	for i in 8:
		await process_frame
	var variants: Array = batch.get_metrics().get("body_variants", [])
	var all_simple: bool = not variants.is_empty()
	for key in variants:
		if not str(key).ends_with(":2"):
			all_simple = false
	_check(all_simple, "tier switch moved every visible layer to simple (%s)" % str(variants))
	_check(int(batch.get_metrics()["body_instances"]) == 24, "24 bullets after red recycle")
	print("[LIFE] layers after switch: %s" % str(_all_layer_states(batch)))
	_check(_faction_layers_hidden(batch, 1), "all red layers hidden after switch")

	# 3. Restore-spawn path keeps the batch in sync.
	var state: Dictionary = {
		"faction_id": 2,
		"position": [bf.to_global(Vector2(120.0, 400.0)).x, bf.to_global(Vector2(120.0, 400.0)).y],
		"direction": [1.0, 0.0],
		"age": 0.5,
		"spawn_serial": 9001,
		"turret_hit_check_timer": 99.0,
		"last_cell": [-999, -999],
		"trail_points": [],
	}
	var restored = pool.spawn_bullet_from_state(state, bf, {})
	_check(restored != null, "restore-spawn returns a bullet")
	batch.invalidate()
	for i in 6:
		await process_frame
	_check(int(batch.get_metrics()["body_instances"]) == 25, "restore-spawn is drawn (25)")

	# 4. Full recycle hides every layer.
	pool.clear_active()
	batch.invalidate()
	for i in 8:
		await process_frame
	_check(int(batch.get_metrics()["body_instances"]) == 0, "no instances after clear_active")
	_check(int(batch.get_metrics()["body_layers"]) == 0, "no visible layers after clear_active")

	# 5. Window resize keeps instance data correct.
	for i in 10:
		var b = pool.spawn_bullet(0, bf.to_global(Vector2(60.0 + i * 18.0, 300.0)), Vector2.RIGHT, bf, {})
		if b != null:
			b.set_controlled(true)
			b.spawn_frame = -1
	batch.invalidate()
	for i in 4:
		await process_frame
	DisplayServer.window_set_size(Vector2i(1280, 720))
	for i in 10:
		await process_frame
	batch.capture_snapshot = true
	batch.invalidate()
	for i in 4:
		await process_frame
	var worst: float = 0.0
	var matched: int = 0
	for pos in batch.snapshot_positions:
		var best: float = 99999.0
		for bullet in pool.active_bullets:
			if bullet != null and is_instance_valid(bullet):
				best = minf(best, pos.distance_to(bullet.global_position))
		if best < 0.5:
			matched += 1
		worst = maxf(worst, best)
	_check(batch.snapshot_positions.size() == pool.active_bullets.size(), "resize keeps one instance per bullet")
	_check(matched == pool.active_bullets.size(), "resize keeps instance positions aligned (%d/%d, worst %.3f px)" % [matched, pool.active_bullets.size(), worst])

	print("[LIFE] %s" % ("ALL PASS" if _failures.is_empty() else "FAILURES: " + str(_failures)))
	quit(0 if _failures.is_empty() else 1)


func _faction_layers_hidden(batch, faction: int) -> bool:
	for layer in batch.get("_body_layers"):
		if layer != null and layer.faction == faction:
			if layer.mmi.visible or layer.mm.visible_instance_count != 0:
				return false
	return true


func _layer_state(batch, faction: int) -> Dictionary:
	for layer in batch.get("_body_layers"):
		if layer != null and layer.faction == faction:
			return {
				"visible": layer.mmi.visible,
				"visible_instances": layer.mm.visible_instance_count,
				"count": layer.count,
			}
	return {}


func _layer_state_by_key(batch, key: String) -> Dictionary:
	var parts: PackedStringArray = key.split(":")
	var faction: int = int(parts[0])
	var variant: int = int(parts[1])
	for layer in batch.get("_body_layers"):
		if layer != null and layer.faction == faction and layer.variant == variant:
			return {"visible": layer.mmi.visible, "count": layer.count}
	return {}


func _all_layer_states(batch) -> Array:
	var out: Array = []
	for layer in batch.get("_body_layers"):
		if layer != null:
			out.append("%d:%d count=%d visible=%s vi=%d" % [
				layer.faction, layer.variant, layer.count, str(layer.mmi.visible),
				layer.mm.visible_instance_count])
	return out


func _count_faction_pixels(faction: int) -> int:
	var img: Image = get_root().get_texture().get_image()
	if img == null:
		return -1
	var color: Color = GameConfig.faction_color(faction)
	var count: int = 0
	var step: int = 2
	for y in range(120, 620, step):
		for x in range(310, 810, step):
			var c: Color = img.get_pixel(x, y)
			if absf(c.r - color.r) < 0.12 and absf(c.g - color.g) < 0.12 and absf(c.b - color.b) < 0.12:
				count += 1
	return count
