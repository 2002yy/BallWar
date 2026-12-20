extends RefCounted
class_name MapRules

# G5-C1: map identity and the rules that derive from it. A save carries only the
# map id/version; capacity, neutral permission and layouts are looked up here so
# a payload cannot declare its own entity capacity.

const CLASSIC_PLAINS: String = "classic_plains"
const BORDER_FACILITY: String = "border_facility"
const BORDER_FORTRESS: String = "border_fortress"
# M1 maps. hexagon_6 (M1-1) and octagon_8 (M1-2) are formal-enabled; four_nations
# stays formal-unavailable until M1-4 flips its definition gate.
const ROYAL_COURT := "royal_court"
const COURT_GATES := [Rect2i(50, 44, 3, 3), Rect2i(19, 44, 3, 3), Rect2i(35, 16, 3, 3)]
const THRONE := "throne_bastion"
const HEXAGON_6: String = "hexagon_6"
const OCTAGON_8: String = "octagon_8"
const BRIDGEHEADS: String = "bridgeheads_8"
const RING_MAZE: String = "ring_maze"
const FOUR_NATIONS: String = "four_nations"
const STRATEGIC_CROSSROADS: String = "strategic_crossroads"
const CENTRAL_CITADEL: String = "central_citadel"
const DEFAULT_MAP: String = CLASSIC_PLAINS
const DEFAULT_VERSION: int = 1
const TERRITORY_CLASSIC: String = "classic"
const TERRITORY_NEUTRAL_EXPERIMENT: String = "neutral_experiment"
const TERRITORY_RULES: Array[String] = [TERRITORY_CLASSIC, TERRITORY_NEUTRAL_EXPERIMENT]

