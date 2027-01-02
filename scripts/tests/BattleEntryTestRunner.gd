extends SceneTree

const MainScene = preload("res://scripts/Main.gd")
const Checks = preload("res://scripts/tests/TestAssert.gd")

# Keep the test independent of the developer's save slots.
class MenuHost extends MainScene:
	var loads := 0
	var free_slot := -1
	var attempted := {}

	func _has_save_file(_slot: int = -1) -> bool:
		return _slot < 0 or _slot != free_slot

	func _start_formal_from_setup(config: Dictionary) -> bool:
		attempted = config.duplicate(true)
		return false # Never write the developer's profile.

	func _get_save_slot_summaries() -> Array:
		return [{"slot": selected_save_slot, "has_data": true, "state": "corrupt", "is_playable": false}]

	func _continue_saved_game() -> void:
		loads += 1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t := Checks.new()
	var main := MenuHost.new()
	root.add_child(main)
	main.audio_manager.set_enabled(false)
	await process_frame
	var menu = main.menu_layer
	var body := preload("res://assets/ui/fonts/Body.tres")
	t.eq(ThemeDB.fallback_font, body, "draw strings and controls share the UI font")
	t.eq(body.get_font_name(), "Inter", "bundled Latin numerals")
	t.that(body.fallbacks[0].has_char("城".unicode_at(0)), "bundled CJK fallback covers 王城")
	await _check_navigation(t, menu)
	if menu.surface_picker != null:
		t.eq(menu.surface_picker.item_count, PlayerSettingsStore.SURFACES.size(), "all surface preferences available")
		t.eq(menu.surface_picker.selected, main.court_surface(), "selector follows saved preference")
		t.that(menu.footer_bar.get_global_rect().encloses(menu.surface_picker.get_global_rect()), "material selector fits footer")
	var entry = menu.battle_entry
	if menu.surface_picker != null:
		var action: Button = entry.quick
		var normal := action.get_theme_stylebox("normal") as StyleBoxTexture
		var down := action.get_theme_stylebox("pressed") as StyleBoxTexture
		t.that(normal != null and down != null and down.region_rect != normal.region_rect, "primary has a pressed face")
		t.eq(normal.get_minimum_size(), down.get_minimum_size(), "press does not resize the button")
		t.that(action.get_node("CommandFeedback") is not Control, "effects own no hit area")
		var symbols := []
		for utility in entry.utilities.get_children():
			t.that(utility.icon is AtlasTexture and not symbols.has(utility.icon.region), "distinct menu glyph")
			symbols.append(utility.icon.region)
	t.eq(entry.preview.map_id, MapRules.ROYAL_COURT, "court is featured")
	t.eq(entry.tabs.size(), 5, "five featured games")
	t.that(entry.preview.seat > 0, "default court seat has a hidden role")
	t.eq(entry.saved_route({"map_id": MapRules.HEXAGON_6}), "", "never relabel old skirmish saves as capitals")
	t.eq(entry.saved_route({"map_id": MapRules.HEXAGON_6, "scenario": "capitals"}), "双都暗战", "identify capital saves")
	t.that(not entry.resume.visible, "damaged slots have no shortcut")
	var table = entry.preview
	var initial_seed: int = entry.match_seed
	var initial_land: Array = table.p_owners.duplicate(true)
	entry.refresh_palette("经典", GameConfig.QUALITY_LOW)
	t.that(not table.is_processing() and table.material == null, "low quality keeps a still board")
	t.eq(entry.silk.get_shader_parameter("wind"), 0.0, "low quality keeps the standard still")
	entry.refresh_palette("经典", GameConfig.QUALITY_MEDIUM)
	if not table.ArtStyle.low_effect():
		var before: float = table.clock
		t.that(table.is_processing(), "visible table animates")
		table._process(0.12)
		t.neq(table.clock, before, "artillery timeline advances")
	t.eq(entry.match_seed, initial_seed, "preview leaves launch seed alone")
	t.eq(table.p_owners, initial_land, "preview never captures a tile")
	t.eq(entry.standard.mouse_filter, Control.MOUSE_FILTER_IGNORE, "flag does not intercept input")
	menu.nav_continue_button.pressed.emit()
	t.that(not table.is_processing(), "no background salvos on another menu page")
	t.that(menu.continue_button.disabled, "opening slots cannot re-enable a damaged save")
	menu.continue_back_button.pressed.emit()
	menu.refresh_slots([{"slot": main.selected_save_slot, "has_data": true, "state": "valid",
		"title": "demo", "is_playable": true}])
	t.that(entry.resume.visible and not menu.continue_button.disabled, "playable slot unlocks both paths")
	entry.resume.pressed.emit()
	t.eq(main.loads, 1, "one explicit load request")
	entry.tabs[1].pressed.emit()
	for view in [Vector2(550, 410), Vector2(720, 590), Vector2(960, 660)]:
		entry.size = view
		for item in [entry.quick, entry.command, entry.watch, entry.resume, entry.preview, entry.side, entry.number]:
			t.that(Rect2(Vector2.ZERO, view).encloses(item.get_rect()), "control contained at %s" % view)
		if entry.standard.visible:
			t.that(not entry.standard.get_rect().intersects(entry.side.get_rect()), "standard clear of faction name")
			t.that(not entry.standard.get_rect().intersects(entry.number.get_rect()), "standard clear of seat")
		t.that(not entry.side.get_rect().intersects(entry.command.get_rect()), "identity stays clear")
		t.that(not entry.resume.get_rect().intersects(entry.watch.get_rect()), "resume stays clear")
		t.that(not entry.quick.get_rect().intersects(entry.number.get_rect()), "quick clears identity")
		t.that(not entry.quick.get_rect().intersects(entry.command.get_rect()), "quick clears deployment")
		t.that(not entry.watch.get_rect().intersects(entry.command.get_rect()), "custom and watch stay separate")
	menu.nav_help_button.pressed.emit()
	await process_frame
	await process_frame
	var tip: Label = menu.help_page.get_node("VBox/HelpTipPanel/TipVBox/TipBody")
	t.that(tip.size.y >= 36 and tip.text.contains("续约"), "both diplomacy lines have room")
	menu.help_start_button.pressed.emit()
	t.eq(main._formal_setup_panel._map_preview.map_id, MapRules.CLASSIC_PLAINS, "help opens beginner deployment")
	menu._handle_back()
	await process_frame
	menu.nav_config_button.pressed.emit()
	menu._handle_back()
	t.eq(menu.current_page(), "main", "direct settings returns home")
	for i in 5:
		var map_id: String = [MapRules.ROYAL_COURT, MapRules.BRIDGEHEADS, MapRules.THRONE, MapRules.HEXAGON_6, MapRules.CLASSIC_PLAINS][i]
		var variant: String = ["court","","throne","capitals",""][i]
		var seat := MapRules.faction_count(map_id) - 1
		entry.tabs[i].pressed.emit()
		entry.preview.seat_selected.emit(seat)
		t.eq(entry.preview.map_id, map_id, "route sets map")
		main.selected_palette_name = ["经典", "霓虹", "默认随机"][i % 3]
		menu.show_page("main")
		t.eq(entry.silk.get_shader_parameter("livery"), table.preview_color(seat), "standard reflects selected palette")
		t.that(entry.number.text.contains(str(seat + 1)), "one-based seat on standard")
		t.eq(table.guns.size(), 8, "switching maps reuses the same models")
		t.eq(entry.watch.visible, variant.is_empty(), "never substitute a different scenario for watch")
		t.eq(entry.lesson.visible, i == 0, "only the court offers the guided battle")
		if i == 0:
			t.that(not entry.lesson.get_rect().intersects(entry.command.get_rect()), "practice clear of setup")
		for mode in ([0, 1] if entry.watch.visible else [1]):
			[entry.watch, entry.command][mode].pressed.emit()
			await process_frame
			t.that(not table.is_processing(), "no animation behind setup")
			var sheet = main._formal_setup_panel
			t.eq(sheet._mode_option.selected, mode, "correct mode")
			t.eq(sheet._map_preview.seat, seat if mode == 1 else -1, "marker only in command")
			t.eq(sheet._map_preview.map_id, map_id, "map passed through")
			t.eq(sheet._scenario, variant, "correct objective")
			t.that(not sheet._gallery_box.visible and not sheet._modes.visible and not sheet._scenarios.visible, "no second catalogue")
			t.that(not sheet._rule_option.is_visible_in_tree(), "cannot reset objective to dynamic plains")
			t.eq(sheet._palette, entry.preview.palette, "same faction colors")
			t.eq(int(sheet._seed_edit.text), entry.match_seed, "same seed")
			t.that(sheet._start.text.contains(["观战", "指挥", "实验"][mode]), "mode-specific action")
			t.that(not menu.visible and not sheet._overwrite_dialog.visible, "review first")
			if variant == "throne":
				t.eq(sheet._grid_option.get_selected_id(), 72, "dedicated throne size")
			if variant == "capitals":
				t.that(sheet._map_preview.capitals and sheet._seats[0].text.contains("首都") and sheet._seats[1].text.contains("暗卫"), "public role labels")
			if mode == 1:
				sheet._start.pressed.emit()
				t.eq(sheet._pending_config.get("scenario", ""), variant, "overwrite preserves scenario")
				t.eq(sheet._pending_config.get("map_id"), map_id, "overwrite preserves map")
				t.that(sheet._overwrite_dialog.visible, "existing slot still requires confirmation")
				sheet._overwrite_dialog.hide()
			menu._handle_back()
			await process_frame
			t.that(menu.visible and main._formal_setup_panel == null and not menu.quit_dialog.visible, "back closes deployment")
			t.eq(entry.preview.seat, seat, "return preserves choice")
	# Legacy maps still support internal fixtures without a public lab shortcut.
	main._show_formal_setup()
	var legacy = main._formal_setup_panel
	legacy._choose_tile(legacy._map_ids.find(MapRules.HEXAGON_6))
	legacy._scenarios.get_child(1).pressed.emit()
	legacy._set_mode(0)
	t.that(not legacy._scenarios.visible and legacy._scenario == "" and legacy._grid_option.get_selected_id() == 60, "legacy watch clears objective")
	legacy._set_mode(2)
	legacy._choose_tile(legacy._map_ids.find(MapRules.BRIDGEHEADS))
	legacy.refit(Vector2(1152, 720))
	await process_frame
	await process_frame
	var last: Control = legacy._lab_box.get_child(7)
	t.that(legacy._options_scroll.get_global_rect().encloses(last.get_global_rect()), "last lab row fits 720p")
	menu._handle_back()
	await process_frame
	entry.tabs[0].pressed.emit()
	t.eq(entry.preview.seat, 6, "court remembers its own seat")
	t.that(not entry.watch.visible, "court command only")
	entry.preview.seat_selected.emit(6)
	entry.command.pressed.emit()
	await process_frame
	var court = main._formal_setup_panel
	t.eq(court._scenario, "court", "court route selected")
	t.eq(court._map_preview.map_id, MapRules.ROYAL_COURT, "dedicated seven seat map")
	t.that(court._seats[0].text.contains("君主") and court._seats[6].text.contains("暗位"), "no leak in setup")
	await _check_training(t, court)
	var draft = court._draft
	court._draft_button.pressed.emit()
	draft.tabs[0].pressed.emit()
	var hand: Array = draft.hand.duplicate()
	t.that(draft.visible and not court._panel.visible and hand.size() == 3, "draft opens with three offers")
	draft.choices[1].pressed.emit()
	menu._handle_back()
	t.that(court._panel.visible and court._card == -1, "back cancels without closing deployment")
	court._draft_button.pressed.emit()
	t.eq(draft.trial, OS.get_environment("BALLWAR_TRIAL_CARDS") == "1", "reopen on configured card page")
	draft.tabs[0].pressed.emit()
	t.eq(draft.hand, hand, "no reroll on reopen")
	draft.tabs[1].pressed.emit()
	t.eq(draft.hand, draft.Cards.TRIAL, "new cards have a separate page")
	draft.choices[1].pressed.emit()
	draft.confirm.pressed.emit()
	t.eq(court._card, draft.Cards.BOND, "trial equips in the same slot")
	court._draft_button.pressed.emit()
	t.eq(draft.pick, draft.Cards.BOND, "reopen selected trial")
	draft.tabs[0].pressed.emit()
	t.eq(draft.hand, hand, "ordinary deal survives preview")
	t.eq(draft.pick, -1, "cannot take two cards")
	draft.choices[0].pressed.emit()
	draft.choices[2].pressed.emit()
	draft.confirm.pressed.emit()
	t.eq(court._card, hand[2], "exactly one equipped")
	court._draft_button.pressed.emit()
	draft.choices[2].pressed.emit()
	draft.confirm.pressed.emit()
	t.eq(court._card, -1, "can unequip")
	court._draft_button.pressed.emit()
	draft.choices[0].pressed.emit()
	draft.confirm.pressed.emit()
	court._seed_edit.text = str(court._card_seed + 1)
	court._refresh_palette(court._seed_edit.text)
	t.eq(court._card, -1, "new seed clears previous choice")
	court._choose_scenario("")
	t.that(not court._draft_button.visible, "court cards stay out of other modes")
	t.eq(court._grid_option.get_selected_id(), 60, "legacy citadel grid")
	court._choose_scenario("court")
	court._set_mode(0)
	t.that(court._scenario == "" and court._grid_option.get_selected_id() == 60, "watch returns to citadel")
	menu._handle_back()
	await process_frame
	entry.preview.seat_selected.emit(6)
	entry.tabs[4].pressed.emit()
	t.eq(entry.preview.seat, 3, "independent four-way seat")
	t.eq(main.loads, 1, "browsing never resumes")
	t.that(main.runtime.battlefield == null, "no automatic start")
	entry.quick.pressed.emit()
	t.that(main.attempted.is_empty() and main._formal_setup_panel == null, "no start or overwrite when all slots are full")
	t.that(menu.menu_status_label.text.contains("没有空存档槽"), "full slots explain what to do")
	main.selected_save_slot = 5
	main.free_slot = 2
	for index in entry.tabs.size():
		entry.select_route(index)
		main.attempted.clear()
		entry.quick.pressed.emit()
		var cfg: Dictionary = main.attempted
		t.eq(cfg.get("save_slot"), 2, "quick wraps to next empty slot")
		t.eq(cfg.get("overwrite_confirmed"), false, "quick never grants overwrite")
		t.eq(cfg.get("play_mode"), "command", "quick starts a player game")
		t.eq(cfg.get("map_id"), entry.preview.map_id, "quick keeps map")
		t.eq(cfg.get("human_faction"), entry.preview.seat, "quick keeps preview seat")
		t.eq(cfg.get("seed"), entry.match_seed, "quick keeps seed")
		t.eq(cfg.get("scenario", ""), entry.SCENARIOS[index], "quick preserves objective")
		t.eq(cfg.get("court_ai", -1), 2 if index == 0 else -1, "strategic letters only on the court")
		main._close_formal_setup()
		await process_frame
	await _first_siege(main, entry, t)
	main.queue_free()
	await process_frame
	t.report("BattleEntryTest")
	quit(0 if t.failures.is_empty() else 1)


