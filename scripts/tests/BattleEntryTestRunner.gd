extends SceneTree

const MainScene = preload("res://scripts/Main.gd")
const Checks = preload("res://scripts/tests/TestAssert.gd")

# Keep the test independent of the developer's save slots.
class MenuHost extends MainScene:
	var loads := 0

	func _has_save_file(_slot: int = -1) -> bool:
		return true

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
	await _check_navigation(t, menu)
	var entry = menu.battle_entry
	t.eq(entry.preview.map_id, MapRules.BRIDGEHEADS, "diplomacy is featured")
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
	for view in [Vector2(550, 410), Vector2(720, 590), Vector2(960, 660)]:
		entry.size = view
		for item in [entry.command, entry.watch, entry.lab, entry.resume, entry.preview, entry.side, entry.number]:
			t.that(Rect2(Vector2.ZERO, view).encloses(item.get_rect()), "control contained at %s" % view)
		if entry.standard.visible:
			t.that(not entry.standard.get_rect().intersects(entry.side.get_rect()), "standard clear of faction name")
			t.that(not entry.standard.get_rect().intersects(entry.number.get_rect()), "standard clear of seat")
		t.that(not entry.side.get_rect().intersects(entry.command.get_rect()), "identity stays clear")
		t.that(not entry.resume.get_rect().intersects(entry.watch.get_rect()), "resume stays clear")
	menu.nav_help_button.pressed.emit()
	await process_frame
	await process_frame
	var tip: Label = menu.help_page.get_node("VBox/HelpTipPanel/TipVBox/TipBody")
	t.that(tip.size.y >= 36 and tip.text.contains("续约"), "both diplomacy lines have room")
	menu.help_back_button.pressed.emit()
	menu.nav_config_button.pressed.emit()
	menu._handle_back()
	t.eq(menu.current_page(), "main", "direct settings returns home")
	for i in 3:
		var map_id: String = [MapRules.CLASSIC_PLAINS, MapRules.HEXAGON_6, MapRules.BRIDGEHEADS][i]
		var seat := MapRules.faction_count(map_id) - 1
		entry.tabs[i].pressed.emit()
		entry.preview.seat_selected.emit(seat)
		t.eq(entry.preview.map_id, map_id, "route sets map")
		main.selected_palette_name = ["经典", "霓虹", "默认随机"][i]
		menu.show_page("main")
		t.eq(entry.silk.get_shader_parameter("livery"), table.preview_color(seat), "standard reflects selected palette")
		t.that(entry.number.text.contains(str(seat + 1)), "one-based seat on standard")
		t.eq(table.guns.size(), 8, "switching maps reuses the same models")
		for mode in 3:
			[entry.watch, entry.command, entry.lab][mode].pressed.emit()
			await process_frame
			t.that(not table.is_processing(), "no animation behind setup")
			var sheet = main._formal_setup_panel
			t.eq(sheet._mode_option.selected, mode, "correct mode")
			t.eq(sheet._map_preview.seat, seat if mode == 1 else -1, "marker only in command")
			t.eq(sheet._selected_map_id(), map_id, "map passed through")
			t.eq(sheet._palette, entry.preview.palette, "same faction colors")
			t.eq(int(sheet._seed_edit.text), entry.match_seed, "same seed")
			t.that(sheet._start.text.contains(["观战", "指挥", "实验"][mode]), "mode-specific action")
			t.that(not menu.visible and not sheet._overwrite_dialog.visible, "review first")
			if i == 1 and mode == 1:
				t.that(sheet._scenarios.visible, "objectives on six-seat command")
				sheet._scenarios.get_child(1).pressed.emit()
				t.eq(sheet._grid_option.get_selected_id(), 72, "dedicated throne size")
				t.eq(sheet._map_preview.map_id, MapRules.THRONE, "preview walls and buffer")
				sheet._scenarios.get_child(2).pressed.emit()
				t.that(sheet._seats[0].text.contains("首都") and sheet._seats[1].text.contains("暗卫"), "public role labels")
				sheet._scenarios.get_child(1).pressed.emit()
				sheet._set_mode(0)
				t.that(not sheet._scenarios.visible and sheet._scenario == "" and sheet._grid_option.get_selected_id() == 60, "leaving command resets map")
				sheet._set_mode(1)
			if mode == 2 and i == 2:
				sheet.refit(Vector2(1152, 720))
				await process_frame
				await process_frame
				var last: Control = sheet._lab_box.get_child(7)
				t.that(sheet._options_scroll.get_global_rect().encloses(last.get_global_rect()), "last lab row fits 720p")
			if mode == 1:
				sheet._start.pressed.emit()
				t.that(sheet._overwrite_dialog.visible, "existing slot still requires confirmation")
				sheet._overwrite_dialog.hide()
			menu._handle_back()
			await process_frame
			t.that(menu.visible and main._formal_setup_panel == null and not menu.quit_dialog.visible, "back closes deployment")
			t.eq(entry.preview.seat, seat, "return preserves choice")
	entry.tabs[0].pressed.emit()
	t.eq(entry.preview.seat, 0, "invalid eighth seat falls back on smaller maps")
	entry.tabs[3].pressed.emit()
	t.that(not entry.lab.visible and not entry.watch.visible, "court command only")
	entry.preview.seat_selected.emit(6)
	entry.command.pressed.emit()
	await process_frame
	var court = main._formal_setup_panel
	t.eq(court._scenario, "court", "court route selected")
	t.eq(court._map_preview.map_id, MapRules.ROYAL_COURT, "dedicated seven seat map")
	t.that(court._seats[0].text.contains("君主") and court._seats[6].text.contains("暗位"), "no leak in setup")
	court._choose_scenario("")
	t.eq(court._grid_option.get_selected_id(), 60, "legacy citadel grid")
	court._choose_scenario("court")
	court._set_mode(0)
	t.that(court._scenario == "" and court._grid_option.get_selected_id() == 60, "watch returns to citadel")
	menu._handle_back()
	await process_frame
	entry.preview.seat_selected.emit(6)
	entry.tabs[0].pressed.emit()
	t.eq(entry.preview.seat, 0, "invalid outer seat falls back on smaller maps")
	t.eq(main.loads, 1, "browsing never resumes")
	t.that(main.runtime.battlefield == null, "no automatic start")
	main.queue_free()
	await process_frame
	t.report("BattleEntryTest")
	quit(0 if t.failures.is_empty() else 1)


func _check_navigation(t: Checks, menu) -> void:
	var nav: VBoxContainer = menu.nav_start_button.get_parent()
	var mark: TextureRect = menu.action_column.get_node("LogoBlock/Emblem")
	t.eq(nav.get_child_count(), 6, "full menu includes deployment")
	t.that(menu.mobile_hint_label.text.contains("退出"), "home explains quit confirmation")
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
