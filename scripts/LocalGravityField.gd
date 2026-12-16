extends RefCounted
class_name LocalGravityField

# D2 active local gravity field. One faction-owned lens with an absolute
# lifetime (inclusive ticks start_tick..end_tick). The direction math reuses
# GravityField.turn_direction unchanged; this wrapper adds faction ownership,
# lifetime ticks and save validation. It never damages, spawns or slows bullets.

const VERSION: int = 1
const MAX_TURN_RATE: float = 12.0
const MAX_CORE_CELLS: float = 4.0

var version: int = VERSION
var faction_id: int = -1
var center: Vector2 = Vector2.ZERO
var outer_radius: float = 0.0
var core_radius: float = 0.0
var turn_rate: float = 0.0
var falloff_ratio: float = 0.25
var model: String = GravityField.MODEL_ONE_WAY
var start_tick: int = 0
var end_tick: int = 0

var _math: GravityField = null


func setup_local(
	faction: int,
	center_value: Vector2,
	radius_value: float,
	core_value: float,
	rate_value: float,
	falloff_value: float,
	model_id: String,
	start_value: int,
	end_value: int
) -> bool:
	if faction < 0 or faction > GameConfig.FACTION_ID_MAX:
		return false
	if not center_value.is_finite() or not is_finite(radius_value) or not is_finite(core_value):
		return false
	if not is_finite(rate_value) or not is_finite(falloff_value):
		return false
	if radius_value <= 0.0 or core_value < 0.0 or core_value >= radius_value:
		return false
	if rate_value < 0.0 or rate_value > MAX_TURN_RATE:
		return false
	if falloff_value < 0.0 or falloff_value >= 1.0:
		return false
	if not model_id in GravityField.MODEL_IDS:
		return false
	if start_value < 0 or end_value < start_value:
		return false
	var math := GravityField.new()
	if not math.setup(center_value, radius_value, core_value, rate_value, falloff_value, model_id):
		return false
	_math = math
	version = VERSION
	faction_id = faction
	center = center_value
	outer_radius = radius_value
	core_radius = core_value
	turn_rate = rate_value
	falloff_ratio = falloff_value
	model = model_id
	start_tick = start_value
	end_tick = end_value
	return true


func validate_geometry(map_size: float, cell_size: float) -> bool:
	if not is_finite(map_size) or not is_finite(cell_size) or map_size <= 0.0 or cell_size <= 0.0:
		return false
	if not center.is_finite():
		return false
	if center.x < 0.0 or center.y < 0.0 or center.x > map_size or center.y > map_size:
		return false
	if outer_radius <= 0.0 or outer_radius > map_size * GameConfig.LOCAL_GRAVITY_MAX_RADIUS_RATIO:
		return false
	if core_radius < 0.0 or core_radius >= outer_radius or core_radius > cell_size * MAX_CORE_CELLS:
		return false
	return true


# Hot path used by Bullet.step_tick. No allocations.
func turn_direction(direction: Vector2, position: Vector2, delta: float, identity: int = 0) -> Vector2:
	if _math == null:
		return direction
	return _math.turn_direction(direction, position, delta, identity)


func strength_at(position: Vector2) -> float:
	return _math.strength_at(position) if _math != null else 0.0


func is_active_at(tick: int) -> bool:
	return tick >= start_tick and tick <= end_tick


func export_state() -> Dictionary:
	return {
		"version": VERSION,
		"faction_id": faction_id,
		"center": [center.x, center.y],
		"outer_radius": outer_radius,
		"core_radius": core_radius,
		"turn_rate": turn_rate,
		"falloff_ratio": falloff_ratio,
		"model": model,
		"start_tick": start_tick,
		"end_tick": end_tick,
	}


static func _is_int(value) -> bool:
	return typeof(value) == TYPE_INT


static func _is_number(value) -> bool:
	var kind: int = typeof(value)
	return kind == TYPE_INT or kind == TYPE_FLOAT


