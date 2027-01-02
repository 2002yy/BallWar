extends RefCounted
class_name GameRuntimeContext

var battlefield = null
var match_random: MatchRandom
var bullet_pool = null
# G5-A1 read-only observation. Null when no match is running; never a second
# authority for economy, territory or entities.
var telemetry = null
# G5-A2 controller/goal state. Null outside a match; never a second authority
# for economy or entities.
var ai_state = null
var turrets: Dictionary = {}
# The classic faction map remains the primary-turret compatibility view.
# The roster binds physical identities once per world, not once per resize.
var turret_roster: TurretRoster = null
# Only the debug lab uses the entity-keyed target map and round-robin routing.
# Never serialize this world with the four-faction classic schema.
var multi_turret_lab: bool = false
# G2-C fortress matches are ephemeral too: wall HP is not in the save schema.
var fortress_lab: bool = false
# G4-A facility matches: four primaries plus claimable neutral facilities.
# This selects the fixed six-entity save mode.
var facility_lab: bool = false
# G4-B reserve economy experiment. Classic four-turret match with a reserve
# gate, paid items and a dedicated save block.
var reserve_lab: bool = false
var reserve_economy = null
var reserve_gates: Array = [false, false, false, false]
# G4-C construction lab: four primaries plus 0-4 dynamically built auxiliaries.
var construction_lab: bool = false
var construction = null
# G4-D combined development mode: one authoritative direction per faction over
# the same 4-8 entity shape as construction. Reserve and material accounts live
# inside DevelopmentState; reserve_economy/construction stay null in this mode.
var development_lab: bool = false
var development = null
# G5-B0 formal match identity. formal_mode selects the formal HUD and permission
# model; the live controller authority stays in FactionAIState.
var formal_mode: bool = false
var formal_config: Dictionary = {}
var contest = null
# G5-C1 map identity. The rules are derived from map_id/map_version, never
# trusted from an arbitrary save field.
var map_id: String = MapRules.DEFAULT_MAP
var map_version: int = MapRules.DEFAULT_VERSION
var map_entity_capacity: int = 8
var map_shape_id: String = ""
var map_allows_neutral: bool = false
var territory_rule: String = MapRules.TERRITORY_CLASSIC
var map_has_facilities: bool = false
var map_facility_layout: String = ""
var map_fortress_layout: String = ""
# M1-4: new-match map initial conditions (territory/spawns/setup) are applied
# exactly once through formal initialization; restore never re-applies them.
var map_initial_setup_applied: bool = false
var human_faction: int = -1
var observed_faction: int = 0
var formal_slot_was_occupied: bool = false
var formal_overwrite_confirmed: bool = false
var formal_save_written: bool = false
# G5-E1 opt-in global phase event. Null/disabled in classic and formal modes.
var phase_event = null
# G5-E2-A opt-in central cross collapse experiment. Null unless explicitly enabled.
var central_collapse = null
# G5-E3-B opt-in gravity lens. Null unless explicitly enabled.
var gravity_field = null
# G5-D1 opt-in read-only war review ledger. Null unless explicitly enabled.
var war_review = null
var combat_turrets: Dictionary = {}
var last_dispatched_turret: Dictionary = {}
var selected_next_turret: Dictionary = {}
var chambers: Dictionary = {}
# F2: shared per-faction fire inventory and the Fire Flood runtime. Created with
# the match and saved in its own block; null outside a match.
var fire_system = null
# D1: dynamic faction count (M1 prep: up to 8) and diplomacy state. Null in
# classic/lab matches; created for formal matches and saved in its own block.
var faction_count: int = 4
var diplomacy = null
# D2: active local gravity fields (per-faction, dynamic faction_count). Null
# outside formal matches; created for formal matches and saved in its own block.
var local_gravity = null
var hud: Dictionary = {}
var ui_runtime: Dictionary = {}
var event_controller = null
var event_view = null
var current_config: Dictionary = {}
var current_layout: Dictionary = {}
var match_config = null

func reset() -> void:
    battlefield = null
    match_random = null
    bullet_pool = null
    telemetry = null
    ai_state = null
    turrets.clear()
    turret_roster = null
    multi_turret_lab = false
    fortress_lab = false
    facility_lab = false
    reserve_lab = false
    reserve_economy = null
    reserve_gates = [false, false, false, false]
    construction_lab = false
    construction = null
    development_lab = false
    development = null
    formal_mode = false
    formal_config.clear()
    contest = null
    map_id = MapRules.DEFAULT_MAP
    map_version = MapRules.DEFAULT_VERSION
    map_entity_capacity = 8
    map_shape_id = ""
    map_allows_neutral = false
    territory_rule = MapRules.TERRITORY_CLASSIC
    map_has_facilities = false
    map_facility_layout = ""
    map_fortress_layout = ""
    map_initial_setup_applied = false
    human_faction = -1
    observed_faction = 0
    formal_slot_was_occupied = false
    formal_overwrite_confirmed = false
    formal_save_written = false
    phase_event = null
    central_collapse = null
    gravity_field = null
    war_review = null
    combat_turrets.clear()
    last_dispatched_turret.clear()
    selected_next_turret.clear()
    chambers.clear()
    fire_system = null
    faction_count = 4
    diplomacy = null
    local_gravity = null
    hud.clear()
    ui_runtime.clear()
    event_controller = null
    event_view = null
    current_config.clear()
    current_layout.clear()
    match_config = null

func bind_classic_turrets() -> bool:
    # Primary turrets use stable entity IDs faction_id + 1 for every map
    # faction count (classic 1..4, hexagon 1..6, octagon 1..8). The classic
    # save/RNG/scene order stays unchanged.
    var bindings: Array = []
    if turrets.size() != faction_count:
        return false
    for faction_id in range(faction_count):
        var turret = turrets.get(faction_id)
        if not is_instance_valid(turret) or int(turret.faction_id) != faction_id:
            return false
        bindings.append({"id": faction_id + 1, "turret": turret})
    var roster := TurretRoster.new()
    if not roster.restore_bindings(bindings, faction_count + 1):
        return false
    turret_roster = roster
    return true

func set_config(config: Dictionary) -> void:
    current_config = config.duplicate(true)

func set_match_config(config) -> void:
    match_config = config

func set_layout(layout: Dictionary) -> void:
    current_layout = layout.duplicate(true)

func set_hud_parts(parts: Dictionary) -> void:
    hud = parts.duplicate(false)

func hud_ref(key: String, default_value = null):
    return hud.get(key, default_value)

func set_hud_ref(key: String, value) -> void:
    hud[key] = value

func ui_runtime_ref(key: String, default_value = null):
    return ui_runtime.get(key, default_value)

func set_ui_runtime_ref(key: String, value) -> void:
    ui_runtime[key] = value

func set_ui_runtime_parts(parts: Dictionary) -> void:
    for key in parts.keys():
        ui_runtime[key] = parts[key]
