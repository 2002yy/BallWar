extends SceneTree

# V07-1 UI refactor checks: mode separation, player command panel actions and
# disabled reasons, enemy detail permissions, compact layout, elimination ->
# spectate, lab preservation, custom faction names, war event feed and debug
# visibility defaults. Headless functional checks only; real-window layout is
# covered by tools/capture/v071_ui_capture.gd.

const MainScript = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SEED: int = 31505
const SLOT: int = 5

var _t: TestAssert
var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_t = TestAssert.new()
	print("[PlayerUIRefactorTest] V07-1 mode separation, command panel, compact layout")
	await _test_command_flow()
	await _test_compact_and_spectate()
	await _test_elimination_and_lab()
	await _test_four_nations_names()
	await _test_player_view()
	await _dispose_main()
	_t.report("PlayerUIRefactorTest")
	quit(0 if _t.failures.is_empty() else 1)


func _dispose_main() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	if _main.audio_manager != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
		_main.audio_manager.set_enabled(false)
	await create_timer(0.05).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null


func _config(map_id: String, mode: String, human: int = 0) -> Dictionary:
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for f in range(fc):
		var kind: int = int(FactionAIState.Controller.AI)
		if mode == "command" and f == human:
			kind = int(FactionAIState.Controller.HUMAN)
		elif mode == "lab" and f == human:
			kind = int(FactionAIState.Controller.HUMAN)
		controllers.append(kind)
		personalities.append(f % 4)
	var observed: int = human if (mode == "command" or mode == "lab") and human >= 0 else 0
	return FormalMatchConfigScript.make(
		mode, human if mode != "spectate" else -1, controllers, personalities, SEED,
		MapRules.default_grid_size(map_id), "elimination", 15, observed,
		int(FactionAIState.PROFILE_VERSION), SLOT, true, map_id, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_CLASSIC, FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, 1
	)


func _boot(map_id: String, mode: String, human: int = 0) -> bool:
	await _dispose_main()
	_main = MainScript.new()
	_main.name = "V071TestMain"
	_main.selected_grid_size = MapRules.default_grid_size(map_id)
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	if _main.audio_manager != null:
		_main.audio_manager.set_enabled(false)
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var ok: bool = _main.start_formal_match(_config(map_id, mode, human))
	await process_frame
	paused = false
	# Headless viewport defaults to a non-16:9 logical size; pin the standard
	# 1280x720 logical view for deterministic side/compact layout checks.
	_main._apply_view_size(Vector2(1280, 720))
	await process_frame
	return ok


func _panel():
	return _main.game_layer.get_node_or_null("PlayerCommandPanel")


func _legacy():
	return _main.game_layer.get_node_or_null("FormalMatchPanel")


func _rect_inside(rect: Rect2, view: Vector2, eps: float = 1.5) -> bool:
	return rect.position.x >= -eps and rect.position.y >= -eps and rect.end.x <= view.x + eps and rect.end.y <= view.y + eps


func _button(panel, key: String) -> Button:
	return panel._action_buttons.get(key, null) as Button


func _reason(panel, key: String) -> String:
	var lbl: Label = panel._action_reasons.get(key, null) as Label
	return str(lbl.text) if lbl != null and is_instance_valid(lbl) else ""


func _kill_faction(fid: int) -> void:
	for entity_id in _main.runtime.turret_roster.live_ids(fid).duplicate():
		var turret = _main.runtime.turret_roster.entity(entity_id)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)


func _click_card(faction: int) -> void:
	var card: Control = _main._ui_runtime_ref("top_bar_segments", {})[faction]
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = card.get_global_rect().get_center()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, true)


