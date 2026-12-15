extends SceneTree

# G5-E4-B2 formal gravity lens: frozen 45% geometry assembled from the formal
# config, with restart, save/restore, window boundaries and war review facts.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const GravityFieldScript = preload("res://scripts/GravityField.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const GRID: int = 40
const SEED: int = 20002
const PREVIEW: int = 21000
const APPLY: int = 21600
const END: int = 24300

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[GravityFormalTest] config, start, window, save/restore, war review")
	_test_config(t)
	await _test_start(t)
	_test_banners(t)
	await _test_restart(t)
	await _test_window(t)
	_test_exact_end_tick(t)
	await _test_natural_end(t)
	await _test_exact_end_at_main(t)
	await _test_pre_window_ends(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("GravityFormalTest")
	quit(0 if t.failures.is_empty() else 1)


func _config(grid: int = GRID) -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, grid,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_DYNAMIC,
		FormalMatchConfigScript.EVENT_GRAVITY_LENS,
		FormalMatchConfigScript.EVENT_VERSION_GRAVITY,
		FormalMatchConfigScript.GRAVITY_PREVIEW_TICK,
		FormalMatchConfigScript.GRAVITY_APPLY_TICK,
		0,
		FormalMatchConfigScript.GRAVITY_END_TICK,
		FormalMatchConfigScript.GRAVITY_OUTER_RATIO,
		FormalMatchConfigScript.GRAVITY_TURN_RATE,
		FormalMatchConfigScript.GRAVITY_CORE_CELLS,
		FormalMatchConfigScript.GRAVITY_FALLOFF,
		FormalMatchConfigScript.GRAVITY_MODEL
	)


func _test_config(t: TestAssert) -> void:
	var config := _config()
	t.that(bool(FormalMatchConfigScript.validate(config).get("ok", false)),
		"E-B2 the frozen gravity config validates")
	var wrong_ratio := config.duplicate(true)
	wrong_ratio["event_outer_ratio"] = 0.30
	t.that(not bool(FormalMatchConfigScript.validate(wrong_ratio).get("ok", true)),
		"E-B2 rejects the old 30% radius")
	var wrong_turn := config.duplicate(true)
	wrong_turn["event_turn_rate"] = 0.9
	t.that(not bool(FormalMatchConfigScript.validate(wrong_turn).get("ok", true)),
		"E-B2 freezes 1.0 rad/s")
	var wrong_core := config.duplicate(true)
	wrong_core["event_core_cells"] = 2.0
	t.that(not bool(FormalMatchConfigScript.validate(wrong_core).get("ok", true)),
		"E-B2 freezes the one-cell core")
	var wrong_falloff := config.duplicate(true)
	wrong_falloff["event_falloff"] = 0.5
	t.that(not bool(FormalMatchConfigScript.validate(wrong_falloff).get("ok", true)),
		"E-B2 freezes the 25% falloff")
	var wrong_model := config.duplicate(true)
	wrong_model["event_model"] = GravityFieldScript.MODEL_RADIAL_FULL
	t.that(not bool(FormalMatchConfigScript.validate(wrong_model).get("ok", true)),
		"E-B2 only accepts radial_inbound_v2")
	var wrong_end := config.duplicate(true)
	wrong_end["event_end_tick"] = 24000
	t.that(not bool(FormalMatchConfigScript.validate(wrong_end).get("ok", true)),
		"E-B2 freezes the 405 second end")
	var wrong_preview := config.duplicate(true)
	wrong_preview["event_preview_tick"] = 21060
	t.that(not bool(FormalMatchConfigScript.validate(wrong_preview).get("ok", true)),
		"E-B2 freezes the 350 second preview")
	var wrong_territory := config.duplicate(true)
	wrong_territory["territory_rule"] = MapRules.TERRITORY_NEUTRAL_EXPERIMENT
	t.that(not bool(FormalMatchConfigScript.validate(wrong_territory).get("ok", true)),
		"E-B2 uses the classic territory rule")
	var wrong_width := config.duplicate(true)
	wrong_width["event_width"] = 6
	t.that(not bool(FormalMatchConfigScript.validate(wrong_width).get("ok", true)),
		"E-B2 has no collapse width")
	var wrong_version := config.duplicate(true)
	wrong_version["event_version"] = 1
	t.that(not bool(FormalMatchConfigScript.validate(wrong_version).get("ok", true)),
		"E-B2 rejects an unknown field version")
	t.eq(FormalMatchConfigScript.event_runtime_id(FormalMatchConfigScript.EVENT_GRAVITY_LENS),
		"radial_inbound_v2", "E-B2 the formal id maps to the field id")


