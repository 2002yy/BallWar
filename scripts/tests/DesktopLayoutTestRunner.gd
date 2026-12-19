extends SceneTree

# V07-0 desktop sizing & adaptive layout checks (headless):
# - display-mode persistence + multi-monitor / DPI / taskbar work-area geometry
# - logical viewport mapping for 720p/1080p/2K/4K (16:9) and 4:3 fallback
# - explicit layout regions + battlefield fills the central region (1080p 850-900)
# - live resize keeps node identity, signals and simulation state untouched
# - menu / formal setup refit in place

const MainScript = preload("res://scripts/Main.gd")
const DisplaySettingsScript = preload("res://scripts/DisplaySettings.gd")
const PlayerSettingsStoreScript = preload("res://scripts/PlayerSettingsStore.gd")

var _t: TestAssert
var _original_settings: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_t = TestAssert.new()
	print("[DesktopLayoutTest] V07-0 display modes, regions, live resize")
	_original_settings = PlayerSettingsStoreScript.load_settings()
	_test_window_mode_settings()
	_test_window_rect_geometry()
	_test_logical_view_mapping()
	await _test_settings_panel_display_mode()
	await _test_board_layout_metrics()
	await _test_menu_and_formal_refit()
	await _test_live_resize_in_state()
	PlayerSettingsStoreScript.save_settings(_original_settings)
	_t.report("DesktopLayoutTest")
	quit(0 if _t.failures.is_empty() else 1)


func _reset_settings() -> void:
	PlayerSettingsStoreScript.save_settings(PlayerSettingsStoreScript.default_settings())


func _test_window_mode_settings() -> void:
	_reset_settings()
	var defaults: Dictionary = PlayerSettingsStoreScript.default_settings()
	_t.eq(str(defaults["window_mode"]), DisplaySettingsScript.WINDOW_MODE_MAXIMIZED, "V07-0 first desktop launch defaults to maximized")
	_t.eq(DisplaySettingsScript.window_mode_from_settings({}), DisplaySettingsScript.WINDOW_MODE_MAXIMIZED, "legacy settings missing window_mode default maximized")
	_t.eq(DisplaySettingsScript.normalize_window_mode("windowed"), DisplaySettingsScript.WINDOW_MODE_WINDOWED, "windowed mode accepted")
	_t.eq(DisplaySettingsScript.normalize_window_mode("borderless_fullscreen"), DisplaySettingsScript.WINDOW_MODE_BORDERLESS, "borderless fullscreen mode accepted")
	_t.eq(DisplaySettingsScript.normalize_window_mode("bogus"), DisplaySettingsScript.WINDOW_MODE_MAXIMIZED, "invalid window mode falls back to maximized")
	_t.eq(DisplaySettingsScript.window_mode_label("windowed"), "窗口化", "windowed label")
	_t.eq(DisplaySettingsScript.window_mode_label("borderless_fullscreen"), "无边框全屏", "borderless label")
	_t.eq(DisplaySettingsScript.window_mode_label("maximized"), "最大化", "maximized label")
	for mode in DisplaySettingsScript.WINDOW_MODES:
		var s: Dictionary = PlayerSettingsStoreScript.sanitize_settings({"window_mode": mode})
		_t.eq(str(s["window_mode"]), mode, "sanitize keeps explicit window mode %s" % mode)
	# Explicit choice persists through disk.
	var explicit: Dictionary = PlayerSettingsStoreScript.default_settings()
	explicit["window_mode"] = DisplaySettingsScript.WINDOW_MODE_WINDOWED
	explicit["windowed_rect"] = [40, 60, 1300, 740]
	PlayerSettingsStoreScript.save_settings(explicit)
	var loaded: Dictionary = PlayerSettingsStoreScript.load_settings()
	_t.eq(str(loaded["window_mode"]), DisplaySettingsScript.WINDOW_MODE_WINDOWED, "explicit windowed mode persisted")
	_t.eq(loaded["windowed_rect"], [40, 60, 1300, 740], "windowed rect persisted as ints")
	_t.eq(PlayerSettingsStoreScript.sanitize_settings({"windowed_rect": ["x", 0, 0, 0]})["windowed_rect"], [], "malformed windowed rect cleared")
	_t.eq(PlayerSettingsStoreScript.sanitize_settings({"windowed_rect": [1, 2]})["windowed_rect"], [], "short windowed rect cleared")
	_reset_settings()

	# Headless never touches a real window; auto-apply is skipped for probes.
	_t.that(not DisplaySettingsScript.should_auto_apply_window_mode(), "headless skips automatic window mode")
	var applied: Dictionary = DisplaySettingsScript.apply_window_mode(defaults, true)
	_t.that(not bool(applied.get("applied", true)), "headless apply_window_mode is a safe no-op")