func _test_command_flow() -> void:
	var ok: bool = await _boot(MapRules.CLASSIC_PLAINS, "command", 0)
	_t.that(ok, "V07-1 command match starts")
	if not ok:
		return
	var panel = _panel()
	_t.that(panel != null and is_instance_valid(panel), "command creates PlayerCommandPanel")
	if panel == null:
		return
	var legacy = _legacy()
	_t.that(legacy != null and is_instance_valid(legacy), "legacy lab panel compatibility node exists")
	if legacy != null:
		_t.that(not legacy.is_processing(), "hidden lab panel has no periodic refresh")
		var legacy_box = legacy.get("_panel_container")
		_t.that(legacy_box != null and is_instance_valid(legacy_box), "legacy panel container exists")
		if legacy_box != null:
			_t.that(is_equal_approx(float(legacy_box.modulate.a), 0.0), "legacy all-faction panel is visually hidden in command mode")
	var runtime = _main.runtime
	_t.eq(int(runtime.human_faction), 0, "command human faction 0")
	_t.that(not bool(_main._hud_ref("fps_label").visible), "developer FPS hidden by default")
	_t.that(not bool(_main._hud_ref("event_log_label").visible), "full event log hidden by default in formal player UI")
	var buttons: Dictionary = _main._ui_runtime_ref("add_ball_buttons", {})
	var any_visible_button: bool = false
	for b in buttons.values():
		if b != null and is_instance_valid(b) and bool(b.visible):
			any_visible_button = true
	_t.that(not any_visible_button, "duplicate chamber add-ball buttons hidden in command mode")
	# Side panel does not cover the battlefield/chambers and board stays near target.
	if _main._field_desk_active():
		_main._apply_view_size(Vector2(1600, 800))
		await process_frame
	var view: Vector2 = _main._view_size
	_t.that(not panel.is_compact_layout(), "wide logical viewport uses side command layout")
	var cp: PanelContainer = panel._command_panel
	_t.that(cp.visible, "side command panel visible")
	var cp_rect := Rect2(cp.position, cp.size)
	var bf: Rect2 = _main._board_screen_rect()
	_t.that(_rect_inside(cp_rect, view), "command panel inside view")
	_t.that(not cp_rect.intersects(bf), "command panel does not overlap battlefield")
	for fid in runtime.chambers.keys():
		var ch_rect := Rect2(runtime.chambers[fid].position, runtime.chambers[fid].chamber_size * runtime.chambers[fid].scale)
		_t.that(not cp_rect.intersects(ch_rect), "command panel does not overlap chamber %d" % int(fid))
	_t.that(bf.size.x / view.y >= 0.78, "battlefield keeps V07-0 dominance ratio (%.3f)" % (bf.size.x / view.y))
	_t.that(panel._identity_label.text.contains("蓝方") and panel._identity_label.text.contains("我的阵营"), "identity label names own faction")
	_t.that(panel._direction_buttons[0].button_pressed, "production is the highlighted default direction")
	_t.that(panel._direction_buttons[0].tooltip_text.contains("当前"), "current direction explains current state")

	# Resource fixture via existing map/resource API (UI reads authoritative state).
	_t.that(runtime.development.apply_initial_resources(0, {"reserve": 300, "materials": 120}), "command resource fixture applies")
	runtime.fire_system.inventory[0] = 200
	panel._refresh()
	_t.eq(str(panel._resource_labels["fire"].text), "200", "fire inventory shown in command header")
	_t.eq(str(panel._resource_labels["reserve"].text), "300", "reserve shown in command header")
	_t.eq(str(panel._resource_labels["materials"].text), "120", "materials shown in command header")
	_t.eq(str(panel._resource_labels["balls"].text), "1/%d" % GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER, "control ball count shown")
	_t.that(_button(panel, "buy_ball").disabled, "buy ball disabled in production mode")
	_t.that(_reason(panel, "buy_ball").contains("需要切换到储备方向"), "buy ball explains direction requirement")
	_t.that(_button(panel, "build_aux").disabled, "build aux disabled in production mode")
	_t.that(_reason(panel, "build_aux").contains("需要切换到建设方向"), "build aux explains direction requirement")

	# Direction switching via the always-visible three buttons.
	panel._direction_buttons[1].emit_signal("pressed")
	_t.eq(runtime.development.mode(0), int(DevelopmentState.Mode.RESERVE), "reserve direction button switches authoritative mode")
	runtime.chambers[0].set_development_mode_flags(runtime.development.mode(0) == 1, runtime.development.mode(0) == 2)
	_main._apply_development_derived(0)
	panel._refresh()
	_t.that(not _button(panel, "buy_ball").disabled, "buy ball enabled in reserve mode with enough reserve")
	_t.that(_button(panel, "buy_ball").text.contains("购买控制球") and _button(panel, "buy_ball").text.contains("80"), "buy ball shows name and real cost")
	var balls_before: int = runtime.chambers[0].balls.size()
	var reserve_before: int = runtime.development.reserve_balance(0)
	_button(panel, "buy_ball").emit_signal("pressed")
	_t.eq(runtime.chambers[0].balls.size(), balls_before + 1, "command buy ball completes via Main")
	_t.eq(runtime.development.reserve_balance(0), reserve_before - 80, "command buy ball debits real reserve cost")
	panel._refresh()
	_t.that(not _button(panel, "blast").disabled, "lucky blast enabled in reserve mode with enough reserve")
	var blast_reserve_before: int = runtime.development.reserve_balance(0)
	_button(panel, "blast").emit_signal("pressed")
	_t.eq(runtime.development.reserve_balance(0), blast_reserve_before - 70, "command lucky blast debits real reserve cost")
	panel._refresh()
	# Low reserve disabled reason.
	runtime.development.apply_initial_resources(0, {"reserve": 10, "materials": 120})
	panel._refresh()
	_t.that(_button(panel, "buy_ball").disabled, "buy ball disabled when reserve insufficient")
	_t.that(_reason(panel, "buy_ball").contains("储备不足") and _reason(panel, "buy_ball").contains("70"), "buy ball shows exact missing reserve")
	# Construction direction + build placement + upgrades.
	panel._direction_buttons[2].emit_signal("pressed")
	_t.eq(runtime.development.mode(0), int(DevelopmentState.Mode.CONSTRUCTION), "construction direction button switches mode")
	_main._apply_development_derived(0)
	panel._refresh()
	_t.that(not _button(panel, "build_aux").disabled, "build aux enabled in construction mode with materials")
	_t.that(_button(panel, "build_aux").text.contains("建设副炮台") and _button(panel, "build_aux").text.contains("50"), "build aux shows name and real cost")
	_button(panel, "build_aux").emit_signal("pressed")
	_t.eq(int(_main._construction_faction), 0, "build aux enters placement targeting through Main")
	panel._refresh()
	_t.that(_button(panel, "build_aux").text.contains("取消建设选位"), "build button toggles to cancel placement")
	var cell: Vector2i = _main._find_default_construction_cell(0)
	_t.that(cell.x >= 0 and _main._try_build_auxiliary(0, cell, int(FactionAIState.Controller.HUMAN)), "placement confirm builds auxiliary through Main")
	_main._cancel_construction_placement()
	panel._refresh()
	var aux_id: int = int(runtime.development.auxiliary_id(0))
	_t.that(aux_id > 0, "auxiliary entity registered after placement")
	_t.that(_button(panel, "build_aux").disabled and _reason(panel, "build_aux").contains("已建成"), "second auxiliary build blocked with reason")
	# Upgrade primary.
	var primary = runtime.turrets.get(0)
	var mats_before: int = runtime.development.material_balance(0)
	_t.that(not _button(panel, "upgrade_primary").disabled, "upgrade primary enabled with materials")
	_button(panel, "upgrade_primary").emit_signal("pressed")
	_t.eq(int(primary.upgrade_level), 1, "command upgrade primary applies level")
	_t.eq(runtime.development.material_balance(0), mats_before - 30, "upgrade primary debits real material cost")
	panel._refresh()
	_t.that(not _button(panel, "upgrade_aux").disabled, "upgrade aux enabled after auxiliary built with materials")
	_button(panel, "upgrade_aux").emit_signal("pressed")
	var aux = runtime.combat_turrets.get(aux_id)
	_t.eq(int(aux.upgrade_level), 1, "command upgrade auxiliary applies level")
	panel._refresh()
	runtime.development.apply_initial_resources(0, {"reserve": 100, "materials": 0})
	panel._refresh()
	_t.that(_button(panel, "upgrade_primary").disabled and _reason(panel, "upgrade_primary").contains("建材不足"), "upgrade primary shows missing material reason")

	# Military: policy, flood, gravity.
	panel._on_tab_pressed("military")
	_t.eq(panel.current_tab(), "military", "military tab opens")
	_t.that(not _button(panel, "policy").disabled, "fire policy action available")
	var policy_before: bool = _main.is_faction_stockpiling(0)
	_button(panel, "policy").emit_signal("pressed")
	_t.eq(_main.is_faction_stockpiling(0), not policy_before, "fire policy action toggles stockpile strategy")
	panel._refresh()
	_button(panel, "policy").emit_signal("pressed")
	_t.eq(_main.is_faction_stockpiling(0), policy_before, "fire policy action toggles back")
	runtime.fire_system.inventory[0] = 10
	panel._refresh()
	_t.that(_button(panel, "flood").text.contains("3"), "flood shows predicted low-inventory amount")
	_t.that(_reason(panel, "flood").contains("库存较低"), "flood explains low inventory full cooldown")
	runtime.fire_system.inventory[0] = 200
	panel._refresh()
	_button(panel, "flood").emit_signal("pressed")
	_t.that(bool(runtime.fire_system.flood_active[0]), "flood action starts authoritative flood cast")
	runtime.fire_system.cancel_flood(0)
	panel._refresh()
	# Reset cooldown state for gravity check.
	_t.that(not _button(panel, "gravity").disabled, "local gravity enabled with reserve and cooldown clear")
	_button(panel, "gravity").emit_signal("pressed")
	_t.eq(int(_main._local_gravity_target_faction), 0, "gravity action enters placement targeting through Main")
	panel._refresh()
	_t.that(_button(panel, "gravity").text.contains("取消引力选位"), "gravity button reflects targeting state")
	var field_size: float = float(runtime.battlefield.grid_size * runtime.battlefield.cell_size)
	_t.that(_main._confirm_local_gravity_targeting(Vector2(field_size * 0.5, field_size * 0.5)), "gravity placement confirm succeeds")
	panel._refresh()
	_t.that(runtime.local_gravity.has_active_field(0), "local gravity field active after placement")
	_t.that(_button(panel, "gravity").disabled and _reason(panel, "gravity").contains("生效中"), "gravity active state explained")

	# Diplomacy: proactive incoming banner, reject/accept, betrayal, proposal.
	panel._on_tab_pressed("diplomacy")
	_t.eq(panel.current_tab(), "diplomacy", "diplomacy tab opens")
	var incoming1: Dictionary = _main.propose_alliance(1, 0, int(FactionAIState.Controller.AI))
	_t.that(bool(incoming1.get("ok", false)), "AI can create incoming proposal fixture")
	panel._refresh()
	_t.that(panel._incoming_btn.visible and panel._incoming_btn.text.contains("提案"), "incoming proposal has proactive entry")
	_t.that(not panel._diplomacy_reject_btn.disabled and not panel._diplomacy_accept_btn.disabled, "incoming proposal enables accept/reject")
	panel._diplomacy_reject_btn.emit_signal("pressed")
	panel._refresh()
	_t.that(not runtime.diplomacy.are_allies(0, 1), "reject button rejects incoming proposal")
	var incoming2: Dictionary = _main.propose_alliance(1, 0, int(FactionAIState.Controller.AI))
	_t.that(bool(incoming2.get("ok", false)), "second incoming proposal fixture")
	panel._refresh()
	panel._diplomacy_accept_btn.emit_signal("pressed")
	panel._refresh()
	_t.that(runtime.diplomacy.are_allies(0, 1), "accept button forms alliance")
	_t.that(panel._diplomacy_summary_label.text.contains("盟友"), "diplomacy summary shows ally")
	_t.that(panel._diplomacy_betray_btn.disabled, "betray disabled during protection")
	_t.that(panel._diplomacy_betray_btn.tooltip_text.contains("保护期"), "betray tooltip explains protection window")
	# Advance protection to allow human initiated betrayal (UI wiring check).
	runtime.diplomacy.protection_end_tick[0] = 0
	panel._refresh()
	_t.that(not panel._diplomacy_betray_btn.disabled, "betray enabled after protection ends")
	panel._diplomacy_betray_btn.emit_signal("pressed")
	panel._refresh()
	_t.that(not runtime.diplomacy.are_allies(0, 1), "betray button breaks alliance")
	# Human propose to another adjacent faction 2.
	var idx2: int = panel._diplomacy_target.get_item_index(2)
	if idx2 >= 0:
		panel._diplomacy_target.select(idx2)
	panel._refresh()
	_t.that(panel._diplomacy_propose_btn.text.contains("提议结盟"), "propose button shows alliance action")
	var propose_expected: Dictionary = _main.get_diplomacy_proposal_terms(0, 2)
	if bool(propose_expected.get("ok", false)):
		_t.that(not panel._diplomacy_propose_btn.disabled, "propose enabled for valid adjacent target")
		var reviews_before: int = int(_main.runtime.war_review.records.size()) if _main.runtime.war_review != null else 0
		panel._diplomacy_propose_btn.emit_signal("pressed")
		panel._refresh()
		var summary_after: Dictionary = _main.get_diplomacy_summary(0)
		var resolved: bool = int(summary_after.get("pending_out", -1)) == 2 \
			or int(summary_after.get("ally", -1)) == 2 \
			or (int(_main.runtime.diplomacy.proposal_block_until[0][2]) > int(_main.match_tick))
		var recorded: bool = _main.runtime.war_review != null and int(_main.runtime.war_review.records.size()) >= reviews_before
		_t.that(resolved or recorded, "propose button submits outgoing proposal through Main")
	else:
		_t.that(panel._diplomacy_propose_btn.disabled, "propose disabled when terms unavailable")
		_t.that(panel._diplomacy_terms_label.text.contains("无法向") or panel._diplomacy_terms_label.text.contains("无"), "propose disabled reason shown in terms label")

	# Enemy detail via top card click: read-only + observe does not change control.
	var controllers_before: Array = runtime.ai_state.controller_kind.duplicate()
	_click_card(1)
	_t.that(panel._faction_popup.visible, "card click opens faction detail popup")
	_t.that(panel._popup_title.text.contains("红方"), "faction popup shows clicked faction name")
	_t.that(panel._popup_body.text.contains("仅查看信息"), "enemy popup marks read-only details")
	_t.that(panel._popup_observe_btn.visible, "enemy popup offers observe-only action")
	panel._popup_observe_btn.emit_signal("pressed")
	_t.eq(int(runtime.observed_faction), 1, "observe button switches observed faction")
	_t.eq(runtime.ai_state.controller_kind, controllers_before, "observe action never changes control permissions")
	_t.that(not _main._buy_add_ball(1, int(FactionAIState.Controller.HUMAN)), "enemy actions remain permission-denied")
	panel.close_faction_popup()

	# War event feed + debug toggle.
	_main._war_review_record("build", 1, "aux=5 cell=1,1", 5, {})
	_t.that(_main._bottom_event_text_for_ui().contains("建成副炮台"), "war event feed includes important build event")
	panel._refresh()
	_t.that(panel._quick_event_label.text.contains("战争事件"), "compact event line uses war event feed text")
	panel._event_button.emit_signal("pressed")
	_t.that(bool(_main._hud_ref("event_log_label").visible), "event entry toggles full event log overlay")
	panel._event_button.emit_signal("pressed")
	_t.that(not bool(_main._hud_ref("event_log_label").visible), "event entry hides full event log again")
	panel._debug_button.emit_signal("pressed")
	_t.that(bool(_main._hud_ref("fps_label").visible), "debug entry shows FPS on demand")
	panel._debug_button.emit_signal("pressed")
	_t.that(not bool(_main._hud_ref("fps_label").visible), "debug entry hides FPS again")
	var original_angle: float = _main.player_view.angle
	primary.take_damage(99999)
	_t.that(_main.player_view.gun == aux and _main.player_view.visible, "marker follows surviving gun")
	_main._sync_player_view()
	_t.eq(_main.player_view.angle, original_angle, "auxiliary does not change the camera anchor")