static func validate_state(data, map_size: float, cell_size: float, match_tick: int) -> Dictionary:
	if not data is Dictionary:
		return {"ok": false, "error": "local gravity field shape"}
	if not _is_int(data.get("version")) or int(data.get("version")) != VERSION:
		return {"ok": false, "error": "local gravity field version"}
	var faction_raw = data.get("faction_id")
	if not _is_int(faction_raw) or int(faction_raw) < 0 or int(faction_raw) > GameConfig.FACTION_ID_MAX:
		return {"ok": false, "error": "local gravity field faction"}
	var raw_center = data.get("center", null)
	if not raw_center is Array or (raw_center as Array).size() != 2 \
		or not _is_number(raw_center[0]) or not _is_number(raw_center[1]):
		return {"ok": false, "error": "local gravity field center"}
	var center_value := Vector2(float(raw_center[0]), float(raw_center[1]))
	if not center_value.is_finite():
		return {"ok": false, "error": "local gravity field center"}
	for key in ["outer_radius", "core_radius", "turn_rate", "falloff_ratio"]:
		if not _is_number(data.get(key)):
			return {"ok": false, "error": "local gravity field parameter type"}
	var radius: float = float(data.get("outer_radius"))
	var core: float = float(data.get("core_radius"))
	var rate: float = float(data.get("turn_rate"))
	var falloff: float = float(data.get("falloff_ratio"))
	if not is_finite(radius) or not is_finite(core) or not is_finite(rate) or not is_finite(falloff):
		return {"ok": false, "error": "local gravity field non-finite parameter"}
	if radius <= 0.0 or core < 0.0 or core >= radius or rate < 0.0 or rate > MAX_TURN_RATE:
		return {"ok": false, "error": "local gravity field parameter range"}
	if falloff < 0.0 or falloff >= 1.0:
		return {"ok": false, "error": "local gravity field falloff"}
	var model_id = data.get("model", null)
	if not model_id is String or not str(model_id) in GravityField.MODEL_IDS:
		return {"ok": false, "error": "local gravity field model"}
	var start_raw = data.get("start_tick", null)
	var end_raw = data.get("end_tick", null)
	if not _is_int(start_raw) or not _is_int(end_raw):
		return {"ok": false, "error": "local gravity field tick type"}
	var start: int = int(start_raw)
	var end: int = int(end_raw)
	if start < 0 or end < start:
		return {"ok": false, "error": "local gravity field tick range"}
	if end - start != GameConfig.LOCAL_GRAVITY_DURATION_TICKS:
		return {"ok": false, "error": "local gravity field duration"}
	if match_tick >= 0:
		if start > match_tick:
			return {"ok": false, "error": "local gravity field starts in future"}
		if end < match_tick:
			return {"ok": false, "error": "local gravity field expired at save"}
	if not is_finite(map_size) or not is_finite(cell_size) or map_size <= 0.0 or cell_size <= 0.0:
		return {"ok": false, "error": "local gravity field map geometry"}
	if center_value.x < 0.0 or center_value.y < 0.0 or center_value.x > map_size or center_value.y > map_size:
		return {"ok": false, "error": "local gravity field center outside map"}
	if radius > map_size * GameConfig.LOCAL_GRAVITY_MAX_RADIUS_RATIO:
		return {"ok": false, "error": "local gravity field radius too large"}
	if core > cell_size * MAX_CORE_CELLS:
		return {"ok": false, "error": "local gravity field core too large"}
	return {"ok": true, "error": ""}


static func create_from_state(data, map_size: float, cell_size: float, match_tick: int):
	var check: Dictionary = validate_state(data, map_size, cell_size, match_tick)
	if not bool(check.get("ok", false)):
		return null
	var field := LocalGravityField.new()
	if not field.setup_local(
		int(data.get("faction_id")),
		Vector2(float(data["center"][0]), float(data["center"][1])),
		float(data.get("outer_radius")),
		float(data.get("core_radius")),
		float(data.get("turn_rate")),
		float(data.get("falloff_ratio")),
		str(data.get("model")),
		int(data.get("start_tick")),
		int(data.get("end_tick"))
	):
		return null
	return field
