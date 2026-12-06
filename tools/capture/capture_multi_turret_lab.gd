extends SceneTree

# G2-B2 closeout probe: run the REAL Main scene in a window, enter the
# multi-turret lab through the same entry the debug menu button calls, click a
# faction card with a synthetic mouse event, and screenshot the result.
#
# This tool never changes gameplay rules. It waits, injects one click at the
# card's real screen rect, reads state, screenshots, and quits.
#
# Usage (windowed; headless has no rendered viewport):
#   CAPTURE_OUT=<dir> LAB_MODE=lab|classic LAB_SECONDS=20 \
#   <godot_console> --path . --script res://tools/capture/capture_multi_turret_lab.gd
#
# Environment:
#   CAPTURE_OUT   output directory (default: user://captures/multi_turret_lab)
#   LAB_MODE      "lab" (default) or "classic"
#   LAB_GRID      grid size (default 40; lab needs 20/30/40/50/60)
#   LAB_SEED      match seed (default 20001)
#   LAB_SECONDS   battle seconds to reach before the final digest (default 20)
#   LAB_CLICK_AT  battle second at which to click the red card (default 1.0)

const MAIN_SCENE = preload("res://scenes/Main.tscn")

var _main = null
var _out_dir: String = ""
var _mode: String = "lab"
var _grid: int = 40
var _seed_value: int = 20001
var _max_seconds: float = 20.0
var _click_at: float = 1.0
var _shot_count: int = 0
var _exit_code: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://captures/multi_turret_lab"))
	_mode = _env_string("LAB_MODE", "lab").strip_edges().to_lower()
	_grid = _env_int("LAB_GRID", 40)
	_seed_value = _env_int("LAB_SEED", 20001)
	_max_seconds = maxf(5.0, _env_float("LAB_SECONDS", 20.0))
	_click_at = clampf(_env_float("LAB_CLICK_AT", 1.0), 0.2, _max_seconds - 4.0)
	if DirAccess.make_dir_recursive_absolute(_out_dir) != OK:
		print("[LabProbe] ERROR: cannot create %s" % _out_dir)
		quit(2)
		return

	print("[LabProbe] out=%s mode=%s grid=%d seed=%d window=%s" % [
		_out_dir, _mode, _grid, _seed_value, str(DisplayServer.window_get_size())])
	_main = MAIN_SCENE.instantiate()
	_main.name = "LabProbeMain"
	get_root().add_child(_main)
	for i in 8:
		await process_frame

	_main.selected_grid_size = _grid
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_HIGH
	_main.selected_game_mode_name = GameConfig.GAME_MODE_TIMED
	_main.selected_time_limit_minutes = maxi(1, ceili(_max_seconds / 60.0))
	_main.selected_save_slot = 5
	_main.match_seed = _seed_value
	var save_path: String = _main._get_save_path(5)
	var save_existed: bool = FileAccess.file_exists(save_path)

	if _mode == "lab":
		if not bool(_main.start_multi_turret_lab(_grid)):
			print("[LabProbe] ERROR: start_multi_turret_lab(%d) returned false" % _grid)
			quit(4)
			return
	else:
		_main._start_game(_grid, false, true)
	for i in 4:
		await process_frame

	if _mode == "lab":
		await _run_lab()
	else:
		await _run_classic()

	if _mode == "lab":
		print("[LabProbe] save_slot_5_existed_before=%s after=%s (lab must not persist)" % [
			str(save_existed), str(FileAccess.file_exists(save_path))])
	print("[LabProbe] done, %d shots, exit=%d" % [_shot_count, _exit_code])
	quit(_exit_code)


