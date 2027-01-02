extends RefCounted
class_name BattleSnapshot

# G5-A1/A2: immutable-by-copy, value-only battle state.
#
# Rules:
# - no Node/Turret/Chamber references escape into AI or report code;
# - capture only reads. It never draws RNG, never writes owners/accounts and
#   never mutates the telemetry it reads from;
# - every consumer gets a fresh dictionary, so one planner cannot pollute what
#   the next planner reads in the same decision round.

const FACTION_COUNT: int = 4

var tick: int = 0
var grid_size: int = 0
var total_cells: int = 0
var is_game_over: bool = false
var history_points: int = 0
var history_window_ticks: int = 0
var history_full: bool = false

var _factions: Array = []


func seconds() -> float:
	return float(tick) / 60.0


func faction_count() -> int:
	return _factions.size()


func faction(faction_id: int) -> Dictionary:
	if faction_id < 0 or faction_id >= _factions.size():
		return {}
	return (_factions[faction_id] as Dictionary).duplicate(true)


func factions_copy() -> Array:
	return _factions.duplicate(true)


# Factory used by capture and by planner tests. Inputs are copied, so callers
# cannot keep a live reference into the snapshot.
static func create(
	snapshot_tick: int,
	grid: int,
	game_over: bool,
	factions: Array,
	history: Dictionary = {},
	total_cells_value: int = -1
) -> BattleSnapshot:
	var snapshot := BattleSnapshot.new()
	snapshot.tick = maxi(0, snapshot_tick)
	snapshot.grid_size = maxi(0, grid)
	snapshot.total_cells = total_cells_value if total_cells_value > 0 else snapshot.grid_size * snapshot.grid_size
	snapshot.is_game_over = game_over
	snapshot.history_points = int(history.get("points", 0))
	snapshot.history_window_ticks = int(history.get("window_ticks", 0))
	snapshot.history_full = bool(history.get("full", false))
	snapshot._factions = factions.duplicate(true)
	return snapshot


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
	is_game_over_value: bool,
	selected_next: Dictionary = {},
	last_dispatched: Dictionary = {},
	fire_system = null,
	diplomacy = null
) -> BattleSnapshot:
	var snapshot_tick_value: int = maxi(0, snapshot_tick)
	var faction_total: int = FACTION_COUNT
	if battlefield != null and is_instance_valid(battlefield) and battlefield.get("faction_count") != null:
		faction_total = maxi(2, int(battlefield.get("faction_count")))
	var counts: Dictionary = {}
	for faction in range(faction_total):
		counts[faction] = 0
	var grid: int = 0
	var total_cells_value: int = -1
	if battlefield != null and is_instance_valid(battlefield):
		grid = int(battlefield.get("grid_size"))
		if battlefield.has_method("total_cells"):
			total_cells_value = int(battlefield.call("total_cells"))
		var raw_counts = battlefield.call("count_cells_by_team") if battlefield.has_method("count_cells_by_team") else battlefield.get("owner_counts")
		if raw_counts is Dictionary:
			for faction in range(faction_total):
				counts[faction] = maxi(0, int(raw_counts.get(faction, 0)))

	var window: Dictionary = {
		"points": 0, "window_ticks": 0, "full": false, "from_tick": -1, "to_tick": -1,
	}
	if telemetry != null and is_instance_valid(telemetry) and telemetry.has_method("window_description"):
		window = telemetry.window_description()

	var effective_total: int = total_cells_value if total_cells_value > 0 else grid * grid
	var factions: Array = []
	for faction in range(faction_total):
		factions.append(_faction_state(
			faction, counts, chambers, roster, development, telemetry,
			effective_total, snapshot_tick_value, selected_next, last_dispatched, fire_system, diplomacy
		))
	return create(snapshot_tick_value, grid, is_game_over_value, factions, window, effective_total)


