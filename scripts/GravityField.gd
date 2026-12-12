extends RefCounted
class_name GravityField

# G5-E3-A pure direction field. It never moves a bullet, never changes speed and
# never owns state outside its rule parameters. The production Bullet path stays
# untouched until this field passes the controlled trajectory experiment.

const VERSION: int = 1
const DEFAULT_OUTER_RATIO: float = 0.30
const DEFAULT_FALLOFF_RATIO: float = 0.25
const DEFAULT_CORE_CELLS: float = 1.0

var center: Vector2 = Vector2.ZERO
var outer_radius: float = 0.0
var core_radius: float = 0.0
var turn_rate: float = 0.0
var falloff_ratio: float = DEFAULT_FALLOFF_RATIO
var field_id: String = "radial_center_v1"


func setup(center_value: Vector2, outer_radius_value: float, core_radius_value: float, turn_rate_value: float, falloff_value: float = DEFAULT_FALLOFF_RATIO) -> bool:
	if not center_value.is_finite() or not is_finite(outer_radius_value) or not is_finite(core_radius_value) or not is_finite(turn_rate_value):
		return false
	if outer_radius_value <= 0.0 or core_radius_value < 0.0 or core_radius_value >= outer_radius_value:
		return false
	if turn_rate_value < 0.0 or falloff_value < 0.0 or falloff_value >= 1.0:
		return false
	center = center_value
	outer_radius = outer_radius_value
	core_radius = core_radius_value
	turn_rate = turn_rate_value
	falloff_ratio = falloff_value
	return true


func strength_at(position: Vector2) -> float:
	var distance: float = position.distance_to(center)
	if distance <= core_radius or distance >= outer_radius:
		return 0.0
	var full_radius: float = outer_radius * (1.0 - falloff_ratio)
	if distance <= full_radius:
		return 1.0
	var t: float = (outer_radius - distance) / maxf(0.0001, outer_radius - full_radius)
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


# Returns {ok, direction, strength, turned}. A zero/non-finite direction is an
# error, not something the field is allowed to repair with a default vector.
func step_direction(direction: Vector2, position: Vector2, delta: float, identity: int = 0) -> Dictionary:
	if not direction.is_finite() or direction.length_squared() <= 0.000001:
		return {"ok": false, "error": "invalid_direction", "direction": direction, "strength": 0.0, "turned": 0.0}
	if not position.is_finite() or not is_finite(delta) or delta <= 0.0:
		return {"ok": false, "error": "invalid_step", "direction": direction, "strength": 0.0, "turned": 0.0}
	var strength: float = strength_at(position)
	if strength <= 0.0 or turn_rate <= 0.0:
		return {"ok": true, "direction": direction, "strength": 0.0, "turned": 0.0}
	var to_center: Vector2 = center - position
	# One-way attraction: once the bullet has crossed the centre and is moving
	# away, the field stops pulling it back. This is the explicit no-capture
	# rule; a pure two-way radial field can trap a slow bullet near the centre.
	if direction.dot(to_center) < 0.0:
		return {"ok": true, "direction": direction, "strength": strength, "turned": 0.0}
	var desired: Vector2 = to_center
	if desired.length_squared() <= 0.000001:
		return {"ok": true, "direction": direction, "strength": strength, "turned": 0.0}
	desired = desired.normalized()
	var delta_angle: float = direction.angle_to(desired)
	var max_turn: float = turn_rate * delta * strength
	var turned: float = absf(delta_angle)
	var new_direction: Vector2 = direction
	if turned <= max_turn:
		new_direction = desired
	else:
		var sign_value: float = 1.0 if delta_angle > 0.0 else -1.0
		if absf(turned - PI) <= 0.000001:
			# A fixed identity parity keeps the tie-break deterministic and
			# rotation-equivariant; it does not promise mirror symmetry.
			sign_value = -1.0 if identity % 2 == 0 else 1.0
		new_direction = direction.rotated(sign_value * max_turn)
	return {"ok": true, "direction": new_direction, "strength": strength, "turned": turned}


func export_state() -> Dictionary:
	return {
		"version": VERSION,
		"field_id": field_id,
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
	return setup(
		Vector2(float(raw_center[0]), float(raw_center[1])),
		float(data.get("outer_radius", 0.0)),
		float(data.get("core_radius", 0.0)),
		float(data.get("turn_rate", 0.0)),
		float(data.get("falloff_ratio", DEFAULT_FALLOFF_RATIO))
	)
