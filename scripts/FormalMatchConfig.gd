extends RefCounted
class_name FormalMatchConfig

# G5-B0: the persisted identity of a formal match. This is the *initial*
# configuration, not the live controller state. FactionAIState remains the
# authority for who currently controls a faction.

const PLAY_SPECTATE: String = "spectate"
const PLAY_COMMAND: String = "command"
const PLAY_LAB: String = "lab"
const PLAY_CLASSIC: String = "classic"
const OPENING_FIRE := 6
const DEFAULT_CALLSIGN := "长风"
const OPENING_TICKS := 2 * MatchClock.TICKS_PER_SECOND
const PLAY_MODES: Array[String] = [PLAY_SPECTATE, PLAY_COMMAND, PLAY_LAB, PLAY_CLASSIC]

const WIN_ELIMINATION: String = "elimination"
const WIN_TIME_LIMIT: String = "time_limit"
const WIN_CONDITIONS: Array[String] = [WIN_ELIMINATION, WIN_TIME_LIMIT]

const DEFAULT_SEED: int = 12345
const DEFAULT_GRID: int = 40
const ALLOWED_GRIDS: Array[int] = [20, 30, 40, 50, 60]
const DEFAULT_PROFILE: int = FactionAIState.PROFILE_VERSION

const RULE_STANDARD: String = "standard"
const RULE_DYNAMIC: String = "dynamic"
const RULE_PRESETS: Array[String] = [RULE_STANDARD, RULE_DYNAMIC]
# The formal config keeps a stable short id; the live event block keeps its own
# id. event_runtime_id() is the single mapping between them, so the Codec and
# the restore path never grow a second, independent identity check.
const EVENT_CENTRAL_COLLAPSE: String = "central_collapse"
const EVENT_VERSION_CENTRAL: int = 1
const CENTRAL_PREVIEW_TICK: int = 21000
const CENTRAL_APPLY_TICK: int = 21600
const EVENT_INDUSTRIALIZATION: String = "industrialization"
const EVENT_VERSION_INDUSTRIALIZATION: int = 1
const INDUSTRIALIZATION_PREVIEW_TICK: int = 15600
const INDUSTRIALIZATION_APPLY_TICK: int = 16200
const EVENT_GRAVITY_LENS: String = "gravity_lens"
const EVENT_VERSION_GRAVITY: int = 2
const GRAVITY_PREVIEW_TICK: int = 21000
const GRAVITY_APPLY_TICK: int = 21600
const GRAVITY_END_TICK: int = 24300
const GRAVITY_OUTER_RATIO: float = 0.45
const GRAVITY_TURN_RATE: float = 1.0
const GRAVITY_CORE_CELLS: float = 1.0
const GRAVITY_FALLOFF: float = 0.25
const GRAVITY_MODEL: String = "radial_inbound_v2"

# G5-E4-C: the formal dynamic war draws exactly one event per match from this
# fixed, ordered pool. Changing the order or the salt needs a new pool version;
# the draw must never depend on a live random stream.
const EVENT_POOL_VERSION: int = 1
const EVENT_POOL: Array[String] = [
	EVENT_INDUSTRIALIZATION, EVENT_CENTRAL_COLLAPSE, EVENT_GRAVITY_LENS,
]
const EVENT_POOL_SALT: String = "ballwar.global_event.v1"
const EVENT_POOL_UNRESOLVED: String = ""


# G5-E4-A v1 freezes the timing. Free timing stays in the controlled lab entry.
static func event_runtime_id(event_id: String) -> String:
	match event_id:
		EVENT_CENTRAL_COLLAPSE:
			return CentralCollapseEvent.EVENT_ID
		EVENT_INDUSTRIALIZATION:
			return GlobalPhaseEvent.EVENT_INDUSTRIALIZATION
		EVENT_GRAVITY_LENS:
			return GravityField.MODEL_ONE_WAY
	return ""


static func event_width_for_grid(grid_size: int) -> int:
	return CentralCollapseEvent.width_for_grid(grid_size)


# 0 means "derive from the map"; an explicit width must match the derived one.
static func expected_event_width(config: Dictionary, grid_size: int) -> int:
	var width: int = int(config.get("event_width", 0))
	if width > 0:
		return width
	return event_width_for_grid(grid_size)


# FNV-1a over the UTF-8 bytes. Self-contained on purpose: the draw must not
# depend on Godot's hash() implementation, on the engine build, or on any live
# random stream. Same seed and same salt always give the same index.
static func _pool_hash(text: String) -> int:
	var value: int = 0x811C9DC5
	for byte in text.to_utf8_buffer():
		value = value ^ int(byte)
		value = (value * 0x01000193) & 0xFFFFFFFF
	return value


