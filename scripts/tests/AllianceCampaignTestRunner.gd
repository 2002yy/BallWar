extends "res://scripts/tests/PlayerUIRefactorTestRunner.gd"

# Exercise the actual command panel and save flow, including both directions
# of bargaining. Only advance match_tick explicitly for duration boundaries.
func _run() -> void:
	_t = TestAssert.new()
	for id in [MapRules.HEXAGON_6, MapRules.OCTAGON_8]:
		if await _boot(id, "command"):
			await _campaign()
		if await _boot(id, "command"):
			await _bargain()
		if await _boot(id, "command"):
			_manual()
	if await _boot(MapRules.CLASSIC_PLAINS, "command"):
		_t.that(not _main.get_diplomacy_proposal_terms(0, 1, 1, 2).ok, "no campaign on classic")
		_t.that(not _main.get_diplomacy_proposal_terms(0, 1, 0).ok, "classic keeps its price")
		var old: Dictionary = _main.runtime.diplomacy.export_state()
		old.erase("objective")
		_t.that(DiplomacyState.new(4).import_state(old, 4), "pre-campaign save still loads")
	await _dispose_main()
	_t.report("AllianceCampaignTest")
	quit(0 if _t.failures.is_empty() else 1)


func _roundtrip() -> void:
	var saved: Dictionary = _main._save_game_progress()
	_t.that(saved.get("ok", false), "campaign save")
	var disk: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(SLOT))
	_t.that(disk.ok and disk.integrity_ok, "campaign disk integrity")
	var checked := SaveGameCodec.validate_save_data(disk.data)
	_t.that(not checked.has("_invalid_reason"), "campaign codec %s" % checked.get("_invalid_reason", ""))
	var old = _main.runtime.battlefield
	_main._continue_saved_game()
	for i in 1200:
		await process_frame
		if not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
	_t.that(_main.runtime.battlefield != old and not _main.is_simulation_frozen(), "restored a new battlefield")
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))


func _campaign() -> void:
	var initial: Dictionary = _main.runtime.battlefield.owner_counts.duplicate()
	for foe in [-2, 0, 1, 8]:
		_t.that(not _main.propose_alliance(1, 0, 2, 1, foe).ok, "invalid common foe")
	_t.that(not _main.propose_alliance(1, 0, 2, 3, 2).ok, "invalid price tier")
	var offer: Dictionary = _main.propose_alliance(1, 0, 2, 1, 3)
	_t.that(offer.pending and initial == _main.runtime.battlefield.owner_counts, "no transfer before acceptance")
	await _roundtrip()
	var pending: Dictionary = _main.get_diplomacy_pending_terms(1, 0)
	_t.eq(pending.get("objective", -1), 3, "pending target survived restore")
	var result: Dictionary = _main.respond_alliance(1, 0, true, 1)
	_t.that(result.accepted, "original terms settled")
	if not result.accepted:
		return
	var d: DiplomacyState = _main.runtime.diplomacy
	var start := d.alliance_started_tick[0]
	_t.that(not d.can_betray(0, start + 899) and not d.can_betray(1, start + 899), "bilateral lock")
	_t.that(d.can_betray(0, start + 900) and d.can_betray(1, start + 900), "lock ends at 15 seconds")
	var living: Array = []
	living.resize(d.faction_count)
	living.fill(true)
	living[3] = false
	_t.that(not d.validate_against_match(start, living).ok, "dead objective rejected")
	var corrupt := d.export_state()
	corrupt.objective[0] = 4
	_t.that(not DiplomacyState.validate_state(corrupt).ok, "inconsistent goals rejected")
	await _roundtrip()
	d = _main.runtime.diplomacy
	_t.that(d.objective[0] == 3 and d.objective[1] == 3 and d.alliance_started_tick[1] == start, "restored treaty and clock")
	_main.match_tick = start + 36
	_main._tick_diplomacy()
	_t.eq(d.orders.size(), 2, "two guns receive orders")
	for side in [0, 1]:
		var gun = _main.runtime.turrets[side]
		gun._physics_process(0.0)
		var dir: Vector2 = _main.runtime.turrets[3].global_position - gun.global_position
		_t.that(absf(Vector2.RIGHT.rotated(gun.rotation).angle_to(dir)) < 0.08, "real barrel aimed at foe")
	_main.match_tick = start + 120
	_main._tick_diplomacy()
	_t.that(d.orders.is_empty() and d.has_ally(0), "return to sweep while still allied")
	_main.match_tick = start + 360
	_main._tick_diplomacy()
	_t.eq(d.orders.size(), 2, "next salvo")
	_main.match_tick = start + 3600
	_main._tick_diplomacy()
	_t.that(not d.has_ally(1) and d.betrayal_count[1] == 0 and d.orders.is_empty(), "peaceful expiry")
	_t.that(d.proposal_blocked(1, 0, _main.match_tick) and d.proposal_blocked(0, 1, _main.match_tick), "renewal delay")