func _test_start(t: TestAssert) -> void:
	await _start()
	var field = _main.runtime.gravity_field
	t.that(field != null, "E-B2 the formal field exists")
	if field != null:
		t.eq(str(field.model), "radial_inbound_v2", "E-B2 the field model is frozen")
		t.that(is_equal_approx(float(field.turn_rate), 1.0), "E-B2 turn rate is 1.0")
		t.that(is_equal_approx(float(field.falloff_ratio), 0.25), "E-B2 falloff is 25%")
		t.eq(int(field.preview_tick), PREVIEW, "E-B2 preview is 350 s")
		t.eq(int(field.apply_tick), APPLY, "E-B2 apply is 360 s")
		t.eq(int(field.end_tick), END, "E-B2 end is 405 s")
		t.that(not bool(field.active), "E-B2 the field starts inactive")
		var map_size: float = float(_main.runtime.battlefield.grid_size * _main.runtime.battlefield.cell_size)
		t.that(is_equal_approx(float(field.outer_radius), map_size * 0.45), "E-B2 radius is 45% of the map")
		t.that(is_equal_approx(float(field.core_radius), float(_main.runtime.battlefield.cell_size)),
			"E-B2 the core is one cell")
	t.that(_main.runtime.central_collapse == null, "E-B2 no central collapse is armed")
	t.that(_main.runtime.phase_event == null or not _main.runtime.phase_event.is_active(),
		"E-B2 no industrial event is armed")
	var hint = _main.runtime.battlefield.get_node_or_null("GravityFieldHint")
	t.that(hint != null, "E-B2 the basic field hint exists")
	t.that(_main.runtime.war_review != null, "E-B2 formal spectate records by default")


func _test_restart(t: TestAssert) -> void:
	t.that(_main.restart_formal_match(), "E-B2 restart succeeds")
	t.eq(str(_main.runtime.formal_config.get("event_id", "")),
		FormalMatchConfigScript.EVENT_GRAVITY_LENS, "E-B2 restart keeps the event")
	t.that(_main.runtime.gravity_field != null, "E-B2 restart re-arms the field")
	if _main.runtime.gravity_field != null:
		t.that(not bool(_main.runtime.gravity_field.active), "E-B2 restart does not inherit an active field")