# Equal probability: one index out of EVENT_POOL.size() per match seed.
static func draw_dynamic_event(seed_value: int) -> String:
	var key: String = "%s|%d" % [EVENT_POOL_SALT, int(seed_value)]
	return EVENT_POOL[_pool_hash(key) % EVENT_POOL.size()]


# The selection happens before validation, not at the first tick: the panel
# hands over an unresolved dynamic config (event_id == "") and this fills in the
# identity, the frozen window and the territory rule the event implies.
# Already-resolved configs (saves, restarts, the lab) pass through untouched.
static func resolve_dynamic(config) -> Dictionary:
	if not config is Dictionary:
		return {}
	var result: Dictionary = (config as Dictionary).duplicate(true)
	if str(result.get("rule_preset", RULE_STANDARD)) != RULE_DYNAMIC:
		return result
	if str(result.get("event_id", EVENT_POOL_UNRESOLVED)) != EVENT_POOL_UNRESOLVED:
		return result
	var seed_raw = result.get("seed", DEFAULT_SEED)
	if not seed_raw is int:
		return result
	result["event_pool_version"] = EVENT_POOL_VERSION
	return _set_event_window(result, draw_dynamic_event(int(seed_raw)))


# Only the laboratory may explicitly choose a scenario from the setup UI.
# A resolved save or a non-lab config must never be rewritten by this helper.
static func choose_lab_event(config: Dictionary, event_id: String) -> Dictionary:
	if config.get("play_mode") != PLAY_LAB or config.get("rule_preset") != RULE_DYNAMIC \
			or config.get("map_id") != MapRules.CLASSIC_PLAINS or event_id not in EVENT_POOL \
			or config.get("event_id") != EVENT_POOL_UNRESOLVED or config.get("event_pool_version") != 0:
		return config
	return _set_event_window(config.duplicate(true), event_id)


static func _set_event_window(result: Dictionary, event_id: String) -> Dictionary:
	result["event_id"] = event_id
	match event_id:
		EVENT_CENTRAL_COLLAPSE:
			result["event_version"] = EVENT_VERSION_CENTRAL
			result["event_preview_tick"] = CENTRAL_PREVIEW_TICK
			result["event_apply_tick"] = CENTRAL_APPLY_TICK
			result["event_width"] = 0
			result["event_end_tick"] = 0
			result["territory_rule"] = MapRules.TERRITORY_NEUTRAL_EXPERIMENT
		EVENT_INDUSTRIALIZATION:
			result["event_version"] = EVENT_VERSION_INDUSTRIALIZATION
			result["event_preview_tick"] = INDUSTRIALIZATION_PREVIEW_TICK
			result["event_apply_tick"] = INDUSTRIALIZATION_APPLY_TICK
			result["event_width"] = 0
			result["event_end_tick"] = 0
			result["territory_rule"] = MapRules.TERRITORY_CLASSIC
		EVENT_GRAVITY_LENS:
			result["event_version"] = EVENT_VERSION_GRAVITY
			result["event_preview_tick"] = GRAVITY_PREVIEW_TICK
			result["event_apply_tick"] = GRAVITY_APPLY_TICK
			result["event_width"] = 0
			result["event_end_tick"] = GRAVITY_END_TICK
			result["event_outer_ratio"] = GRAVITY_OUTER_RATIO
			result["event_turn_rate"] = GRAVITY_TURN_RATE
			result["event_core_cells"] = GRAVITY_CORE_CELLS
			result["event_falloff"] = GRAVITY_FALLOFF
			result["event_model"] = GRAVITY_MODEL
			result["territory_rule"] = MapRules.TERRITORY_CLASSIC
	return result



# Shared by SaveGameCodec.validate_formal_state_block() and
# Main._restore_central_collapse(): the live block must keep the identity,
# version, window and width frozen in the initial config.
static func check_live_event_state(initial_config: Dictionary, state, grid_size: int) -> Dictionary:
	match str(initial_config.get("event_id", "")):
		EVENT_CENTRAL_COLLAPSE:
			return _check_central_state(initial_config, state, grid_size)
		EVENT_INDUSTRIALIZATION:
			return _check_industrialization_state(initial_config, state)
		EVENT_GRAVITY_LENS:
			return _check_gravity_state(initial_config, state, grid_size)
	return {"ok": false, "error": "dynamic war event identity"}


