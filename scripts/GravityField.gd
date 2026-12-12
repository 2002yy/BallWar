extends RefCounted
class_name GravityField

# G5-E3-A2 pure direction field. Two explicit models share one math core:
#   radial_full_v2    - always steers toward the centre while inside the field
#   radial_inbound_v2 - steers only while the bullet is still approaching
# The production Bullet path stays untouched. The hot path returns a Vector2 and
# allocates nothing; the Dictionary API exists for diagnostics and tests.

const VERSION: int = 2
const MODEL_RADIAL_FULL: String = "radial_full_v2"
const MODEL_ONE_WAY: String = "radial_inbound_v2"
const MODEL_IDS: Array[String] = [MODEL_RADIAL_FULL, MODEL_ONE_WAY]
const DEFAULT_OUTER_RATIO: float = 0.30
const DEFAULT_FALLOFF_RATIO: float = 0.25
const DEFAULT_CORE_CELLS: float = 1.0
const UNIT_EPSILON: float = 0.0001

var center: Vector2 = Vector2.ZERO
var outer_radius: float = 0.0
var core_radius: float = 0.0
var turn_rate: float = 0.0
var falloff_ratio: float = DEFAULT_FALLOFF_RATIO
var model: String = MODEL_ONE_WAY
# Kept for save/identity compatibility: the model is the field identity.
var field_id: String = MODEL_ONE_WAY

var _outer_sq: float = 0.0
var _core_sq: float = 0.0
var _full_sq: float = 0.0
var _full_radius: float = 0.0
var _falloff_span: float = 0.0001


func setup(
	center_value: Vector2,
	outer_radius_value: float,
	core_radius_value: float,
	turn_rate_value: float,
	falloff_value: float = DEFAULT_FALLOFF_RATIO,
	model_id: String = MODEL_ONE_WAY
) -> bool:
	if not center_value.is_finite():
		return false
	if not is_finite(outer_radius_value) or not is_finite(core_radius_value) or not is_finite(turn_rate_value):
		return false
	if not is_finite(falloff_value):
		return false
	if outer_radius_value <= 0.0 or core_radius_value < 0.0 or core_radius_value >= outer_radius_value:
		return false
	if turn_rate_value < 0.0 or falloff_value < 0.0 or falloff_value >= 1.0:
		return false
	if not model_id in MODEL_IDS:
		return false
	center = center_value
	outer_radius = outer_radius_value
	core_radius = core_radius_value
	turn_rate = turn_rate_value
	falloff_ratio = falloff_value
	model = model_id
	field_id = model_id
	_outer_sq = outer_radius_value * outer_radius_value
	_core_sq = core_radius_value * core_radius_value
	_full_radius = outer_radius_value * (1.0 - falloff_value)
	_full_sq = _full_radius * _full_radius
	_falloff_span = maxf(0.0001, outer_radius_value - _full_radius)
	return true


func is_unit_direction(direction: Vector2) -> bool:
	if not direction.is_finite():
		return false
	return absf(direction.length_squared() - 1.0) <= UNIT_EPSILON


func strength_at(position: Vector2) -> float:
	if not position.is_finite():
		return 0.0
	return _strength_for_sq(position.distance_squared_to(center))


func _strength_for_sq(distance_sq: float) -> float:
	if distance_sq <= _core_sq or distance_sq >= _outer_sq:
		return 0.0
	if distance_sq <= _full_sq:
		return 1.0
	var distance: float = sqrt(distance_sq)
	var t: float = (outer_radius - distance) / _falloff_span
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