func _test_window(t: TestAssert) -> void:
	await _advance_to(PREVIEW - 200)
	var field = _main.runtime.gravity_field
	t.that(field != null and not bool(field.announced), "E-B2 nothing is announced before 350 s")
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "E-B2 the pre-preview save succeeds")
	var payload: Dictionary = _read_payload()
	var valid: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not valid.has("_invalid_reason"),
		"E-B2 the gravity save validates: %s" % str(valid.get("_invalid_reason", "")))
	_main._continue_saved_game()
	await _wait_restore()
	field = _main.runtime.gravity_field
	t.that(field != null and not bool(field.announced), "E-B2 a pre-preview restore is still pending")
	if field != null:
		var map_size: float = float(_main.runtime.battlefield.grid_size * _main.runtime.battlefield.cell_size)
		t.that(is_equal_approx(float(field.outer_radius), map_size * 0.45),
			"E-B2 the restored field keeps the 45% radius")
	t.that(_main.runtime.battlefield.get_node_or_null("GravityFieldHint") != null,
		"E-B2 the restored field keeps the hint")

	await _advance_to(PREVIEW + 10)
	field = _main.runtime.gravity_field
	t.that(field != null and bool(field.announced), "E-B2 the preview fires at 350 s")
	var recorder = _main.runtime.war_review
	t.that(_has_event_phase(recorder, "event_preview", ""), "E-B2 the preview is in the war review")

	await _advance_to(APPLY + 10)
	field = _main.runtime.gravity_field
	t.that(field != null and bool(field.active), "E-B2 the field is active at 360 s")
	if field != null:
		t.that(_main.runtime.bullet_pool.gravity_field == field, "E-B2 the bullet pool receives the field")
		var inward: Vector2 = field.center + Vector2(float(field.outer_radius) * 0.5, 0.0)
		var tangent := Vector2(-0.6, 0.8)
		var turned: Vector2 = field.turn_direction(tangent, inward, 0.05)
		t.that(turned.distance_to(tangent) > 0.0001, "E-B2 the active field turns a bullet")
		t.that(float(field.strength_at(inward)) > 0.0, "E-B2 the field has strength inside the ring")
		t.that(float(field.strength_at(field.center + Vector2(float(field.outer_radius) * 1.2, 0.0))) == 0.0,
			"E-B2 the field is zero outside the radius")
	t.that(_has_event_phase(recorder, "event_apply", "start"), "E-B2 the start is in the war review")

	var active_payload: Dictionary = _read_payload()
	var active_valid: Dictionary = SaveGameCodec.validate_save_data(active_payload)
	t.that(not active_valid.has("_invalid_reason"),
		"E-B2 the active save validates: %s" % str(active_valid.get("_invalid_reason", "")))
	if not active_payload.is_empty():
		var bad_radius: Dictionary = active_payload.duplicate(true)
		bad_radius["gravity_lens"]["outer_radius"] = float(bad_radius["gravity_lens"]["outer_radius"]) * 0.66
		t.that(SaveGameCodec.validate_save_data(bad_radius).has("_invalid_reason"),
			"E-B2 the Codec rejects a non-45% radius")
		var bad_center: Dictionary = active_payload.duplicate(true)
		var center_values: Array = bad_center["gravity_lens"]["center"]
		center_values[0] = float(center_values[0]) + 1.0
		bad_center["gravity_lens"]["center"] = center_values
		t.that(SaveGameCodec.validate_save_data(bad_center).has("_invalid_reason"),
			"E-B2 the Codec rejects an off-center field")
	var saved_active: Dictionary = _main._save_game_progress()
	t.that(bool(saved_active.get("ok", false)), "E-B2 the active save succeeds")
	_main._continue_saved_game()
	await _wait_restore()
	field = _main.runtime.gravity_field
	t.that(field != null and bool(field.active), "E-B2 the field stays active after restore")
	recorder = _main.runtime.war_review
	# F2: with the decoupled fire pipeline this seed no longer eliminates a
	# faction inside the window on its own, so the fixture creates the controlled
	# end. The contract under test - a war end inside the window terminates the
	# field early - is unchanged.
	await _advance_to(END - 300)
	for faction in [1, 2, 3]:
		for entity_id in _main.runtime.turret_roster.live_ids(faction):
			var turret = _main.runtime.turret_roster.entity(entity_id)
			if turret != null and is_instance_valid(turret):
				turret.take_damage(99999)
	_main.win_check_timer = 0.0
	var window_guard: int = 0
	while not _main.is_game_over and window_guard < 120:
		window_guard += 1
		await physics_frame
	t.that(_main.is_game_over, "E-B2 the controlled end is reached inside the window")
	field = _main.runtime.gravity_field
	t.that(field != null and bool(field.terminated_early), "E-B2 the field terminates early")
	t.that(field != null and not bool(field.ended), "E-B2 early termination is not a natural end")
	if field != null:
		t.eq(int(field.terminated_tick), int(_main.match_tick),
			"E-B2 the termination tick is the authoritative end")
		t.that(int(field.terminated_tick) >= APPLY and int(field.terminated_tick) < END,
			"E-B2 early termination stays inside 360-405 s")
	t.eq(_count_phase(recorder, "event_apply", "start"), 1, "E-B2 start is recorded once")
	t.eq(_count_phase(recorder, "event_apply", "end"), 1, "E-B2 end is recorded once")
	t.eq(_end_reason(recorder), "war_end", "E-B2 the end reason is the war end")
	t.eq(_count_end_reason(recorder, "natural"), 0, "E-B2 no natural end is invented")

	# The early termination has to survive a real save/restore round trip: the
	# Codec used to accept it but the restore path rejected it as a missed start.
	var saved_terminated: Dictionary = _main._save_game_progress()
	t.that(bool(saved_terminated.get("ok", false)), "E-B2 the terminated save succeeds")
	var terminated_payload: Dictionary = _read_payload()
	var terminated_valid: Dictionary = SaveGameCodec.validate_save_data(terminated_payload)
	t.that(not terminated_valid.has("_invalid_reason"),
		"E-B2 the Codec accepts an early-terminated save: %s"
			% str(terminated_valid.get("_invalid_reason", "")))
	if not terminated_payload.is_empty():
		t.that(bool(terminated_payload.get("gravity_lens", {}).get("terminated_early", false)),
			"E-B2 the terminated save keeps the flag")
		var shifted: Dictionary = terminated_payload.duplicate(true)
		shifted["gravity_lens"]["terminated_tick"] = int(shifted["gravity_lens"]["terminated_tick"]) - 30
		t.that(SaveGameCodec.validate_save_data(shifted).has("_invalid_reason"),
			"E-B2 the Codec rejects a termination tick that is not the save tick")
		var no_window: Dictionary = terminated_payload.duplicate(true)
		no_window["gravity_lens"]["preview_tick"] = -1
		no_window["gravity_lens"]["apply_tick"] = -1
		no_window["gravity_lens"]["end_tick"] = -1
		t.that(SaveGameCodec.validate_save_data(no_window).has("_invalid_reason"),
			"E-B2 the Codec rejects a termination without a window")
		var still_running: Dictionary = terminated_payload.duplicate(true)
		still_running["is_game_over"] = false
		still_running["match_finished"] = false
		t.that(SaveGameCodec.validate_save_data(still_running).has("_invalid_reason"),
			"E-B2 the Codec rejects a termination in a war that is still running")
	_main._continue_saved_game()
	await _wait_restore()
	field = _main.runtime.gravity_field
	t.that(field != null and bool(field.terminated_early),
		"E-B2 the restored field keeps the early termination")
	t.that(field != null and not bool(field.active) and not bool(field.ended),
		"E-B2 the restored field is neither active nor naturally ended")
	t.that(_main.runtime.bullet_pool.gravity_field == null,
		"E-B2 the restore does not re-enable the ended field")
	recorder = _main.runtime.war_review
	t.eq(_count_phase(recorder, "event_apply", "end"), 1,
		"E-B2 the restore does not record a second end")
	t.eq(_count_end_reason(recorder, "natural"), 0,
		"E-B2 the restore does not invent a natural end")


