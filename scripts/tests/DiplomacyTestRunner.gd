extends SceneTree

# D1 diplomacy: dynamic-faction DiplomacyState, bilateral land-compensation
# proposals, acceptance/rejection/expiry, receiver betrayal protection,
# initiator betrayal without land return, ally immunity (cells/turrets/blast),
# AI evaluation, elimination/forced dissolution, save/restore and codec.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const GRID: int = 40
const SEED: int = 20002
const STEP: float = 1.0 / 60.0

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[DiplomacyTest] dynamic state, land deal, protection, betrayal, immunity, save")
	_test_state_dynamic_unit(t)
	_test_ai_scoring_unit(t)
	await _test_terms_and_proposal_flow(t)
	await _test_accept_revalidation(t)
	await _test_rejection_expiry_and_ai_accept(t)
	await _test_ally_immunity_and_betrayal(t)
	await _test_save_restore_and_codec(t)
	await _test_save_match_constraints(t)
	await _test_ai_proposal_initiative(t)
	await _test_ai_cooldown_and_balance(t)
	await _test_final_two_permanent_rule(t)
	await _test_elimination_forced_dissolve(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("DiplomacyTest")
	quit(0 if t.failures.is_empty() else 1)


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.12).timeout
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()


func _config(play_mode: String = "lab", human_faction: int = 0, controllers: Array = [1, 1, 1, 1]) -> Dictionary:
	return FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _start(play_mode: String = "lab", human_faction: int = 0, controllers: Array = [1, 1, 1, 1]) -> bool:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "Diplomacy_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var ok: bool = _main.start_formal_match(_config(play_mode, human_faction, controllers))
	await process_frame
	if ok and play_mode == "lab":
		# Formal lab does not auto-enable the ledger; D1 tests count diplomacy events.
		_main.enable_war_review()
	return ok


func _wait_restore() -> void:
	var guard: int = 0
	while guard < 1200:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame


func _kill_faction(faction_id: int) -> void:
	for entity_id in _main.runtime.turret_roster.live_ids(faction_id):
		var turret = _main.runtime.turret_roster.entity(entity_id)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)


func _place_bullet_on_cell(bullet, cell: Vector2i) -> void:
	var bf = _main.runtime.battlefield
	var local: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5)) * float(bf.cell_size)
	bullet.global_position = bf.to_global(local)


func _find_owned_cell(faction_id: int) -> Vector2i:
	var bf = _main.runtime.battlefield
	for x in range(bf.grid_size):
		for y in range(bf.grid_size):
			if int(bf.owners[x][y]) == faction_id:
				return Vector2i(x, y)
	return Vector2i(-1, -1)


func _war_review_count(phase: String) -> int:
	if _main.runtime.war_review == null:
		return 0
	var count: int = 0
	for entry in _main.runtime.war_review.records:
		if str(entry.get("kind", "")) == "diplomacy" and str(entry.get("payload", {}).get("phase", "")) == phase:
			count += 1
	return count


# --- dynamic faction count unit tests --------------------------------------

func _test_state_dynamic_unit(t: TestAssert) -> void:
	var s4 = DiplomacyState.new(4)
	t.eq(s4.faction_count, 4, "D1 default state size is 4")
	t.eq(s4.ally.size(), 4, "D1 default ally array size 4")
	t.eq(s4.proposal_block_until.size(), 4, "D1 default block matrix size 4")
	var s6 = DiplomacyState.new(6)
	t.eq(s6.faction_count, 6, "D1 state supports 6 factions (M1 prep)")
	t.eq(s6.ally.size(), 6, "D1 6-faction ally array")
	t.eq(s6.proposal_block_until.size(), 6, "D1 6-faction block matrix")
	t.that(s6._valid_faction(5) and not s6._valid_faction(6), "D1 6-faction id bounds")
	var s8 = DiplomacyState.new(8)
	t.eq(s8.ally.size(), 8, "D1 state supports 8 factions (M1 prep)")
	t.eq(s8.proposal_block_until[7].size(), 8, "D1 8-faction block rows")
	t.eq(DiplomacyState.new(1).faction_count, DiplomacyState.MIN_FACTIONS, "D1 faction count clamps low")
	t.eq(DiplomacyState.new(99).faction_count, DiplomacyState.MAX_FACTIONS, "D1 faction count clamps high")

	# Alliance lifecycle on the 6-faction state with non-4 faction ids.
	t.that(s6.activate_alliance(0, 5, 100, 900), "D1 6-faction alliance activates")
	t.that(s6.are_allies(0, 5) and s6.are_allies(5, 0), "D1 alliance is symmetric")
	t.that(not s6.are_allies(0, 0), "D1 faction is not its own ally")
	t.eq(s6.ally_of(5), 0, "D1 ally_of returns partner")
	t.that(s6.is_initiator(0) and s6.is_receiver(5), "D1 initiator/receiver roles")
	t.eq(s6.protection_end_tick[5], 1000, "D1 receiver protection end tick is absolute")
	t.that(not s6.can_betray(5, 500), "D1 receiver cannot betray inside protection")
	t.that(s6.can_betray(5, 1000), "D1 receiver may betray at protection end")
	t.that(s6.can_betray(0, 100), "D1 initiator may betray immediately")
	var blocked: Dictionary = s6.break_alliance(5, 200, true, 1200)
	t.that(not bool(blocked.get("ok", true)), "D1 receiver betrayal refused during protection")
	t.eq(str(blocked.get("reason", "")), "protection", "D1 protection refusal reason")
	t.that(s6.are_allies(0, 5), "D1 refused betrayal keeps the alliance")
	var broke: Dictionary = s6.break_alliance(0, 200, true, 1200)
	t.that(bool(broke.get("ok", false)) and bool(broke.get("betrayed", false)), "D1 initiator betrayal succeeds inside protection")
	t.eq(int(broke.get("partner", -1)), 5, "D1 betrayal returns former partner")
	t.that(not s6.has_ally(0) and not s6.has_ally(5), "D1 betrayal clears both sides")
	t.eq(int(s6.betrayal_count[0]), 1, "D1 betrayer credit count increments")
	t.eq(int(s6.betrayal_count[5]), 0, "D1 victim credit count unchanged")
	t.eq(int(s6.proposal_block_until[0][5]), 1400, "D1 betrayer cannot re-propose to victim until block tick")
	t.that(s6.proposal_blocked(0, 5, 1399) and not s6.proposal_blocked(0, 5, 1400), "D1 betrayal block window")
	t.that(not s6.proposal_blocked(5, 0, 1399), "D1 block is directed at the betrayer side")

	# Protection expiry clears the timer and returns the receiver.
	t.that(s6.add_pending(1, 4, 500, [Vector2i(1, 1)]), "D1 pending proposal before second alliance")
	t.that(s6.activate_alliance(1, 5, 300, 60), "D1 second alliance on 6-faction state")
	t.eq(s6.expire_protections(359).size(), 0, "D1 protection not expired before tick")
	var expired: Array = s6.expire_protections(360)
	t.eq(expired, [5], "D1 protection expiry reports receiver")
	t.eq(int(s6.protection_end_tick[5]), 0, "D1 expired protection clears absolute tick")
	t.that(s6.can_betray(5, 360), "D1 receiver may betray after expiry")

	# Elimination clears alliance/pending without blame/land inheritance.
	var former: int = s6.on_faction_eliminated(1)
	t.eq(former, 5, "D1 elimination returns former ally")
	t.that(not s6.has_ally(5), "D1 elimination frees survivor")
	t.eq(int(s6.betrayal_count[1]), 0, "D1 elimination is not betrayal")
	t.eq(s6.pending.size(), 0, "D1 elimination clears stale pending proposals")

	# Pending proposals are bilateral, dynamic and validated.
	var p6 = DiplomacyState.new(6)
	t.that(p6.add_pending(4, 5, 1000, [Vector2i(2, 3), Vector2i(4, 5)]), "D1 6-faction pending proposal accepted")
	t.that(not p6.add_pending(0, 4, 1000, [Vector2i(1, 1)]), "D1 pending proposal rejects a faction already involved")
	t.that(not p6.add_pending(0, 1, 1000, []), "D1 pending proposal rejects empty land")
	t.eq(p6.expire_pending(999).size(), 0, "D1 pending not expired early")
	var exp: Array = p6.expire_pending(1000)
	t.eq(exp.size(), 1, "D1 pending proposal expires at expiry tick")
	t.eq(p6.pending.size(), 0, "D1 expiry removes pending proposal")

	# Compensation scales with territory size ratio, not a fixed cell count.
	t.eq(DiplomacyState.compensation_cell_count(400, 400, 100), 8, "D1 even 400/400 pays base 2% = 8 cells")
	t.eq(DiplomacyState.compensation_cell_count(800, 400, 100), 32, "D1 stronger proposer pays ratio-scaled 32 cells")
	t.eq(DiplomacyState.compensation_cell_count(200, 800, 100), 2, "D1 weaker proposer pays less")
	t.eq(DiplomacyState.compensation_cell_count(400, 400, 3), 3, "D1 compensation caps at eligible border cells")
	t.eq(DiplomacyState.compensation_cell_count(1, 400, 10), 0, "D1 proposer cannot give away its last cell")
	t.eq(DiplomacyState.compensation_cell_count(400, 400, 0), 0, "D1 no border cells means no compensation")

	# Export/validate/import round trip on 6- and 8-faction states.
	s6.activate_alliance(1, 5, 400, 120)
	s6.add_pending(2, 4, 1300, [Vector2i(7, 8)])
	var tail = DiplomacyState.new(6)
	var exported: Dictionary = s6.export_state()
	t.eq(exported.get("faction_count"), 6, "D1 export records dynamic faction count")
	t.that(bool(DiplomacyState.validate_state(exported, 6).get("ok", false)), "D1 6-faction state validates")
	t.that(not bool(DiplomacyState.validate_state(exported, 8).get("ok", true)), "D1 expected faction count mismatch rejected")
	t.that(tail.import_state(exported, 6), "D1 6-faction state imports")
	t.eq(int(tail.ally[5]), 1, "D1 6-faction import keeps ally id 5")
	t.eq(int(tail.proposal_block_until[0][5]), 1400, "D1 import keeps block matrix")
	t.eq(int(tail.pending.size()), 1, "D1 import keeps pending proposals")
	t.eq(tail.pending[0]["cells"][0], Vector2i(7, 8), "D1 import rebuilds pending Vector2i cells")
	var s8b = DiplomacyState.new(8)
	t.that(s8b.activate_alliance(3, 7, 10, 60), "D1 8-faction high-id alliance")
	t.that(bool(DiplomacyState.validate_state(s8b.export_state(), 8).get("ok", false)), "D1 8-faction state validates")

	# Strict validation rejects corrupted diplomacy blocks.
	var bad_sym: Dictionary = exported.duplicate(true)
	bad_sym["ally"][4] = 2
	t.that(not bool(DiplomacyState.validate_state(bad_sym).get("ok", true)), "D1 validation rejects asymmetric alliance")
	var bad_init: Dictionary = exported.duplicate(true)
	bad_init["initiator"][5] = 99
	t.that(not bool(DiplomacyState.validate_state(bad_init).get("ok", true)), "D1 validation rejects invalid initiator id")
	var bad_protect: Dictionary = exported.duplicate(true)
	bad_protect["protection_end_tick"][1] = 999
	t.that(not bool(DiplomacyState.validate_state(bad_protect).get("ok", true)), "D1 validation rejects protection on initiator")
	var bad_count: Dictionary = exported.duplicate(true)
	bad_count["faction_count"] = 9
	t.that(not bool(DiplomacyState.validate_state(bad_count).get("ok", true)), "D1 validation rejects faction_count > 8")
	var bad_pending_ally: Dictionary = exported.duplicate(true)
	bad_pending_ally["pending"][0]["proposer"] = 1
	bad_pending_ally["pending"][0]["target"] = 4
	t.that(not bool(DiplomacyState.validate_state(bad_pending_ally).get("ok", true)), "D1 validation rejects pending with allied faction")
	var bad_cells: Dictionary = exported.duplicate(true)
	bad_cells["pending"][0]["cells"] = [[1, 1], [1, 1]]
	t.that(not bool(DiplomacyState.validate_state(bad_cells).get("ok", true)), "D1 validation rejects duplicate pending cells")
	var bad_version: Dictionary = exported.duplicate(true)
	bad_version["version"] = 2
	t.that(not bool(DiplomacyState.validate_state(bad_version).get("ok", true)), "D1 validation rejects wrong version")