# Hot path. No allocations, no Dictionary, no debug bookkeeping. The checks and
# strength curve are inlined here so a 300-bullet field stays cheap; strength_at
# keeps the readable version for diagnostics.
func turn_direction(direction: Vector2, position: Vector2, delta: float, identity: int = 0) -> Vector2:
	if turn_rate <= 0.0 or delta <= 0.0 or not is_finite(delta):
		return direction
	if not direction.is_finite() or absf(direction.length_squared() - 1.0) > UNIT_EPSILON:
		return direction
	if not position.is_finite():
		return direction
	var dx: float = center.x - position.x
	var dy: float = center.y - position.y
	var distance_sq: float = dx * dx + dy * dy
	if distance_sq <= _core_sq or distance_sq >= _outer_sq:
		return direction
	var strength: float = 1.0
	if distance_sq > _full_sq:
		var distance: float = sqrt(distance_sq)
		var t: float = (outer_radius - distance) / _falloff_span
		t = clampf(t, 0.0, 1.0)
		strength = t * t * (3.0 - 2.0 * t)
	if model == MODEL_ONE_WAY and (direction.x * dx + direction.y * dy) < 0.0:
		return direction
	var length: float = sqrt(distance_sq)
	if length <= 0.000001:
		return direction
	var desired := Vector2(dx / length, dy / length)
	var delta_angle: float = direction.angle_to(desired)
	var max_turn: float = turn_rate * delta * strength
	var required: float = absf(delta_angle)
	if required <= max_turn:
		return desired
	var sign_value: float = 1.0 if delta_angle > 0.0 else -1.0
	if absf(required - PI) <= 0.000001:
		# A fixed identity parity keeps the tie-break deterministic and
		# rotation-equivariant; it does not promise mirror symmetry.
		sign_value = -1.0 if identity % 2 == 0 else 1.0
	return direction.rotated(sign_value * max_turn)


# Diagnostic API. `turned` is the angle actually executed this call;
# `required_turn` is the angle that would be needed to face the centre.
func step_direction(direction: Vector2, position: Vector2, delta: float, identity: int = 0) -> Dictionary:
	if not direction.is_finite() or direction.length_squared() <= 0.000001:
		return {"ok": false, "error": "invalid_direction", "direction": direction, "strength": 0.0, "turned": 0.0, "required_turn": 0.0}
	if not is_unit_direction(direction):
		return {"ok": false, "error": "non_unit_direction", "direction": direction, "strength": 0.0, "turned": 0.0, "required_turn": 0.0}
	if not position.is_finite() or not is_finite(delta) or delta <= 0.0:
		return {"ok": false, "error": "invalid_step", "direction": direction, "strength": 0.0, "turned": 0.0, "required_turn": 0.0}
	var strength: float = strength_at(position)
	var new_direction: Vector2 = turn_direction(direction, position, delta, identity)
	var executed: float = absf(direction.angle_to(new_direction))
	var required: float = 0.0
	var to_center: Vector2 = center - position
	if to_center.length_squared() > 0.000001:
		required = absf(direction.angle_to(to_center.normalized()))
	return {"ok": true, "direction": new_direction, "strength": strength, "turned": executed, "required_turn": required}


func export_state() -> Dictionary:
	return {
		"version": VERSION,
		"field_id": field_id,
		"model": model,
		"center": [center.x, center.y],
		"outer_radius": outer_radius,
		"core_radius": core_radius,
		"turn_rate": turn_rate,
		"falloff_ratio": falloff_ratio,
	}


func import_state(data: Dictionary) -> bool:
	if not data is Dictionary or int(data.get("version", -1)) != VERSION:
		return false
	var raw_center = data.get("center", [])
	if not raw_center is Array or raw_center.size() != 2:
		return false
	var model_id: String = str(data.get("model", ""))
	if not model_id in MODEL_IDS:
		return false
	if str(data.get("field_id", "")) != model_id:
		return false
	return setup(
		Vector2(float(raw_center[0]), float(raw_center[1])),
		float(data.get("outer_radius", 0.0)),
		float(data.get("core_radius", 0.0)),
		float(data.get("turn_rate", 0.0)),
		float(data.get("falloff_ratio", DEFAULT_FALLOFF_RATIO)),
		model_id
	)
