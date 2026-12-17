extends SceneTree

# M1-6B T2/T4 real-window feedback & default aggregation capture (1280x720):
# setup defaults by faction count + manual override, 7-faction default W=4,
# flood planned amount/tooltip, low-inventory hint banner, diplomacy block
# reason, collapsed-panel compact state. Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 \
#     --script res://tools/capture/m16b_feedback_capture.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const SEED: int = 20505

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _shot(name: String) -> void:
	for _i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	var err: int = img.save_png("%s/%s.png" % [_out_dir, name])
	if err != OK:
		_failures += 1
	print("[M16BFeedback] shot %s %s" % [name, "ok" if err == OK else "FAIL %d" % err])


func _check(cond: bool, label: String) -> void:
	print("[M16BFeedback] %s: %s" % ["ok" if cond else "FAIL", label])
	if not cond:
		_failures += 1


func _config(map_id: String, human_faction: int, human_count: int, aggregation: int) -> Dictionary:
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for f in range(fc):
		controllers.append(int(FactionAIState.Controller.HUMAN) if human_count > 0 and f == human_faction else int(FactionAIState.Controller.AI))
		personalities.append(f % 4)
	var play_mode: String = "command" if human_count == 1 else "spectate"
	var hf: int = human_faction if human_count == 1 else -1
	return FormalMatchConfigScript.make(
		play_mode, hf, controllers, personalities, SEED,
		MapRules.default_grid_size(map_id), "elimination", 15, hf if hf >= 0 else 0,
		int(FactionAIState.PROFILE_VERSION), 5, true, map_id, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_CLASSIC, FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, aggregation
	)


func _banner_text() -> String:
	var node = _main._hud_ref("opening_banner", null)
	if node == null or not is_instance_valid(node):
		return ""
	var out: String = ""
	for child in node.get_children():
		if child is Label:
			out += str(child.text) + " | "
	return out


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://m16b_feedback")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "M16BFeedbackCaptureProbe"
	get_root().add_child(_main)
	for _i in range(8):
		await process_frame
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED

	# T2 feedback capture: command match on the 7-faction central board.
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var started: bool = _main.start_formal_match(_config(MapRules.CENTRAL_CITADEL, 0, 1, 4), false)
	_check(started, "central command match starts")
	if not started:
		await _cleanup()
		quit(2)
		return
	for _i in range(8):
		await physics_frame
	await process_frame
	var runtime = _main.runtime
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	_check(panel != null, "formal command panel exists")
	if panel != null:
		panel._refresh()
		var flood_btn = (panel.get("_flood_buttons") as Array)[0]
		var fs = runtime.fire_system
		var planned: int = int(fs.flood_plan_amount(0))
		_check(str(flood_btn.text).contains(str(planned)), "flood button shows planned amount (%d)" % planned)
		_check(str(flood_btn.tooltip_text).contains("预计释放 %d" % planned), "flood tooltip explains planned release")
		var toggle = panel.get("_panel_toggle_button")
		_check(toggle != null, "collapse toggle exists")
		if toggle != null:
			toggle.emit_signal("pressed")
			_check(bool(panel.is_panel_collapsed()), "panel collapses")
			_check(str(toggle.text).contains("展开指挥") and str(toggle.text).contains("生产"), "collapsed toggle shows expand entry + mode")
			await _shot("m6b_collapsed_with_mode")
			toggle.emit_signal("pressed")
			_check(not bool(panel.is_panel_collapsed()), "panel expands")
		# Diplomacy reason: self target is illegal and explained in the panel.
		if panel.get("_diplomacy_target") != null:
			var target_opt: OptionButton = panel._diplomacy_target
			var self_idx: int = target_opt.get_item_index(0)
			if self_idx >= 0:
				target_opt.select(self_idx)
			panel._refresh()
			_check(bool(panel._diplomacy_propose_btn.disabled), "self diplomacy target disables propose")
			_check(panel._diplomacy_terms_label.visible and str(panel._diplomacy_terms_label.text).contains("不能向自己提议"),
				"self target explains reason in panel")
			await _shot("m6b_diplomacy_reason")
			var legal_idx: int = target_opt.get_item_index(1)
			if legal_idx >= 0:
				target_opt.select(legal_idx)
			panel._refresh()
		# Low-inventory flood lightweight hint: button/tooltip + banner after cast.
		var inv_saved: int = int(fs.inventory[0])
		fs.inventory[0] = 1
		panel._refresh()
		_check(str(flood_btn.text).contains("1"), "low-inventory flood button shows 1")
		_check(str(flood_btn.tooltip_text).contains("库存较低") and str(flood_btn.tooltip_text).contains("冷却"),
			"low-inventory flood tooltip warns full cooldown")
		flood_btn.emit_signal("pressed")
		await process_frame
		var banner: String = _banner_text()
		_check(bool(fs.flood_active[0]), "low-inventory flood still casts (no minimum gate)")
		_check(banner.contains("库存较低") and banner.contains("冷却"), "low-inventory cast banner warns full cooldown")
		await _shot("m6b_low_inventory_flood_hint")
		fs.cancel_flood(0)
		fs.inventory[0] = inv_saved
		panel._refresh()

	print("[M16BFeedback] failures=%d" % _failures)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _cleanup()
	quit(0 if _failures == 0 else 1)


func _cleanup() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	paused = false
	await create_timer(0.05).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	await process_frame