func _test_ai_scoring_unit(t: TestAssert) -> void:
	var healthy_reject: Dictionary = DiplomacyAI.evaluate_proposal(400, 400, 1.0, 0, true, 8, 0, -1)
	t.that(not bool(healthy_reject.get("accept", true)), "D1 AI rejects low-value proposal between healthy peers")
	var weak_accept: Dictionary = DiplomacyAI.evaluate_proposal(400, 400, 0.35, -30, true, 8, 0, -1)
	t.that(bool(weak_accept.get("accept", false)), "D1 AI accepts when threatened plus land compensation")
	var betrayal_reject: Dictionary = DiplomacyAI.evaluate_proposal(400, 400, 0.35, -30, true, 8, 3, -1)
	t.that(not bool(betrayal_reject.get("accept", true)), "D1 AI trust penalty rejects a repeat betrayer")
	t.that(float(betrayal_reject.get("score", 0.0)) < float(weak_accept.get("score", 0.0)), "D1 betrayal history lowers score")
	var big_land: Dictionary = DiplomacyAI.evaluate_proposal(400, 400, 1.0, 0, true, 15, 0, -1)
	var small_land: Dictionary = DiplomacyAI.evaluate_proposal(400, 400, 1.0, 0, true, 8, 0, -1)
	t.that(float(big_land.get("score", 0.0)) > float(small_land.get("score", 0.0)), "D1 more land compensation raises AI score")
	var stronger: Dictionary = DiplomacyAI.evaluate_proposal(1200, 400, 0.35, -30, true, 8, 0, -1)
	var weaker: Dictionary = DiplomacyAI.evaluate_proposal(300, 400, 0.35, -30, true, 8, 0, -1)
	t.that(float(stronger.get("score", 0.0)) < float(weaker.get("score", 0.0)), "D1 stronger proposer suffers domination penalty")
	var defense: Dictionary = DiplomacyAI.evaluate_proposal(400, 400, 0.35, -30, true, 8, 0, int(FactionAIState.Personality.DEFENSE))
	var assault: Dictionary = DiplomacyAI.evaluate_proposal(400, 400, 0.35, -30, true, 8, 0, int(FactionAIState.Personality.ASSAULT))
	t.that(float(defense.get("score", 0.0)) > float(assault.get("score", 0.0)), "D1 personality bias changes acceptance score")
	t.that(not bool(DiplomacyAI.evaluate_proposal(400, 400, 1.0, 0, true, 0, 0, -1).get("accept", true)), "D1 zero land offer is invalid")
	# Lightweight third-party threat: a clearly dominant third faction allows
	# balancing coalitions even between two healthy peers.
	var balanced: Dictionary = DiplomacyAI.evaluate_proposal(400, 400, 1.0, 0, true, 8, 0, -1, 1000)
	t.that(bool(balanced.get("accept", false)), "D1 dominant third party makes healthy peers accept balancing alliance")
	t.that(float(balanced.get("score", 0.0)) > float(healthy_reject.get("score", 0.0)), "D1 third-party threat raises acceptance score")
	var cooldown_bad = DiplomacyState.new(4)
	cooldown_bad.ai_proposal_cooldown_until[0] = 700
	cooldown_bad.set_ai_proposal_cooldown(1, 500)
	t.that(cooldown_bad.ai_proposal_cooling(0, 600) and not cooldown_bad.ai_proposal_cooling(0, 700), "D1 AI proposal cooldown window")


# --- border terms and bilateral proposal flow ------------------------------