func _first_siege(main, entry, t) -> void:
	main.free_slot = -1
	entry.select_route(0)
	entry.lesson.pressed.emit()
	await process_frame
	var lesson = main.first_siege
	t.that(lesson != null, "practice starts even with all slots occupied")
	if lesson == null:
		return
	var court = lesson.court
	var hud = lesson.hud
	t.eq(court.roles[lesson.ME], "叛军", "guided side is always a rebel")
	t.that(not main._save_game_progress().ok, "lesson cannot be written to a normal slot")
	for i in 6:
		await physics_frame
	t.eq(main.match_tick, 0, "read the first instruction at leisure")
	t.that("阿啾" in lesson.title.text and "甲门" in lesson.tip.text, "courier names the first target")
	t.eq(lesson.portrait.mouse_filter, Control.MOUSE_FILTER_IGNORE, "portrait does not consume orders")
	t.eq(lesson.portrait.texture.get_size(), Vector2(192, 192), "single courier pose")
	var wake: Array = hud._sample_wake(33, 0, Vector2.ZERO)
	hud._sample_wake(33, 0, Vector2.ZERO)
	t.eq(wake.size(), 1, "a paused launch has no artificial tail")
	for tick in 61:
		hud._sample_wake(33, tick, Vector2(tick, 3))
	t.eq(wake.size(), 16, "wake memory bounded to half a second")
	t.eq(wake.front().point, Vector2(30, 3), "wake retains actual positions")
	t.eq(hud._sample_wake(34, 60, Vector2.ZERO).size(), 1, "a reused pool slot starts fresh")
	hud._wakes.clear()
	if hud.gatehouses[0].is_visible_in_tree():
		t.that(not lesson.guide._has_point(hud.gatehouses[0].get_global_rect().get_center()), "first gate roof is allowed")
		t.that(lesson.guide._has_point(hud.gatehouses[1].get_global_rect().get_center()), "other gate roof is blocked")
		hud.gatehouses[0].pressed.emit()
	else:
		hud.markers[0].pressed.emit()
	t.eq(court.pending, court.FIRST_GATE, "normal gate command pending")
	t.eq(lesson.step, lesson.Step.FOCUS, "button alone does not complete focus")
	for i in 1100:
		await physics_frame
		if lesson.step >= lesson.Step.LETTER:
			break
	t.eq(lesson.step, lesson.Step.LETTER, "real order and bid open the next step")
	t.that(court.times[lesson.ME] > 0, "focus shot committed by a live gun")
	t.eq(court.offers.bids.size(), 2, "opposing offers for comparison")
	if lesson.step != lesson.Step.LETTER or court.offers.bids.size() != 2:
		return
	hud.letters[1 - lesson._letter].pressed.emit()
	# SceneTree emits process_frame before the guide refreshes its controls.
	await process_frame
	await process_frame
	t.that(lesson.orders.card.visible, "wrong offer opens the real bargaining card")
	t.eq(lesson.guide.target, lesson.orders.dismiss, "defence explained without accepting")
	t.that("护驾" in lesson.title.text and "关闭" in lesson.tip.text, "wrong letter gives a way back")
	t.eq(lesson.portrait.mood, lesson.Mood.SWEAT, "courier warns before signing")
	lesson.orders.dismiss.pressed.emit()
	await process_frame
	await process_frame
	t.that("攻城" in lesson.tip.text, "courier remembers the defence offer")
	hud.letters[lesson._letter].pressed.emit()
	for i in 8:
		await physics_frame
	t.eq(main.match_tick, court.Offers.START, "letters do not expire during reading")
	t.that(court.diplomacy.pact.is_empty(), "reading does not sign")
	t.that(not lesson.guide._has_point(lesson.orders.dismiss.get_global_rect().get_center()), "can go back and compare letters")
	t.that(lesson.guide._has_point(lesson.orders.send.get_global_rect().get_center()), "full grant still blocked")
	t.that("平分火力" in lesson.tip.text and lesson.portrait.mood == lesson.Mood.SALUTE, "courier explains split")
	lesson.orders.dismiss.pressed.emit()
	await process_frame
	await process_frame
	t.that(GameConfig.faction_name(lesson.PARTNER) in lesson.tip.text, "courier remembers the attack offer")
	hud.letters[lesson._letter].pressed.emit()
	await process_frame
	await process_frame
	lesson.orders.share_letter.pressed.emit()
	for i in 4:
		await physics_frame
	t.eq(lesson.step, lesson.Step.READY, "signed, waiting for manual launch")
	t.eq(court.diplomacy.pact.get("shared"), 4, "actual shared grant")
	t.that(court.siege.state.is_empty(), "not a breach until the shots land")
	t.that("联合开火" in lesson.tip.text, "name the real launch control")
	t.that(lesson.tip.get_rect().end.x < lesson.action.position.x, "launch control clear of dialogue")
	lesson.action.pressed.emit()
	var flying := false
	for i in 550:
		await physics_frame
		if court.siege.state.get("paired", -1) >= 0 and court.siege.state.opened < 0:
			flying = lesson.step == lesson.Step.VOLLEY
		if lesson.step >= lesson.Step.WON:
			break
	t.that(flying, "airborne pair is not yet a breach")
	t.eq(lesson.step, lesson.Step.WON, "real paired attack opens the wall")
	await process_frame
	await process_frame
	t.eq(lesson.portrait.mood, lesson.Mood.CHEER, "celebrate the real breach")
	t.that(lesson.title.get_rect().end.x < lesson.action.position.x, "result clear of retry")
	var wall: int = court.siege.state.get("gap", 0)
	t.that(wall > 0 and not main.runtime.battlefield.fortress.is_wall_active(wall), "terrain confirms breach")
	t.that(court.siege.bonus_at > 0, "both sides hit the same wall")
	lesson.leave.pressed.emit()
	await process_frame
	t.that(main.menu_layer != null and main.first_siege == null, "practice cleaned up on exit")