func _run_lab() -> void:
	var roster = _main.runtime.turret_roster
	var counts: Dictionary = {}
	for entity_id in _main.runtime.combat_turrets.keys():
		var turret = _main.runtime.combat_turrets[entity_id]
		if turret == null or not is_instance_valid(turret):
			continue
		counts[turret.faction_id] = int(counts.get(turret.faction_id, 0)) + 1
	print("[LabProbe] turrets total=%d per_faction=%s roster_next_id=%d" % [
		_main.runtime.combat_turrets.size(), str(counts), roster.next_id()])
	var aim_visible: int = 0
	for turret in _main.runtime.combat_turrets.values():
		if turret.show_lab_aim:
			aim_visible += 1
	print("[LabProbe] show_lab_aim=%d/8" % aim_visible)
	if _main.runtime.combat_turrets.size() != 8:
		print("[LabProbe] FAIL: expected 8 combat turrets")
		_exit_code = 4
	if aim_visible != 8:
		print("[LabProbe] FAIL: expected 8 barrel heading guides")
		_exit_code = 4

	await _shot("01_lab_start")

	if not await _wait_time(_click_at):
		print("[LabProbe] WARN: cap reached before first click")
		return
	var red_card: Control = _main.runtime.ui_runtime["top_bar_segments"][1]
	var switcher: Button = red_card.get_node("SwitchNextTurret")
	var before: int = int(roster.id_of(_main._next_lab_turret(1)))
	var clicked: bool = await _click_control(switcher, red_card)
	await process_frame
	await process_frame
	var after: int = int(roster.id_of(_main._next_lab_turret(1)))
	var selected: int = int(_main.runtime.selected_next_turret.get(1, 0))
	var marker: int = 0
	for turret in _main.runtime.combat_turrets.values():
		if turret.faction_id == 1 and turret.shows_next_volley:
			marker = int(roster.id_of(turret))
	var label: Label = _main.runtime.ui_runtime["top_bar_state_labels"][1]
	print("[LabProbe] click=%s red_route before=%d after=%d selected_next=%d marker=%d card_label=%s" % [
		str(clicked), before, after, selected, marker, label.text])
	if before == after:
		print("[LabProbe] FAIL: card click did not move the next-volley route")
		_exit_code = 4
	if marker != after:
		print("[LabProbe] FAIL: board marker does not follow the selected route")
		_exit_code = 4
	await _shot("02_route_selected")

	# Keep playing until the requested battle second with at least one bullet in
	# flight, then freeze at the first observed tick at/after the threshold so the
	# digest is tick-stable. "Has a bullet" is a simulation-state predicate, so the
	# chosen tick does not depend on render frame timing.
	var target: float = _max_seconds
	if not await _wait_active_time(target):
		print("[LabProbe] WARN: cap reached before an in-flight digest at %.1f" % target)
	paused = true
	await process_frame
	await _shot("03_firing")
	var digest: Dictionary = _digest()
	paused = false
	print("[LabProbe] digest t=%.4f tick=%d sha=%s active=%d step_order=%d holes=%d owners_nonzero=%d counts=%s" % [
		float(_main.game_elapsed_time), int(round(float(_main.game_elapsed_time) * 60.0)),
		str(digest["sha"]), int(digest["active"]), int(digest["step_order"]), int(digest["holes"]),
		int(digest["owners_nonzero"]), str(digest["counts"])])
	print("[LabProbe] DIGEST_SHA=%s" % str(digest["sha"]))


func _run_classic() -> void:
	var counts: Dictionary = {}
	var aim_visible: int = 0
	for faction_id in _main.runtime.turrets.keys():
		var turret = _main.runtime.turrets[faction_id]
		if turret == null or not is_instance_valid(turret):
			continue
		counts[faction_id] = int(counts.get(faction_id, 0)) + 1
		if turret.show_lab_aim:
			aim_visible += 1
	print("[LabProbe] classic turrets per_faction=%s show_lab_aim=%d combat_turrets=%d" % [
		str(counts), aim_visible, _main.runtime.combat_turrets.size()])
	if _main.runtime.turrets.size() != 4 or _main.runtime.combat_turrets.size() != 0 or aim_visible != 0:
		print("[LabProbe] FAIL: classic mode changed by lab code")
		_exit_code = 4
	await _shot("01_classic")
	var saved: Dictionary = _main._save_game_progress()
	print("[LabProbe] classic save ok=%s" % str(saved.get("ok", false)))


func _wait_time(target: float) -> bool:
	var guard: int = 0
	while true:
		guard += 1
		if guard > 1000000:
			return false
		if _main == null or not is_instance_valid(_main):
			return false
		if bool(_main.is_game_over):
			return false
		if float(_main.game_elapsed_time) >= target:
			return true
		if float(_main.game_elapsed_time) >= _max_seconds + 5.0:
			return false
		await process_frame
	return false