static func _check_central_state(initial_config: Dictionary, state, grid_size: int) -> Dictionary:
	if not state is Dictionary or (state as Dictionary).is_empty():
		return {"ok": false, "error": "dynamic war needs its central collapse state"}
	var block: Dictionary = state
	if str(block.get("event_id", "")) != event_runtime_id(EVENT_CENTRAL_COLLAPSE):
		return {"ok": false, "error": "dynamic war event identity"}
	if not block.get("version") is int \
		or int(block.get("version")) != int(initial_config.get("event_version", -1)):
		return {"ok": false, "error": "dynamic war event version"}
	if int(block.get("preview_tick", -1)) != int(initial_config.get("event_preview_tick", -2)) \
		or int(block.get("apply_tick", -1)) != int(initial_config.get("event_apply_tick", -2)):
		return {"ok": false, "error": "dynamic war event window"}
	var expected_width: int = expected_event_width(initial_config, grid_size)
	if expected_width <= 0 or int(block.get("width", -1)) != expected_width:
		return {"ok": false, "error": "dynamic war event width"}
	return {"ok": true}


static func _check_industrialization_state(initial_config: Dictionary, state) -> Dictionary:
	if not state is Dictionary or (state as Dictionary).is_empty():
		return {"ok": false, "error": "industrialization needs its live state"}
	var block: Dictionary = state
	if not block.get("enabled") is bool or not bool(block.get("enabled")):
		return {"ok": false, "error": "industrialization is not enabled"}
	if str(block.get("event_id", "")) != event_runtime_id(EVENT_INDUSTRIALIZATION):
		return {"ok": false, "error": "industrialization event identity"}
	if not block.get("version") is int \
		or int(block.get("version")) != int(initial_config.get("event_version", -1)):
		return {"ok": false, "error": "industrialization event version"}
	if int(block.get("preview_tick", -1)) != int(initial_config.get("event_preview_tick", -2)) \
		or int(block.get("apply_tick", -1)) != int(initial_config.get("event_apply_tick", -2)):
		return {"ok": false, "error": "industrialization event window"}
	return {"ok": true}


static func _check_gravity_state(initial_config: Dictionary, state, grid_size: int) -> Dictionary:
	if not state is Dictionary or (state as Dictionary).is_empty():
		return {"ok": false, "error": "gravity lens needs its live state"}
	var block: Dictionary = state
	if str(block.get("field_id", "")) != event_runtime_id(EVENT_GRAVITY_LENS) \
		or str(block.get("model", "")) != str(initial_config.get("event_model", GRAVITY_MODEL)):
		return {"ok": false, "error": "gravity lens event identity"}
	if not block.get("version") is int \
		or int(block.get("version")) != int(initial_config.get("event_version", -1)):
		return {"ok": false, "error": "gravity lens event version"}
	if int(block.get("preview_tick", -1)) != int(initial_config.get("event_preview_tick", -2)) \
		or int(block.get("apply_tick", -1)) != int(initial_config.get("event_apply_tick", -2)) \
		or int(block.get("end_tick", -1)) != int(initial_config.get("event_end_tick", -2)):
		return {"ok": false, "error": "gravity lens event window"}
	if not block.get("turn_rate") is float \
		or not is_equal_approx(float(block.get("turn_rate")), float(initial_config.get("event_turn_rate", -1.0))):
		return {"ok": false, "error": "gravity lens turn rate"}
	if not block.get("falloff_ratio") is float \
		or not is_equal_approx(float(block.get("falloff_ratio")), float(initial_config.get("event_falloff", -1.0))):
		return {"ok": false, "error": "gravity lens falloff"}
	# The frozen geometry is a pure function of the grid, so the Codec can reject
	# an impossible radius/core before the player ever continues the save.
	var cell_size: int = Battlefield.cell_size_for_grid(grid_size)
	if cell_size <= 0:
		return {"ok": false, "error": "gravity lens grid"}
	var map_size: float = float(grid_size * cell_size)
	var center = block.get("center")
	if not center is Array or (center as Array).size() != 2 \
		or not (center as Array)[0] is float or not (center as Array)[1] is float:
		return {"ok": false, "error": "gravity lens center"}
	var half: float = map_size * 0.5
	if not is_equal_approx(float((center as Array)[0]), half) \
		or not is_equal_approx(float((center as Array)[1]), half):
		return {"ok": false, "error": "gravity lens center"}
	var expected_outer: float = map_size * float(initial_config.get("event_outer_ratio", GRAVITY_OUTER_RATIO))
	var expected_core: float = float(cell_size) * float(initial_config.get("event_core_cells", GRAVITY_CORE_CELLS))
	if not block.get("outer_radius") is float or not is_equal_approx(float(block.get("outer_radius")), expected_outer):
		return {"ok": false, "error": "gravity lens outer radius"}
	if not block.get("core_radius") is float or not is_equal_approx(float(block.get("core_radius")), expected_core):
		return {"ok": false, "error": "gravity lens core radius"}
	return {"ok": true}