func _test_compact_and_spectate() -> void:
	var ok: bool = await _boot(MapRules.CLASSIC_PLAINS, "command", 0)
	_t.that(ok, "compact fixture command match starts")
	var panel = _panel()
	if panel == null:
		return
	# Explicit 16:10 / narrow logical viewport (1152x720) triggers compact quick bar.
	_main._apply_view_size(Vector2(1152, 720))
	await process_frame
	panel._refresh()
	_t.that(panel.is_compact_layout(), "16:10 logical view uses compact command layout")
	var qb: PanelContainer = panel._quick_bar
	_t.that(qb.visible, "compact quick bar visible")
	_t.that(not panel._command_panel.visible, "full command panel hidden by default in compact mode")
	var qrect := Rect2(qb.position, qb.size)
	_t.that(_rect_inside(qrect, Vector2(1152, 720), 2.0), "quick bar fully inside viewport")
	_t.that(qrect.size.y <= 40.5, "quick bar fits bottom feedback band without shrinking board (%.1f)" % qrect.size.y)
	var bf: Rect2 = _main._board_screen_rect()
	_t.that(not qrect.intersects(bf), "quick bar does not overlap battlefield")
	_t.that(bf.size.y / 720.0 >= 0.78, "compact layout does not shrink battlefield (%.3f)" % (bf.size.y / 720.0))
	_t.that(panel._quick_resources.text.contains("火力") and panel._quick_resources.text.contains("储备") and panel._quick_resources.text.contains("建材"), "quick bar shows three resources")
	panel._quick_expand_btn.emit_signal("pressed")
	await process_frame
	_t.that(panel.is_expanded(), "detail button expands compact detail sheet")
	_t.that(panel._command_panel.visible, "expanded command panel visible in compact mode")
	_t.that(_rect_inside(Rect2(panel._command_panel.position, panel._command_panel.size), Vector2(1152, 720), 2.0), "expanded detail sheet inside viewport")
	panel._quick_expand_btn.emit_signal("pressed")
	await process_frame
	_t.that(not panel._command_panel.visible, "collapsing detail sheet restores clean battlefield")
	_main._apply_view_size(Vector2(1600, 800) if _main._field_desk_active() else Vector2(1280, 720))
	await process_frame
	_t.that(not panel.is_compact_layout(), "wide logical view returns to side command layout")
	_t.that(panel._command_panel.visible, "side panel restored after resize back to wide")

	# Spectate mode: clean read-only default.
	ok = await _boot(MapRules.CLASSIC_PLAINS, "spectate", -1)
	_t.that(ok, "spectate match starts")
	panel = _panel()
	_t.that(panel != null and is_instance_valid(panel), "spectate owns PlayerCommandPanel")
	if panel == null:
		return
	var legacy = _legacy()
	if legacy != null:
		_t.that(not legacy.is_processing(), "hidden lab panel has no periodic refresh")
		var legacy_box = legacy.get("_panel_container")
		_t.that(legacy_box != null and is_equal_approx(float(legacy_box.modulate.a), 0.0), "legacy panel hidden in spectate mode")
	_t.that(not panel._command_panel.visible, "spectate default has no command panel")
	_t.that(not panel._quick_bar.visible, "spectate default has no quick command bar")
	_t.that(not bool(_main._hud_ref("fps_label").visible), "spectate hides FPS by default")
	_t.that(not bool(_main._hud_ref("event_log_label").visible), "spectate hides full event log by default")
	var controllers_before: Array = _main.runtime.ai_state.controller_kind.duplicate()
	_click_card(2)
	_t.that(panel._faction_popup.visible, "spectate card click opens read-only detail")
	_t.that(panel._popup_body.text.contains("仅查看信息"), "spectate popup explicitly read-only")
	panel._popup_observe_btn.emit_signal("pressed")
	_t.eq(int(_main.runtime.observed_faction), 2, "spectate observe button sets observed faction")
	_t.eq(_main.runtime.ai_state.controller_kind, controllers_before, "spectate observe never changes controllers")
	panel.close_faction_popup()
	_main._war_review_record("diplomacy", 2, "betray partner=3", 3, {"partner": 3})
	_main.runtime.event_controller._update_event_label()
	var event_text: String = str(_main._hud_ref("event_label").text)
	_t.that(event_text.contains("背叛") or event_text.contains("战争事件"), "spectate bottom line shows concise war events")
	_t.that(not event_text.contains("下次事件"), "formal player UI replaces roulette countdown clutter with war events")