func _test_window_rect_geometry() -> void:
	# 1080p work area minus a 40 px taskbar.
	var usable := Rect2i(0, 0, 1920, 1040)
	var centered: Rect2i = DisplaySettingsScript.sanitize_window_rect([], usable)
	_t.eq(centered.size, Vector2i(1280, 720), "default windowed size is 1280x720")
	_t.eq(centered.position, Vector2i(320, 160), "default windowed rect centered in work area")
	_t.that(usable.encloses(centered), "default windowed rect stays inside taskbar work area")

	var huge: Rect2i = DisplaySettingsScript.sanitize_window_rect([0, 0, 5000, 4000], usable)
	_t.eq(huge.size, usable.size, "oversized window clamped to usable work area")
	_t.eq(huge.position, usable.position, "oversized window origin clamped to usable work area")
	_t.that(usable.encloses(huge), "oversized window remains on screen")

	# Secondary monitor to the left (negative desktop coordinates), 150% DPI.
	var secondary := Rect2i(-1920, 40, 1920, 1000)
	var left_rect: Rect2i = DisplaySettingsScript.sanitize_window_rect([-2500, -200, 1600, 1200], secondary)
	_t.eq(left_rect.position, Vector2i(-1920, 40), "negative-origin monitor rect clamped to its work area")
	_t.eq(left_rect.size, Vector2i(1600, 1000), "negative-origin monitor height clamped to DPI-scaled work area")
	_t.that(secondary.encloses(left_rect), "secondary monitor rect stays inside usable area")

	# Small desktop (e.g. 1024x600 netbook / remote session): shrink to fit.
	var small := Rect2i(0, 0, 1024, 600)
	var small_rect: Rect2i = DisplaySettingsScript.sanitize_window_rect([], small)
	_t.eq(small_rect.size, Vector2i(1024, 600), "window shrinks to fit small work area")
	_t.that(small.encloses(small_rect), "small work area window stays on screen")

	# Off-screen saved position from a disconnected monitor snaps back.
	var offscreen: Rect2i = DisplaySettingsScript.sanitize_window_rect([9000, 9000, 1280, 720], usable)
	_t.that(usable.encloses(offscreen), "off-screen saved rect clamped back into work area")
	var tiny: Rect2i = DisplaySettingsScript.sanitize_window_rect([50, 50, -100, 20], usable)
	_t.that(tiny.size.x >= 960 and tiny.size.y >= 600, "degenerate rect uses minimum usable window size")
	_t.that(usable.encloses(tiny), "degenerate rect clamped inside work area")
	var stored: Rect2i = DisplaySettingsScript.windowed_rect({"windowed_rect": [100, 120, 1366, 768]}, usable)
	_t.eq(stored, Rect2i(100, 120, 1366, 768), "windowed_rect reads a valid stored rect")

	# Windows DPI scaling: a 150% display gets a 1920x1080 default windowed
	# client (not a tiny 1280x720 physical window); the rect still clamps to the
	# DPI-scaled work area instead of assuming 1920x1080 on every machine.
	_t.eq(DisplaySettingsScript.default_windowed_size(1.0), Vector2i(1280, 720), "100% DPI windowed default 1280x720")
	_t.eq(DisplaySettingsScript.default_windowed_size(1.5), Vector2i(1920, 1080), "150% DPI windowed default 1920x1080")
	var dpi_usable := Rect2i(0, 0, 2560, 1528)
	var dpi_rect: Rect2i = DisplaySettingsScript.windowed_rect({}, dpi_usable, DisplaySettingsScript.default_windowed_size(1.5))
	_t.eq(dpi_rect.size, Vector2i(1920, 1080), "DPI-scaled windowed default size")
	_t.eq(dpi_rect.position, Vector2i(320, 224), "DPI-scaled windowed default centered in work area")
	_t.that(dpi_usable.encloses(dpi_rect), "DPI-scaled default remains inside work area")
	var laptop := Rect2i(0, 0, 1920, 1040)
	var laptop_rect: Rect2i = DisplaySettingsScript.windowed_rect({}, laptop, DisplaySettingsScript.default_windowed_size(1.25))
	_t.that(laptop.encloses(laptop_rect), "125% DPI default clamped to 1080p work area")
	_t.that(laptop_rect.size.x <= 1920 and laptop_rect.size.y <= 1040, "125% DPI window cannot exceed work area")


func _logical_view_for_window(pixels: Vector2i) -> Vector2:
	var base := Vector2(1120.0, 720.0)
	var factor: float = minf(float(pixels.x) / base.x, float(pixels.y) / base.y)
	return Vector2(
		maxf(base.x, float(pixels.x) / factor),
		maxf(base.y, float(pixels.y) / factor)
	)


func _physical_scale_for_window(pixels: Vector2i) -> float:
	return minf(float(pixels.x) / 1120.0, float(pixels.y) / 720.0)


