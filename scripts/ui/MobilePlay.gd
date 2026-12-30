extends RefCounted

# DisplayServer reports physical screen pixels. Keep one canvas transform for
# the world and every CanvasLayer so that input follows the same inverse.
static func fit(canvas: Vector2, window: Rect2i, safe: Rect2i) -> Transform2D:
	if not window.has_area() or not safe.has_area() or canvas.x <= 0 or canvas.y <= 0:
		return Transform2D.IDENTITY
	var usable := window.intersection(safe)
	if not usable.has_area() or usable == window:
		return Transform2D.IDENTITY
	var ratio := Vector2(usable.size) / Vector2(window.size)
	var scale_factor := minf(ratio.x, ratio.y)
	var origin := Vector2(usable.position - window.position) * canvas / Vector2(window.size)
	origin += (ratio - Vector2.ONE * scale_factor) * canvas / 2
	return Transform2D(0, Vector2.ONE * scale_factor, 0, origin)


static func refit(main) -> void:
	var viewport: Viewport = main.get_viewport()
	var box := Rect2i(DisplayServer.window_get_position(), main.get_window().size)
	viewport.global_canvas_transform = fit(viewport.get_visible_rect().size, box, DisplayServer.get_display_safe_area())


static func suspend_match(main) -> void:
	if not is_instance_valid(main.game_layer) or main.is_game_over or main._quitting:
		return
	if main.get_tree().paused or main._restore_barrier_active or is_instance_valid(main._war_review_page):
		return
	main._toggle_pause()


static func back(main) -> void:
	# StartMenu owns navigation until a game has replaced it.
	if not is_instance_valid(main.game_layer) or main._quitting or main._restore_barrier_active:
		return
	if is_instance_valid(main._war_review_page):
		main.close_war_review()
		return
	var settings = main._hud_ref("settings_panel")
	if is_instance_valid(settings) and settings.visible:
		main._toggle_settings_panel()
		return
	if main.is_game_over:
		main._save_and_exit_to_menu()
		return
	if main._construction_faction >= 0:
		main._cancel_construction_placement()
		return
	if main._local_gravity_target_faction >= 0:
		main._cancel_local_gravity_targeting()
		return
	var panel = main._player_command_panel
	if is_instance_valid(panel) and not main.get_tree().paused:
		if is_instance_valid(panel._faction_popup) and panel._faction_popup.visible:
			panel.close_faction_popup()
			return
		if panel.field_orders.mode != panel.field_orders.Mode.CLOSED:
			panel.field_orders.close()
			return
		if panel.is_compact_layout() and panel._expanded:
			panel._on_expand_pressed()
			return
	var overlay = main._hud_ref("pause_overlay")
	if not main.get_tree().paused or (is_instance_valid(overlay) and overlay.visible):
		main._toggle_pause()