func _test_elimination_and_lab() -> void:
	var ok: bool = await _boot(MapRules.CLASSIC_PLAINS, "command", 0)
	_t.that(ok, "elimination fixture command match starts")
	var panel = _panel()
	if panel == null:
		return
	var controllers_before: Array = _main.runtime.ai_state.controller_kind.duplicate()
	_kill_faction(0)
	await create_timer(0.3).timeout
	await process_frame
	_t.that(not _main.player_view.visible, "no marker after elimination")
	_t.that(panel._elimination_handled, "eliminated human switches UI to spectate state")
	_t.that(panel._eliminated_notice.visible, "eliminated notice visible")
	_t.that(not panel._command_panel.visible and not panel._quick_bar.visible, "command controls removed after elimination")
	_t.that(int(_main.runtime.observed_faction) != 0, "elimination auto-observes a live faction")
	_t.eq(_main.runtime.ai_state.controller_kind, controllers_before, "elimination switch does not mutate controller permissions")
	var legacy_after = _legacy()
	if legacy_after != null:
		var legacy_box_after = legacy_after.get("_panel_container")
		_t.that(legacy_box_after != null and is_equal_approx(float(legacy_box_after.modulate.a), 0.0), "no legacy show-through after elimination")

	# Lab retains full old panel capabilities.
	ok = await _boot(MapRules.CLASSIC_PLAINS, "lab", 0)
	_t.that(ok, "formal lab match starts")
	_t.that(_panel() == null, "lab does not replace its full panel with PlayerCommandPanel")
	var lab_panel = _legacy()
	_t.that(lab_panel != null and is_instance_valid(lab_panel), "lab retains FormalMatchPanel")
	if lab_panel != null:
		_t.that(lab_panel.is_processing(), "visible laboratory keeps live refresh")
		var lab_box = lab_panel.get("_panel_container")
		_t.that(lab_box != null and is_instance_valid(lab_box), "lab panel container exists")
		if lab_box != null:
			_t.that(is_equal_approx(float(lab_box.modulate.a), 1.0), "lab full panel remains visible")
		_t.eq((lab_panel.get("_mode_buttons") as Array).size(), 4, "lab keeps four mode rows")
		_t.eq((lab_panel.get("_ball_buttons") as Array).size(), 4, "lab keeps four purchase buttons")
		_t.eq((lab_panel.get("_flood_buttons") as Array).size(), 4, "lab keeps four flood buttons")
		var toggle = lab_panel.get("_panel_toggle_button")
		_t.that(toggle != null and is_instance_valid(toggle), "lab keeps panel collapse toggle")
		if toggle != null:
			toggle.emit_signal("pressed")
			_t.that(bool(lab_panel.is_panel_collapsed()), "lab panel toggle still collapses")
			toggle.emit_signal("pressed")
			_t.that(not bool(lab_panel.is_panel_collapsed()), "lab panel toggle still expands")