func _test_banners(t: TestAssert) -> void:
	# The lab picks an event on purpose, so its banner may name it. The formal
	# random war keeps the draw secret until the preview.
	var gravity := {"rule_preset": "dynamic", "event_id": FormalMatchConfigScript.EVENT_GRAVITY_LENS,
		"play_mode": "lab"}
	t.that(_main._formal_banner_subtitle(gravity).contains("引力透镜"),
		"E-B2 the lab gravity banner names the lens")
	var industrial := {"rule_preset": "dynamic", "event_id": FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
		"play_mode": "lab"}
	t.that(_main._formal_banner_subtitle(industrial).contains("全民工业化"),
		"E-B2 the lab industrialization banner names the event")
	var central := {"rule_preset": "dynamic", "event_id": FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE,
		"play_mode": "lab"}
	t.that(_main._formal_banner_subtitle(central).contains("中央崩塌"),
		"E-B2 the lab central banner keeps the collapse")
	var formal := {"rule_preset": "dynamic", "event_id": FormalMatchConfigScript.EVENT_GRAVITY_LENS,
		"play_mode": "spectate", "event_pool_version": FormalMatchConfigScript.EVENT_POOL_VERSION}
	var formal_subtitle: String = _main._formal_banner_subtitle(formal)
	t.that(not formal_subtitle.contains("引力透镜"),
		"E-B2 the formal start banner does not leak the drawn event")
	t.that(formal_subtitle.contains("预告时揭晓"),
		"E-B2 the formal start banner says the event is revealed later")


func _test_natural_end(t: TestAssert) -> void:
	await _start(60)
	await _advance_to(END + 30)
	var field = _main.runtime.gravity_field
	t.that(not _main.is_game_over, "E-B2 the controlled 60x60 match reaches 405 s")
	t.that(field != null and bool(field.ended), "E-B2 the field ends naturally at 405 s")
	t.that(field != null and not bool(field.terminated_early),
		"E-B2 the natural end is not an early termination")
	if field != null:
		t.eq(int(field.terminated_tick), -1, "E-B2 a natural end has no termination tick")
	var recorder = _main.runtime.war_review
	t.eq(_count_phase(recorder, "event_apply", "end"), 1, "E-B2 the natural end is recorded once")
	t.eq(_end_reason(recorder), "natural", "E-B2 the natural end reason is natural")

	# A natural end inside a running war must also survive save/restore.
	var saved_natural: Dictionary = _main._save_game_progress()
	t.that(bool(saved_natural.get("ok", false)), "E-B2 the natural-end save succeeds")
	var natural_payload: Dictionary = _read_payload()
	var natural_valid: Dictionary = SaveGameCodec.validate_save_data(natural_payload)
	t.that(not natural_valid.has("_invalid_reason"),
		"E-B2 the Codec accepts a naturally ended save: %s"
			% str(natural_valid.get("_invalid_reason", "")))
	_main._continue_saved_game()
	await _wait_restore()
	field = _main.runtime.gravity_field
	t.that(field != null and bool(field.ended) and not bool(field.active),
		"E-B2 the restored natural end stays ended")
	t.that(_main.runtime.bullet_pool.gravity_field == null,
		"E-B2 the restored natural end is not re-enabled")
	recorder = _main.runtime.war_review
	t.eq(_count_phase(recorder, "event_apply", "end"), 1,
		"E-B2 the restore does not record a second natural end")