func _check_training(t: Checks, court) -> void:
	var page = court._training
	const Mobile = preload("res://scripts/ui/MobilePlay.gd")
	var canvas := Vector2(1600, 720)
	var window := Rect2i(12, 5, 2400, 1080)
	t.eq(Mobile.fit(canvas, window, window), Transform2D.IDENTITY, "uncut viewport")
	t.eq(Mobile.fit(canvas, window, Rect2i()), Transform2D.IDENTITY, "unknown insets")
	for safe in [Rect2i(100, 5, 2312, 1080), Rect2i(12, 55, 2210, 940)]:
		var xf := Mobile.fit(canvas, window, safe)
		var display := Rect2(Vector2(window.position)+xf.origin*1.5, canvas*xf.get_scale()*1.5)
		t.that(Rect2(safe).grow(0.01).encloses(display), "all corners in safe area")
		t.that(is_equal_approx(xf.x.length(),xf.y.length()), "round shots stay round")
		var point := Vector2(784, 208)
		t.that((xf.affine_inverse() * (xf * point)).is_equal_approx(point), "tap maps back to gate")
	var saved: Dictionary = court._profile.duplicate(true)
	court._profile = {"merit": 0, "budget": 1, "build": {"style": 0, "points": [0, 0, 0, 0, 0]}}
	court._training_button.pressed.emit()
	await process_frame
	t.that(page.visible and not court._panel.visible, "training replaces the deployment controls")
	t.eq(page.skills.size(), 10, "five two-tier paths")
	for i in 5:
		t.that(not page.skills[2 * i].disabled and page.skills[2 * i + 1].disabled, "first tier only")
	page.skills[0].pressed.emit()
	page.skills[4].pressed.emit()
	if page._plate != null:
		t.eq(page._lane, 2 if page.ActionSkin.motion_enabled() else -1, "pulse follows the latest selection")
	t.eq(page.draft.points, [0, 0, 1, 0, 0], "one point can switch paths")
	page.cancel.pressed.emit()
	t.eq(page._lane, -1, "cancel stops the skill pulse")
	t.eq(court._profile.build.points, [0, 0, 0, 0, 0], "cancel discards draft")
	court._profile.budget = 2
	court._training_button.pressed.emit()
	for extent in [Vector2(1120, 720), Vector2(1280, 720), Vector2(1920, 1080)]:
		court.refit(extent)
		await process_frame
		var controls: Array = page.skills + page.styles + [page.reset, page.cancel, page.confirm]
		for i in controls.size():
			var rect: Rect2 = controls[i].get_rect()
			t.that(Rect2(Vector2.ZERO, page.board.size).encloses(rect), "training control fits")
			for j in i:
				t.that(not rect.intersects(controls[j].get_rect()), "training controls clear each other")
	page.skills[0].pressed.emit()
	page.skills[6].pressed.emit()
	t.eq(page.draft.points, [1, 0, 0, 1, 0], "mix two branches")
	page.skills[9].pressed.emit()
	t.eq(page.draft.points, [0, 0, 0, 0, 2], "specialization reallocates both points")
	page.skills[9].pressed.emit()
	t.eq(page.draft.points, [0, 0, 0, 0, 1], "refund upper tier")
	page.reset.pressed.emit()
	page.styles[1].pressed.emit()
	page.skills[3].pressed.emit()
	page.confirm.pressed.emit()
	t.that(court._panel.visible and not page.visible, "back to deployment")
	t.eq(court._profile.build, {"style": 1, "points": [0, 2, 0, 0, 0]}, "confirm points and style")
	court._profile.merit = 60
	court._profile.budget = 3
	court._training_button.pressed.emit()
	t.eq(page.merit, 60, "career total reaches the tree")
	t.that(not page.skills[0].disabled and page.skills[1].disabled, "one free point unlocks first tier only")
	page.skills[0].pressed.emit()
	page.confirm.pressed.emit()
	t.eq(court._profile.build.points, [1, 2, 0, 0, 0], "third point reaches deployment without losing specialization")
	court._profile = {"level": 5, "budget": 5, "merit": 260, "funds": 0, "learned": [2], "build": court._profile.build}
	court._training_button.pressed.emit()
	page.academy.pressed.emit()
	t.that(page.study.disabled, "insufficient level cannot buy another school")
	page.skills[4].pressed.emit()
	page.skills[3].pressed.emit()
	t.that(not page.study.disabled, "known school can be used for free")
	page.study.pressed.emit()
	t.eq(page.draft.points, [0,2,3,0,0], "equip pair")
	t.that(page.has_changes() and page.deployment_label().contains("未带入"), "equipped pair is pending")
	t.eq(court._profile.build.points, [1,2,0,0,0], "free equip has not changed deployment")
	page.skills[3].pressed.emit()
	page.skills[8].pressed.emit()
	t.eq(page.draft.points, [0,1,3,0,1], "split the support into two first tiers")
	t.eq(page.Build.combo(page.draft), "", "split drops combination reward")
	page.cancel.pressed.emit()
	t.eq(court._profile.build.points, [1,2,0,0,0], "discard leaves previous deployment intact")
	t.eq(court._profile.learned, [2], "discard keeps research")
	const Academy = preload("res://scripts/ui/CourtAcademy.gd")
	var blank := {"points": [0,0,0,0,0], "style": 0}
	var recruit := {"budget": 1, "level": 1, "merit": 0, "learned": [], "funds": 0}
	t.eq(Academy.preferred(blank, recruit, 0).index, 1, "king defends")
	t.eq(Academy.preferred(blank, recruit, 5).index, 3, "outside targets gates")
	for mask in 32:
		var schools := []
		for j in 5:
			if mask & (1 << j):
				schools.append(j)
		var unlocked := {"budget":5, "learned":schools}
		for route in 5:
			var existing := Academy.advice(route, unlocked)
			for seat in [0, 2]:
				_tie_check(t, existing, unlocked, seat, route)
	for budget in range(1, 6):
		for i in 5:
			for learned in [[], [i]]:
				var stats := {"budget": budget, "learned": learned}
				var plan := Academy.advice(i, stats)
				t.that(page.Build.can_equip(plan, stats), "recommend only legal builds")
				t.eq(page.Build.spent(plan), budget, "use available points")
				t.eq(plan.points[i] == 3, budget == 5 and i in learned, "respect third tier unlocks")
				for side in [0, 2]:
					_tie_check(t, plan, stats, side, i)
	var stats := {"budget": 5, "level": 5, "merit": 260, "learned": [2], "funds": 12}
	page.edit(blank, 5, 260, stats, 0)
	page.recommend.pressed.emit()
	t.eq(page.pick, 2, "learned route gets priority")
	page.choices[3].pressed.emit()
	t.eq(page.draft, blank, "preview leaves deployment alone")
	page.cancel.pressed.emit()
	t.that(page.visible and not page.recommending, "back closes preview")
	page.recommend.pressed.emit()
	page.study.pressed.emit()
	t.eq(page.draft.points, [0,2,3,0,0], "adopt learned route")
	t.that(page.kit.visible, "show optional evolution")
	page.kit.pressed.emit()
	t.that(page.inspecting and not page.draft.has("evolved"), "preview is free and inert")
	t.that(court.close_subpage() and page.visible, "system back closes the kit first")
	t.that(not page.inspecting and not page.draft.has("evolved"), "back keeps normal build")
	page.kit.pressed.emit()
	page.study.pressed.emit()
	t.eq(page.Build.active(page.draft), 2, "equip economic kit")
	page.recommend.pressed.emit()
	page.study.pressed.emit()
	t.eq(page.Build.active(page.draft), 2, "reapply keeps evolution")
	page.kit.pressed.emit()
	page.study.pressed.emit()
	t.that(not page.draft.has("evolved"), "unequip freely")
	page.recommend.pressed.emit()
	page.basic.pressed.emit()
	t.eq(page.draft.points, [1,2,2,0,0], "still choose unresearched alternative")
	page.recommend.pressed.emit()
	t.eq(page.pick, 2, "still preview the chosen route after reverting to tier two")
	page.choices[2].pressed.emit()
	page.study.pressed.emit()
	t.eq(page.stats.funds, 12, "free recommendation")
	page.academy.pressed.emit()
	page.recommend.pressed.emit()
	page.choices[0].pressed.emit()
	page.academy.pressed.emit()
	t.that(page.studying and not page.recommending and not page.quoted, "preview never buys")
	t.eq(page.draft.points, [0,2,3,0,0], "third-tier preview cannot overwrite draft")
	page.hide()
	court._profile = saved
	court.refit(court._logical_view_size())