func _test_four_nations_names() -> void:
	var ok: bool = await _boot(MapRules.FOUR_NATIONS, "command", 0)
	_t.that(ok, "four_nations command match starts")
	var panel = _panel()
	if panel == null:
		return
	var expected_name: String = MapRules.faction_display_name(MapRules.FOUR_NATIONS, 0)
	panel._refresh()
	_t.that(panel._identity_label.text.contains(expected_name), "four_nations identity uses country name (%s)" % expected_name)
	_t.that(panel._diplomacy_target != null and panel._diplomacy_target.item_count == 4, "four_nations diplomacy target lists four countries")
	if panel._diplomacy_target != null:
		_t.that(panel._diplomacy_target.get_item_text(0).contains(expected_name), "four_nations diplomacy names use country labels")
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_name_labels", {})
	_t.that(segments.has(0) and str(segments[0].text).contains(expected_name), "four_nations top card uses country name")
	_main._on_hud_faction_card_clicked(1)
	_t.that(panel._faction_popup.visible and panel._popup_title.text.contains(MapRules.faction_display_name(MapRules.FOUR_NATIONS, 1)), "four_nations detail popup uses target country name")
	panel.close_faction_popup()


func _test_player_view() -> void:
	for map_id in MapRules.formal_map_ids():
		for f in MapRules.faction_count(map_id):
			var started: bool = _main.start_formal_match(_config(map_id, "command", f))
			_t.that(started, "start %s seat %d" % [map_id, f])
			if not started:
				continue
			await process_frame
			_check_seat(map_id, f)
			var rt = _main.runtime
			var field: Battlefield = rt.battlefield
			var pos: Vector2 = rt.turrets[f].global_position
			var cell := Vector2i(12, 14)
			var local := (Vector2(cell) + Vector2.ONE * 0.5) * field.cell_size
			var screen := field.get_global_transform_with_canvas() * local
			_t.eq(_main._construction_cell_at(screen), cell, "rotated construction cell")
			_t.that(local.distance_to(_main._local_gravity_center_at(screen)) < 0.01, "rotated targeting")
			var before: Transform2D = _main.board_root.transform
			_main.set_observed_faction((f + 1) % rt.faction_count)
			_t.eq(_main.board_root.transform, before, "observing a rival keeps camera")
			_main._apply_view_size(Vector2(1152, 720))
			_t.eq(rt.turrets[f].global_position, pos, "view changes leave simulation coordinates intact")
			_check_seat(map_id, f)
			if map_id == MapRules.OCTAGON_8 and f == 5:
				await _check_view_restore(f)
	await _boot(MapRules.HEXAGON_6, "spectate")
	_t.that(not _main.player_view.visible and _main.player_view.angle == 0.0, "no spectator marker or rotation")
	_t.eq(_main.runtime.battlefield.local_player, -1, "spectator has no personal border")
	await _boot(MapRules.RING_MAZE, "lab", 1)
	_check_seat(MapRules.RING_MAZE, 1)
	var ai := int(FactionAIState.Controller.AI)
	var human := int(FactionAIState.Controller.HUMAN)
	_main.set_faction_controller(2, human)
	_t.eq(_main.player_view.faction, -1, "multiple humans share neutral lab view")
	_main.set_faction_controller(1, ai)
	_check_seat(MapRules.RING_MAZE, 2)
	_main.set_faction_controller(2, ai)
	_t.eq(_main.player_view.faction, -1, "all AI has no marker")