static func make(
	play_mode: String,
	human_faction: int,
	initial_controllers: Array,
	initial_personalities: Array,
	seed_value: int,
	grid_size: int,
	win_condition: String = WIN_ELIMINATION,
	time_limit_minutes: int = 15,
	observed_faction: int = 0,
	ai_profile: int = DEFAULT_PROFILE,
	save_slot: int = 1,
	overwrite_confirmed: bool = false,
	map_id: String = MapRules.DEFAULT_MAP,
	map_version: int = MapRules.DEFAULT_VERSION,
	territory_rule: String = MapRules.TERRITORY_CLASSIC,
	rule_preset: String = RULE_STANDARD,
	event_id: String = "",
	event_version: int = EVENT_VERSION_CENTRAL,
	event_preview_tick: int = CENTRAL_PREVIEW_TICK,
	event_apply_tick: int = CENTRAL_APPLY_TICK,
	event_width: int = 0,
	event_end_tick: int = 0,
	event_outer_ratio: float = GRAVITY_OUTER_RATIO,
	event_turn_rate: float = GRAVITY_TURN_RATE,
	event_core_cells: float = GRAVITY_CORE_CELLS,
	event_falloff: float = GRAVITY_FALLOFF,
	event_model: String = GRAVITY_MODEL,
	event_pool_version: int = 0,
	fire_aggregation_weight: int = GameConfig.FIRE_AGGREGATION_WEIGHT_DEFAULT
) -> Dictionary:
	return {
		"play_mode": play_mode,
		"human_faction": human_faction,
		"observed_faction": observed_faction,
		"initial_controllers": initial_controllers.duplicate(),
		"initial_personalities": initial_personalities.duplicate(),
		"seed": int(seed_value),
		"grid_size": int(grid_size),
		"win_condition": win_condition,
		"time_limit_minutes": int(time_limit_minutes),
		"ai_profile": int(ai_profile),
		"map_id": str(map_id),
		"map_version": int(map_version),
		"territory_rule": str(territory_rule),
		"rule_preset": str(rule_preset),
		"event_id": str(event_id),
		"event_version": int(event_version),
		"event_preview_tick": int(event_preview_tick),
		"event_apply_tick": int(event_apply_tick),
		"event_width": int(event_width),
		"event_end_tick": int(event_end_tick),
		"event_outer_ratio": float(event_outer_ratio),
		"event_turn_rate": float(event_turn_rate),
		"event_core_cells": float(event_core_cells),
		"event_falloff": float(event_falloff),
		"event_model": str(event_model),
		"event_pool_version": int(event_pool_version),
		"fire_aggregation_weight": int(fire_aggregation_weight),
		"save_slot": int(save_slot),
		"overwrite_confirmed": bool(overwrite_confirmed),
	}