func _test_logical_view_mapping() -> void:
	# Godot canvas_items + aspect expand: all 16:9 physical resolutions share the
	# 1280x720 logical viewport and scale by physical pixels. HUD text therefore
	# never becomes relatively tiny on 2K/4K, and desktop stays compact desktop.
	for case in [
		[Vector2i(1280, 720), Vector2(1280, 720), 1.0],
		[Vector2i(1920, 1080), Vector2(1280, 720), 1.5],
		[Vector2i(2560, 1440), Vector2(1280, 720), 2.0],
		[Vector2i(3840, 2160), Vector2(1280, 720), 3.0],
	]:
		var px: Vector2i = case[0]
		var view: Vector2 = _logical_view_for_window(px)
		_t.eq(view, case[1], "%s physical shares logical 1280x720" % str(px))
		_t.that(is_equal_approx(_physical_scale_for_window(px), float(case[2])), "%s physical pixel scale %.2f" % [str(px), float(case[2])])
	# 1366x768 is also 16:9-ish enough to keep logical height 720; 1024x768 4:3
	# expands the logical viewport instead of switching to mobile layout.
	var low: Vector2 = _logical_view_for_window(Vector2i(1024, 768))
	_t.eq(low, Vector2(1120, 840), "1024x768 expands logical viewport to 1120x840")
	_t.that(not OS.has_feature("mobile") and not OS.has_feature("android") and not OS.has_feature("ios"),
		"test host is a desktop platform")


func _content_rect(layout: Dictionary) -> Rect2:
	var bf: Rect2 = layout.get("battlefield_rect", Rect2())
	var chamber_size: Vector2 = layout.get("chamber_size", Vector2.ZERO)
	var button_size: Vector2 = layout.get("add_ball_button_size", Vector2.ZERO)
	var lo: Vector2 = bf.position
	var hi: Vector2 = bf.end
	for pos in layout.get("chamber_positions", {}).values():
		lo = Vector2(minf(lo.x, pos.x), minf(lo.y, pos.y))
		hi = Vector2(maxf(hi.x, pos.x + chamber_size.x), maxf(hi.y, pos.y + chamber_size.y))
	for pos in layout.get("add_ball_button_positions", {}).values():
		lo = Vector2(minf(lo.x, pos.x), minf(lo.y, pos.y))
		hi = Vector2(maxf(hi.x, pos.x + button_size.x), maxf(hi.y, pos.y + button_size.y))
	return Rect2(lo, hi - lo)


func _inside(rect: Rect2, view: Vector2, epsilon: float = 1.0) -> bool:
	return rect.position.x >= -epsilon and rect.position.y >= -epsilon \
		and rect.end.x <= view.x + epsilon and rect.end.y <= view.y + epsilon


func _test_settings_panel_display_mode() -> void:
	_reset_settings()
	var panel = load("res://scenes/ui/SettingsPanel.tscn").instantiate()
	root.add_child(panel)
	await process_frame
	var option: OptionButton = panel.get_node("PanelMargin/MainVBox/DisplayModeRow/DisplayModeOption")
	_t.eq(option.item_count, 3, "settings panel display mode row has three choices")
	_t.that(option.get_item_id(option.selected) == 1, "settings panel defaults to maximized (index 1)")
	var emissions: Array = []
	panel.settings_changed.connect(func(settings): emissions.append(settings.duplicate()))
	option.select(2)
	option.item_selected.emit(2)
	await process_frame
	_t.eq(emissions.size(), 1, "display mode change emits one settings_changed")
	_t.eq(str(PlayerSettingsStoreScript.load_settings().get("window_mode", "")), DisplaySettingsScript.WINDOW_MODE_BORDERLESS,
		"settings panel display mode choice persisted")
	if not emissions.is_empty():
		_t.eq(str(emissions[0].get("window_mode", "")), DisplaySettingsScript.WINDOW_MODE_BORDERLESS, "emitted settings carry window_mode")
	panel.queue_free()
	await process_frame
	var panel2 = load("res://scenes/ui/SettingsPanel.tscn").instantiate()
	root.add_child(panel2)
	await process_frame
	var option2: OptionButton = panel2.get_node("PanelMargin/MainVBox/DisplayModeRow/DisplayModeOption")
	_t.that(option2.get_item_id(option2.selected) == 2, "reopened settings panel restores saved display mode")
	_t.eq(str(option2.get_item_text(option2.selected)), "无边框全屏", "reopened display mode label matches")
	panel2.queue_free()
	await process_frame
	_reset_settings()