func _wait_active_time(target: float) -> bool:
	var guard: int = 0
	while true:
		guard += 1
		if guard > 1000000:
			return false
		if _main == null or not is_instance_valid(_main):
			return false
		if bool(_main.is_game_over):
			return false
		if float(_main.game_elapsed_time) >= target:
			var pool = _main.runtime.bullet_pool
			if pool != null and is_instance_valid(pool) and pool.get_active_count() > 0:
				return true
		if float(_main.game_elapsed_time) >= _max_seconds + 5.0:
			return false
		await process_frame
	return false


# Real GUI click: drag-free left press + release at the switcher's on-screen
# center. Returns whether the event was pushed; the caller checks state.
func _click_control(control: Control, card: Control) -> bool:
	var rect: Rect2 = card.get_global_rect()
	var pos: Vector2 = rect.get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	get_root().push_input(motion, true)
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.button_mask = MOUSE_BUTTON_MASK_LEFT
	down.pressed = true
	down.position = pos
	down.global_position = pos
	get_root().push_input(down, true)
	await process_frame
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = pos
	up.global_position = pos
	get_root().push_input(up, true)
	await process_frame
	print("[LabProbe] pushed click at card_center=%s rect=%s switcher_disabled=%s" % [
		str(pos), str(rect), str(control.disabled)])
	return true


func _digest() -> Dictionary:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(_main.game_elapsed_time))
	var ids: Array = _main.runtime.combat_turrets.keys()
	ids.sort()
	for entity_id in ids:
		var turret = _main.runtime.combat_turrets[entity_id]
		if turret == null or not is_instance_valid(turret):
			continue
		ctx.update(var_to_bytes(int(entity_id)))
		ctx.update(var_to_bytes(int(turret.faction_id)))
		ctx.update(var_to_bytes(turret.global_position))
		ctx.update(var_to_bytes(int(turret.health)))
		ctx.update(var_to_bytes(bool(turret.is_destroyed)))
	var bullets: Array = _main.runtime.bullet_pool.get_active_bullets()
	bullets.sort_custom(func(a, b): return int(a.spawn_serial) < int(b.spawn_serial))
	ctx.update(var_to_bytes(bullets.size()))
	for bullet in bullets:
		ctx.update(var_to_bytes(int(bullet.spawn_serial)))
		ctx.update(var_to_bytes(bullet.global_position))
		ctx.update(var_to_bytes(bullet.direction))
	var owners: Array = _main.runtime.battlefield.owners
	var owners_nonzero: int = 0
	for x in owners.size():
		var row: Array = owners[x]
		for y in row.size():
			var cell_owner = row[y]
			var value: int = 0 if cell_owner == null else int(cell_owner)
			ctx.update(var_to_bytes(value))
			if value != 0:
				owners_nonzero += 1
	var counts: Dictionary = _main.current_score_counts
	for faction_id in [0, 1, 2, 3]:
		ctx.update(var_to_bytes(int(counts.get(faction_id, 0))))
	return {
		"sha": ctx.finish().hex_encode(),
		"active": bullets.size(),
		"step_order": int(_main.runtime.bullet_pool.step_order.size()),
		"holes": int(_main.runtime.bullet_pool.step_holes),
		"owners_nonzero": owners_nonzero,
		"counts": counts.duplicate(),
	}


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var tex: ViewportTexture = get_root().get_texture()
	if tex == null:
		print("[LabProbe] ERROR: no viewport texture (headless?)")
		_exit_code = 3
		return
	var img: Image = tex.get_image()
	if img == null:
		print("[LabProbe] ERROR: null viewport image")
		_exit_code = 3
		return
	_shot_count += 1
	var path: String = "%s/%02d_%s.png" % [_out_dir, _shot_count, label]
	if img.save_png(path) != OK:
		print("[LabProbe] ERROR: save_png(%s)" % path)
		_exit_code = 3
		return
	print("[LabProbe] shot %s %dx%d elapsed=%.2f" % [
		path, img.get_width(), img.get_height(), float(_main.game_elapsed_time)])


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var value: String = OS.get_environment(key).strip_edges()
	return float(value) if value.is_valid_float() else fallback