const DEFINITIONS: Dictionary = {
	CLASSIC_PLAINS: {
		"display": "经典平原",
		"version": 1,
		"entity_capacity": 8,
		"allows_neutral": false,
		"facility_layout": "",
		"fortress_layout": "",
		# M1-6C / V07-0 ruling: symmetric silent starting fire for new matches.
		"initial_fire_inventory": 32,
		"formal_available": true,
	},
	BORDER_FACILITY: {
		"display": "边境设施",
		"version": 1,
		"entity_capacity": 10,
		"allows_neutral": true,
		"facility_layout": "LR",
		"fortress_layout": "",
		"formal_available": true,
	},
	BORDER_FORTRESS: {
		"display": "边境堡垒",
		"version": 1,
		"entity_capacity": 8,
		"allows_neutral": false,
		"facility_layout": "",
		"fortress_layout": "B1",
		# Legacy B1 formal map keeps all-permanent walls; lab B1 stays mixed.
		"fortress_wall_types": "permanent",
		"formal_available": true,
	},
	# Command-only scenarios are selected within the matching seat count.
	ROYAL_COURT: {
		"display": "七方王城",
		"version": 1,
		"entity_capacity": 14,
		"allows_neutral": true,
		"formal_available": false,
		"scenario": true,
		"initial_neutral_regions": [
			{"origin": [49, 43], "size": [5, 5]},
			{"origin": [18, 43], "size": [5, 5]},
			{"origin": [34, 15], "size": [5, 5]},
		],
		"facility_layout": "",
		"fortress_layout": "royal",
		"faction_count": 7,
		"shape": "hexagon_6",
		"layout": "polygon_inner_region_sector",
		"default_grid_size": 72,
		"allowed_grid_sizes": [72],
		"initial_polygon_partition": {
			"inner_faction": 0,
			"inner_scale": 0.42,
			"outer_factions": [1, 2, 3, 4, 5, 6],
		},
		"turret_spawns": [
			{"faction": 0, "cell": [36, 36], "aim": "ring360", "scan_speed": 0.95},
			{"faction": 1, "polar": {"center": [36, 36], "radius": 28, "angle_deg": 0}, "aim": "center"},
			{"faction": 2, "polar": {"center": [36, 36], "radius": 28, "angle_deg": 60}, "aim": "center"},
			{"faction": 3, "polar": {"center": [36, 36], "radius": 28, "angle_deg": 120}, "aim": "center"},
			{"faction": 4, "polar": {"center": [36, 36], "radius": 28, "angle_deg": 180}, "aim": "center"},
			{"faction": 5, "polar": {"center": [36, 36], "radius": 28, "angle_deg": 240}, "aim": "center"},
			{"faction": 6, "polar": {"center": [36, 36], "radius": 28, "angle_deg": 300}, "aim": "center"},
		],
	},
	THRONE: {
		"display": "中央王座",
		"version": 1,
		"entity_capacity": 12,
		"allows_neutral": true,
		"initial_neutral_regions": [{"origin": [22, 22], "size": [28, 28]}],
		"facility_layout": "",
		"fortress_layout": "throne",
		"faction_count": 6,
		"shape": "hexagon_6",
		"layout": "polygon_equal_angle_sector",
		"default_grid_size": 72,
		"allowed_grid_sizes": [72],
		"formal_available": false,
		"scenario": true,
	},
	HEXAGON_6: {
		"display": "正六边形·六方争霸",
		"version": 1,
		"entity_capacity": 12,
		"allows_neutral": false,
		"facility_layout": "",
		"fortress_layout": "",
		"faction_count": 6,
		"shape": "hexagon_6",
		"layout": "polygon_equal_angle_sector",
		"default_grid_size": 60,
		"allowed_grid_sizes": [40, 60],
		"formal_available": true,
	},
	OCTAGON_8: {
		"display": "正八边形·八角笼",
		"version": 1,
		"entity_capacity": 16,
		"allows_neutral": false,
		"facility_layout": "",
		"fortress_layout": "",
		"faction_count": 8,
		"shape": "octagon_8",
		"layout": "polygon_equal_angle_sector",
		"default_grid_size": 60,
		"allowed_grid_sizes": [40, 60],
		# M1-6C / V07-0 ruling: symmetric silent starting fire for new matches.
		"initial_fire_inventory": 32,
		"formal_available": true,
	},
	RING_MAZE: {
		"display": "环形迷宫",
		"version": 1,
		"entity_capacity": 8,
		"allows_neutral": true,
		"facility_layout": "",
		"fortress_layout": RING_MAZE,
		"faction_count": 4,
		"default_grid_size": 40,
		"allowed_grid_sizes": [40],
		"initial_neutral_regions": [{"origin": [16, 16], "size": [8, 8]}],
		"initial_fire_inventory": 32,
		"experimental_available": true,
		"formal_available": false,
	},
	STRATEGIC_CROSSROADS: {
		"display": "战略十字路口",
		"version": 1,
		"entity_capacity": 8,
		"allows_neutral": true,
		"facility_layout": "",
		"fortress_layout": "strategic_crossroads",
		"faction_count": 4,
		"shape": "",
		"layout": "legacy_classic",
		"default_grid_size": 40,
		"allowed_grid_sizes": [40],
		"initial_neutral_regions": [
			{"origin": [16, 16], "size": [8, 8]},
		],
		"formal_available": true,
		"experimental_available": true,
	},
	FOUR_NATIONS: {
		"display": "四国纷争",
		"version": 1,
		"entity_capacity": 8,
		"allows_neutral": false,
		"facility_layout": "",
		"fortress_layout": "four_nations",
		"faction_count": 4,
		"shape": "",
		"layout": "legacy_classic",
		"design_id": "four_nations_conflict",
		"default_grid_size": 40,
		"allowed_grid_sizes": [40],
		# M1-4 candidate B: four connected, exact, 1600-cell asymmetric regions.
		# faction 0 fortress 336 / 1 industry 380 / 2 expansion 504 / 3 military 380.
		"initial_territory_regions": [
			{"faction": 0, "rects": [[0, 0, 16, 21]]},
			{"faction": 1, "rects": [[16, 0, 20, 19]]},
			{"faction": 2, "rects": [[36, 0, 4, 19], [16, 19, 24, 2], [20, 21, 20, 19]]},
			{"faction": 3, "rects": [[0, 21, 20, 19]]},
		],
		# Continuous grid coordinates (cell units, not cell indices); cell_size
		# converts to local pixels. All primaries aim at the battlefield centre.
		"turret_spawns": [
			{"faction": 0, "cell": [5.5, 5.5], "aim": "center"},
			{"faction": 1, "cell": [32.5, 5.5], "aim": "center"},
			{"faction": 2, "cell": [33.5, 33.5], "aim": "center"},
			{"faction": 3, "cell": [6.5, 33.5], "aim": "center"},
		],
		# Initial faction setup (UI level 1/2/3; runtime internal upgrade_level is
		# level - 1). Applied once at new-match formal initialization only.
		"faction_setup": [
			{"faction": 0, "archetype": "fortress", "display": "要塞", "initial_control_balls": 1, "turret_level": 1, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0}},
			{"faction": 1, "archetype": "industry", "display": "工业", "initial_control_balls": 2, "turret_level": 1, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0}},
			{"faction": 2, "archetype": "expansion", "display": "扩张", "initial_control_balls": 1, "turret_level": 1, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0}},
			# T2 tuning candidate (distinct from the Lv.2 turret itself): a small
			# opening fire inventory lets the II-level turret actually convert its
			# +50% cadence before the slow chamber production catches up.
			{"faction": 3, "archetype": "military", "display": "军事", "initial_control_balls": 1, "turret_level": 2, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 200}},
		],
		"experimental_available": true,
		"formal_available": true,
	},
	CENTRAL_CITADEL: {
		"display": "中央孤城",
		"version": 1,
		"entity_capacity": 14,
		"allows_neutral": false,
		"facility_layout": "",
		"fortress_layout": "central_citadel",
		"faction_count": 7,
		"shape": "hexagon_6",
		"layout": "polygon_inner_region_sector",
		"default_grid_size": 60,
		"allowed_grid_sizes": [60],
		# M1-5: polygon shape (hexagon) carries 7 factions: faction 0 is the
		# inner scaled hexagon (0.42), outer factions 1..6 are 60-degree sectors.
		"initial_polygon_partition": {
			"inner_faction": 0,
			"inner_scale": 0.42,
			"outer_factions": [1, 2, 3, 4, 5, 6],
		},
		"turret_spawns": [
			{"faction": 0, "cell": [30, 30], "aim": "ring360", "scan_speed": 0.95},
			{"faction": 1, "polar": {"center": [30, 30], "radius": 23, "angle_deg": 0}, "aim": "center"},
			{"faction": 2, "polar": {"center": [30, 30], "radius": 23, "angle_deg": 60}, "aim": "center"},
			{"faction": 3, "polar": {"center": [30, 30], "radius": 23, "angle_deg": 120}, "aim": "center"},
			{"faction": 4, "polar": {"center": [30, 30], "radius": 23, "angle_deg": 180}, "aim": "center"},
			{"faction": 5, "polar": {"center": [30, 30], "radius": 23, "angle_deg": 240}, "aim": "center"},
			{"faction": 6, "polar": {"center": [30, 30], "radius": 23, "angle_deg": 300}, "aim": "center"},
		],
		"faction_setup": [
			{"faction": 0, "archetype": "standard", "display": "中央", "initial_control_balls": 3, "turret_level": 2, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 256}},
			{"faction": 1, "archetype": "standard", "display": "外围1", "initial_control_balls": 1, "turret_level": 1, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0}},
			{"faction": 2, "archetype": "standard", "display": "外围2", "initial_control_balls": 1, "turret_level": 1, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0}},
			{"faction": 3, "archetype": "standard", "display": "外围3", "initial_control_balls": 1, "turret_level": 1, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0}},
			{"faction": 4, "archetype": "standard", "display": "外围4", "initial_control_balls": 1, "turret_level": 1, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0}},
			{"faction": 5, "archetype": "standard", "display": "外围5", "initial_control_balls": 1, "turret_level": 1, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0}},
			{"faction": 6, "archetype": "standard", "display": "外围6", "initial_control_balls": 1, "turret_level": 1, "extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0}},
		],
		"experimental_available": true,
		"formal_available": true,
	},
	BRIDGEHEADS: {
		"display": "八方飞地",
		"version": 1,
		"entity_capacity": 16,
		"allows_neutral": false,
		"facility_layout": "",
		"fortress_layout": "",
		"faction_count": 8,
		"shape": "octagon_8",
		"layout": "bridgeheads_8",
		"default_grid_size": 60,
		"allowed_grid_sizes": [60],
		"initial_fire_inventory": 32,
		"formal_available": true,
	},
}