func _test_terms_and_proposal_flow(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D1 lab formal match starts with four human controllers")
	if not ok:
		return
	t.that(_main.runtime.diplomacy != null, "D1 formal match owns diplomacy state")
	t.that(_main.runtime.bullet_pool.diplomacy == _main.runtime.diplomacy, "D1 bullet pool is bound to diplomacy")
	var terms: Dictionary = _main.get_diplomacy_proposal_terms(0, 1)
	t.that(bool(terms.get("ok", false)), "D1 adjacent factions have an initial proposal")
	t.gt(int(terms.get("count", 0)), 0, "D1 proposal requires positive land compensation")
	var cells: Array = terms.get("cells", [])
	t.eq(cells.size(), int(terms.get("count", -1)), "D1 chosen land cells match compensation count")
	var field = _main.runtime.battlefield
	var proposer_count_before: int = int(field.owner_counts.get(0, 0))
	var target_count_before: int = int(field.owner_counts.get(1, 0))
	for cell in cells:
		t.eq(int(field.owners[cell.x][cell.y]), 0, "D1 compensation cell belongs to the proposer")
	# Turret-occupied cells are excluded from the compensation pool.
	var border_before: Array[Vector2i] = _main._diplomacy_border_cells(0, 1)
	t.gt(border_before.size(), 0, "D1 blue/red border exists for turret exclusion test")
	var occupied_border: Vector2i = border_before[0]
	var blue_turret = _main.runtime.turrets.get(0)
	var old_turret_pos: Vector2 = blue_turret.global_position
	blue_turret.global_position = field.to_global((Vector2(occupied_border) + Vector2(0.5, 0.5)) * float(field.cell_size))
	var border_after: Array[Vector2i] = _main._diplomacy_border_cells(0, 1)
	t.that(not border_after.has(occupied_border), "D1 border scan excludes turret-occupied cell")
	t.eq(border_after.size(), border_before.size() - 1, "D1 turret removes exactly its border cell")
	var turret_cell_terms: Dictionary = _main.get_diplomacy_proposal_terms(0, 1)
	t.that(not (turret_cell_terms.get("cells", []) as Array).has(occupied_border),
		"D1 proposal terms never include a turret-occupied cell")
	blue_turret.global_position = old_turret_pos
	# Incoming proposal terms + human panel label show all four required values.
	var incoming: Dictionary = _main.propose_alliance(1, 0, int(FactionAIState.Controller.HUMAN))
	t.that(bool(incoming.get("pending", false)), "D1 incoming proposal waits for human 0")
	var incoming_terms: Dictionary = _main.get_diplomacy_pending_terms(1, 0)
	t.eq(int(incoming_terms.get("cells", 0)), int(incoming.get("cells", -1)), "D1 pending terms expose compensation cell count")
	t.eq(int(incoming_terms.get("protection_ticks", 0)), GameConfig.DIPLOMACY_PROTECTION_TICKS, "D1 pending terms expose protection period")
	var rem: int = int(incoming_terms.get("remaining_ticks", 0))
	t.that(rem > 0 and rem <= GameConfig.DIPLOMACY_PROPOSAL_EXPIRY_TICKS, "D1 pending terms expose remaining response ticks")
	var dev_panel = _main.find_child("FormalMatchPanel", true, false)
	t.that(dev_panel != null, "D1 formal lab creates formal panel")
	if dev_panel != null:
		dev_panel._refresh()
		var terms_label = dev_panel.get("_diplomacy_terms_label")
		t.that(terms_label != null and terms_label.visible, "D1 human-facing terms label is visible for incoming proposal")
		if terms_label != null:
			var ltext: String = str(terms_label.text)
			t.that(ltext.contains(GameConfig.faction_nickname(1)), "D1 terms label names proposer")
			t.that(ltext.contains("%d 格" % int(incoming_terms.get("cells", 0))), "D1 terms label shows compensation cells")
			t.that(ltext.contains("保护期 %d 秒" % int(round(float(GameConfig.DIPLOMACY_PROTECTION_TICKS) / 60.0))), "D1 terms label shows protection period")
			t.that(ltext.contains("剩余响应"), "D1 terms label shows remaining response time")
		var accept_btn = dev_panel.get("_diplomacy_accept_btn")
		t.that(accept_btn != null and str(accept_btn.text).contains("接受"), "D1 accept button stays available")
	var reject_incoming: Dictionary = _main.respond_alliance(1, 0, false, int(FactionAIState.Controller.HUMAN))
	t.that(bool(reject_incoming.get("ok", false)), "D1 incoming proposal rejected before main flow")
	t.that(not bool(_main.get_diplomacy_proposal_terms(0, 0).get("ok", true)), "D1 self-proposal rejected")
	t.eq(str(_main.get_diplomacy_proposal_terms(0, 0).get("reason", "")), "self", "D1 self-proposal reason")
	t.that(not bool(_main.get_diplomacy_proposal_terms(0, 3).get("ok", true)), "D1 non-adjacent diagonal factions have no border deal")
	t.eq(str(_main.get_diplomacy_proposal_terms(0, 3).get("reason", "")), "no_border", "D1 no-border reason")
	if dev_panel != null and dev_panel.get("_diplomacy_target") != null:
		var target_opt: OptionButton = dev_panel._diplomacy_target
		var idx3: int = target_opt.get_item_index(3)
		if idx3 >= 0:
			target_opt.select(idx3)
		dev_panel._refresh()
		t.that(bool(dev_panel._diplomacy_propose_btn.disabled), "M1-6B no-border proposal button disabled")
		t.that(str(dev_panel._diplomacy_propose_btn.tooltip_text).contains("无接壤边界"), "M1-6B no-border tooltip explains reason")
		t.that(dev_panel._diplomacy_terms_label.visible and str(dev_panel._diplomacy_terms_label.text).contains("无接壤边界"),
			"M1-6B no-border reason shown in panel")
		var idx1: int = target_opt.get_item_index(1)
		if idx1 >= 0:
			target_opt.select(idx1)
		dev_panel._refresh()

	# Propose pending: no land, no alliance until the target accepts.
	var propose_before: int = _war_review_count("propose")
	var propose: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	t.that(bool(propose.get("ok", false)) and bool(propose.get("pending", false)), "D1 proposal waits for human target")
	t.that(not bool(propose.get("accepted", true)), "D1 pending proposal is not accepted yet")
	t.eq(int(field.owner_counts.get(0, 0)), proposer_count_before, "D1 propose moves no land")
	t.eq(int(field.owner_counts.get(1, 0)), target_count_before, "D1 propose credits no land")
	t.that(not _main.runtime.diplomacy.are_allies(0, 1), "D1 propose creates no alliance")
	t.that(_main.runtime.diplomacy.pending_index(0, 1) >= 0, "D1 pending proposal recorded")
	t.eq(_war_review_count("propose"), propose_before + 1, "D1 war review records propose")
	# Only the target may answer and only its own actor may answer.
	var wrong_actor: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.AI))
	t.that(not bool(wrong_actor.get("ok", true)), "D1 wrong actor cannot answer for human target")
	t.that(_main.runtime.diplomacy.are_allies(0, 1) == false, "D1 refused response changes nothing")
	var accept: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(accept.get("ok", false)) and bool(accept.get("accepted", false)), "D1 target accepts proposal")
	var moved: int = int(accept.get("cells", 0))
	t.eq(moved, cells.size(), "D1 accepted proposal transfers the proposed cells")
	t.eq(int(field.owner_counts.get(0, 0)), proposer_count_before - moved, "D1 proposer loses compensation cells")
	t.eq(int(field.owner_counts.get(1, 0)), target_count_before + moved, "D1 receiver gains compensation cells")
	for cell in cells:
		t.eq(int(field.owners[cell.x][cell.y]), 1, "D1 transferred cell owner is receiver")
	var state = _main.runtime.diplomacy
	t.that(state.are_allies(0, 1), "D1 accept activates alliance symmetrically")
	t.eq(int(state.initiator[0]), 0, "D1 proposer recorded as initiator")
	t.eq(int(state.initiator[1]), 0, "D1 receiver points at initiator")
	t.eq(int(state.protection_end_tick[1]), _main.match_tick + GameConfig.DIPLOMACY_PROTECTION_TICKS,
		"D1 receiver protection end tick is absolute")
	t.eq(int(state.protection_end_tick[0]), 0, "D1 initiator has no protection block")
	t.eq(_war_review_count("accept"), 1, "D1 war review records accept")
	if dev_panel != null and dev_panel.get("_diplomacy_target") != null:
		var ally_opt: OptionButton = dev_panel._diplomacy_target
		var idx2: int = ally_opt.get_item_index(2)
		if idx2 >= 0:
			ally_opt.select(idx2)
		dev_panel._refresh()
		t.that(bool(dev_panel._diplomacy_propose_btn.disabled), "M1-6B has-ally proposal button disabled")
		t.that(dev_panel._diplomacy_terms_label.visible and str(dev_panel._diplomacy_terms_label.text).contains("你已有盟友"),
			"M1-6B has-ally reason shown in panel")
	# Max one ally and no duplicate pending.
	var third: Dictionary = _main.propose_alliance(0, 2, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(third.get("ok", true)), "D1 allied faction cannot propose another alliance")
	t.eq(str(third.get("reason", "")), "has_ally", "D1 has_ally refusal reason")
	var third2: Dictionary = _main.propose_alliance(2, 0, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(third2.get("ok", true)), "D1 cannot ally with an already allied faction")
	t.eq(str(third2.get("reason", "")), "has_ally", "D1 target has_ally refusal reason")
	# AI acceptance path (command mode: faction 1 AI) uses shared scoring.
	var ok_ai: bool = await _start("command", 0, [1, 2, 2, 2])
	t.that(ok_ai, "D1 command match starts for AI acceptance")
	if ok_ai:
		var t1 = _main.runtime.turrets.get(1)
		var max_hp: int = int(t1.max_health)
		t1.health = maxi(1, int(max_hp * 0.2))
		var propose_ai: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
		t.that(bool(propose_ai.get("ok", false)), "D1 AI-target proposal resolves immediately")
		t.that(bool(propose_ai.get("accepted", false)), "D1 weakened AI target accepts land compensation")
		t.that(_main.runtime.diplomacy.are_allies(0, 1), "D1 AI acceptance creates the alliance")
		t.that(not bool(propose_ai.get("pending", true)), "D1 AI-target proposal leaves no pending record")


