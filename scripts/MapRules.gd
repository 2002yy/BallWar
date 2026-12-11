extends RefCounted
class_name MapRules

# G5-C1: map identity and the rules that derive from it. A save carries only the
# map id/version; capacity, neutral permission and layouts are looked up here so
# a payload cannot declare its own entity capacity.

const CLASSIC_PLAINS: String = "classic_plains"
const BORDER_FACILITY: String = "border_facility"
const BORDER_FORTRESS: String = "border_fortress"
const DEFAULT_MAP: String = CLASSIC_PLAINS
const DEFAULT_VERSION: int = 1

const DEFINITIONS: Dictionary = {
	CLASSIC_PLAINS: {
		"display": "经典平原",
		"version": 1,
		"entity_capacity": 8,
		"allows_neutral": false,
		"facility_layout": "",
		"fortress_layout": "",
	},
	BORDER_FACILITY: {
		"display": "边境设施",
		"version": 1,
		"entity_capacity": 10,
		"allows_neutral": true,
		"facility_layout": "LR",
		"fortress_layout": "",
	},
	BORDER_FORTRESS: {
		"display": "边境堡垒",
		"version": 1,
		"entity_capacity": 8,
		"allows_neutral": false,
		"facility_layout": "",
		"fortress_layout": "B1",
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


# C1/C2 keep the legacy four auxiliary slots. C3 raises this to 10 (7-10) once
# neutral facilities reserve IDs 5/6.
static func auxiliary_max_id(map_id: String) -> int:
	return mini(8, entity_capacity(map_id))


static func allows_neutral(map_id: String) -> bool:
	return bool(definition(map_id).get("allows_neutral", false))


static func facility_layout(map_id: String) -> String:
	return str(definition(map_id).get("facility_layout", ""))


static func fortress_layout(map_id: String) -> String:
	return str(definition(map_id).get("fortress_layout", ""))
