extends SceneTree

# D1 controlled window acceptance: real windowed formal matches driving the
# formal panel diplomacy controls (screenshots for incoming proposal terms,
# accepted alliance + ally immunity, AI acceptance after panel propose, and
# betrayal + post-betrayal hostility).
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --script res://tools/capture/capture_diplomacy.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
const SEED: int = 20002

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config(play_mode: String, controllers: Array) -> Dictionary:
	return FormalMatchConfigScript.make(
		play_mode, 0, controllers, [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _dispose_main() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	await create_timer(0.12).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null


func _make_main(play_mode: String, controllers: Array, name_suffix: String) -> bool:
	_main = MAIN_SCENE.instantiate()
	_main.name = "DiplomacyCapture_%s" % name_suffix
	get_root().add_child(_main)
	for i in range(6):
		await process_frame
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	if not _main.start_formal_match(_config(play_mode, controllers)):
		print("[D1Capture] ERROR: formal match failed for %s" % name_suffix)
		return false
	for i in range(4):
		await process_frame
	# Keep the panel visible; it is the subject of this acceptance.
	return true


func _panel():
	return _main.find_child("FormalMatchPanel", true, false)


func _shot(name: String) -> void:
	for i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	var path: String = "%s/%s.png" % [_out_dir, name]
	var err: int = image.save_png(path)
	print("[D1Capture] %s -> %s" % [name, "ok" if err == OK else "err %d" % err])
	if err != OK:
		_failures += 1


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[D1Capture] check ok: %s" % label)
	else:
		_failures += 1
		print("[D1Capture] check FAIL: %s" % label)


func _find_owned_cell(faction_id: int) -> Vector2i:
	var bf = _main.runtime.battlefield
	for x in range(bf.grid_size):
		for y in range(bf.grid_size):
			if int(bf.owners[x][y]) == faction_id:
				return Vector2i(x, y)
	return Vector2i(-1, -1)


func _place_bullet_on_cell(bullet, cell: Vector2i) -> void:
	var bf = _main.runtime.battlefield
	var local: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5)) * float(bf.cell_size)
	bullet.global_position = bf.to_global(local)


func _ally_cell_immunity_probe() -> bool:
	# Controlled hit-time check: a blue shell passes an allied red cell without
	# capture or fire loss, and ignores the allied red turret.
	var bf = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	var red_cell: Vector2i = _find_owned_cell(1)
	if red_cell.x < 0:
		return false
	var bullet = pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, bf, {}, 4)
	bullet.spawn_frame = -1
	_place_bullet_on_cell(bullet, red_cell)
	bullet.step_tick(0.001)
	var cell_ok: bool = int(bf.owners[red_cell.x][red_cell.y]) == 1 and int(bullet.remaining_fire) == 4 and bool(bullet.is_active)
	var red_turret = _main.runtime.turrets.get(1)
	var hp_before: int = int(red_turret.health)
	bullet.target_turrets = {2: red_turret}
	bullet.global_position = red_turret.global_position
	bullet.turret_hit_check_timer = 0.0
	bullet.step_tick(0.001)
	var turret_ok: bool = bool(bullet.is_active) and int(red_turret.health) == hp_before
	return cell_ok and turret_ok


func _hostile_cell_probe() -> bool:
	var bf = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	var red_cell: Vector2i = _find_owned_cell(1)
	if red_cell.x < 0:
		return false
	var bullet = pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, bf, {}, 1)
	bullet.spawn_frame = -1
	_place_bullet_on_cell(bullet, red_cell)
	bullet.step_tick(0.001)
	return int(bf.owners[red_cell.x][red_cell.y]) == 0


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://diplomacy_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)

	# --- Fixture 1: human receives proposal, panel accept, ally immunity ------
	var ok: bool = await _make_main("lab", [1, 1, 1, 1], "lab")
	if not ok:
		await _dispose_main()
		quit(4)
		return
	var panel = _panel()
	_check(panel != null, "formal panel exists (lab)")
	if panel != null:
		var state = _main.runtime.diplomacy
		# Red (1) proposes to the human blue (0); pending shows full terms.
		var proposed: Dictionary = _main.propose_alliance(1, 0, int(FactionAIState.Controller.HUMAN))
		_check(bool(proposed.get("pending", false)), "incoming proposal is pending")
		panel._refresh()
		var terms_label = panel.get("_diplomacy_terms_label")
		var label_ok: bool = terms_label != null and terms_label.visible \
			and str(terms_label.text).contains(GameConfig.faction_nickname(1)) \
			and str(terms_label.text).contains("格") \
			and str(terms_label.text).contains("保护期") \
			and str(terms_label.text).contains("剩余响应")
		_check(label_ok, "panel terms label shows proposer, cells, protection and remaining time")
		if terms_label != null:
			print("[D1Capture] terms_label=%s" % str(terms_label.text))
		await _shot("d1_proposal_terms")
		var accept_btn = panel.get("_diplomacy_accept_btn")
		_check(accept_btn != null and not bool(accept_btn.disabled), "accept button enabled for incoming proposal")
		if accept_btn != null:
			accept_btn.emit_signal("pressed")
		_check(state.are_allies(0, 1), "panel accept creates alliance")
		_check(int(state.initiator[0]) == 1 and int(state.protection_end_tick[0]) > int(_main.match_tick),
			"protector protection tick recorded on receiver")
		panel._refresh()
		await _shot("d1_alliance_immunity")
		var immune_ok: bool = _ally_cell_immunity_probe()
		_check(immune_ok, "ally cell/turret immunity before betrayal")
		await _dispose_main()

	# --- Fixture 2: human proposes via panel (AI accepts), betrayal -----------
	ok = await _make_main("command", [1, 2, 2, 2], "command")
	if not ok:
		await _dispose_main()
		quit(4)
		return
	panel = _panel()
	_check(panel != null, "formal panel exists (command)")
	if panel != null:
		var state2 = _main.runtime.diplomacy
		var red = _main.runtime.turrets.get(1)
		red.health = maxi(1, int(red.max_health * 0.2))
		panel._refresh()
		var propose_btn = panel.get("_diplomacy_propose_btn")
		_check(propose_btn != null and not bool(propose_btn.disabled), "propose button enabled for human initiator")
		if propose_btn != null:
			propose_btn.emit_signal("pressed")
		_check(state2.are_allies(0, 1), "panel propose accepted by AI target")
		_check(int(state2.initiator[0]) == 0, "blue is initiator and may betray")
		panel._refresh()
		await _shot("d1_propose_ai_accept")
		var immune_before: bool = _ally_cell_immunity_probe()
		_check(immune_before, "ally cell/turret immunity while allied")
		var betray_btn = panel.get("_diplomacy_betray_btn")
		_check(betray_btn != null and not bool(betray_btn.disabled), "betray button enabled for initiator")
		if betray_btn != null:
			betray_btn.emit_signal("pressed")
		_check(not state2.are_allies(0, 1), "panel betray ends alliance")
		_check(int(state2.betrayal_count[0]) == 1, "betrayal credit recorded for betrayer")
		panel._refresh()
		await _shot("d1_betrayal")
		var hostile_ok: bool = _hostile_cell_probe()
		_check(hostile_ok, "former ally cell becomes hostile after betrayal")
	await _dispose_main()

	print("[D1Capture] failures=%d" % _failures)
	quit(0 if _failures == 0 else 1)
