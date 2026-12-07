extends SceneTree

# G4-A3: natural match measurement for the two facility layouts.
#
# Runs the real facility match (four primaries + two claimable facilities) with
# normal chambers, turrets and event roulette. Records when and by whom each
# facility is claimed, how many hits it took, how much the claimed facility
# fired, and the final military/territory state.
#
# Usage:
#   G4_LAYOUT=lr|tb G4_SEED=20001 G4_SECONDS=300 \
#   godot --headless --fixed-fps 60 --path . \
#   --script res://tools/tests/facility_natural.gd

const MainScene = preload("res://scripts/Main.gd")
const GRID: int = 40

var _main = null
var _facilities: Array = []
var _last_faction: Dictionary = {}
var _attempts: Dictionary = {}
var _claims: Array = []
var _ticks: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var layout: String = _env_string("G4_LAYOUT", "lr").strip_edges().to_lower()
	if not layout in ["lr", "tb"]:
		printerr("[G4Facility] G4_LAYOUT must be lr|tb")
		quit(2)
		return
	var seed_value: int = _env_int("G4_SEED", 20001)
	var seconds: float = _env_float("G4_SECONDS", 300.0)

	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)

	_main = MainScene.new()
	_main.name = "G4FacilityNatural"
	_main.match_seed = seed_value
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	await process_frame

	if not _main.start_facility_lab(GRID, layout):
		printerr("[G4Facility] lab failed to start")
		quit(3)
		return
	var roster: TurretRoster = _main.runtime.turret_roster
	for entity_id in _main.runtime.combat_turrets:
		var turret = _main.runtime.combat_turrets[entity_id]
		if turret == null or not turret.facility:
			continue
		var id: int = int(entity_id)
		_facilities.append(turret)
		_last_faction[id] = int(turret.faction_id)
		_attempts[id] = 0
	for turret in _facilities:
		turret.neutral_claim_requested.connect(_on_claim_requested)
	_facilities.sort_custom(func(a, b): return int(roster.id_of(a)) < int(roster.id_of(b)))

	var initial: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var total_ticks: int = int(round(seconds * 60.0))
	while _ticks < total_ticks:
		await physics_frame
		if _main == null or not is_instance_valid(_main):
			break
		_ticks += 1
		_poll_claims()
		if bool(_main.is_game_over):
			break

	var end_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var result: Dictionary = {
		"layout": layout,
		"seed": seed_value,
		"requested_seconds": seconds,
		"ticks": _ticks,
		"elapsed_seconds": snappedf(float(_main.game_elapsed_time), 0.01),
		"ended_early": bool(_main.is_game_over),
		"claim_hits": _attempts,
		"claims": _claims,
		"first_claim_seconds": -1.0 if _claims.is_empty() else float(_claims[0]["t"]),
		"first_claim_faction": -1 if _claims.is_empty() else int(_claims[0]["faction"]),
		"facilities": _facility_rows(roster),
		"live_factions": _live_factions(roster),
		"live_counts": _live_counts(roster),
		"territory_end": _counts_array(end_counts),
		"territory_delta": _delta_array(initial, end_counts),
	}
	print("[G4Facility] " + JSON.stringify(result))
	quit(0)


func _on_claim_requested(turret, attacker) -> void:
	var id: int = int(_main.runtime.turret_roster.id_of(turret))
	_attempts[id] = int(_attempts.get(id, 0)) + 1
	# Rejected requests (e.g. dead attacker) are counted but do not become claims.


func _poll_claims() -> void:
	var roster: TurretRoster = _main.runtime.turret_roster
	for turret in _facilities:
		if turret == null or not is_instance_valid(turret):
			continue
		var id: int = int(roster.id_of(turret))
		var faction: int = int(turret.faction_id)
		if faction != int(_last_faction.get(id, Turret.NEUTRAL_FACTION)):
			_last_faction[id] = faction
			_claims.append({
				"t": snappedf(float(_main.game_elapsed_time), 0.01),
				"id": id,
				"faction": faction,
			})


func _facility_rows(roster: TurretRoster) -> Array:
	var rows: Array = []
	for turret in _facilities:
		if turret == null or not is_instance_valid(turret):
			continue
		rows.append({
			"id": int(roster.id_of(turret)),
			"faction": int(turret.faction_id),
			"health": int(turret.health),
			"destroyed": bool(turret.is_destroyed),
			"shots_fired": int(turret.shots_fired_total),
			"burst_remaining": int(turret.burst_remaining),
		})
	return rows


func _live_factions(roster: TurretRoster) -> Array:
	return roster.live_factions()


func _live_counts(roster: TurretRoster) -> Array:
	var counts: Array = []
	for faction_id in range(4):
		counts.append(roster.live_ids(faction_id).size())
	return counts


func _counts_array(counts: Dictionary) -> Array:
	return [int(counts.get(0, 0)), int(counts.get(1, 0)), int(counts.get(2, 0)), int(counts.get(3, 0))]


func _delta_array(before: Dictionary, after: Dictionary) -> Array:
	var out: Array = []
	for faction_id in range(4):
		out.append(int(after.get(faction_id, 0)) - int(before.get(faction_id, 0)))
	return out


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var value: String = OS.get_environment(key).strip_edges()
	return float(value) if value.is_valid_float() else fallback
