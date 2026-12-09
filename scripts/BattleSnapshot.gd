extends RefCounted
class_name BattleSnapshot

# G5-A1: immutable-by-copy, value-only battle state.
#
# Rules:
# - no Node/Turret/Chamber references escape into AI or report code;
# - capture only reads. It never draws RNG, never writes owners/accounts and
#   never mutates the telemetry it reads from;
# - every consumer gets a fresh dictionary from faction(), so mutating a
#   snapshot cannot reach the observer or another consumer.

const FACTION_COUNT: int = 4

var tick: int = 0
var grid_size: int = 0
var total_cells: int = 0
var is_game_over: bool = false
var history_points: int = 0
var history_window_ticks: int = 0
var history_full: bool = false
var factions: Array = []


func seconds() -> float:
	return float(tick) / 60.0


func faction(faction_id: int) -> Dictionary:
	if faction_id < 0 or faction_id >= factions.size():
		return {}
	return (factions[faction_id] as Dictionary).duplicate(true)


static func _entity_health(entity) -> int:
	if entity == null or not is_instance_valid(entity):
		return 0
	if bool(entity.get("is_destroyed")):
		return 0
	return maxi(0, int(entity.get("health")))


static func _entity_max_health(entity) -> int:
	if entity == null or not is_instance_valid(entity):
		return 0
	return maxi(0, int(entity.get("max_health")))


static func capture(
	snapshot_tick: int,
	battlefield,
	chambers: Dictionary,
	roster,
	development,
	telemetry,
	is_game_over_value: bool
) -> BattleSnapshot:
	var snapshot := BattleSnapshot.new()
	snapshot.tick = maxi(0, snapshot_tick)
	snapshot.is_game_over = is_game_over_value
	var counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	if battlefield != null and is_instance_valid(battlefield):
		snapshot.grid_size = int(battlefield.get("grid_size"))
		var raw_counts = battlefield.call("count_cells_by_team") if battlefield.has_method("count_cells_by_team") else battlefield.get("owner_counts")
		if raw_counts is Dictionary:
			for faction in range(FACTION_COUNT):
				counts[faction] = maxi(0, int(raw_counts.get(faction, 0)))
	snapshot.total_cells = snapshot.grid_size * snapshot.grid_size

	var window: Dictionary = {
		"points": 0, "window_ticks": 0, "full": false, "from_tick": -1, "to_tick": -1,
	}
	if telemetry != null and is_instance_valid(telemetry) and telemetry.has_method("window_description"):
		window = telemetry.window_description()
	snapshot.history_points = int(window.get("points", 0))
	snapshot.history_window_ticks = int(window.get("window_ticks", 0))
	snapshot.history_full = bool(window.get("full", false))

	for faction in range(FACTION_COUNT):
		snapshot.factions.append(_faction_state(
			faction, counts, chambers, roster, development, telemetry, snapshot.total_cells
		))
	return snapshot


static func _faction_state(
	faction: int,
	counts: Dictionary,
	chambers: Dictionary,
	roster,
	development,
	telemetry,
	total_cells: int
) -> Dictionary:
	var chamber = chambers.get(faction, null) if chambers is Dictionary else null
	var live_ids: Array = []
	if roster != null and is_instance_valid(roster) and roster.has_method("live_ids"):
		live_ids = roster.live_ids(faction)
	var live_count: int = live_ids.size()
	var health_total: int = 0
	for entity_id in live_ids:
		health_total += _entity_health(roster.entity(int(entity_id)))
	var primary_id: int = faction + 1
	var primary_health: int = 0
	var primary_max_health: int = 0
	var aux_id: int = 0
	var aux_health: int = 0
	var aux_max_health: int = 0
	if roster != null and is_instance_valid(roster):
		var primary = roster.entity(primary_id)
		primary_health = _entity_health(primary)
		primary_max_health = _entity_max_health(primary)
		if development != null and development.has_method("auxiliary_id"):
			aux_id = int(development.auxiliary_id(faction))
		if aux_id > 0:
			var auxiliary = roster.entity(aux_id)
			aux_health = _entity_health(auxiliary)
			aux_max_health = _entity_max_health(auxiliary)

	var territory: int = maxi(0, int(counts.get(faction, 0)))
	var territory_delta: Dictionary = {"ok": false, "value": 0, "window_ticks": 0, "full": false}
	var shots_delta: Dictionary = {"ok": false, "value": 0, "window_ticks": 0, "full": false}
	var shots_total: int = 0
	var buildable: int = 0
	if telemetry != null and is_instance_valid(telemetry):
		territory_delta = telemetry.territory_delta(faction)
		shots_delta = telemetry.shots_delta(faction)
		shots_total = int(telemetry.production_shots(faction))
		buildable = int(telemetry.buildable(faction))

	var control_balls: int = 0
	var pending: int = 0
	var locked: int = 0
	var jammed: bool = false
	var chamber_damaged: bool = false
	if chamber != null and is_instance_valid(chamber):
		var balls = chamber.get("balls")
		control_balls = (balls as Array).size() if balls is Array else 0
		pending = int(chamber.get("pending_count"))
		locked = maxi(0, int(chamber.get("locked_remaining")))
		jammed = float(chamber.get("jammed_time_left")) > 0.0
		chamber_damaged = bool(chamber.get("is_damaged"))

	var mode: int = -1
	var reserve: int = 0
	var materials: int = 0
	var add_ball_price: int = 0
	var lucky_blast_price: int = 0
	if development != null and development.has_method("mode"):
		mode = int(development.mode(faction))
		reserve = int(development.reserve_balance(faction))
		materials = int(development.material_balance(faction))
		add_ball_price = int(development.add_ball_price)
		lucky_blast_price = int(development.lucky_blast_price)

	return {
		"faction_id": faction,
		"alive": live_count > 0,
		"live_turrets": live_count,
		"primary_id": primary_id,
		"primary_health": primary_health,
		"primary_max_health": primary_max_health,
		"health_total": health_total,
		"aux_id": aux_id,
		"aux_health": aux_health,
		"aux_max_health": aux_max_health,
		"territory_cells": territory,
		"territory_ratio": float(territory) / float(total_cells) if total_cells > 0 else 0.0,
		"territory_delta": int(territory_delta.get("value", 0)),
		"territory_delta_ok": bool(territory_delta.get("ok", false)),
		"territory_delta_full": bool(territory_delta.get("full", false)),
		"control_balls": control_balls,
		"pending": pending,
		"locked": locked,
		"jammed": jammed,
		"chamber_damaged": chamber_damaged,
		"mode": mode,
		"reserve": reserve,
		"materials": materials,
		"add_ball_price": add_ball_price,
		"lucky_blast_price": lucky_blast_price,
		"shots_total": shots_total,
		"shots_delta": int(shots_delta.get("value", 0)),
		"shots_delta_ok": bool(shots_delta.get("ok", false)),
		"shots_delta_full": bool(shots_delta.get("full", false)),
		"buildable": buildable,
	}