static func is_known(map_id: String) -> bool:
	return DEFINITIONS.has(map_id)


static func definition(map_id: String) -> Dictionary:
	return (DEFINITIONS.get(map_id, {}) as Dictionary).duplicate(true)


static func resolve(map_id: String, version: int) -> Dictionary:
	var def: Dictionary = definition(map_id)
	if def.is_empty() or int(def.get("version", -1)) != version:
		return {}
	return def


static func display_name(map_id: String) -> String:
	return str(definition(map_id).get("display", "未知地图"))


static func version(map_id: String) -> int:
	return int(definition(map_id).get("version", -1))


static func entity_capacity(map_id: String) -> int:
	return int(definition(map_id).get("entity_capacity", 8))


static func faction_count(map_id: String) -> int:
	return int(definition(map_id).get("faction_count", 4))


static func shape_id(map_id: String) -> String:
	return str(definition(map_id).get("shape", ""))


static func layout_id(map_id: String) -> String:
	return str(definition(map_id).get("layout", "legacy_classic"))


static func design_id(map_id: String) -> String:
	return str(definition(map_id).get("design_id", ""))


static func uses_polygon_layout(map_id: String) -> bool:
	return not shape_id(map_id).is_empty()


static func planned_map_ids() -> Array[String]:
	return [HEXAGON_6, OCTAGON_8, FOUR_NATIONS, STRATEGIC_CROSSROADS, CENTRAL_CITADEL]


static func is_experimental_available(map_id: String) -> bool:
	return bool(definition(map_id).get("experimental_available", false))


static func is_playable_available(map_id: String) -> bool:
	return is_formal_available(map_id) or is_experimental_available(map_id) or is_scenario(map_id)


static func is_scenario(map_id: String) -> bool:
	return bool(definition(map_id).get("scenario", false))


static func initial_neutral_regions(map_id: String) -> Array:
	var raw = definition(map_id).get("initial_neutral_regions", [])
	if raw is Array:
		return (raw as Array).duplicate(true)
	return []


static func has_initial_neutral_regions(map_id: String) -> bool:
	return not initial_neutral_regions(map_id).is_empty()


# M1-4 T0: map-defined asymmetric initial conditions. Maps without these keys
# keep the historical classic initialization unchanged.
static func initial_territory_regions(map_id: String) -> Array:
	var raw = definition(map_id).get("initial_territory_regions", [])
	if raw is Array:
		return (raw as Array).duplicate(true)
	return []