func _test_rejection_expiry_and_ai_accept(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D1 rejection fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var blue_before: int = int(field.owner_counts.get(0, 0))
	var red_before: int = int(field.owner_counts.get(1, 0))
	var p: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	t.that(bool(p.get("pending", false)), "D1 fixture creates pending proposal")
	var reject: Dictionary = _main.respond_alliance(0, 1, false, int(FactionAIState.Controller.HUMAN))
	t.that(bool(reject.get("ok", false)) and not bool(reject.get("accepted", true)), "D1 target rejects proposal")
	t.eq(str(reject.get("reason", "")), "", "D1 human rejection has no AI reason")
	t.eq(_war_review_count("reject"), 1, "D1 war review records reject")
	t.eq(int(field.owner_counts.get(0, 0)), blue_before, "D1 rejection moves no land from proposer")
	t.eq(int(field.owner_counts.get(1, 0)), red_before, "D1 rejection moves no land to target")
	t.that(not _main.runtime.diplomacy.are_allies(0, 1), "D1 rejection creates no alliance")
	t.that(_main.runtime.diplomacy.pending_index(0, 1) < 0, "D1 rejection clears pending")
	# Proposal expiry on tick.
	var p2: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	t.that(bool(p2.get("ok", false)), "D1 re-proposal after rejection allowed")
	_main.runtime.diplomacy.pending[0]["expiry_tick"] = _main.match_tick - 1
	var late: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(late.get("ok", true)), "D1 expired proposal is rejected")
	t.eq(str(late.get("reason", "")), "expired", "D1 expired reason")
	t.eq(_war_review_count("proposal_expire"), 1, "D1 expiry is recorded in war review")
	t.that(not _main.runtime.diplomacy.are_allies(0, 1), "D1 expired proposal creates no alliance")
	# Tick-driven expiry path.
	var p3: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	t.that(bool(p3.get("ok", false)), "D1 third proposal allowed")
	_main.runtime.diplomacy.pending[0]["expiry_tick"] = _main.match_tick
	for i in range(2):
		await physics_frame
	t.eq(_main.runtime.diplomacy.pending.size(), 0, "D1 tick expiry removes pending proposal")
	t.gt(_war_review_count("proposal_expire"), 1, "D1 tick expiry records proposal_expire")


# --- ally immunity, protection, betrayal and land no-return -----------------

func _test_ally_immunity_and_betrayal(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D1 immunity fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	var state = _main.runtime.diplomacy
	var accept: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	t.that(bool(accept.get("pending", false)), "D1 immunity fixture proposes alliance")
	var resolved: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(resolved.get("accepted", false)), "D1 immunity fixture alliance accepted")
	var red_cell: Vector2i = _find_owned_cell(1)
	t.that(red_cell.x >= 0, "D1 red has owned cells")
	var red_turret = _main.runtime.turrets.get(1)
	# Blue bullet passes allied red cell without capture or fire loss.
	var b1 = pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, field, {}, 4)
	b1.spawn_frame = -1
	_place_bullet_on_cell(b1, red_cell)
	b1.step_tick(0.001)
	t.eq(int(field.owners[red_cell.x][red_cell.y]), 1, "D1 blue shell passes allied red cell without capture")
	t.eq(int(b1.remaining_fire), 4, "D1 passing ally cell spends no fire")
	t.that(bool(b1.is_active), "D1 shell stays active through allied territory")
	# Allied turret is neither damaged nor absorbing.
	var hp_before: int = int(red_turret.health)
	b1.target_turrets = {2: red_turret}
	b1.global_position = red_turret.global_position
	b1.turret_hit_check_timer = 0.0
	b1.step_tick(0.001)
	t.that(bool(b1.is_active), "D1 allied turret does not absorb the shell")
	t.eq(int(red_turret.health), hp_before, "D1 allied turret takes no damage")
	# Third-party (green) shell still captures red cell.
	var green_cell: Vector2i = _find_owned_cell(1)
	var b2 = pool.spawn_bullet(2, Vector2.ZERO, Vector2.RIGHT, field, {}, 1)
	b2.spawn_frame = -1
	_place_bullet_on_cell(b2, green_cell)
	b2.step_tick(0.001)
	t.eq(int(field.owners[green_cell.x][green_cell.y]), 2, "D1 third-party shell still captures red territory")
	# Blue cannot lucky-blast allied red cells: candidates exclude ally territory.
	var candidates: Array = _main._lucky_blast_candidates(0)
	var allied_in_candidates: bool = false
	for c in candidates:
		var owner: int = int(field.owners[c.x][c.y])
		if owner == 1:
			allied_in_candidates = true
			break
	t.that(not allied_in_candidates, "D1 lucky-blast candidates exclude allied territory")
	# Even a blast centered on the border skips allied territory inside its radius.
	var blast_center := Vector2i(19, 10)
	var red_in_radius: int = 0
	for dx in range(-2, 3):
		for dy in range(-2, 3):
			if dx * dx + dy * dy > 4:
				continue
			var c: Vector2i = blast_center + Vector2i(dx, dy)
			if field.is_inside(c) and int(field.owners[c.x][c.y]) == 1:
				red_in_radius += 1
	_main._apply_lucky_blast(blast_center, 2, 0)
	var red_after_blast: int = 0
	for dx in range(-2, 3):
		for dy in range(-2, 3):
			if dx * dx + dy * dy > 4:
				continue
			var c2: Vector2i = blast_center + Vector2i(dx, dy)
			if field.is_inside(c2) and int(field.owners[c2.x][c2.y]) == 1:
				red_after_blast += 1
	t.eq(red_after_blast, red_in_radius, "D1 lucky blast skips allied territory inside its radius")
	# Receiver cannot betray during protection; initiator can; no land returns.
	var blue_cells_after_ally: int = int(field.owner_counts.get(0, 0))
	var red_cells_after_ally: int = int(field.owner_counts.get(1, 0))
	var refuse: Dictionary = _main.betray_alliance(1, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(refuse.get("ok", true)), "D1 receiver cannot betray during protection")
	t.eq(str(refuse.get("reason", "")), "protection", "D1 receiver betrayal refusal reason")
	t.that(state.are_allies(0, 1), "D1 refused receiver betrayal keeps alliance")
	var betray: Dictionary = _main.betray_alliance(0, int(FactionAIState.Controller.HUMAN))
	t.that(bool(betray.get("ok", false)), "D1 initiator may betray inside protection window")
	t.eq(int(betray.get("partner", -1)), 1, "D1 initiator betrayal returns partner")
	t.that(not state.are_allies(0, 1), "D1 betrayal ends the alliance")
	t.eq(int(field.owner_counts.get(0, 0)), blue_cells_after_ally, "D1 betrayal returns no land to betrayer")
	t.eq(int(field.owner_counts.get(1, 0)), red_cells_after_ally, "D1 betrayal keeps transferred land with receiver")
	t.eq(int(state.betrayal_count[0]), 1, "D1 betrayal recorded in credit history")
	t.eq(_war_review_count("betray"), 1, "D1 war review records betrayal")
	var blocked_prop: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(blocked_prop.get("ok", true)), "D1 betrayer cannot re-propose to the same target during block")
	t.eq(str(blocked_prop.get("reason", "")), "blocked", "D1 betrayal block reason")
	# After betrayal the same blue shell now captures former ally cell and can
	# damage the former ally turret.
	var new_red_cell: Vector2i = _find_owned_cell(1)
	var b3 = pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, field, {}, 1)
	b3.spawn_frame = -1
	_place_bullet_on_cell(b3, new_red_cell)
	b3.step_tick(0.001)
	t.eq(int(field.owners[new_red_cell.x][new_red_cell.y]), 0, "D1 post-betrayal shell captures former ally cell")
	var b4 = pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, field, {2: red_turret}, 4)
	b4.spawn_frame = -1
	b4.global_position = red_turret.global_position
	b4.turret_hit_check_timer = 0.0
	hp_before = int(red_turret.health)
	b4.step_tick(0.001)
	t.eq(hp_before - int(red_turret.health), GameConfig.BULLET_DAMAGE * 4, "D1 post-betrayal shell damages former ally turret")
	# Protection expiry: receiver may betray once absolute tick is reached.
	var p2: Dictionary = _main.propose_alliance(2, 3, int(FactionAIState.Controller.HUMAN))
	var r2: Dictionary = _main.respond_alliance(2, 3, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(r2.get("accepted", false)), "D1 second alliance for protection expiry")
	state.protection_end_tick[3] = _main.match_tick + 3
	var guard: int = 0
	while _main.match_tick < int(state.protection_end_tick[3]) + 1 and guard < 30:
		guard += 1
		await physics_frame
	t.eq(int(state.protection_end_tick[3]), 0, "D1 protection expiry clears the receiver timer")
	t.gt(_war_review_count("protection_expire"), 0, "D1 protection expiry is recorded")
	var r3: Dictionary = _main.betray_alliance(3, int(FactionAIState.Controller.HUMAN))
	t.that(bool(r3.get("ok", false)), "D1 receiver may betray after protection expires")