func _test_exact_end_tick(t: TestAssert) -> void:
	# The scheduler must finish on the exact 405 s tick, not only one tick later.
	var field = GravityFieldScript.new()
	t.that(field.setup(Vector2(240.0, 240.0), 216.0, 12.0, 1.0), "E-B2 the probe field is assembled")
	t.that(field.configure_window(PREVIEW, APPLY, END), "E-B2 the probe window is accepted")
	field.tick_window(PREVIEW)
	field.tick_window(APPLY)
	field.tick_window(END - 1)
	t.that(bool(field.active), "E-B2 the field is still active one tick before 405 s")
	var result: Dictionary = field.tick_window(END)
	t.that(bool(result.get("ended", false)), "E-B2 the scheduler completes on the exact 405 s tick")
	t.that(bool(field.ended) and not bool(field.active) and not bool(field.terminated_early),
		"E-B2 the exact boundary is a natural end")
	var exact_state: Dictionary = field.export_state()
	t.that(bool(GravityFieldScript.validate_state(exact_state, END).get("ok", false)),
		"E-B2 the exact-boundary state validates at its own tick")
	# A save that already passed 405 s cannot claim the war ended early.
	var late_claim: Dictionary = exact_state.duplicate(true)
	late_claim["ended"] = false
	late_claim["terminated_early"] = true
	late_claim["terminated_tick"] = END - 60
	t.that(not bool(GravityFieldScript.validate_state(late_claim, END + 30).get("ok", true)),
		"E-B2 a save past 405 s cannot claim an early termination")
	# And an early termination is never valid without a window to end.
	var no_window: Dictionary = exact_state.duplicate(true)
	no_window["ended"] = false
	no_window["terminated_early"] = true
	no_window["terminated_tick"] = END - 60
	no_window["preview_tick"] = -1
	no_window["apply_tick"] = -1
	no_window["end_tick"] = -1
	t.that(not bool(GravityFieldScript.validate_state(no_window, -1).get("ok", true)),
		"E-B2 a termination without a window is rejected")


func _test_exact_end_at_main(t: TestAssert) -> void:
	# The war ends on the exact 405 s tick. The event must complete naturally at
	# that boundary instead of being marked as an early termination.
	await _start(60)
	await _advance_to(END - 1000)
	await _step_to(END)
	t.eq(int(_main.match_tick), END, "E-B2 the match is stopped on the 405 s tick")
	for faction in [1, 2, 3]:
		# F2: formal AI factions reach the aux-build stage earlier now, so killing
		# only the primary turret no longer eliminates a faction. Kill every live
		# turret of the faction.
		for entity_id in _main.runtime.turret_roster.live_ids(faction):
			var turret = _main.runtime.turret_roster.entity(entity_id)
			if turret != null and is_instance_valid(turret):
				turret.take_damage(99999)
	await process_frame
	_main.win_check_timer = 0.0
	var guard: int = 0
	while not _main.is_game_over and guard < 120:
		guard += 1
		await physics_frame
	t.that(_main.is_game_over, "E-B2 the war ends on the 405 s boundary")
	t.eq(int(_main.match_tick), END, "E-B2 the war ends exactly at 405 s")
	var field = _main.runtime.gravity_field
	t.that(field != null and bool(field.ended), "E-B2 the event ends naturally at the boundary")
	t.that(field != null and not bool(field.terminated_early),
		"E-B2 the boundary end is not an early termination")
	var recorder = _main.runtime.war_review
	t.eq(_count_phase(recorder, "event_apply", "end"), 1, "E-B2 the boundary end is recorded once")
	t.eq(_end_reason(recorder), "natural", "E-B2 the boundary end reason is natural")
	t.eq(_count_end_reason(recorder, "war_end"), 0, "E-B2 no war-end termination is invented")