static func has_initial_territory_regions(map_id: String) -> bool:
	return not initial_territory_regions(map_id).is_empty()


static func initial_polygon_partition(map_id: String) -> Dictionary:
	var raw = definition(map_id).get("initial_polygon_partition", {})
	if not raw is Dictionary or (raw as Dictionary).is_empty():
		return {}
	var outer_raw = (raw as Dictionary).get("outer_factions", [])
	var outer: Array = []
	if outer_raw is Array:
		for value in outer_raw:
			outer.append(int(value))
	return {
		"inner_faction": int((raw as Dictionary).get("inner_faction", -1)),
		"inner_scale": float((raw as Dictionary).get("inner_scale", 0.0)),
		"outer_factions": outer,
	}


static func has_initial_polygon_partition(map_id: String) -> bool:
	return not initial_polygon_partition(map_id).is_empty()


static func turret_spawns(map_id: String) -> Array:
	var raw = definition(map_id).get("turret_spawns", [])
	var out: Array = []
	if not raw is Array:
		return out
	for item in raw:
		if not item is Dictionary:
			continue
		var cell_raw = (item as Dictionary).get("cell", null)
		var cell := Vector2.ZERO
		if cell_raw is Array and (cell_raw as Array).size() == 2:
			cell = Vector2(float((cell_raw as Array)[0]), float((cell_raw as Array)[1]))
		elif cell_raw is Vector2:
			cell = cell_raw
		elif (item as Dictionary).get("polar", null) is Dictionary:
			# Analytic polar spawn: runtime computes from trig so the map table
			# never stores rounded physical coordinates.
			var polar: Dictionary = (item as Dictionary).get("polar", {})
			var center_raw = polar.get("center", null)
			if not center_raw is Array or (center_raw as Array).size() != 2:
				continue
			var center := Vector2(float((center_raw as Array)[0]), float((center_raw as Array)[1]))
			var radius: float = float(polar.get("radius", 0.0))
			var angle_deg: float = float(polar.get("angle_deg", 0.0))
			var angle: float = deg_to_rad(angle_deg)
			cell = center + Vector2(cos(angle), sin(angle)) * radius
		else:
			continue
		out.append({
			"faction": int((item as Dictionary).get("faction", -1)),
			"cell": cell,
			"aim": str((item as Dictionary).get("aim", "center")),
			"scan_speed": float((item as Dictionary).get("scan_speed", 0.95)),
		})
	return out


# Optional 360-degree ring scan speed for a map-defined turret spawn (rad/s).
static func turret_scan_speed(map_id: String, faction_id: int) -> float:
	for entry in turret_spawns(map_id):
		if int(entry.get("faction", -1)) == faction_id:
			return float(entry.get("scan_speed", 0.95))
	return 0.95


static func faction_setup(map_id: String) -> Array:
	var raw = definition(map_id).get("faction_setup", [])
	var out: Array = []
	if not raw is Array:
		return out
	for item in raw:
		if not item is Dictionary:
			continue
		var extra = (item as Dictionary).get("extra_resources", {})
		var resources: Dictionary = {"reserve": 0, "materials": 0, "fire_inventory": 0}
		if extra is Dictionary:
			for key in ["reserve", "materials", "fire_inventory"]:
				resources[key] = int((extra as Dictionary).get(key, 0))
		out.append({
			"faction": int((item as Dictionary).get("faction", -1)),
			"archetype": str((item as Dictionary).get("archetype", "standard")),
			"display": str((item as Dictionary).get("display", "")),
			"initial_control_balls": int((item as Dictionary).get("initial_control_balls", 1)),
			"turret_level": int((item as Dictionary).get("turret_level", 1)),
			"extra_resources": resources,
		})
	return out


# M1-6C: symmetric silent starting fire shared by every faction when a map has
# no per-faction setup block. It is initial state (grant_initial_inventory),
# never production or test injection, and is applied once at new-match setup.
static func initial_fire_inventory(map_id: String) -> int:
	return int(definition(map_id).get("initial_fire_inventory", 0))


static func has_custom_initial_setup(map_id: String) -> bool:
	return has_initial_territory_regions(map_id) or has_initial_polygon_partition(map_id) \
		or not turret_spawns(map_id).is_empty() or not faction_setup(map_id).is_empty() \
		or initial_fire_inventory(map_id) > 0


static func faction_display_name(map_id: String, faction_id: int) -> String:
	for entry in faction_setup(map_id):
		if int(entry.get("faction", -1)) == faction_id and str(entry.get("display", "")) != "":
			return str(entry["display"])
	return GameConfig.faction_name(faction_id)


# nickname=true gives the war-review short names on default maps; asymmetric
# maps use their country names for both surfaces.
static func faction_display_names(map_id: String, count: int, nickname: bool = false) -> Dictionary:
	var out: Dictionary = {}
	var custom: Dictionary = {}
	for entry in faction_setup(map_id):
		var label: String = str(entry.get("display", ""))
		if label != "":
			custom[int(entry.get("faction", -1))] = label
	for faction_id in range(count):
		if custom.has(faction_id):
			out[faction_id] = str(custom[faction_id])
		elif nickname:
			out[faction_id] = GameConfig.faction_nickname(faction_id)
		else:
			out[faction_id] = GameConfig.faction_name(faction_id)
	return out