# --- save/restore and codec validation -------------------------------------

func _test_save_restore_and_codec(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D1 save fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var state = _main.runtime.diplomacy
	var p: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	var a: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(a.get("accepted", false)), "D1 save fixture alliance accepted")
	var protection_end: int = int(a.get("protection_end_tick", 0))
	var pending: Dictionary = _main.propose_alliance(2, 3, int(FactionAIState.Controller.HUMAN))
	t.that(bool(pending.get("pending", false)), "D1 save fixture pending proposal")
	var counts_before: Dictionary = field.owner_counts.duplicate()
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "D1 save succeeds")
	var save_path: String = _main._get_save_path(5)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	t.that(payload.has("diplomacy"), "D1 save carries the diplomacy block")
	var block: Dictionary = payload.get("diplomacy", {})
	t.eq(int(block.get("faction_count", 0)), 4, "D1 save records faction_count 4")
	t.that(bool(DiplomacyState.validate_state(block).get("ok", false)), "D1 saved block validates")
	t.that(not SaveGameCodec.validate_save_data(payload).has("_invalid_reason"), "D1 save payload validates")
	# Codec rejects corrupted diplomacy blocks.
	var bad_sym: Dictionary = payload.duplicate(true)
	bad_sym.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_sym["diplomacy"]["ally"][0] = 2
	bad_sym["diplomacy"]["ally"][2] = 0
	t.that(SaveGameCodec.validate_save_data(bad_sym).has("_invalid_reason"), "D1 codec rejects asymmetric alliance")
	var bad_pending: Dictionary = payload.duplicate(true)
	bad_pending.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_pending["diplomacy"]["pending"] = "bad"
	t.that(SaveGameCodec.validate_save_data(bad_pending).has("_invalid_reason"), "D1 codec rejects malformed pending shape")
	var bad_count: Dictionary = payload.duplicate(true)
	bad_count.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_count["diplomacy"]["faction_count"] = 9
	t.that(SaveGameCodec.validate_save_data(bad_count).has("_invalid_reason"), "D1 codec rejects out-of-range faction count")
	var no_formal: Dictionary = payload.duplicate(true)
	no_formal.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	no_formal.erase("formal_state")
	t.that(SaveGameCodec.validate_save_data(no_formal).has("_invalid_reason"), "D1 codec rejects diplomacy without formal match")

	_main._continue_saved_game()
	await _wait_restore()
	var rstate = _main.runtime.diplomacy
	t.that(rstate != null, "D1 restore recreates diplomacy state")
	if rstate != null:
		t.that(rstate.are_allies(0, 1), "D1 restore keeps alliance")
		t.that(rstate.is_initiator(0) and rstate.is_receiver(1), "D1 restore keeps initiator role")
		t.eq(int(rstate.protection_end_tick[1]), protection_end, "D1 restore keeps absolute protection end tick")
		t.eq(rstate.pending_index(2, 3), 0, "D1 restore keeps pending proposal")
		t.eq(rstate.pending[0]["cells"].size(), int(pending.get("cells", 0)), "D1 restore keeps pending land cells")
		t.that(_main.runtime.bullet_pool.diplomacy == rstate, "D1 restore rebinds bullet pool diplomacy")
	t.eq(_main.runtime.battlefield.owner_counts, counts_before, "D1 restore keeps transferred territory counts")
	# Restored ally immunity still applies to newly spawned bullets.
	var red_cell: Vector2i = _find_owned_cell(1)
	var br = _main.runtime.bullet_pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, _main.runtime.battlefield, {}, 1)
	br.spawn_frame = -1
	_place_bullet_on_cell(br, red_cell)
	br.step_tick(0.001)
	t.eq(int(_main.runtime.battlefield.owners[red_cell.x][red_cell.y]), 1, "D1 restored shell respects ally immunity")
	# Historical save without diplomacy block restores an empty diplomacy state.
	var legacy: Dictionary = payload.duplicate(true)
	legacy.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	legacy.erase("diplomacy")
	t.that(not SaveGameCodec.validate_save_data(legacy).has("_invalid_reason"), "D1 legacy formal save without diplomacy block validates")
	SaveFlowController._write_json_atomically(save_path, legacy)
	_main._continue_saved_game()
	await _wait_restore()
	t.that(_main.runtime.diplomacy != null, "D1 legacy save creates empty diplomacy state")
	if _main.runtime.diplomacy != null:
		t.that(not _main.runtime.diplomacy.has_ally(0), "D1 legacy save starts with no alliance")
		t.eq(_main.runtime.diplomacy.pending.size(), 0, "D1 legacy save starts with no pending proposal")
		t.that(_main.runtime.bullet_pool.diplomacy == _main.runtime.diplomacy, "D1 legacy save binds bullet pool diplomacy")
	SaveFlowController._remove_if_exists(save_path)