static func validate(config) -> Dictionary:
	if not config is Dictionary:
		return {"ok": false, "error": "formal config is not a dictionary", "config": {}}
	var play_raw = config.get("play_mode", "")
	if not play_raw is String:
		return {"ok": false, "error": "formal play mode type", "config": {}}
	var play_mode: String = str(play_raw)
	if not PLAY_MODES.has(play_mode) or play_mode == PLAY_CLASSIC:
		return {"ok": false, "error": "formal play mode", "config": {}}
	# M1-0: faction slot count is derived from the map definition (4 today,
	# 6/8 for the planned polygon maps); controllers/personalities follow it.
	var map_raw = config.get("map_id", MapRules.DEFAULT_MAP)
	if not map_raw is String:
		return {"ok": false, "error": "formal map type", "config": {}}
	var map_id: String = str(map_raw)
	var version_raw = config.get("map_version", MapRules.DEFAULT_VERSION)
	if not version_raw is int:
		return {"ok": false, "error": "formal map version type", "config": {}}
	var map_version: int = int(version_raw)
	var map_definition: Dictionary = MapRules.resolve(map_id, map_version)
	if map_definition.is_empty():
		return {"ok": false, "error": "formal map identity", "config": {}}
	if not MapRules.is_formal_available(map_id) and MapRules.is_experimental_available(map_id) and play_mode != PLAY_LAB:
		return {"ok": false, "error": "experimental map requires war lab", "config": {}}
	var faction_count: int = int(map_definition.get("faction_count", 4))
	if faction_count < 2 or faction_count > 8:
		return {"ok": false, "error": "formal map faction count", "config": {}}
	var controllers = config.get("initial_controllers", null)
	var personalities = config.get("initial_personalities", null)
	if not controllers is Array or (controllers as Array).size() != faction_count:
		return {"ok": false, "error": "formal initial controllers", "config": {}}
	if not personalities is Array or (personalities as Array).size() != faction_count:
		return {"ok": false, "error": "formal initial personalities", "config": {}}
	for value in controllers:
		if not value is int or int(value) < int(FactionAIState.Controller.SCRIPT) or int(value) > int(FactionAIState.Controller.AI):
			return {"ok": false, "error": "formal controller value", "config": {}}
		if int(value) == int(FactionAIState.Controller.SCRIPT):
			return {"ok": false, "error": "formal play cannot use SCRIPT", "config": {}}
	for value in personalities:
		if not value is int or int(value) < 0 or int(value) > int(FactionAIState.Personality.DEFENSE):
			return {"ok": false, "error": "formal personality value", "config": {}}
	var human_raw = config.get("human_faction", -1)
	var observed_raw = config.get("observed_faction", -1)
	if not human_raw is int or not observed_raw is int:
		return {"ok": false, "error": "formal faction types", "config": {}}
	var human_faction: int = int(human_raw)
	var observed_faction: int = int(observed_raw)
	if human_faction < -1 or human_faction >= faction_count:
		return {"ok": false, "error": "formal human faction", "config": {}}
	if observed_faction < 0 or observed_faction >= faction_count:
		return {"ok": false, "error": "formal observed faction", "config": {}}
	var humans: int = 0
	for index in range(faction_count):
		if int(controllers[index]) == int(FactionAIState.Controller.HUMAN):
			humans += 1
			if play_mode != PLAY_LAB and human_faction >= 0 and human_faction != index:
				return {"ok": false, "error": "formal human faction mismatch", "config": {}}
	if play_mode == PLAY_SPECTATE:
		if humans != 0 or human_faction != -1:
			return {"ok": false, "error": "spectate must be all AI", "config": {}}
		for value in controllers:
			if int(value) != int(FactionAIState.Controller.AI):
				return {"ok": false, "error": "spectate must be all AI", "config": {}}
	elif play_mode == PLAY_COMMAND:
		if humans != 1 or human_faction < 0 or human_faction >= faction_count:
			return {"ok": false, "error": "command needs exactly one human", "config": {}}
		if int(controllers[human_faction]) != int(FactionAIState.Controller.HUMAN):
			return {"ok": false, "error": "command human faction", "config": {}}
		for index in range(faction_count):
			if index != human_faction and int(controllers[index]) != int(FactionAIState.Controller.AI):
				return {"ok": false, "error": "command others must be AI", "config": {}}
	elif play_mode == PLAY_LAB:
		if humans == 1 and human_faction < 0:
			return {"ok": false, "error": "lab human faction missing", "config": {}}
		if humans > 0 and human_faction >= 0 and int(controllers[human_faction]) != int(FactionAIState.Controller.HUMAN):
			return {"ok": false, "error": "lab human faction mismatch", "config": {}}
		if humans == 0:
			human_faction = -1
		var any_live: bool = false
		for value in controllers:
			if int(value) != int(FactionAIState.Controller.SCRIPT):
				any_live = true
				break
		if not any_live:
			return {"ok": false, "error": "lab needs an AI or human controller", "config": {}}
	var seed_value = config.get("seed", DEFAULT_SEED)
	if not seed_value is int:
		return {"ok": false, "error": "formal seed", "config": {}}
	var grid_raw = config.get("grid_size", DEFAULT_GRID)
	if not grid_raw is int:
		return {"ok": false, "error": "formal grid type", "config": {}}
	var grid_size: int = int(grid_raw)
	if not ALLOWED_GRIDS.has(grid_size) and not MapRules.is_scenario(map_id):
		return {"ok": false, "error": "formal grid", "config": {}}
	if not MapRules.allowed_grid_sizes(map_id).has(grid_size):
		return {"ok": false, "error": "formal map grid", "config": {}}
	var win_raw = config.get("win_condition", WIN_ELIMINATION)
	if not win_raw is String:
		return {"ok": false, "error": "formal win condition type", "config": {}}
	var win_condition: String = str(win_raw)
	if not WIN_CONDITIONS.has(win_condition):
		return {"ok": false, "error": "formal win condition", "config": {}}
	var minutes_raw = config.get("time_limit_minutes", GameConfig.DEFAULT_TIMED_MODE_MINUTES)
	if not minutes_raw is int:
		return {"ok": false, "error": "formal time limit type", "config": {}}
	var minutes: int = int(minutes_raw)
	if minutes < GameConfig.TIMED_MODE_MIN_MINUTES or minutes > GameConfig.TIMED_MODE_MAX_MINUTES:
		return {"ok": false, "error": "formal time limit", "config": {}}
	var profile_raw = config.get("ai_profile", DEFAULT_PROFILE)
	if not profile_raw is int:
		return {"ok": false, "error": "formal AI profile type", "config": {}}
	var profile: int = int(profile_raw)
	if profile < int(FactionAIState.PROFILE_LEGACY) or profile > int(FactionAIState.PROFILE_MAX):
		return {"ok": false, "error": "formal AI profile", "config": {}}
	var territory_raw = config.get("territory_rule", MapRules.TERRITORY_CLASSIC)
	if not territory_raw is String:
		return {"ok": false, "error": "formal territory rule type", "config": {}}
	var territory_rule: String = str(territory_raw)
	if not MapRules.territory_rule_known(territory_rule):
		return {"ok": false, "error": "formal territory rule", "config": {}}
	if MapRules.uses_polygon_layout(map_id) and territory_rule == MapRules.TERRITORY_NEUTRAL_EXPERIMENT:
		return {"ok": false, "error": "polygon maps cannot use neutral territory rule", "config": {}}
	var rule_raw = config.get("rule_preset", RULE_STANDARD)
	if not rule_raw is String:
		return {"ok": false, "error": "formal rule preset type", "config": {}}
	var rule_preset: String = str(rule_raw)
	if not RULE_PRESETS.has(rule_preset):
		return {"ok": false, "error": "formal rule preset", "config": {}}
	var event_raw = config.get("event_id", "")
	if not event_raw is String:
		return {"ok": false, "error": "formal event id type", "config": {}}
	var event_id: String = str(event_raw)
	var event_version_raw = config.get("event_version", EVENT_VERSION_CENTRAL)
	var preview_raw = config.get("event_preview_tick", CENTRAL_PREVIEW_TICK)
	var apply_raw = config.get("event_apply_tick", CENTRAL_APPLY_TICK)
	var width_raw = config.get("event_width", 0)
	var end_raw = config.get("event_end_tick", 0)
	var outer_raw = config.get("event_outer_ratio", GRAVITY_OUTER_RATIO)
	var turn_raw = config.get("event_turn_rate", GRAVITY_TURN_RATE)
	var core_raw = config.get("event_core_cells", GRAVITY_CORE_CELLS)
	var falloff_raw = config.get("event_falloff", GRAVITY_FALLOFF)
	var model_raw = config.get("event_model", GRAVITY_MODEL)
	var pool_raw = config.get("event_pool_version", 0)
	if not event_version_raw is int or not preview_raw is int or not apply_raw is int or not width_raw is int \
		or not end_raw is int or not outer_raw is float or not turn_raw is float \
		or not core_raw is float or not falloff_raw is float or not model_raw is String \
		or not pool_raw is int:
		return {"ok": false, "error": "formal event config types", "config": {}}
	var event_version: int = int(event_version_raw)
	var preview_tick: int = int(preview_raw)
	var apply_tick: int = int(apply_raw)
	var event_width: int = int(width_raw)
	var end_tick: int = int(end_raw)
	var outer_ratio: float = float(outer_raw)
	var turn_rate: float = float(turn_raw)
	var core_cells: float = float(core_raw)
	var falloff: float = float(falloff_raw)
	var model: String = str(model_raw)
	var event_pool_version: int = int(pool_raw)
	if event_pool_version != 0 and event_pool_version != EVENT_POOL_VERSION:
		return {"ok": false, "error": "formal event pool version", "config": {}}
	if rule_preset == RULE_STANDARD:
		if event_id != "":
			return {"ok": false, "error": "standard war cannot select an event", "config": {}}
		if event_pool_version != 0:
			return {"ok": false, "error": "standard war cannot carry an event pool", "config": {}}
	else:
		# Dynamic v1: industrialization is map-neutral and follows the effective
		# map range on polygon maps too; central collapse / gravity lens remain
		# verified on classic plains only.
		if map_id != MapRules.CLASSIC_PLAINS and event_id != EVENT_INDUSTRIALIZATION:
			return {"ok": false, "error": "dynamic war event is only verified on classic plains", "config": {}}
		if map_id != MapRules.CLASSIC_PLAINS and event_id == EVENT_INDUSTRIALIZATION and not MapRules.uses_polygon_layout(map_id):
			return {"ok": false, "error": "industrialization first release is classic plains or polygon maps only", "config": {}}
		match event_id:
			EVENT_CENTRAL_COLLAPSE:
				if map_id != MapRules.CLASSIC_PLAINS:
					return {"ok": false, "error": "central collapse is classic plains only", "config": {}}
				if event_version != EVENT_VERSION_CENTRAL:
					return {"ok": false, "error": "dynamic war event identity", "config": {}}
				if territory_rule != MapRules.TERRITORY_NEUTRAL_EXPERIMENT:
					return {"ok": false, "error": "dynamic war needs the neutral territory rule", "config": {}}
				if preview_tick != CENTRAL_PREVIEW_TICK or apply_tick != CENTRAL_APPLY_TICK:
					return {"ok": false, "error": "dynamic war event window", "config": {}}
				var expected_width: int = event_width_for_grid(grid_size)
				if expected_width <= 0 or (event_width != 0 and event_width != expected_width):
					return {"ok": false, "error": "dynamic war event width", "config": {}}
				if end_tick != 0:
					return {"ok": false, "error": "central collapse has no end window", "config": {}}
			EVENT_INDUSTRIALIZATION:
				if event_version != EVENT_VERSION_INDUSTRIALIZATION:
					return {"ok": false, "error": "dynamic war event identity", "config": {}}
				if territory_rule != MapRules.TERRITORY_CLASSIC:
					return {"ok": false, "error": "industrialization needs the classic territory rule", "config": {}}
				if preview_tick != INDUSTRIALIZATION_PREVIEW_TICK or apply_tick != INDUSTRIALIZATION_APPLY_TICK:
					return {"ok": false, "error": "dynamic war event window", "config": {}}
				if event_width != 0 or end_tick != 0:
					return {"ok": false, "error": "industrialization has no width or end window", "config": {}}
			EVENT_GRAVITY_LENS:
				if map_id != MapRules.CLASSIC_PLAINS:
					return {"ok": false, "error": "gravity lens is classic plains only", "config": {}}
				if event_version != EVENT_VERSION_GRAVITY:
					return {"ok": false, "error": "dynamic war event identity", "config": {}}
				if territory_rule != MapRules.TERRITORY_CLASSIC:
					return {"ok": false, "error": "gravity lens needs the classic territory rule", "config": {}}
				if preview_tick != GRAVITY_PREVIEW_TICK or apply_tick != GRAVITY_APPLY_TICK \
					or end_tick != GRAVITY_END_TICK:
					return {"ok": false, "error": "dynamic war event window", "config": {}}
				if event_width != 0:
					return {"ok": false, "error": "gravity lens has no collapse width", "config": {}}
				if not is_equal_approx(outer_ratio, GRAVITY_OUTER_RATIO) \
					or not is_equal_approx(turn_rate, GRAVITY_TURN_RATE) \
					or not is_equal_approx(core_cells, GRAVITY_CORE_CELLS) \
					or not is_equal_approx(falloff, GRAVITY_FALLOFF) \
					or model != GRAVITY_MODEL:
					return {"ok": false, "error": "gravity lens frozen parameters", "config": {}}
			_:
				return {"ok": false, "error": "dynamic war event identity", "config": {}}
		# A pool-resolved config must still be the event its seed draws. This is
		# what keeps a save or a restart from silently re-rolling the selection.
		if event_pool_version == EVENT_POOL_VERSION and event_id != draw_dynamic_event(int(seed_value)):
			return {"ok": false, "error": "dynamic war event does not match its seed", "config": {}}
	var aggregation_raw = config.get("fire_aggregation_weight", GameConfig.FIRE_AGGREGATION_WEIGHT_DEFAULT)
	if not aggregation_raw is int:
		return {"ok": false, "error": "formal fire aggregation weight type", "config": {}}
	var fire_aggregation_weight: int = int(aggregation_raw)
	if not GameConfig.FIRE_AGGREGATION_WEIGHTS.has(fire_aggregation_weight):
		return {"ok": false, "error": "formal fire aggregation weight", "config": {}}
	var slot_raw = config.get("save_slot", 1)
	if not slot_raw is int:
		return {"ok": false, "error": "formal save slot type", "config": {}}
	var slot: int = int(slot_raw)
	if slot < 1 or slot > 5:
		return {"ok": false, "error": "formal save slot", "config": {}}
	var overwrite = config.get("overwrite_confirmed", false)
	if not overwrite is bool:
		return {"ok": false, "error": "formal overwrite flag", "config": {}}
	var scenario = config.get("scenario", "")
	if not scenario is String or scenario not in ["", "throne", "capitals", "court"] \
			or (scenario == "court") != (map_id == MapRules.ROYAL_COURT) \
			or (scenario == "throne") != (map_id == MapRules.THRONE) \
			or (scenario == "capitals" and map_id != MapRules.HEXAGON_6) \
			or (scenario != "" and (play_mode != PLAY_COMMAND or rule_preset != RULE_STANDARD or win_condition != WIN_ELIMINATION)):
		return {"ok": false, "error": "scenario configuration", "config": {}}
	var clean := make(
			play_mode, human_faction, controllers, personalities, int(seed_value), grid_size,
			win_condition, minutes, observed_faction, profile, slot, bool(overwrite),
			map_id, map_version, territory_rule, rule_preset, event_id, event_version,
			preview_tick, apply_tick, event_width,
			end_tick, outer_ratio, turn_rate, core_cells, falloff, model,
			event_pool_version, fire_aggregation_weight
		)
	if scenario != "":
		clean["scenario"] = scenario
	if config.has("court_ai"):
		if scenario != "court" or not config.court_ai is int or config.court_ai not in [0, 1, 2]:
			return {"ok": false, "error": "court AI level", "config": {}}
		clean.court_ai = config.court_ai
	if config.has("callsign"):
		if play_mode != PLAY_COMMAND or not valid_callsign(config.callsign):
			return {"ok": false, "error": "commander callsign", "config": {}}
		clean.callsign = config.callsign
	if config.has("opening_volley"):
		if not config.opening_volley is bool or not config.opening_volley or not can_preload(map_id, play_mode):
			return {"ok": false, "error": "opening volley", "config": {}}
		clean.opening_volley = true
	if config.has("career_id"):
		var run = config.career_id
		if not config.has("training") or not run is String or run.length() > 48 or not run.is_valid_int() or run.left(1) in ["+", "-"]:
			return {"ok": false, "error": "court career", "config": {}}
		clean.career_id = run
	if config.has("training"):
		const Build = preload("res://scripts/CourtBuild.gd")
		var cap := Build.MAX_POINTS if clean.has("career_id") else 2
		if scenario != "court" or not clean.has("opening_volley") or not Build.valid(config.training, cap):
			return {"ok": false, "error": "court training", "config": {}}
		clean.training = config.training.duplicate(true)
	if config.has("trial_cards"):
		if not config.trial_cards is bool or not config.trial_cards or not config.has("stratagem"):
			return {"ok": false, "error": "court trial", "config": {}}
		clean.trial_cards = true
	if config.has("stratagem"):
		const Cards = preload("res://scripts/CourtCards.gd")
		var offers := Cards.TRIAL if clean.has("trial_cards") else Cards.deal(seed_value)
		if not clean.has("training") or not config.stratagem is int or seed_value < 0 \
				or config.stratagem not in offers:
			return {"ok": false, "error": "court stratagem", "config": {}}
		clean.stratagem = config.stratagem
	return {"ok": true, "error": "", "config": clean}