func _test_pre_window_ends(t: TestAssert) -> void:
	await _start()
	await _advance_to(PREVIEW - 1000)
	for faction in [1, 2, 3]:
		# F2: formal AI factions reach the aux-build stage earlier now, so killing
		# only the primary turret no longer eliminates a faction. Kill every live
		# turret of the faction.
		for entity_id in _main.runtime.turret_roster.live_ids(faction):
			var turret = _main.runtime.turret_roster.entity(entity_id)
			if turret != null and is_instance_valid(turret):
				turret.take_damage(99999)
	await process_frame
	t.that(_main.is_game_over, "E-B2 the pre-preview controlled end is reached")
	var field = _main.runtime.gravity_field
	t.that(field != null and not bool(field.announced) and not bool(field.active)
		and not bool(field.terminated_early) and not bool(field.ended),
		"E-B2 an end before 350 s leaves the event unannounced")
	var recorder = _main.runtime.war_review
	t.eq(_count_phase(recorder, "event_preview", ""), 0, "E-B2 no preview is recorded before 350 s")
	t.eq(_count_phase(recorder, "event_apply", "end"), 0, "E-B2 no end is recorded before the window")

	await _start()
	await _advance_to(PREVIEW + 60)
	for faction in [1, 2, 3]:
		# F2: formal AI factions reach the aux-build stage earlier now, so killing
		# only the primary turret no longer eliminates a faction. Kill every live
		# turret of the faction.
		for entity_id in _main.runtime.turret_roster.live_ids(faction):
			var turret = _main.runtime.turret_roster.entity(entity_id)
			if turret != null and is_instance_valid(turret):
				turret.take_damage(99999)
	await process_frame
	t.that(_main.is_game_over, "E-B2 the announced-only controlled end is reached")
	field = _main.runtime.gravity_field
	t.that(field != null and bool(field.announced) and not bool(field.active)
		and not bool(field.terminated_early) and not bool(field.ended),
		"E-B2 an end between 350 and 360 s leaves the field pending")
	recorder = _main.runtime.war_review
	t.eq(_count_phase(recorder, "event_apply", "start"), 0, "E-B2 no start is recorded before 360 s")
	t.eq(_count_phase(recorder, "event_apply", "end"), 0, "E-B2 no end is recorded before the field starts")


func _end_reason(recorder) -> String:
	if recorder == null:
		return ""
	for entry in recorder.records:
		if str(entry.get("kind", "")) != "event_apply":
			continue
		var payload: Dictionary = entry.get("payload", {})
		if str(payload.get("event", "")) == "gravity_lens" and str(payload.get("phase", "")) == "end":
			return str(payload.get("reason", ""))
	return ""


func _count_end_reason(recorder, reason: String) -> int:
	if recorder == null:
		return 0
	var count: int = 0
	for entry in recorder.records:
		if str(entry.get("kind", "")) != "event_apply":
			continue
		var payload: Dictionary = entry.get("payload", {})
		if str(payload.get("event", "")) == "gravity_lens" and str(payload.get("phase", "")) == "end" \
			and str(payload.get("reason", "")) == reason:
			count += 1
	return count


func _read_payload() -> Dictionary:
	var result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	return result.get("data", {}) if result is Dictionary else {}


func _has_event_phase(recorder, kind: String, phase: String) -> bool:
	return _count_phase(recorder, kind, phase) > 0


func _count_phase(recorder, kind: String, phase: String) -> int:
	if recorder == null:
		return 0
	var count: int = 0
	for entry in recorder.records:
		if str(entry.get("kind", "")) != kind:
			continue
		var payload: Dictionary = entry.get("payload", {})
		if str(payload.get("event", "")) != "gravity_lens":
			continue
		if phase != "" and str(payload.get("phase", "")) != phase:
			continue
		count += 1
	return count


func _start(grid: int = GRID) -> void:
	await _dispose_async(_main)
	_main = MainScene.new()
	_main.name = "Gravity_Main"
	_main.selected_grid_size = grid
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	_main.start_formal_match(_config(grid))
	await process_frame


func _advance_to(target: int) -> void:
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var guard: int = 0
	while int(_main.match_tick) < target and not _main.is_game_over and guard < 90000:
		guard += 1
		await physics_frame
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND


func _step_to(target: int) -> void:
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND
	var guard: int = 0
	while int(_main.match_tick) < target and not _main.is_game_over and guard < 6000:
		guard += 1
		await physics_frame


func _wait_restore() -> void:
	var wait: int = 0
	while wait < 1200:
		wait += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.3).timeout
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()