# --- AI proactive proposal and initiative betrayal -------------------------

func _test_ai_proposal_initiative(t: TestAssert) -> void:
	var ok: bool = await _start("command", 0, [1, 2, 2, 2])
	t.that(ok, "D1 AI-initiative fixture starts")
	if not ok:
		return
	var state = _main.runtime.diplomacy
	var red = _main.runtime.turrets.get(1)
	var yellow = _main.runtime.turrets.get(3)
	red.health = maxi(1, int(red.max_health * 0.5))
	yellow.health = maxi(1, int(yellow.max_health * 0.2))
	_main.match_tick = GameConfig.DIPLOMACY_AI_MIN_PROPOSAL_TICK
	_main._maybe_ai_diplomacy(1, _main.battle_snapshot())
	t.that(state.are_allies(1, 3), "D1 pressured AI proposes and weakened neighbor accepts")
	t.eq(int(state.initiator[1]), 1, "D1 AI initiator recorded")
	# Long alliance + safe initiator + faltering ally triggers AI betrayal.
	state.alliance_started_tick[1] = _main.match_tick - GameConfig.DIPLOMACY_AI_BETRAY_MIN_TICKS
	state.alliance_started_tick[3] = state.alliance_started_tick[1]
	red.health = int(red.max_health)
	_main._maybe_ai_diplomacy(1, _main.battle_snapshot())
	t.that(not state.are_allies(1, 3), "D1 AI initiator betrays when safe and ally falters")
	t.eq(int(state.betrayal_count[1]), 1, "D1 AI betrayal records credit")
	t.gt(_war_review_count("betray"), 0, "D1 AI betrayal recorded in war review")


# --- elimination and endgame forced dissolution ----------------------------

func _test_elimination_forced_dissolve(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D1 elimination fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var state = _main.runtime.diplomacy
	var p: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	var a: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(a.get("accepted", false)), "D1 elimination fixture alliance")
	var red_land: int = int(field.owner_counts.get(1, 0))
	var blue_land: int = int(field.owner_counts.get(0, 0))
	_kill_faction(1)
	t.that(not state.has_ally(0), "D1 ally elimination clears survivor alliance")
	t.eq(int(state.ally[1]), -1, "D1 eliminated faction ally cleared")
	t.eq(int(field.owner_counts.get(0, 0)), blue_land, "D1 ally elimination grants no land inheritance")
	t.eq(int(field.owner_counts.get(1, 0)), red_land, "D1 eliminated ally's land stays unchanged")
	t.eq(int(state.betrayal_count[0]), 0, "D1 ally elimination adds no betrayal credit")
	t.gt(_war_review_count("ally_eliminated") + _war_review_count("dissolve"), 0,
		"D1 ally elimination is recorded in war review")
	# Same-tick order: elimination clears the relation immediately in the
	# destruction callback, so the next blue shell treats former ally land as enemy.
	var former_red_cell: Vector2i = _find_owned_cell(1)
	var post_elim_bullet = _main.runtime.bullet_pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, field, {}, 1)
	post_elim_bullet.spawn_frame = -1
	_place_bullet_on_cell(post_elim_bullet, former_red_cell)
	post_elim_bullet.step_tick(0.001)
	t.eq(int(field.owners[former_red_cell.x][former_red_cell.y]), 0,
		"D1 shell after ally elimination in the same tick captures former ally cell")

	# Forced dissolution when only two live factions remain and are allied.
	var ok2: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok2, "D1 endgame fixture starts")
	if not ok2:
		return
	field = _main.runtime.battlefield
	state = _main.runtime.diplomacy
	var p2: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	var a2: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(a2.get("accepted", false)), "D1 endgame alliance accepted")
	var red_cells_after_deal: int = int(field.owner_counts.get(1, 0))
	_kill_faction(2)
	_kill_faction(3)
	# The final-two rule is enforced right in the elimination callback (no
	# wait for the next tick): relations cannot linger into another save/tick.
	t.that(not state.are_allies(0, 1), "D1 two remaining allies force-dissolve in same elimination callback")
	var guard: int = 0
	while state.are_allies(0, 1) and guard < 20:
		guard += 1
		await physics_frame
	t.that(not state.are_allies(0, 1), "D1 two remaining allies are force-dissolved")
	t.eq(int(field.owner_counts.get(1, 0)), red_cells_after_deal, "D1 forced dissolution returns no land")
	t.gt(_war_review_count("forced_dissolve"), 0, "D1 forced dissolution recorded in war review")
	t.that(state.proposal_block_until[0][1] > _main.match_tick and state.proposal_block_until[1][0] > _main.match_tick,
		"D1 forced dissolution blocks immediate re-alliance both ways")
	t.that(not bool(_main.is_game_over), "D1 forced dissolution keeps the war running")
	# After dissolution the two sides fight normally again.
	var red_cell: Vector2i = _find_owned_cell(1)
	var b = _main.runtime.bullet_pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, field, {}, 1)
	b.spawn_frame = -1
	_place_bullet_on_cell(b, red_cell)
	b.step_tick(0.001)
	t.eq(int(field.owners[red_cell.x][red_cell.y]), 0, "D1 post-dissolution shells capture former ally cells")

# --- accept-time revalidation of original compensation cells ---------------

func _test_accept_revalidation(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D1 revalidation fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var state = _main.runtime.diplomacy
	# (a) A proposed cell changed owner before acceptance.
	var terms: Dictionary = _main.get_diplomacy_proposal_terms(0, 1)
	var cells: Array = (terms.get("cells", []) as Array).duplicate()
	t.that(bool(terms.get("ok", false)) and cells.size() > 0, "D1 revalidation proposal terms exist")
	_main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	var tampered: Vector2i = cells[0]
	field.apply_bullet(tampered, 2)
	var res_owner: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(res_owner.get("ok", true)), "D1 accept rejects when original compensation cell changed owner")
	t.eq(str(res_owner.get("reason", "")), "terms_changed", "D1 changed-owner reason")
	t.eq(str(res_owner.get("detail", "")), "owner_changed", "D1 changed-owner detail")
	t.that(not state.are_allies(0, 1), "D1 changed-owner acceptance creates no alliance")
	t.eq(state.pending.size(), 0, "D1 changed-owner proposal is cleared")
	for i in range(1, cells.size()):
		t.eq(int(field.owners[cells[i].x][cells[i].y]), 0, "D1 changed-owner rejection transfers no other cell")
	# (b) A proposed cell loses its shared border with the target.
	var terms2: Dictionary = _main.get_diplomacy_proposal_terms(0, 1)
	var cells2: Array = (terms2.get("cells", []) as Array).duplicate()
	_main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	var border_cell: Vector2i = cells2[0]
	for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var n: Vector2i = border_cell + delta
		if field.is_inside(n) and int(field.owners[n.x][n.y]) == 1:
			field.apply_bullet(n, 3)
	var res_border: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(res_border.get("ok", true)), "D1 accept rejects when shared border changed")
	t.eq(str(res_border.get("reason", "")), "terms_changed", "D1 changed-border reason")
	t.eq(str(res_border.get("detail", "")), "no_shared_border", "D1 changed-border detail")
	t.that(not state.are_allies(0, 1), "D1 changed-border acceptance creates no alliance")
	t.eq(int(field.owners[border_cell.x][border_cell.y]), 0, "D1 changed-border rejection keeps proposer land")
	# (c) A turret moved onto a proposed cell before acceptance.
	ok = await _start("lab", 0, [1, 1, 1, 1])
	if not ok:
		return
	field = _main.runtime.battlefield
	state = _main.runtime.diplomacy
	var terms3: Dictionary = _main.get_diplomacy_proposal_terms(0, 1)
	var cells3: Array = (terms3.get("cells", []) as Array).duplicate()
	_main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	var turret0 = _main.runtime.turrets.get(0)
	var old_pos: Vector2 = turret0.global_position
	turret0.global_position = field.to_global((Vector2(cells3[0]) + Vector2(0.5, 0.5)) * float(field.cell_size))
	var res_turret: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(res_turret.get("ok", true)), "D1 accept rejects when a turret occupies a proposed cell")
	t.eq(str(res_turret.get("detail", "")), "turret_cell", "D1 turret-cell detail")
	turret0.global_position = old_pos
	# (d) Proposer would be left with zero land after the deal.
	ok = await _start("lab", 0, [1, 1, 1, 1])
	if not ok:
		return
	field = _main.runtime.battlefield
	state = _main.runtime.diplomacy
	var terms4: Dictionary = _main.get_diplomacy_proposal_terms(0, 1)
	var cells4: Array = (terms4.get("cells", []) as Array).duplicate()
	_main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	var others: Array = []
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			if int(field.owners[x][y]) == 0 and not cells4.has(Vector2i(x, y)):
				others.append(Vector2i(x, y))
	var moved: int = field.transfer_cells(others, 0, 2)
	t.eq(moved, others.size(), "D1 revalidation fixture transfers other proposer cells")
	t.eq(int(field.owner_counts.get(0, 0)), cells4.size(), "D1 proposer holds exactly the proposed cells")
	var res_last: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(res_last.get("ok", true)), "D1 accept rejects when proposer would lose its last cell")
	t.eq(str(res_last.get("detail", "")), "proposer_last_cell", "D1 last-cell detail")
	t.that(not state.are_allies(0, 1), "D1 last-cell rejection creates no alliance")
	t.eq(int(field.owner_counts.get(0, 0)), cells4.size(), "D1 last-cell rejection leaves proposer cells intact")