static func valid_callsign(value) -> bool:
	if not value is String or value.is_empty() or value.length() > 4:
		return false
	for i in value.length():
		var ch: int = value.unicode_at(i)
		if not ((ch >= 0x4e00 and ch <= 0x9fff) or (ch >= 48 and ch <= 57) \
				or (ch >= 65 and ch <= 90) or (ch >= 97 and ch <= 122)):
			return false
	return true


static func commander_name(base: String, id: int, human: int, callsign: String) -> String:
	if callsign.is_empty():
		return base
	if id == human:
		return callsign
	return DEFAULT_CALLSIGN if base == callsign.left(2) else base


static func can_preload(map_id: String, mode: String) -> bool:
	return mode in [PLAY_COMMAND, PLAY_SPECTATE] and map_id in [MapRules.HEXAGON_6, MapRules.THRONE,
		MapRules.ROYAL_COURT, MapRules.BORDER_FACILITY, MapRules.BORDER_FORTRESS, MapRules.STRATEGIC_CROSSROADS] \
		and MapRules.initial_fire_inventory(map_id) == 0 and MapRules.faction_setup(map_id).is_empty()


static func play_mode_label(play_mode: String) -> String:
	match play_mode:
		PLAY_SPECTATE:
			return "战争观战"
		PLAY_COMMAND:
			return "策略指挥"
		PLAY_LAB:
			return "战争实验室"
		PLAY_CLASSIC:
			return "经典战争"
	return "未知"


static func rule_label(rule_preset: String) -> String:
	if rule_preset == RULE_DYNAMIC:
		return "动态战争"
	return "标准战争"


static func faction_name(faction_id: int) -> String:
	return GameConfig.faction_nickname(faction_id)
