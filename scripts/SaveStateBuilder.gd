extends RefCounted
class_name SaveStateBuilder

const ChamberSaveAdapterScript = preload("res://scripts/ChamberSaveAdapter.gd")

static func build_faction_states(chambers: Dictionary, turrets: Dictionary) -> Array:
	var factions: Array = []
	var faction_ids: Array = []
	for raw_id in chambers.keys():
		faction_ids.append(int(raw_id))
	for raw_id in turrets.keys():
		if not faction_ids.has(int(raw_id)):
			faction_ids.append(int(raw_id))
	faction_ids.sort()
	for faction_id in faction_ids:
		var chamber = chambers.get(faction_id)
		if chamber == null or not is_instance_valid(chamber):
			chamber = null
		var turret = turrets.get(faction_id)
		if turret == null or not is_instance_valid(turret):
			turret = null
		var chamber_state: Dictionary = ChamberSaveAdapterScript.default_state()
		if chamber != null:
			chamber_state = chamber.collect_state()
		var faction_state: Dictionary = {"faction_id": faction_id}
		for key in chamber_state.keys():
			faction_state[key] = chamber_state[key]
		faction_state["turret_health"] = turret.health if turret != null else GameConfig.TURRET_MAX_HEALTH
		faction_state["turret_destroyed"] = turret.is_destroyed if turret != null else false
		faction_state["turret_sweep_phase"] = turret.sweep_phase if turret != null else 0.0
		faction_state["turret_rotation"] = turret.rotation if turret != null else 0.0
		faction_state["turret_burst_remaining"] = turret.burst_remaining if turret != null else 0
		faction_state["turret_burst_total"] = turret.burst_total if turret != null else 0
		faction_state["turret_burst_index"] = turret.burst_index if turret != null else 0
		faction_state["turret_burst_timer"] = turret.burst_timer if turret != null else 0.0
		faction_state["turret_burst_locked"] = turret.burst_locked if turret != null else false
		faction_state["turret_burst_origin_angle"] = turret.burst_origin_angle if turret != null else 0.0
		# 这两个是“何时把 burst_remaining 同步到控制仓”的节流状态，会决定
		# chamber.locked_remaining 在存档切点后的值；必须一起保存。
		faction_state["turret_burst_progress_emit_timer"] = turret.burst_progress_emit_timer if turret != null else 0.0
		faction_state["turret_burst_last_reported_remaining"] = turret.burst_last_reported_remaining if turret != null else -1
		factions.append(faction_state)
	return factions

static func build_entity_states(combat_turrets: Dictionary, battlefield) -> Array:
	var result: Array = []
	if combat_turrets == null or combat_turrets.is_empty():
		return result
	var ids: Array = combat_turrets.keys()
	ids.sort()
	for raw_id in ids:
		var entity_id: int = int(raw_id)
		var turret = combat_turrets.get(raw_id)
		if turret == null or not is_instance_valid(turret):
			continue
		var local_position: Vector2 = battlefield.to_local(turret.global_position) if battlefield != null else turret.global_position
		var entity_row: Dictionary = {
			"entity_id": entity_id,
			"faction_id": int(turret.faction_id),
			"position": [local_position.x, local_position.y],
			"max_health": int(turret.max_health),
			"turret_health": int(turret.health),
			"turret_destroyed": bool(turret.is_destroyed),
			"turret_sweep_phase": float(turret.sweep_phase),
			"turret_rotation": float(turret.rotation),
			"turret_burst_origin_angle": float(turret.burst_origin_angle),
			"turret_burst_remaining": int(turret.burst_remaining),
			"turret_burst_total": int(turret.burst_total),
			"turret_burst_index": int(turret.burst_index),
			"turret_burst_timer": float(turret.burst_timer),
			"turret_burst_locked": bool(turret.burst_locked),
			"turret_burst_progress_emit_timer": float(turret.burst_progress_emit_timer),
			"turret_burst_last_reported_remaining": int(turret.burst_last_reported_remaining),
		}
		# F2-C1: written only when upgraded so existing entity save shapes stay
		# byte-identical for non-upgraded matches.
		if int(turret.upgrade_level) > 0:
			entity_row["turret_upgrade_level"] = int(turret.upgrade_level)
		result.append(entity_row)
	return result