# Single validation/authority for map-defined initial conditions. Returns the
# normalized data so runtime, preview and tests never parse the definition
# twice. Maps without custom initial conditions return ok=true with empty lists.
static func validate_initial_conditions(map_id: String, grid_size: int) -> Dictionary:
	var result: Dictionary = {
		"ok": true,
		"error": "",
		"territory_regions": initial_territory_regions(map_id),
		"polygon_partition": initial_polygon_partition(map_id),
		"turret_spawns": turret_spawns(map_id),
		"faction_setup": faction_setup(map_id),
		"initial_fire_inventory": initial_fire_inventory(map_id),
	}
	if not is_known(map_id):
		result["ok"] = false
		result["error"] = "unknown map"
		return result
	var fc: int = faction_count(map_id)
	var regions: Array = result["territory_regions"]
	var polygon_spec: Dictionary = result["polygon_partition"]
	var spawns: Array = result["turret_spawns"]
	var setup: Array = result["faction_setup"]
	var symmetric_fire: int = int(result["initial_fire_inventory"])
	if regions.is_empty() and polygon_spec.is_empty() and spawns.is_empty() and setup.is_empty() and symmetric_fire == 0:
		return result
	if grid_size <= 0:
		result["ok"] = false
		result["error"] = "initial conditions grid"
		return result
	var symmetric_cap: int = maxi(GameConfig.FACTION_FIRE_INVENTORY_CAP, GameConfig.WILD_MAX_PENDING_COUNT)
	if symmetric_fire < 0 or symmetric_fire > symmetric_cap:
		result["ok"] = false
		result["error"] = "symmetric initial fire range"
		return result
	if symmetric_fire > 0 and not setup.is_empty():
		result["ok"] = false
		result["error"] = "symmetric initial fire cannot combine with faction setup"
		return result
	if not setup.is_empty():
		if setup.size() != fc:
			result["ok"] = false
			result["error"] = "faction setup count"
			return result
		var seen: Dictionary = {}
		var max_inventory: int = maxi(GameConfig.FACTION_FIRE_INVENTORY_CAP, GameConfig.WILD_MAX_PENDING_COUNT)
		for raw in setup:
			if not raw is Dictionary:
				result["ok"] = false
				result["error"] = "faction setup entry"
				return result
			var entry: Dictionary = raw
			var fid: int = int(entry.get("faction", -1))
			if fid < 0 or fid >= fc or seen.has(fid):
				result["ok"] = false
				result["error"] = "faction setup id"
				return result
			seen[fid] = true
			if not MapDefinition.ARCHETYPES.has(str(entry.get("archetype", ""))):
				result["ok"] = false
				result["error"] = "faction setup archetype"
				return result
			if str(entry.get("display", "")) == "":
				result["ok"] = false
				result["error"] = "faction setup display"
				return result
			var balls: int = int(entry.get("initial_control_balls", 0))
			if balls < 1 or balls > GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
				result["ok"] = false
				result["error"] = "faction setup control balls"
				return result
			var level: int = int(entry.get("turret_level", 0))
			if level < 1 or level > GameConfig.TURRET_UPGRADE_MAX_LEVEL + 1:
				result["ok"] = false
				result["error"] = "faction setup turret level"
				return result
			var extra = entry.get("extra_resources", {})
			if not extra is Dictionary:
				result["ok"] = false
				result["error"] = "faction setup extra resources"
				return result
			for key in (extra as Dictionary).keys():
				if not (key in ["reserve", "materials", "fire_inventory"]):
					result["ok"] = false
					result["error"] = "faction setup resource key"
					return result
				var value = (extra as Dictionary)[key]
				if not (value is int) or int(value) < 0:
					result["ok"] = false
					result["error"] = "faction setup resource value"
					return result
			if int((extra as Dictionary).get("reserve", 0)) > ReserveEconomy.CAPACITY:
				result["ok"] = false
				result["error"] = "faction setup reserve cap"
				return result
			if int((extra as Dictionary).get("materials", 0)) > ConstructionState.CAPACITY:
				result["ok"] = false
				result["error"] = "faction setup materials cap"
				return result
			if int((extra as Dictionary).get("fire_inventory", 0)) > max_inventory:
				result["ok"] = false
				result["error"] = "faction setup fire inventory cap"
				return result
	var owners: Array = []
	if not polygon_spec.is_empty():
		var shape_id: String = shape_id(map_id)
		if shape_id == "":
			result["ok"] = false
			result["error"] = "polygon partition without polygon shape"
			return result
		if not regions.is_empty():
			result["ok"] = false
			result["error"] = "map cannot define both polygon partition and square regions"
			return result
		var outer_factions: Array = polygon_spec.get("outer_factions", [])
		var partition: Dictionary = MapDefinition.partition_cells_inner_region(
			shape_id, grid_size, int(polygon_spec.get("inner_faction", -1)),
			float(polygon_spec.get("inner_scale", 0.0)), outer_factions, fc
		)
		if not bool(partition.get("ok", false)):
			result["ok"] = false
			result["error"] = "polygon partition: %s" % str(partition.get("error", "invalid"))
			return result
		owners = partition.get("owners", [])
		result["counts"] = partition.get("counts", [])
		result["total"] = int(partition.get("total", 0))
	elif not regions.is_empty():
		var fill: Dictionary = MapDefinition.fill_region_owners(regions, grid_size, fc)
		if not bool(fill.get("ok", false)):
			result["ok"] = false
			result["error"] = "territory regions: %s" % str(fill.get("error", "invalid"))
			return result
		owners = fill.get("owners", [])
		var full_mask: Array = []
		for x in range(grid_size):
			var column: Array[bool] = []
			for y in range(grid_size):
				column.append(true)
			full_mask.append(column)
		for faction_id in range(fc):
			if not MapDefinition.faction_connected(owners, full_mask, grid_size, faction_id):
				result["ok"] = false
				result["error"] = "territory regions disconnected faction %d" % faction_id
				return result
		result["counts"] = fill.get("counts", [])
	if not spawns.is_empty():
		if spawns.size() != fc:
			result["ok"] = false
			result["error"] = "turret spawn count"
			return result
		var seen_spawn: Dictionary = {}
		for raw in spawns:
			if not raw is Dictionary:
				result["ok"] = false
				result["error"] = "turret spawn entry"
				return result
			var entry: Dictionary = raw
			var fid: int = int(entry.get("faction", -1))
			if fid < 0 or fid >= fc or seen_spawn.has(fid):
				result["ok"] = false
				result["error"] = "turret spawn faction"
				return result
			seen_spawn[fid] = true
			var cell: Vector2 = entry.get("cell", Vector2.ZERO)
			if not cell.is_finite() or cell.x < 0.0 or cell.y < 0.0 or cell.x >= float(grid_size) or cell.y >= float(grid_size):
				result["ok"] = false
				result["error"] = "turret spawn cell bounds"
				return result
			var aim_mode: String = str(entry.get("aim", ""))
			if not (aim_mode in ["center", "ring360"]):
				result["ok"] = false
				result["error"] = "turret spawn aim"
				return result
			var scan_speed: float = float(entry.get("scan_speed", 0.95))
			if not is_finite(scan_speed) or scan_speed <= 0.0 or scan_speed > 10.0:
				result["ok"] = false
				result["error"] = "turret spawn scan speed"
				return result
			if not owners.is_empty():
				var cell_index := Vector2i(floori(cell.x), floori(cell.y))
				if not MapDefinition.is_effective_cell(MapDefinition.effective_mask(shape_id(map_id), grid_size), cell_index) \
					and shape_id(map_id) != "":
					result["ok"] = false
					result["error"] = "turret spawn outside map shape"
					return result
				if int(owners[cell_index.x][cell_index.y]) != fid:
					result["ok"] = false
					result["error"] = "turret spawn outside faction territory"
					return result
	return result