static func _faction_state(
	faction: int,
	counts: Dictionary,
	chambers: Dictionary,
	roster,
	development,
	telemetry,
	total_cells: int,
	_state_tick: int,
	selected_next: Dictionary,
	last_dispatched: Dictionary,
	fire_system = null,
	diplomacy = null
) -> Dictionary:
	var chamber = chambers.get(faction, null) if chambers is Dictionary else null
	var live_ids: Array = []
	if roster != null and is_instance_valid(roster) and roster.has_method("live_ids"):
		live_ids = roster.live_ids(faction)
	var live_count: int = live_ids.size()
	var health_total: int = 0
	var health_max_total: int = 0
	for entity_id in live_ids:
		var entity = roster.entity(int(entity_id))
		health_total += _entity_health(entity)
		health_max_total += _entity_max_health(entity)

	var primary_id: int = faction + 1
	var primary_health: int = 0
	var primary_max_health: int = 0
	var aux_id: int = 0
	var aux_health: int = 0
	var aux_max_health: int = 0
	var next_turret_id: int = 0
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
		# Next firing turret by stable entity id. A stale selection falls back to
		# the round-robin order; the dead primary is never resurrected as a name.
		var selected_id: int = int(selected_next.get(faction, 0))
		if selected_id > 0:
			var selected_entity = roster.entity(selected_id)
			if selected_entity != null and is_instance_valid(selected_entity) \
				and int(selected_entity.get("faction_id")) == faction \
				and not bool(selected_entity.get("is_destroyed")):
				next_turret_id = selected_id
		if next_turret_id == 0:
			var next_entity = roster.next_live_turret(faction, int(last_dispatched.get(faction, 0)))
			if next_entity != null and is_instance_valid(next_entity):
				next_turret_id = int(roster.id_of(next_entity))

	var territory: int = maxi(0, int(counts.get(faction, 0)))
	var territory_delta: Dictionary = {"ok": false, "value": 0, "window_ticks": 0, "full": false}
	var shots_delta: Dictionary = {"ok": false, "value": 0, "window_ticks": 0, "full": false}
	var entities_delta: Dictionary = {"ok": false, "value": 0, "window_ticks": 0, "full": false}
	# shots_total / shots_delta are LOGICAL fire points (capability metric).
	# production_entities_total / production_entities_delta are physical shells
	# (performance/report metric), never a production-capability input.
	var shots_total: int = 0
	var production_entities_total: int = 0
	var buildable: int = 0
	if telemetry != null and is_instance_valid(telemetry):
		territory_delta = telemetry.territory_delta(faction)
		shots_delta = telemetry.shots_delta(faction)
		if telemetry.has_method("entities_delta"):
			entities_delta = telemetry.entities_delta(faction)
		shots_total = int(telemetry.production_shots(faction))
		if telemetry.has_method("production_entities"):
			production_entities_total = int(telemetry.production_entities(faction))
		buildable = int(telemetry.buildable(faction))

	var control_balls: int = 0
	var pending: int = 0
	var locked_remaining: int = 0
	var is_locked: bool = false
	var jammed: bool = false
	var chamber_damaged: bool = false
	if chamber != null and is_instance_valid(chamber):
		var balls = chamber.get("balls")
		control_balls = (balls as Array).size() if balls is Array else 0
		pending = int(chamber.get("pending_count"))
		locked_remaining = maxi(0, int(chamber.get("locked_remaining")))
		is_locked = bool(chamber.get("is_locked"))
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

	# F2-C1: fire pipeline / upgrade summary for the AI planner.
	var fire_mode: bool = fire_system != null
	var fire_inventory: int = 0
	var fire_reserve_target: int = 0
	if fire_mode:
		fire_inventory = int(fire_system.inventory[faction])
		fire_reserve_target = int(fire_system.reserve_target[faction])
	var upgrade_level_min: int = -1
	if fire_mode and roster != null and is_instance_valid(roster):
		for entity_id in live_ids:
			var entity = roster.entity(int(entity_id))
			if entity == null or not is_instance_valid(entity):
				continue
			var level: int = int(entity.get("upgrade_level")) if entity.get("upgrade_level") != null else 0
			if level >= GameConfig.TURRET_UPGRADE_MAX_LEVEL:
				continue
			if upgrade_level_min < 0 or level < upgrade_level_min:
				upgrade_level_min = level
	var upgrade_cost: int = GameConfig.get_turret_upgrade_cost(upgrade_level_min) if upgrade_level_min >= 0 else 0

	# D1 diplomacy summary (dynamic faction ids; -1 when no ally/diplomacy).
	var ally_id: int = -1
	var allies: Array[int] = []
	var alliance_initiator: bool = false
	var protection_remaining: int = 0
	if diplomacy != null and diplomacy.has_method("are_allies"):
		if diplomacy.has_method("ally_of"):
			ally_id = int(diplomacy.ally_of(faction))
		if ally_id >= 0:
			for id in range(counts.size()):
				if diplomacy.are_allies(faction, id):
					allies.append(id)
			alliance_initiator = diplomacy.is_initiator(faction) if diplomacy.has_method("is_initiator") else false
			if diplomacy.has_method("protection_remaining"):
				protection_remaining = int(diplomacy.protection_remaining(faction, _state_tick))

	return {
		"faction_id": faction,
		"alive": live_count > 0,
		"live_turrets": live_count,
		"primary_id": primary_id,
		"primary_health": primary_health,
		"primary_max_health": primary_max_health,
		"health_total": health_total,
		"health_max_total": health_max_total,
		"aux_id": aux_id,
		"aux_health": aux_health,
		"aux_max_health": aux_max_health,
		"next_turret_id": next_turret_id,
		"territory_cells": territory,
		"territory_ratio": float(territory) / float(total_cells) if total_cells > 0 else 0.0,
		"territory_delta": int(territory_delta.get("value", 0)),
		"territory_delta_ok": bool(territory_delta.get("ok", false)),
		"territory_delta_full": bool(territory_delta.get("full", false)),
		"control_balls": control_balls,
		"max_control_balls": GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER,
		"pending": pending,
		"locked_remaining": locked_remaining,
		"is_locked": is_locked,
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
		"production_entities_total": production_entities_total,
		"production_entities_delta": int(entities_delta.get("value", 0)),
		"production_entities_delta_ok": bool(entities_delta.get("ok", false)),
		"production_entities_delta_full": bool(entities_delta.get("full", false)),
		"ally_id": ally_id,
		"allies": allies,
		"alliance_initiator": alliance_initiator,
		"protection_remaining": protection_remaining,
		"buildable": buildable,
		"fire_mode": fire_mode,
		"fire_inventory": fire_inventory,
		"fire_reserve_target": fire_reserve_target,
		"upgrade_level_min": upgrade_level_min,
		"upgrade_cost": upgrade_cost,
	}