static func _id_map(raw: Dictionary, roster, representatives: Dictionary = {}) -> Dictionary:
	var result: Dictionary = {}
	if raw == null:
		return result
	for faction_id in raw.keys():
		var turret_id: int = int(raw.get(faction_id, 0))
		if turret_id <= 0 and roster != null:
			turret_id = int(roster.id_of(representatives.get(int(faction_id)))) if representatives.has(int(faction_id)) else 0
		if turret_id > 0:
			result[str(int(faction_id))] = turret_id
	return result


static func build_save_payload(chambers: Dictionary, turrets: Dictionary, battlefield, bullet_container, event_roulette_controller, game_elapsed_time: float, is_game_over: bool, selected_save_slot: int, winner_label, match_random = null, win_check_timer: float = 0.0, extra_state: Dictionary = {}) -> Dictionary:
	var core_payload: Dictionary = {
		"save_version": SaveGameCodec.get_current_save_version(),
		"save_slot": selected_save_slot,
		"grid_size": battlefield.grid_size,
		"palette_name": GameConfig.get_palette_name(),
		"quality_name": GameConfig.get_quality_name(),
		"game_mode_name": GameConfig.get_game_mode_name(),
		"time_limit_minutes": GameConfig.get_time_limit_minutes(),
		"owners": battlefield.owners,
		"game_elapsed_time": game_elapsed_time,
		"game_elapsed_time_text": SaveGameCodec.float_to_text(game_elapsed_time),
		"win_check_timer": float(win_check_timer),
		"win_check_timer_text": SaveGameCodec.float_to_text(float(win_check_timer)),
		"is_game_over": is_game_over,
		"match_finished": is_game_over || winner_label != null and is_instance_valid(winner_label) and winner_label.text != "",
		"factions": build_faction_states(chambers, turrets),
		"bullets": SaveGameCodec.collect_bullet_states(bullet_container),
		"next_spawn_serial": int(bullet_container.next_spawn_serial) if bullet_container != null and is_instance_valid(bullet_container) and bullet_container.get("next_spawn_serial") != null else 1,
		"bullet_pool_tracked_queue_total": int(bullet_container.get_tracked_queue_total()) if bullet_container != null and is_instance_valid(bullet_container) and bullet_container.has_method("get_tracked_queue_total") else 0,
		"winner_text": winner_label.text if winner_label != null else "",
		"event_state": event_roulette_controller.export_save_state() if event_roulette_controller != null else {},
	}
	if match_random != null:
		core_payload["match_seed"] = int(match_random.root_seed)
		core_payload["match_random_states"] = match_random.serialize_states()
	var effective_time_limit: float = GameConfig.get_time_limit_seconds()
	var normal_time_limit: float = float(GameConfig.get_time_limit_minutes() * 60)
	if not is_equal_approx(effective_time_limit, normal_time_limit):
		core_payload["lab_time_limit_seconds"] = effective_time_limit
	var multi: bool = bool(extra_state.get("multi_turret_lab", false))
	var facility: bool = bool(extra_state.get("facility_lab", false))
	var construction_lab: bool = bool(extra_state.get("construction_lab", false))
	var construction = extra_state.get("construction", null)
	var development_lab: bool = bool(extra_state.get("development_lab", false))
	var development = extra_state.get("development", null)
	var fortress = extra_state.get("fortress", null)
	var roster = extra_state.get("turret_roster", null)
	var representatives: Dictionary = extra_state.get("representative_turrets", turrets)
	if multi:
		var entities: Array = build_entity_states(extra_state.get("combat_turrets", {}), battlefield)
		if not entities.is_empty():
			if construction_lab or development_lab:
				core_payload["entity_mode"] = "construction"
			elif facility:
				core_payload["entity_mode"] = "facility_multi"
			else:
				core_payload["entity_mode"] = "fortress_multi" if fortress != null else "multi_turret"
			core_payload["combat_entities"] = entities
			core_payload["next_entity_id"] = int(roster.next_id()) if roster != null else entities.size() + 1
			var rep_ids: Dictionary = {}
			if roster != null:
				for faction_id in representatives.keys():
					var rep_id: int = int(roster.id_of(representatives[faction_id]))
					if rep_id > 0:
						rep_ids[str(int(faction_id))] = rep_id
			core_payload["representative_entity_ids"] = rep_ids
			core_payload["selected_next_turret"] = _id_map(extra_state.get("selected_next_turret", {}), roster)
			core_payload["last_dispatched_turret"] = _id_map(extra_state.get("last_dispatched_turret", {}), roster)
			var linked: Dictionary = {}
			for faction_id in chambers.keys():
				var chamber = chambers[faction_id]
				var linked_id: int = 0
				if roster != null and chamber != null and is_instance_valid(chamber) and chamber.linked_turret != null and is_instance_valid(chamber.linked_turret):
					linked_id = int(roster.id_of(chamber.linked_turret))
				linked[str(int(faction_id))] = linked_id
			core_payload["chamber_linked_turrets"] = linked
	elif fortress != null:
		core_payload["entity_mode"] = "fortress"
	if construction_lab and construction != null:
		core_payload["construction_state"] = construction.export_state()
	if development_lab and development != null:
		# G4-D: the entity shape is construction's 4-8 contract, but the economy
		# is a single development_state block. reserve_state/construction_state
		# must not be written alongside it.
		core_payload["economy_mode"] = "development"
		core_payload["development_state"] = development.export_state()
	# G5-A1: authority tick + bounded AI observation window. Written for every
	# match that has an observer; absent in pre-A1 saves, which restore through
	# the compatibility boundary in Main.
	var match_tick = extra_state.get("match_tick", -1)
	if match_tick is int and int(match_tick) >= 0:
		core_payload["match_tick"] = int(match_tick)
	var battle_telemetry = extra_state.get("battle_telemetry", null)
	if battle_telemetry != null and battle_telemetry.has_method("export_state"):
		core_payload["battle_telemetry"] = battle_telemetry.export_state()
	var ai_state = extra_state.get("ai_state", null)
	if ai_state != null and ai_state.has_method("export_state"):
		core_payload["ai_state"] = ai_state.export_state()
	var formal_state = extra_state.get("formal_state", {})
	if formal_state is Dictionary and not (formal_state as Dictionary).is_empty():
		core_payload["formal_state"] = (formal_state as Dictionary).duplicate(true)
	var map_id: String = str(extra_state.get("map_id", MapRules.DEFAULT_MAP))
	var map_version: int = int(extra_state.get("map_version", MapRules.DEFAULT_VERSION))
	if MapRules.is_known(map_id):
		core_payload["map_id"] = map_id
		core_payload["map_version"] = map_version
		core_payload["territory_rule"] = str(extra_state.get("territory_rule", MapRules.TERRITORY_CLASSIC))
	var global_event = extra_state.get("global_event", {})
	if global_event is Dictionary and not (global_event as Dictionary).is_empty():
		core_payload["global_event"] = (global_event as Dictionary).duplicate(true)
	var central_collapse = extra_state.get("central_collapse", {})
	if central_collapse is Dictionary and not (central_collapse as Dictionary).is_empty():
		core_payload["central_collapse"] = (central_collapse as Dictionary).duplicate(true)
	var gravity_lens = extra_state.get("gravity_lens", {})
	if gravity_lens is Dictionary and not (gravity_lens as Dictionary).is_empty():
		core_payload["gravity_lens"] = (gravity_lens as Dictionary).duplicate(true)
	var fire_system_block = extra_state.get("fire_system", {})
	if fire_system_block is Dictionary and not (fire_system_block as Dictionary).is_empty():
		core_payload["fire_system"] = (fire_system_block as Dictionary).duplicate(true)
	var diplomacy_block = extra_state.get("diplomacy", {})
	if diplomacy_block is Dictionary and not (diplomacy_block as Dictionary).is_empty():
		core_payload["diplomacy"] = (diplomacy_block as Dictionary).duplicate(true)
	var local_gravity_block = extra_state.get("local_gravity", {})
	if local_gravity_block is Dictionary and not (local_gravity_block as Dictionary).is_empty():
		core_payload["local_gravity"] = (local_gravity_block as Dictionary).duplicate(true)
	var war_review = extra_state.get("war_review", {})
	if war_review is Dictionary and not (war_review as Dictionary).is_empty():
		core_payload["war_review"] = (war_review as Dictionary).duplicate(true)
	var reserve_lab: bool = bool(extra_state.get("reserve_lab", false))
	var economy = extra_state.get("reserve_economy", null)
	if reserve_lab and economy != null and not development_lab:
		var reserve_state: Dictionary = economy.export_state()
		reserve_state["gates"] = (extra_state.get("reserve_gates", []) as Array).duplicate()
		core_payload["economy_mode"] = "reserve"
		core_payload["reserve_state"] = reserve_state
	if fortress != null:
		core_payload["fortress"] = {
			"specs": fortress.export_specs(),
			"wall_health": fortress.export_wall_health(),
		}
	if extra_state.has("bounty"):
		core_payload.bounty = extra_state.bounty
	return SaveGameCodec.attach_payload_hash(core_payload)