func _bargain() -> void:
	var field = _main.runtime.battlefield
	var before: int = field.owner_counts[0]
	var panel = _panel()
	var rich: Dictionary = _main.propose_alliance(1, 0, 2, 2, 3)
	panel._on_expand_pressed()
	panel._refresh()
	for i in 4:
		await process_frame
	_t.that(panel._incoming_btn.is_visible_in_tree(), "in-panel proposal shortcut")
	panel._incoming_btn.pressed.emit()
	for i in 5:
		await process_frame
	for button in [panel._diplomacy_accept_btn, panel._counter_btn, panel._diplomacy_reject_btn]:
		_t.that(button.is_visible_in_tree() and button.get_global_rect().end.x <= 1280, "reply visible: %s %s" % [button.text, button.get_global_rect()])
	panel._refresh()
	_t.that(rich.pending and panel._counter_btn.visible and panel._diplomacy_terms_label.text.contains("合围"), "incoming terms")
	# A transient hide cancels held mouse presses even if the final state is visible.
	var changes: Array = []
	panel._counter_btn.visibility_changed.connect(func(): changes.append(true))
	panel._refresh()
	_t.that(changes.is_empty(), "refresh keeps counter continuously visible")
	panel._counter_btn.emit_signal("pressed")
	_t.that(field.owner_counts[0] == before and not _main.runtime.diplomacy.has_pending_for(0), "failed counter loses original bid but no land")
	var other: int = _main.runtime.faction_count - 1
	var low: Dictionary = _main.propose_alliance(other, 0, 2, 0, 3)
	_t.that(low.pending and low.cells < rich.cells, "distinct prices")
	panel._refresh()
	panel._counter_btn.emit_signal("pressed")
	_t.eq(field.owner_counts[0], before + ceili(low.cells * 1.5), "accepted counter transfers exact price")
	_t.eq(_main.runtime.diplomacy.ally_of(0), other, "counter signs treaty")
	_kill_faction(3)
	_t.that(not _main.runtime.diplomacy.has_ally(0) and _main.runtime.diplomacy.objective[other] < 0, "defeated foe ends pact")


func _manual() -> void:
	var panel = _panel()
	panel._on_tab_pressed("diplomacy")
	panel._foe_choice.select(4)
	panel._price_choice.select(2)
	panel._on_terms_changed(2)
	_t.that(not panel._offer_cells.is_empty(), "quote highlights actual cells")
	panel._offer_cells = [Vector2i(-1, -1)]
	panel._diplomacy_propose_btn.emit_signal("button_down")
	panel._refresh()
	panel._diplomacy_propose_btn.emit_signal("pressed")
	_t.that(not _main.runtime.diplomacy.has_ally(0) and panel._reply.contains("确认"), "changed border requires new confirmation")
	panel._diplomacy_propose_btn.emit_signal("pressed")
	var d: DiplomacyState = _main.runtime.diplomacy
	_t.that(d.objective[0] == 3 and d.ally_of(0) == 1, "human sends joint proposal")
	_t.that(not _main.betray_alliance(0, 1).ok, "human cannot break early")
	_main.match_tick += 901
	_main._tick_diplomacy()
	_t.that(_main.betray_alliance(0, 1).ok and d.betrayal_count[0] == 1 and d.objective[1] == -1, "betrayal clears campaign and costs reputation")
