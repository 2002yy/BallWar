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
const HEXAGON_6: String = "hexagon_6"
const OCTAGON_8: String = "octagon_8"
const FOUR_NATIONS: String = "four_nations"
const STRATEGIC_CROSSROADS: String = "strategic_crossroads"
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
		"formal_available": true,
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
		"fortress_layout": "",
		"faction_count": 4,
		"shape": "",
		"layout": "legacy_classic",
		"design_id": "four_nations_conflict",
		"formal_available": false,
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
	return [HEXAGON_6, OCTAGON_8, FOUR_NATIONS, STRATEGIC_CROSSROADS]


static func is_experimental_available(map_id: String) -> bool:
	return bool(definition(map_id).get("experimental_available", false))


static func is_playable_available(map_id: String) -> bool:
	return is_formal_available(map_id) or is_experimental_available(map_id)


static func initial_neutral_regions(map_id: String) -> Array:
	var raw = definition(map_id).get("initial_neutral_regions", [])
	if raw is Array:
		return (raw as Array).duplicate(true)
	return []


static func has_initial_neutral_regions(map_id: String) -> bool:
	return not initial_neutral_regions(map_id).is_empty()


# Neutral ownership is allowed when the legacy territory rule requests it or
# when the map definition itself declares initial neutral regions (M1-3).
# Polygon maps continue to reject neutral territory in this slice.
static func neutral_allowed_for_map(map_id: String, territory_rule: String) -> bool:
	if uses_polygon_layout(map_id):
		return false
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
		HEXAGON_6:
			return "正六边形 6 方 · 60° 旋转对称 · 扇区初始领土"
		OCTAGON_8:
			return "正八边形 8 方 · 45° 旋转对称 · 扇区初始领土"
		STRATEGIC_CROSSROADS:
			return "战略十字路口 · 4 方 · 永久墙/可破坏闸口 · 中央 8×8 中立领土"
		FOUR_NATIONS:
			return "四国纷争 · 不对称 4 方设计候选（未启用）"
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
