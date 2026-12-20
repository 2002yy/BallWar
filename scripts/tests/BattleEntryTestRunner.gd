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
	t.eq(main.loads, 1, "browsing never resumes")
	t.that(main.runtime.battlefield == null, "no automatic start")
	main.queue_free()
	await process_frame
	t.report("BattleEntryTest")
	quit(0 if t.failures.is_empty() else 1)
