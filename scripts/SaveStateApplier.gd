extends RefCounted
class_name SaveStateApplier

static func apply_owners(battlefield, data: Dictionary, on_scores_changed: Callable = Callable(), allow_neutral: bool = false, allow_missing_legacy: bool = false) -> bool:
	if battlefield == null:
		return false

	if not data.has("owners"):
		return allow_missing_legacy
	var owners = data.get("owners", [])
	if not owners is Array or owners.size() != battlefield.grid_size:
		return false
	if not battlefield.set_owner_grid(owners, allow_neutral):
		return false
	if battlefield.has_method("flush_visual_update"):
		battlefield.flush_visual_update()
	else:
		battlefield.queue_redraw()
	if on_scores_changed.is_valid():
		on_scores_changed.call(battlefield.count_cells_by_team())
	return true

static func apply_factions(chambers: Dictionary, turrets: Dictionary, factions: Array, on_chamber_unlock: Callable, on_button_refresh: Callable) -> void:
	if factions is Array:
		for faction_state in factions:
			if not (faction_state is Dictionary):
				continue
			var faction_id: int = int(faction_state.get("faction_id", 0))
			if chambers.has(faction_id) and chambers[faction_id] != null and is_instance_valid(chambers[faction_id]):
				chambers[faction_id].restore_from_state(faction_state)
			if turrets.has(faction_id) and turrets[faction_id] != null and is_instance_valid(turrets[faction_id]):
				turrets[faction_id].restore_from_state(faction_state)

			if chambers.has(faction_id) and turrets.has(faction_id):
				var chamber = chambers[faction_id]
				var turret = turrets[faction_id]
				if chamber.is_locked and chamber.locked_remaining > 0 and turret.burst_remaining <= 0:
					on_chamber_unlock.call(chamber)

			if on_button_refresh.is_valid():
				on_button_refresh.call(faction_id)

static func apply_event_state(event_roulette_controller, data: Dictionary) -> void:
	if event_roulette_controller != null:
		var saved_event_state = data.get("event_state", {})
		if saved_event_state is Dictionary:
			event_roulette_controller.import_save_state(saved_event_state)

static func apply_game_over_state(data: Dictionary, winner_label) -> bool:
	var is_game_over: bool = bool(data.get("is_game_over", false))
	if winner_label != null:
		winner_label.text = str(data.get("winner_text", ""))
	return is_game_over