func _test_board_layout_metrics() -> void:
	var main = MainScript.new()
	main.name = "V070LayoutMetrics"
	root.add_child(main)
	await process_frame
	if main.audio_manager != null:
		main.audio_manager.set_enabled(false)
	main._view_size = Vector2(1280, 720)
	main.is_mobile_layout = false
	for map_case in [
		[MapRules.CLASSIC_PLAINS, 40, 4, 13.0],
		[MapRules.HEXAGON_6, 60, 6, 9.0],
		[MapRules.OCTAGON_8, 60, 8, 9.0],
		[MapRules.CENTRAL_CITADEL, 60, 7, 9.0],
	]:
		var map_id: String = map_case[0]
		var grid: int = int(map_case[1])
		var fc: int = int(map_case[2])
		var expected_cell: float = float(map_case[3])
		main.runtime.reset()
		main.runtime.map_id = map_id
		main.runtime.faction_count = fc
		main._board_layout = {}
		main._sync_runtime_context(grid)
		var design: Dictionary = main._board_layout
		var layout: Dictionary = main.runtime.current_layout
		var xf: Transform2D = main._board_transform(design)
		var scale_x: float = xf.get_scale().x
		var view: Vector2 = main._view_size
		_t.that(is_equal_approx(scale_x, 1.0) == false, "%s board display transform is active (%.3f)" % [map_id, scale_x])

		# Logical design-space cell size and grid geometry are untouched.
		_t.that(is_equal_approx(float(design.get("cell_size", 0.0)), expected_cell), "%s logical cell_size stays %.1f" % [map_id, expected_cell])
		var design_bf: Rect2 = design["battlefield_rect"]
		_t.that(is_equal_approx(design_bf.size.x, float(grid) * expected_cell), "%s design battlefield = grid * logical cell_size" % map_id)
		var screen_bf: Rect2 = layout["battlefield_rect"]
		_t.that(is_equal_approx(screen_bf.size.x, design_bf.size.x * scale_x), "%s screen battlefield = design * display scale" % map_id)
		_t.that((xf * design_bf.position).is_equal_approx(screen_bf.position), "%s screen battlefield origin follows display transform" % map_id)

		# Regions are explicit and non-overlapping.
		var regions: Dictionary = layout.get("regions", {})
		for key in ["top_status_rect", "battlefield_region_rect", "left_rail_rect", "right_rail_rect", "player_command_rect", "feedback_content_rect", "bottom_feedback_rect"]:
			_t.that(regions.has(key), "%s regions exposes %s" % [map_id, key])
		var top_region: Rect2 = regions.get("top_status_rect", Rect2())
		var field_region: Rect2 = regions.get("battlefield_region_rect", Rect2())
		var bottom_region: Rect2 = regions.get("bottom_feedback_rect", Rect2())
		var command_rect: Rect2 = regions.get("player_command_rect", Rect2())
		var feedback_rect: Rect2 = regions.get("feedback_content_rect", Rect2())
		_t.that(top_region.end.y <= field_region.position.y + 0.01, "%s top status band above battlefield region" % map_id)
		_t.that(field_region.end.y <= bottom_region.position.y + 0.01, "%s battlefield region above bottom feedback band" % map_id)
		_t.that(not feedback_rect.intersects(command_rect), "%s feedback content and reserved player command area do not overlap" % map_id)
		_t.that(_inside(feedback_rect, view) and _inside(command_rect, view), "%s bottom band rects inside view" % map_id)
		_t.that(command_rect.size.x >= 140.0 and command_rect.size.y >= 30.0, "%s player command area reserved" % map_id)
		_t.that(bottom_region.encloses(feedback_rect), "%s feedback content inside bottom feedback region" % map_id)
		_t.that(bottom_region.encloses(command_rect), "%s player command reserve inside bottom feedback region" % map_id)

		# The board fills the central region; content stays within the region.
		var content: Rect2 = _content_rect(layout)
		_t.that(field_region.grow(0.5).encloses(screen_bf), "%s battlefield fills inside central region" % map_id)
		_t.that(_inside(content, view), "%s transformed board content inside logical view" % map_id)
		_t.that(field_region.grow(0.5).encloses(content), "%s board content fills central battlefield region" % map_id)

		# 720p / 1080p / 2K / 4K physical metrics from the same logical layout.
		var side_logical: float = screen_bf.size.x
		var height_ratio: float = side_logical / 720.0
		_t.that(height_ratio >= 0.78 and height_ratio <= 0.84, "%s board takes 78-84%% of logical height (%.3f)" % [map_id, height_ratio])
		var side_720p: float = side_logical * 1.0
		var side_1080p: float = side_logical * 1.5
		var side_1440p: float = side_logical * 2.0
		var side_2160p: float = side_logical * 3.0
		_t.that(side_1080p >= 850.0 and side_1080p <= 900.0, "%s 1080p battlefield side in 850-900 px (%.1f)" % [map_id, side_1080p])
		_t.that(side_720p >= 540.0 and side_720p <= 610.0, "%s 720p battlefield side fits ~81%% height (%.1f)" % [map_id, side_720p])
		_t.that(is_equal_approx(side_1440p / 1440.0, height_ratio) and is_equal_approx(side_2160p / 2160.0, height_ratio),
			"%s 2K/4K virtual geometry scales proportionally (%.1f / %.1f)" % [map_id, side_1440p, side_2160p])

		# Controls / HUD rectangles: inside view, clear of top/bottom bands and battlefield.
		var chamber_size: Vector2 = layout["chamber_size"]
		var button_size: Vector2 = layout["add_ball_button_size"]
		var chamber_rects: Array = []
		for fid in layout["chamber_positions"].keys():
			var cr := Rect2(layout["chamber_positions"][fid], chamber_size)
			chamber_rects.append(cr)
			_t.that(_inside(cr, view), "%s chamber %d inside view" % [map_id, int(fid)])
			_t.that(not cr.intersects(top_region) and not cr.intersects(bottom_region), "%s chamber %d clear of top/bottom bands" % [map_id, int(fid)])
			_t.that(not cr.intersects(screen_bf), "%s chamber %d clear of battlefield" % [map_id, int(fid)])
			var br := Rect2(layout["add_ball_button_positions"][fid], button_size)
			_t.that(_inside(br, view), "%s add-ball %d inside view" % [map_id, int(fid)])
			_t.that(not br.intersects(top_region) and not br.intersects(bottom_region), "%s add-ball %d clear of top/bottom bands" % [map_id, int(fid)])
			_t.that(not br.intersects(screen_bf), "%s add-ball %d clear of battlefield" % [map_id, int(fid)])
			_t.that(not br.intersects(cr), "%s add-ball %d clear of its chamber" % [map_id, int(fid)])
		var hud: Dictionary = layout["hud_positions"]
		var top_panel: Rect2 = hud["top_panel_rect"]
		_t.that(top_region.encloses(top_panel), "%s top status panel inside top status band" % map_id)
		_t.that(bottom_region.encloses(hud["bottom_hud_rect"]), "%s bottom HUD inside feedback band" % map_id)
		for key in ["settings", "pause", "exit"]:
			var srect := Rect2(layout["side_button_positions"][key], layout["side_button_size"])
			_t.that(_inside(srect, view), "%s side button %s inside view" % [map_id, key])
			_t.that(not srect.intersects(top_panel), "%s side button %s clear of top status panel" % [map_id, key])
			_t.that(srect.intersects(top_region) or (not srect.intersects(top_region) and not srect.intersects(screen_bf)),
				"%s side button %s either in top band or clear of board/top band" % [map_id, key])
			_t.that(not srect.intersects(screen_bf) and not srect.intersects(chamber_rects[0]), "%s side button %s clear of battlefield/chambers" % [map_id, key])
			for br_pos in layout["add_ball_button_positions"].values():
				_t.that(not srect.intersects(Rect2(br_pos, button_size)), "%s side button %s clear of add-ball buttons" % [map_id, key])
		var log_rect: Rect2 = hud["event_log_rect"]
		var toggle_rect: Rect2 = hud["event_log_toggle_rect"]
		_t.that(_inside(log_rect, view) and _inside(toggle_rect, view), "%s event log inside view" % map_id)
		_t.that(not log_rect.intersects(screen_bf) and not log_rect.intersects(hud["bottom_hud_rect"]) and not log_rect.intersects(command_rect),
			"%s event log clear of battlefield / bottom HUD / command reserve" % map_id)
		for cr in chamber_rects:
			_t.that(not log_rect.intersects(cr), "%s event log clear of chambers" % map_id)
		var settings_rect: Rect2 = hud["settings_panel_rect"]
		_t.that(_inside(settings_rect, view), "%s settings panel rect inside view" % map_id)

	# Low-resolution desktop (1024x768 physical -> 1120x840 logical) stays on the
	# compact desktop layout and never switches to mobile.
	main.runtime.reset()
	main.runtime.map_id = MapRules.CLASSIC_PLAINS
	main.runtime.faction_count = 4
	main._view_size = Vector2(1120, 840)
	main.is_mobile_layout = false
	main._board_layout = {}
	main._sync_runtime_context(40)
	var low_layout: Dictionary = main.runtime.current_layout
	var low_bf: Rect2 = low_layout["battlefield_rect"]
	_t.that(_inside(low_bf, Vector2(1120, 840)), "1024x768 desktop layout battlefield inside logical view")
	_t.that(not bool(main._detect_mobile_layout()), "low-resolution desktop stays compact desktop (not mobile)")
	_t.that(_inside(_content_rect(low_layout), Vector2(1120, 840)), "low-resolution desktop board content inside view")

	# Narrow 16:10 / small desktop logical viewports: the action buttons must
	# still stay inside the view and clear of the board/chambers/add-ball
	# buttons (vertical right rail when it fits, compact top-band row otherwise).
	for narrow_case in [[Vector2(1206, 720), MapRules.CLASSIC_PLAINS, 40, 4], [Vector2(1152, 720), MapRules.CLASSIC_PLAINS, 40, 4], [Vector2(1120, 720), MapRules.CLASSIC_PLAINS, 40, 4], [Vector2(1152, 720), MapRules.OCTAGON_8, 60, 8]]:
		var nview: Vector2 = narrow_case[0]
		main.runtime.reset()
		main.runtime.map_id = str(narrow_case[1])
		main.runtime.faction_count = int(narrow_case[3])
		main._view_size = nview
		main.is_mobile_layout = false
		main._board_layout = {}
		main._sync_runtime_context(int(narrow_case[2]))
		var nlayout: Dictionary = main.runtime.current_layout
		var nregions: Dictionary = nlayout["regions"]
		var n_top: Rect2 = nlayout["hud_positions"]["top_panel_rect"]
		var n_bf: Rect2 = nlayout["battlefield_rect"]
		var n_content: Rect2 = _content_rect(nlayout)
		_t.that(_inside(n_bf, nview) and _inside(n_content, nview), "%s narrow side buttons: board stays inside view" % str(nview))
		for key in ["settings", "pause", "exit"]:
			var nsrect := Rect2(nlayout["side_button_positions"][key], nlayout["side_button_size"])
			_t.that(_inside(nsrect, nview), "%s narrow %s side button %s inside view" % [str(nview), str(narrow_case[1]), key])
			_t.that(not nsrect.intersects(n_top), "%s narrow %s side button %s clear of top panel" % [str(nview), str(narrow_case[1]), key])
			_t.that(not nsrect.intersects(n_bf) and not nsrect.intersects(n_content), "%s narrow %s side button %s clear of board content" % [str(nview), str(narrow_case[1]), key])
			if nsrect.intersects(nregions["top_status_rect"]):
				_t.that(nregions["top_status_rect"].encloses(nsrect), "%s narrow %s side button %s compact row inside top status band" % [str(nview), str(narrow_case[1]), key])
			else:
				_t.that(nsrect.position.y >= nregions["top_status_rect"].end.y, "%s narrow %s side button %s vertical rail starts below top band" % [str(nview), str(narrow_case[1]), key])

	# Mobile layout contract remains available when actually on a mobile platform.
	var mob: Dictionary = LayoutCoordinator.calculate_layout(40, Vector2(1280, 720), true, 4, MapRules.CLASSIC_PLAINS)
	_t.eq(mob["hud_positions"]["top_panel_rect"].size.y, 98.0, "mobile layout still uses 98 px top panel")
	main.queue_free()
	await process_frame