# Neutral ownership is allowed when the legacy territory rule requests it or
# when the map definition itself declares initial neutral regions (M1-3).
static func neutral_allowed_for_map(map_id: String, territory_rule: String) -> bool:
	if uses_polygon_layout(map_id):
		return is_scenario(map_id)
	return territory_allows_neutral(territory_rule) or has_initial_neutral_regions(map_id)


static func default_grid_size(map_id: String) -> int:
	return int(definition(map_id).get("default_grid_size", 40))


static func allowed_grid_sizes(map_id: String) -> Array:
	var raw = definition(map_id).get("allowed_grid_sizes", null)
	if raw is Array and not (raw as Array).is_empty():
		var out: Array = []
		for value in raw:
			out.append(int(value))
		return out
	return [20, 30, 40, 50, 60]


# C1/C2 keep the legacy four auxiliary slots. C3 raises this to 10 (7-10) once
# neutral facilities reserve IDs 5/6.
static func auxiliary_max_id(map_id: String) -> int:
	if map_id == BORDER_FACILITY:
		return 10
	if uses_polygon_layout(map_id):
		# M1 polygon maps: primaries are IDs 1..faction_count; auxiliary slots
		# start at faction_count+1 and run to entity_capacity (hex 7..12, oct 9..16).
		return maxi(entity_capacity(map_id), faction_count(map_id) + 1)
	return mini(8, entity_capacity(map_id))


# A map can be recognized by MapRules while its entity/terrain combination is
# not implemented yet. The definition's formal_available flag is the single
# authority for formal entry, setup UI, experimental entry and save restore.
# Planned maps stay false until their own slice (M1-1/M1-2/M1-4) flips it.
static func is_formal_available(map_id: String) -> bool:
	return bool(definition(map_id).get("formal_available", false))