# --- save cross-constraints with faction count / alive / tick -------------

func _test_save_match_constraints(t: TestAssert) -> void:
	var s6 = DiplomacyState.new(6)
	var alive6: Array = [true, true, true, true, true, true]
	t.that(bool(s6.validate_against_match(100, alive6).get("ok", false)), "D1 empty state matches live 6-faction match")
	s6.activate_alliance(0, 5, 100, 60)
	t.that(bool(s6.validate_against_match(100, alive6).get("ok", false)), "D1 alliance state matches tick 100")
	var chk_future: Dictionary = s6.validate_against_match(99, alive6)
	t.that(not bool(chk_future.get("ok", true)), "D1 match validation rejects alliance starting in future")
	t.eq(str(chk_future.get("error", "")), "diplomacy alliance starts in future", "D1 future alliance error")
	var dead_flags: Array = [true, true, true, true, true, false]
	var chk_dead: Dictionary = s6.validate_against_match(100, dead_flags)
	t.eq(str(chk_dead.get("error", "")), "diplomacy dead faction allied", "D1 dead allied faction rejected")
	var chk_expired: Dictionary = s6.validate_against_match(160, alive6)
	t.eq(str(chk_expired.get("error", "")), "diplomacy expired protection retained", "D1 expired protection retained rejected")
	var s_prot = DiplomacyState.new(6)
	s_prot.activate_alliance(0, 5, 0, 900)
	s_prot.protection_end_tick[5] = 901
	var chk_beyond: Dictionary = s_prot.validate_against_match(0, alive6)
	t.eq(str(chk_beyond.get("error", "")), "diplomacy protection beyond match tick", "D1 protection beyond match tick rejected")
	var s_pend = DiplomacyState.new(6)
	s_pend.add_pending(0, 4, 150, [Vector2i(1, 1)])
	t.that(bool(s_pend.validate_against_match(100, alive6).get("ok", false)), "D1 pending state matches tick inside window")
	t.eq(str(s_pend.validate_against_match(150, alive6).get("error", "")), "diplomacy pending expiry out of range", "D1 pending must not be expired at save tick")
	s_pend.pending[0]["expiry_tick"] = 100 + GameConfig.DIPLOMACY_PROPOSAL_EXPIRY_TICKS + 1
	t.eq(str(s_pend.validate_against_match(100, alive6).get("error", "")), "diplomacy pending expiry out of range", "D1 pending expiry beyond max window rejected")
	var s_final = DiplomacyState.new(4)
	s_final.activate_alliance(0, 1, 0, 900)
	var final_alive: Array = [true, true, false, false]
	t.eq(str(s_final.validate_against_match(0, final_alive).get("error", "")), "diplomacy final two allied", "D1 final two alliance rejected")
	var s_final_pending = DiplomacyState.new(4)
	s_final_pending.add_pending(0, 1, 600, [Vector2i(1, 1)])
	t.eq(str(s_final_pending.validate_against_match(0, final_alive).get("error", "")), "diplomacy final two pending", "D1 final two pending rejected")
	var s_cd = DiplomacyState.new(4)
	s_cd.set_ai_proposal_cooldown(0, 601)
	t.eq(str(s_cd.validate_against_match(0, [true, true, true, true]).get("error", "")), "diplomacy ai cooldown out of range", "D1 AI cooldown beyond match window rejected")
	var exported6: Dictionary = s6.export_state()
	var bad_cooldown: Dictionary = exported6.duplicate(true)
	bad_cooldown["ai_proposal_cooldown_until"] = [0]
	t.that(not bool(DiplomacyState.validate_state(bad_cooldown).get("ok", true)), "D1 validation rejects malformed AI cooldown array")

	# Codec cross-validation on real formal saves.
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D1 codec-match fixture starts")
	if not ok:
		return
	var a: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	var ra: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(ra.get("accepted", false)), "D1 codec-match fixture alliance")
	_main.propose_alliance(2, 3, int(FactionAIState.Controller.HUMAN))
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "D1 codec-match save succeeds")
	var save_path: String = _main._get_save_path(5)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	t.that(not SaveGameCodec.validate_save_data(payload).has("_invalid_reason"), "D1 codec-match good payload validates")
	var match_tick: int = int(payload.get("match_tick", 0))
	var bad_six: Dictionary = payload.duplicate(true)
	bad_six.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_six["diplomacy"] = DiplomacyState.new(6).export_state()
	t.that(SaveGameCodec.validate_save_data(bad_six).has("_invalid_reason"), "D1 codec rejects diplomacy faction count mismatch with match")
	var bad_future: Dictionary = payload.duplicate(true)
	bad_future.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_future["diplomacy"]["alliance_started_tick"][0] = match_tick + 5
	bad_future["diplomacy"]["alliance_started_tick"][1] = match_tick + 5
	t.that(SaveGameCodec.validate_save_data(bad_future).has("_invalid_reason"), "D1 codec rejects alliance started after save tick")
	var bad_protect: Dictionary = payload.duplicate(true)
	bad_protect.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_protect["diplomacy"]["protection_end_tick"][1] = match_tick + GameConfig.DIPLOMACY_PROTECTION_TICKS + 1
	t.that(SaveGameCodec.validate_save_data(bad_protect).has("_invalid_reason"), "D1 codec rejects protection exceeding window")
	var bad_expiry: Dictionary = payload.duplicate(true)
	bad_expiry.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_expiry["diplomacy"]["pending"][0]["expiry_tick"] = match_tick + GameConfig.DIPLOMACY_PROPOSAL_EXPIRY_TICKS + 1
	t.that(SaveGameCodec.validate_save_data(bad_expiry).has("_invalid_reason"), "D1 codec rejects pending expiry exceeding window")
	SaveFlowController._remove_if_exists(save_path)

	# Dead-faction and final-two saves.
	ok = await _start("lab", 0, [1, 1, 1, 1])
	if not ok:
		return
	_main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	_main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	_kill_faction(2)
	var save_dead: Dictionary = _main._save_game_progress()
	t.that(bool(save_dead.get("ok", false)), "D1 save with one dead faction succeeds")
	var read_dead: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload_dead: Dictionary = (read_dead.get("data", {}) as Dictionary).duplicate(true)
	t.that(not SaveGameCodec.validate_save_data(payload_dead).has("_invalid_reason"), "D1 save with dead third faction validates")
	var dead_block = DiplomacyState.new(4)
	dead_block.activate_alliance(0, 2, 0, 900)
	var bad_dead: Dictionary = payload_dead.duplicate(true)
	bad_dead.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_dead["diplomacy"] = dead_block.export_state()
	t.that(SaveGameCodec.validate_save_data(bad_dead).has("_invalid_reason"), "D1 codec rejects alliance with dead faction")
	_kill_faction(3)
	var save_final: Dictionary = _main._save_game_progress()
	t.that(bool(save_final.get("ok", false)), "D1 save with two survivors succeeds after forced dissolution")
	var read_final: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload_final: Dictionary = (read_final.get("data", {}) as Dictionary).duplicate(true)
	t.that(not SaveGameCodec.validate_save_data(payload_final).has("_invalid_reason"), "D1 final-two empty diplomacy save validates")
	var final_block = DiplomacyState.new(4)
	final_block.activate_alliance(0, 1, 0, 900)
	var bad_final: Dictionary = payload_final.duplicate(true)
	bad_final.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_final["diplomacy"] = final_block.export_state()
	t.that(SaveGameCodec.validate_save_data(bad_final).has("_invalid_reason"), "D1 codec rejects final-two alliance save")
	var final_pending_block = DiplomacyState.new(4)
	final_pending_block.add_pending(0, 1, 600, [Vector2i(1, 1)])
	var bad_final_pending: Dictionary = payload_final.duplicate(true)
	bad_final_pending.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_final_pending["diplomacy"] = final_pending_block.export_state()
	t.that(SaveGameCodec.validate_save_data(bad_final_pending).has("_invalid_reason"), "D1 codec rejects final-two pending save")
	SaveFlowController._remove_if_exists(save_path)