func _test_menu_and_formal_refit() -> void:
	var main = MainScript.new()
	main.name = "V070MenuRefit"
	root.add_child(main)
	await process_frame
	if main.audio_manager != null:
		main.audio_manager.set_enabled(false)
	await process_frame
	var menu_layer = main.menu_layer
	_t.that(menu_layer != null and is_instance_valid(menu_layer), "start menu instantiated")
	var menu_count_before: int = 0
	for child in main.get_children():
		if child is StartMenu:
			menu_count_before += 1
	_t.eq(menu_count_before, 1, "one StartMenu CanvasLayer before resize")
	var before_root_size: Vector2 = menu_layer.root_panel.size
	main._apply_view_size(Vector2(1720, 720))
	await process_frame
	await process_frame
	_t.eq(main.menu_layer, menu_layer, "menu resize reuses the same CanvasLayer (no rebuild)")
	var menu_count_after: int = 0
	for child in main.get_children():
		if child is StartMenu:
			menu_count_after += 1
	_t.eq(menu_count_after, 1, "one StartMenu CanvasLayer after resize")
	_t.that(not menu_layer.root_panel.size.is_equal_approx(before_root_size), "menu root panel refits to wider view")
	_t.that(_inside(Rect2(menu_layer.root_panel.position, menu_layer.root_panel.size), Vector2(1720, 720)), "menu panel inside resized view")
	var page_before: String = str(menu_layer.current_page())

	main._show_formal_setup()
	await process_frame
	await process_frame
	var setup = main._formal_setup_panel
	_t.that(setup != null and is_instance_valid(setup), "formal setup opens")
	_t.eq(main.menu_layer, menu_layer, "formal setup keeps the existing menu layer")
	main._apply_view_size(Vector2(1120, 720))
	await process_frame
	await process_frame
	_t.eq(main._formal_setup_panel, setup, "formal setup survives resize without rebuild")
	var setup_rect: Rect2 = Rect2(setup._panel.position, setup._panel.size)
	_t.that(_inside(setup_rect, Vector2(1120, 720), 2.0), "formal setup panel inside 1120x720 after resize")
	main._apply_view_size(Vector2(1280, 720))
	await process_frame
	await process_frame
	var expanded: Rect2 = setup._panel.get_global_rect()
	_t.that(_inside(expanded, Vector2(1280, 720), 2.0), "formal setup stays inside re-expanded viewport")
	_t.that(expanded.size.x > setup_rect.size.x and expanded.size.x <= 1200.0, "three columns use the extra width up to the desktop cap")
	_t.that(expanded.encloses(setup._start.get_global_rect()) and expanded.encloses(setup._map_preview.get_global_rect()),
		"start action and preview remain visible after re-expand")
	main._close_formal_setup()
	await process_frame
	_t.that(main.menu_layer.visible, "closing formal setup restores refit menu")
	_t.eq(str(menu_layer.current_page()), page_before, "menu page preserved through resize + overlay")
	main.queue_free()
	await process_frame