static func territory_rule_known(rule_id: String) -> bool:
	return TERRITORY_RULES.has(rule_id)


static func territory_allows_neutral(rule_id: String) -> bool:
	return rule_id == TERRITORY_NEUTRAL_EXPERIMENT


# One parser for every save surface. The top-level fields, the formal block and
# its initial config must either be absent (legacy) or agree exactly; a missing
# half, null, wrong type or unknown version is an error, not a silent fallback.
static func parse_save_identity(clean: Dictionary) -> Dictionary:
	var ids: Array[String] = []
	var versions: Array[int] = []
	var top_has: bool = clean.has("map_id")
	var top_version_has: bool = clean.has("map_version")
	if top_has or top_version_has:
		if not top_has or not top_version_has:
			return {"ok": false, "error": "map id/version must appear together"}
		var top_check: Dictionary = _validate_identity_pair(clean.get("map_id"), clean.get("map_version"))
		if not bool(top_check.get("ok", false)):
			return top_check
		ids.append(str(top_check["map_id"]))
		versions.append(int(top_check["map_version"]))

	if clean.has("formal_state"):
		var formal = clean.get("formal_state")
		if not formal is Dictionary or (formal as Dictionary).is_empty():
			return {"ok": false, "error": "formal_state shape"}
		var f_has: bool = (formal as Dictionary).has("map_id")
		var f_version_has: bool = (formal as Dictionary).has("map_version")
		if f_has or f_version_has:
			if not f_has or not f_version_has:
				return {"ok": false, "error": "formal map id/version must appear together"}
			var f_check: Dictionary = _validate_identity_pair((formal as Dictionary).get("map_id"), (formal as Dictionary).get("map_version"))
			if not bool(f_check.get("ok", false)):
				return f_check
			ids.append(str(f_check["map_id"]))
			versions.append(int(f_check["map_version"]))
		var config = (formal as Dictionary).get("initial_config", null)
		if not config is Dictionary:
			return {"ok": false, "error": "formal initial config shape"}
		var c_has: bool = (config as Dictionary).has("map_id")
		var c_version_has: bool = (config as Dictionary).has("map_version")
		if c_has or c_version_has:
			if not c_has or not c_version_has:
				return {"ok": false, "error": "formal config map id/version must appear together"}
			var c_check: Dictionary = _validate_identity_pair((config as Dictionary).get("map_id"), (config as Dictionary).get("map_version"))
			if not bool(c_check.get("ok", false)):
				return c_check
			ids.append(str(c_check["map_id"]))
			versions.append(int(c_check["map_version"]))

	if ids.is_empty():
		return {"ok": true, "error": "", "map_id": DEFAULT_MAP, "map_version": DEFAULT_VERSION, "legacy": true}
	for index in range(1, ids.size()):
		if ids[index] != ids[0] or versions[index] != versions[0]:
			return {"ok": false, "error": "map identity sources disagree"}
	var map_id: String = ids[0]
	var map_version: int = versions[0]
	if not is_playable_available(map_id):
		return {"ok": false, "error": "map is not available for formal play"}
	if not clean.has("formal_state") and map_id != CLASSIC_PLAINS:
		return {"ok": false, "error": "non-formal save cannot use a formal map"}
	return {"ok": true, "error": "", "map_id": map_id, "map_version": map_version, "legacy": false}


static func _validate_identity_pair(raw_id, raw_version) -> Dictionary:
	if not raw_id is String or str(raw_id).is_empty():
		return {"ok": false, "error": "map id is missing, null or not a string"}
	if not raw_version is int:
		return {"ok": false, "error": "map version is missing, null or not an integer"}
	var map_id: String = str(raw_id)
	var map_version: int = int(raw_version)
	if resolve(map_id, map_version).is_empty():
		return {"ok": false, "error": "unknown map id or version"}
	return {"ok": true, "error": "", "map_id": map_id, "map_version": map_version}


static func parse_territory_rule(clean: Dictionary) -> Dictionary:
	var rules: Array[String] = []
	var top_has: bool = clean.has("territory_rule")
	if top_has:
		if not clean.get("territory_rule") is String:
			return {"ok": false, "error": "territory rule is null or not a string"}
		var top_rule: String = str(clean.get("territory_rule"))
		if not territory_rule_known(top_rule):
			return {"ok": false, "error": "unknown territory rule"}
		rules.append(top_rule)
	if clean.has("formal_state"):
		var formal = clean.get("formal_state")
		if not formal is Dictionary:
			return {"ok": false, "error": "formal_state shape"}
		if (formal as Dictionary).has("territory_rule"):
			if not (formal as Dictionary).get("territory_rule") is String:
				return {"ok": false, "error": "formal territory rule is null or not a string"}
			var formal_rule: String = str((formal as Dictionary).get("territory_rule"))
			if not territory_rule_known(formal_rule):
				return {"ok": false, "error": "unknown formal territory rule"}
			rules.append(formal_rule)
		var config = (formal as Dictionary).get("initial_config", null)
		if config is Dictionary and (config as Dictionary).has("territory_rule"):
			if not (config as Dictionary).get("territory_rule") is String:
				return {"ok": false, "error": "config territory rule is null or not a string"}
			var config_rule: String = str((config as Dictionary).get("territory_rule"))
			if not territory_rule_known(config_rule):
				return {"ok": false, "error": "unknown config territory rule"}
			rules.append(config_rule)
	if rules.is_empty():
		return {"ok": true, "error": "", "territory_rule": TERRITORY_CLASSIC, "legacy": true}
	for index in range(1, rules.size()):
		if rules[index] != rules[0]:
			return {"ok": false, "error": "territory rule sources disagree"}
	var rule: String = rules[0]
	if not clean.has("formal_state") and rule != TERRITORY_CLASSIC:
		return {"ok": false, "error": "non-formal save cannot use the neutral territory experiment"}
	return {"ok": true, "error": "", "territory_rule": rule, "legacy": false}