func _check_seat(map_id: String, f: int) -> void:
	var rt = _main.runtime
	var gun = rt.turrets[f]
	var field: Battlefield = rt.battlefield
	var anchor: Vector2 = gun.get_global_transform_with_canvas().origin
	var offset := anchor - (_main._board_screen_rect() as Rect2).get_center()
	var name := "%s seat %d" % [map_id, f]
	_t.that(_main.player_view.gun == gun and field.local_player == f and _main.audio_manager.local_player == f, name + " identity")
	if map_id == MapRules.CENTRAL_CITADEL and f == 0:
		_t.that(offset.length() < 0.1, name + " center")
	elif rt.faction_count == 4:
		_t.that(offset.x < 0 and offset.y > 0, name + " lower left")
	else:
		_t.that(absf(offset.x) < 0.1 and offset.y > 0, name + " bottom")
	var ch: Transform2D = rt.chambers[f].get_global_transform_with_canvas()
	_t.that(is_zero_approx(ch.get_rotation()), name + " upright chamber")
	var seen := {}
	for other in rt.chambers:
		var p: Vector2 = rt.chambers[other].get_global_transform_with_canvas().origin
		seen[p] = true
		_t.that(p.x >= ch.origin.x - 0.1 and p.y <= ch.origin.y + 0.1, name + " chamber anchored")
	_t.eq(seen.size(), int(rt.faction_count), name + " distinct chambers")
	if map_id in [MapRules.CLASSIC_PLAINS, MapRules.HEXAGON_6, MapRules.OCTAGON_8]:
		for other in rt.turrets.values():
			_t.that(gun.upgrade_level == other.upgrade_level and gun.max_health == other.max_health,
				name + " identical initial level and health")


func _check_view_restore(f: int) -> void:
	var audio = _main.audio_manager
	audio.set_enabled(true)
	var count: int = audio.play_counts().command
	_t.that(not _main.set_development_mode(f, 99, 1), "invalid command rejected")
	_t.eq(audio.play_counts().command, count, "invalid command stays silent")
	_t.that(_main.set_development_mode(f, 1, 1), "human reserve command accepted")
	_t.eq(audio.play_counts().command, count + 1, "one real command sound")
	_t.eq(_main.player_view._label, "储备", "order echoes at main gun")
	audio.set_enabled(false)
	var saved: Dictionary = _main._save_game_progress()
	_t.that(saved.get("ok", false), "rotated match saved")
	if not saved.get("ok", false):
		return
	var old_field = _main.runtime.battlefield
	_main._continue_saved_game()
	for i in 1200:
		await process_frame
		if not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
	_t.that(_main.runtime.battlefield != old_field and not _main.is_simulation_frozen(), "rotated match restored")
	_check_seat(MapRules.OCTAGON_8, f)
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