func _tie_check(t: Checks, plan: Dictionary, stats: Dictionary, seat: int, route: int) -> void:
	const Academy = preload("res://scripts/ui/CourtAcademy.gd")
	t.eq(Academy.preferred(plan, stats, seat).index, route, "reopen the applied loadout")


func _check_navigation(t: Checks, menu) -> void:
	var nav: VBoxContainer = menu.nav_start_button.get_parent()
	var mark: TextureRect = menu.action_column.get_node("LogoBlock/Emblem")
	t.that(not nav.visible and menu.battle_entry.choices.visible, "home presents routes instead of the legacy catalogue")
	t.that(menu.mobile_hint_label.text.contains("退出"), "home explains quit confirmation")
	var rail: Rect2 = menu.action_column.get_global_rect()
	var first: Rect2 = menu.battle_entry.tabs[0].get_global_rect()
	var last: Rect2 = menu.battle_entry.tabs[4].get_global_rect()
	var actions: Rect2 = menu.battle_entry.utilities.get_global_rect()
	t.that(first.position.x >= rail.position.x + 16 and first.end.x <= rail.end.x - 16, "inset both sides of the home rail")
	t.that(actions.position.y >= last.end.y + 18 and actions.end.y <= rail.end.y - 10, "separate utilities from maps and footer")
	menu.battle_entry.utilities.get_child(2).pressed.emit()
	t.that(nav.visible and not menu.battle_entry.choices.visible, "secondary navigation on classic page")
	t.eq(nav.get_child_count(), 6, "full menu includes home")
	var regions := []
	for button in nav.get_children():
		var icon := button.icon as AtlasTexture
		t.that(icon != null and icon.atlas != null, "each menu action has an insignia")
		if icon != null:
			t.that(not regions.has(icon.region), "different commands have distinct marks")
			regions.append(icon.region)
		t.that(button.get_theme_stylebox("normal") is StyleBoxTexture, "navigation uses the plaque sheet")
	for view in [Vector2(1152, 720), Vector2(1440, 900), Vector2(1280, 720)]:
		menu.refit(view, LayoutCoordinator.calculate_layout(40, view, false))
		await process_frame
		await process_frame
		var bounds: Rect2 = menu.action_column.get_global_rect()
		t.that(not mark.get_global_rect().intersects(menu.brand_title.get_global_rect()), "title clear of emblem")
		t.that(bounds.encloses(menu.brand_title.get_global_rect()), "title inside column")
		t.that(bounds.encloses(nav.get_global_rect()), "navigation fits the column")
		t.that(bounds.grow_individual(-16, 0, -16, 0).encloses(nav.get_global_rect()), "secondary navigation keeps the gutter")
		t.that(not bounds.intersects(menu.footer_bar.get_global_rect()), "summary clear of footer")
		for button in nav.get_children():
			t.eq(button.scale, Vector2.ONE, "click targets stay still")
			t.that(bounds.encloses(button.get_global_rect()), "plaque stays in navigation")
	menu.nav_start_button.pressed.emit()
	t.that(menu.nav_start_button.button_pressed, "classic page highlighted")
	t.that(menu.mobile_hint_label.text.contains("返回"), "inner page explains back action")
	menu.nav_help_button.pressed.emit()
	t.that(not menu.nav_start_button.button_pressed and menu.nav_help_button.button_pressed, "only help stays lit")
	menu.help_back_button.pressed.emit()
	t.that(not menu.nav_help_button.button_pressed, "return clears page highlight")