static func allows_neutral(map_id: String) -> bool:
	return bool(definition(map_id).get("allows_neutral", false))


static func facility_layout(map_id: String) -> String:
	return str(definition(map_id).get("facility_layout", ""))


# C5: the only maps the normal setup UI may offer. Experimental maps and future
# drafts stay out until their own acceptance closes.
static func formal_map_ids() -> Array[String]:
	var out: Array[String] = []
	for map_id in DEFINITIONS.keys():
		if is_formal_available(str(map_id)):
			out.append(str(map_id))
	return out


static func rules_summary(map_id: String) -> String:
	match map_id:
		BORDER_FACILITY:
			return "4 主炮 + 2 中立设施（LR）+ 每方 1 座辅助塔；容量 10"
		BORDER_FORTRESS:
			return "4 主炮 + B1 永久反射墙 + 每方 1 座辅助塔；容量 8"
		ROYAL_COURT:
			return "门楼九格占五格。王城陷落时，活着且占两门的野心家独胜。"
		THRONE:
			return "双重城门 · 夺下中央 16 格中的 9 格，守住 30 秒。"
		HEXAGON_6:
			return "正六边形 6 方 · 60° 旋转对称 · 扇区初始领土"
		OCTAGON_8:
			return "正八边形 8 方 · 45° 旋转对称 · 扇区初始领土"
		BRIDGEHEADS:
			return "八方飞地 · 每家一块中央飞地，隔两席也能议价。可结成三方联军。"
		RING_MAZE:
			return "环形迷宫 · 实验室专属\n三层环墙各有四处缺口，外环另有四道可击破的铜色闸门。中央 64 格开局中立。"
		STRATEGIC_CROSSROADS:
			return "战略十字路口 · 4 方 · 永久墙/可破坏闸口 · 中央 8×8 中立领土"
		FOUR_NATIONS:
			return "四国纷争 · 1600格不对称 4 方\n要塞 336格 · 1球 · I级 · 2道永久墙\n工业 380格 · 2球 · I级（经济优势）\n扩张 504格 · 1球 · I级（地缘/外交优势）\n军事 380格 · 1球 · II级炮台 · 初始火力 200"
		CENTRAL_CITADEL:
			return "中央孤城 · 七方混战 · 60×60 正六边形\n中央 416格 · 3球 · II级 · 初始火力256\n6组永久墙 · 360°扫描 · 与六国接壤\n外围各约320格 · 1球 · I级 · 彼此争夺"
		_:
			return "4 主炮 + 每方 1 座辅助塔；无中立设施与墙体；容量 8"

# Facility slots 5 and 6 are placed by the map layout, not by the save. Both
# the codec and the restore path call this so a payload cannot move a facility
# to a cell the map never offered.
static func facility_points(map_id: String, grid_size: int) -> Array:
	var layout: String = facility_layout(map_id).to_lower()
	if layout.is_empty():
		return []
	return facility_points_for_layout(grid_size, layout)


static func facility_points_for_layout(grid_size: int, layout: String) -> Array:
	var g: float = float(grid_size)
	var q: float = g * 0.25 + 0.5
	var r: float = g - q
	var h: float = g * 0.5
	var h2: float = g - h
	if layout == "tb":
		return [Vector2(h, q), Vector2(h2, r)]
	return [Vector2(q, h), Vector2(r, h2)]


static func fortress_layout(map_id: String) -> String:
	return str(definition(map_id).get("fortress_layout", ""))


# M1-3 T0: the map definition is the authority for formal wall types. A map
# with fortress_wall_types="permanent" (legacy B1) keeps permanent walls; other
# maps use each layout spec's own breakable flag unchanged.
static func fortress_wall_types(map_id: String) -> String:
	return str(definition(map_id).get("fortress_wall_types", "spec"))


static func wall_specs(map_id: String, grid_size: int) -> Array:
	var layout: String = fortress_layout(map_id)
	if layout.is_empty():
		return []
	var specs: Array = FortressLayouts.specs(layout, grid_size)
	if fortress_wall_types(map_id) == "permanent":
		for raw in specs:
			if raw is Dictionary:
				raw["breakable"] = false
	return specs