# --- AI predicted-reject skip, failure cooldown and balancing initiative ---

func _test_ai_cooldown_and_balance(t: TestAssert) -> void:
	# (a) AI targets predicted to reject are skipped instead of spammed.
	var ok: bool = await _start("lab", 0, [2, 2, 2, 2])
	t.that(ok, "D1 AI-skip fixture starts")
	if not ok:
		return
	var state = _main.runtime.diplomacy
	var red = _main.runtime.turrets.get(1)
	var yellow = _main.runtime.turrets.get(3)
	red.health = maxi(1, int(red.max_health * 0.5))
	_main.match_tick = GameConfig.DIPLOMACY_AI_MIN_PROPOSAL_TICK
	_main._maybe_ai_diplomacy(1, _main.battle_snapshot())
	t.eq(state.pending.size(), 0, "D1 AI does not propose to AI targets predicted to reject")
	t.that(not state.has_pending_for(1), "D1 pressured AI stays quiet when all AI targets reject")
	yellow.health = maxi(1, int(yellow.max_health * 0.2))
	_main._maybe_ai_diplomacy(1, _main.battle_snapshot())
	t.that(state.are_allies(1, 3), "D1 pressured AI proposes once a target is predicted to accept")

	# (b) Failed human-target proposal puts the AI on a short cooldown.
	ok = await _start("command", 0, [1, 2, 2, 2])
	t.that(ok, "D1 AI cooldown fixture starts")
	if not ok:
		return
	state = _main.runtime.diplomacy
	red = _main.runtime.turrets.get(1)
	yellow = _main.runtime.turrets.get(3)
	red.health = maxi(1, int(red.max_health * 0.5))
	yellow.health = int(yellow.max_health)
	_main.match_tick = GameConfig.DIPLOMACY_AI_MIN_PROPOSAL_TICK
	_main._maybe_ai_diplomacy(1, _main.battle_snapshot())
	t.eq(state.pending_index(1, 0), 0, "D1 AI falls back to unpredictable human target")
	var rej: Dictionary = _main.respond_alliance(1, 0, false, int(FactionAIState.Controller.HUMAN))
	t.that(bool(rej.get("ok", false)), "D1 human rejects AI proposal")
	t.eq(int(state.ai_proposal_cooldown_until[1]), _main.match_tick + GameConfig.DIPLOMACY_AI_PROPOSAL_FAIL_COOLDOWN_TICKS,
		"D1 rejected AI proposal starts failure cooldown")
	_main._maybe_ai_diplomacy(1, _main.battle_snapshot())
	t.eq(state.pending.size(), 0, "D1 AI does not immediately re-propose during cooldown")
	_main.match_tick += GameConfig.DIPLOMACY_AI_PROPOSAL_FAIL_COOLDOWN_TICKS
	_main._maybe_ai_diplomacy(1, _main.battle_snapshot())
	t.eq(state.pending_index(1, 0), 0, "D1 AI may propose again after cooldown expires")
	SaveFlowController._remove_if_exists(_main._get_save_path(5))

	# (c) A dominant third faction lets a healthy AI seek a balancing alliance.
	ok = await _start("command", 0, [1, 2, 2, 2])
	t.that(ok, "D1 AI-balance fixture starts")
	if not ok:
		return
	state = _main.runtime.diplomacy
	var field = _main.runtime.battlefield
	var green_cells: Array = []
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			if int(field.owners[x][y]) == 2:
				green_cells.append(Vector2i(x, y))
	var give: Array = green_cells.slice(0, maxi(0, green_cells.size() - 20))
	var gave: int = field.transfer_cells(give, 2, 0)
	t.eq(gave, give.size(), "D1 balance fixture transfers land to blue leader")
	var blue_cells: int = int(field.owner_counts.get(0, 0))
	var red_cells: int = int(field.owner_counts.get(1, 0))
	t.that(float(blue_cells) >= float(red_cells) * GameConfig.DIPLOMACY_AI_BALANCE_THRESHOLD_RATIO,
		"D1 blue is clearly dominant over red")
	var red_t = _main.runtime.turrets.get(1)
	red_t.health = int(red_t.max_health)
	_main.match_tick = GameConfig.DIPLOMACY_AI_MIN_PROPOSAL_TICK
	_main._maybe_ai_diplomacy(1, _main.battle_snapshot())
	t.that(state.are_allies(1, 3), "D1 healthy AI balances a dominant third faction via alliance")


# --- permanent final-two no-alliance rule ----------------------------------

func _test_final_two_permanent_rule(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D1 final-two fixture starts")
	if not ok:
		return
	var state = _main.runtime.diplomacy
	_main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	t.eq(state.pending.size(), 1, "D1 final-two fixture has a pending proposal")
	_kill_faction(2)
	t.eq(state.pending.size(), 1, "D1 three survivors keep pending proposal")
	_kill_faction(3)
	t.eq(state.pending.size(), 0, "D1 reaching final two clears pending proposals")
	t.eq(str(_main.get_diplomacy_proposal_terms(0, 1).get("reason", "")), "two_left", "D1 final two proposal reason is two_left")
	var final_panel = _main.find_child("FormalMatchPanel", true, false)
	if final_panel != null and final_panel.get("_diplomacy_target") != null:
		var opt_f: OptionButton = final_panel._diplomacy_target
		var idxf: int = opt_f.get_item_index(1)
		if idxf >= 0:
			opt_f.select(idxf)
		final_panel._refresh()
		t.that(final_panel._diplomacy_terms_label.visible and str(final_panel._diplomacy_terms_label.text).contains("仅剩两方"),
			"M1-6B final-two reason shown in panel")
	var after_block: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(after_block.get("ok", true)), "D1 final two forbids new proposal")
	t.eq(str(after_block.get("reason", "")), "two_left", "D1 final two refusal reason")
	# Even after clearing the timed block, the permanent two-survivor rule holds.
	state.set_proposal_block(0, 1, 0)
	state.set_proposal_block(1, 0, 0)
	t.eq(str(_main.get_diplomacy_proposal_terms(0, 1).get("reason", "")), "two_left", "D1 final two ban is permanent beyond timed block")
	# A stale/forged pending proposal cannot be accepted with two survivors.
	state.add_pending(0, 1, _main.match_tick + 600, [Vector2i(1, 1)])
	var stale_accept: Dictionary = _main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(stale_accept.get("ok", true)), "D1 stale final-two proposal acceptance refused")
	t.eq(str(stale_accept.get("reason", "")), "two_left", "D1 stale final-two acceptance reason")
	t.that(not state.are_allies(0, 1), "D1 stale final-two acceptance creates no alliance")