func _first_bullet_state(pool) -> Dictionary:
	if pool == null or not is_instance_valid(pool):
		return {}
	var bullets: Array = pool.get_active_bullets()
	if bullets.is_empty():
		return {}
	var b = bullets[0]
	if b == null or not is_instance_valid(b):
		return {}
	return {
		"id": b.get_instance_id(),
		"pos": b.global_position,
		"dir": b.direction,
		"speed": b.speed,
		"weight": int(b.fire_weight) if "fire_weight" in b else -1,
		"trail": b.trail_points.duplicate() if "trail_points" in b else [],
	}


func _test_live_resize_in_state() -> void:
	var main = MainScript.new()
	main.name = "V070LiveResize"
	main.selected_grid_size = 20
	main.selected_palette_name = "经典"
	main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_save_slot = 5
	main.match_seed = 20077
	root.add_child(main)
	await process_frame
	if main.audio_manager != null:
		main.audio_manager.set_enabled(false)
	main._apply_view_size(Vector2(1280, 720))
	main._start_game(20, true, false)
	await process_frame
	_t.that(main.runtime.battlefield != null and main.game_layer != null, "live resize fixture starts a classic match")
	# Spawn one deterministic active projectile (with a stored trail) so the
	# resize check can prove simulation-space projectile state is untouched.
	var pool = main.runtime.bullet_pool
	var bf = main.runtime.battlefield
	pool.clear_active()
	var probe_bullet = pool.spawn_bullet(0, bf.to_global(Vector2(60.0, 130.0)), Vector2.RIGHT, bf, {}, 2)
	probe_bullet.spawn_frame = -1
	probe_bullet.replace_trail_points([bf.to_global(Vector2(60.0, 130.0)), bf.to_global(Vector2(51.0, 130.0))])
	for _step in range(4):
		await physics_frame
	_t.that(main.runtime.bullet_pool.get_active_count() > 0 and main.match_tick > 0, "live resize fixture has active bullets and ticks")
	paused = true
	await process_frame

	var game_layer = main.game_layer
	var buttons: Dictionary = main._ui_runtime_ref("add_ball_buttons", {})
	var button_ids: Dictionary = {}
	for fid in buttons.keys():
		button_ids[int(fid)] = buttons[fid].get_instance_id()
	var hud_canvas = main._hud_ref("ui_canvas")
	var hud_ids: Dictionary = {
		"hud": hud_canvas.get_instance_id(),
		"top_panel": hud_canvas.top_panel.get_instance_id(),
		"event_log": hud_canvas.event_log_label.get_instance_id() if hud_canvas.event_log_label != null else 0,
		"event_toggle": hud_canvas.event_log_toggle_btn.get_instance_id() if hud_canvas.event_log_toggle_btn != null else 0,
		"settings_panel": hud_canvas.settings_panel.get_instance_id() if hud_canvas.settings_panel != null else 0,
		"settings_button": hud_canvas.settings_button.get_instance_id(),
		"pause_button": hud_canvas.pause_button.get_instance_id(),
		"exit_button": hud_canvas.exit_button.get_instance_id(),
	}
	var settings_connections_before: int = hud_canvas.settings_button.pressed.get_connections().size()
	var event_controller = main.runtime.event_controller
	var event_view = main.runtime.event_view
	# Open settings panel and pause overlay to prove they resize live too.
	main._toggle_settings_panel()
	var settings_panel = hud_canvas.settings_panel
	_t.that(settings_panel.visible, "settings panel open before resize")
	var state_before: Dictionary = {
		"tick": main.match_tick,
		"elapsed": main.game_elapsed_time,
		"owners": JSON.stringify(main.runtime.battlefield.owners),
		"bullet_count": main.runtime.bullet_pool.get_active_count(),
		"bullet": _first_bullet_state(main.runtime.bullet_pool),
		"bullet_restore_pending": main.bullet_restore_queue.pending_count(),
		"inventory": main.runtime.fire_system.inventory.duplicate() if main.runtime.fire_system != null else [],
		"chamber_balls": {},
	}
	for fid in main.runtime.chambers.keys():
		state_before["chamber_balls"][int(fid)] = main.runtime.chambers[fid].balls.size()

	for view in [Vector2(1720, 720), Vector2(1120, 840), Vector2(1280, 720), Vector2(1330, 720), Vector2(1720, 720), Vector2(1280, 720)]:
		main._apply_view_size(view)
		await process_frame
		await process_frame
		var layout: Dictionary = main.runtime.current_layout
		var regions: Dictionary = layout.get("regions", {})
		var screen_bf: Rect2 = layout["battlefield_rect"]
		var board_region: Rect2 = regions.get("battlefield_region_rect", Rect2())
		_t.that(board_region.grow(0.5).encloses(screen_bf), "resize %s board stays inside battlefield region" % str(view))
		# No duplicate nodes / lost identity / duplicate signal connections.
		var control_layers: int = 0
		for child in game_layer.get_children():
			if child is CanvasLayer and str(child.name).begins_with("ControlButtons"):
				control_layers += 1
		_t.eq(control_layers, 1, "resize %s keeps exactly one ControlButtons layer" % str(view))
		_t.eq(main._ui_runtime_ref("add_ball_buttons", {}).size(), buttons.size(), "resize %s button count stable" % str(view))
		for fid in buttons.keys():
			_t.eq(buttons[fid].get_instance_id(), button_ids[int(fid)], "resize %s keeps button %d identity" % [str(view), int(fid)])
			var b := Rect2(buttons[fid].position, buttons[fid].size)
			_t.that(_inside(b, view), "resize %s button %d inside view" % [str(view), int(fid)])
			_t.eq(buttons[fid].pressed.get_connections().size(), 1, "resize %s button %d has one pressed connection" % [str(view), int(fid)])
		_t.eq(hud_canvas.get_instance_id(), hud_ids["hud"], "resize %s HUD identity stable" % str(view))
		_t.eq(hud_canvas.top_panel.get_instance_id(), hud_ids["top_panel"], "resize %s top panel identity stable" % str(view))
		_t.eq(hud_canvas.event_log_label.get_instance_id(), hud_ids["event_log"], "resize %s event log label reused" % str(view))
		_t.eq(hud_canvas.event_log_toggle_btn.get_instance_id(), hud_ids["event_toggle"], "resize %s event log toggle reused" % str(view))
		_t.eq(settings_panel.get_instance_id(), hud_ids["settings_panel"], "resize %s settings panel reused" % str(view))
		_t.eq(hud_canvas.settings_button.pressed.get_connections().size(), settings_connections_before, "resize %s no duplicate settings signal" % str(view))
		_t.that(settings_panel.visible, "resize %s settings panel stays open" % str(view))
		_t.that(_inside(Rect2(settings_panel.position, settings_panel.size), view, 2.0), "resize %s settings panel inside view" % str(view))
		_t.that(hud_canvas.pause_overlay.size.is_equal_approx(view), "resize %s pause overlay covers view" % str(view))
		_t.eq(main.runtime.event_controller, event_controller, "resize %s event controller unchanged" % str(view))
		_t.eq(main.runtime.event_view, event_view, "resize %s event view node unchanged" % str(view))
		_t.that(main.runtime.event_view.size.is_equal_approx(view), "resize %s event view resized" % str(view))
		var log_rect := Rect2(hud_canvas.event_log_label.position, hud_canvas.event_log_label.size)
		_t.that(_inside(log_rect, view, 2.0), "resize %s event log label inside view" % str(view))
		_t.that(not log_rect.intersects(regions.get("player_command_rect", Rect2())), "resize %s event log clear of player command reserve" % str(view))

	# Simulation state, transform-independent state and active projectiles intact.
	_t.eq(main.match_tick, int(state_before["tick"]), "resize never advances simulation tick")
	_t.that(is_equal_approx(main.game_elapsed_time, float(state_before["elapsed"])), "resize never advances match clock")
	_t.eq(JSON.stringify(main.runtime.battlefield.owners), str(state_before["owners"]), "resize preserves territory ownership exactly")
	_t.eq(main.runtime.bullet_pool.get_active_count(), int(state_before["bullet_count"]), "resize preserves active bullet count")
	var bullet_after: Dictionary = _first_bullet_state(main.runtime.bullet_pool)
	_t.eq(int(bullet_after.get("id", -1)), int(state_before["bullet"].get("id", -2)), "resize reuses the same active bullet instance")
	_t.that((bullet_after.get("pos", Vector2.ZERO) as Vector2).is_equal_approx(state_before["bullet"].get("pos", Vector2.ONE)), "resize preserves bullet global position (simulation space)")
	_t.that((bullet_after.get("dir", Vector2.ZERO) as Vector2).is_equal_approx(state_before["bullet"].get("dir", Vector2.ONE)), "resize preserves bullet direction")
	_t.that(bullet_after.get("trail", []) == state_before["bullet"].get("trail", [-999]), "resize preserves bullet trail points")
	_t.eq(main.bullet_restore_queue.pending_count(), int(state_before["bullet_restore_pending"]), "resize keeps restore queue empty/pending state")
	if main.runtime.fire_system != null:
		_t.eq(main.runtime.fire_system.inventory, state_before["inventory"], "resize preserves fire inventories")
	for fid in main.runtime.chambers.keys():
		_t.eq(main.runtime.chambers[fid].balls.size(), int(state_before["chamber_balls"].get(int(fid), -1)), "resize preserves chamber %d ball count" % int(fid))

	# Input hit geometry follows the new button size/position after resize.
	var last_layout: Dictionary = main.runtime.current_layout
	for fid in buttons.keys():
		var button = buttons[fid]
		var expected_pos: Vector2 = last_layout["add_ball_button_positions"][fid]
		var expected_size: Vector2 = last_layout["add_ball_button_size"]
		_t.that(button.position.is_equal_approx(expected_pos), "button %d position matches resized layout" % int(fid))
		_t.that(button.size.is_equal_approx(expected_size), "button %d hit size matches resized layout" % int(fid))

	main._toggle_settings_panel()
	paused = false
	await process_frame
	main._cleanup_game_layer()
	main.queue_free()
	await process_frame
