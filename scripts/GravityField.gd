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
# One shared upper bound for the live entry point, the save codec and restore.
# A field larger than three quarters of the map would cover the corner turrets,
# and a core wider than four cells is no longer a small dead zone.
const MAX_OUTER_RATIO: float = 0.75
const MAX_CORE_CELLS: float = 4.0
const UNIT_EPSILON: float = 0.0001

var center: Vector2 = Vector2.ZERO
var outer_radius: float = 0.0
var core_radius: float = 0.0
var turn_rate: float = 0.0
var falloff_ratio: float = DEFAULT_FALLOFF_RATIO
var model: String = MODEL_ONE_WAY
# Kept for save/identity compatibility: the model is the field identity.
var field_id: String = MODEL_ONE_WAY
# Optional event window. -1 means no window configured (pure math tests).
var preview_tick: int = -1
var apply_tick: int = -1
var end_tick: int = -1
var announced: bool = false
var active: bool = false
var ended: bool = false
# War-end termination is distinct from the natural end_tick: the war may end
# while the field is active, and the event must not pretend it reached 405 s.
var terminated_early: bool = false
var terminated_tick: int = -1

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


func configure_window(preview: int, apply: int, end: int) -> bool:
	if preview < 0 or apply <= preview or end <= apply:
		return false
	preview_tick = preview
	apply_tick = apply
	end_tick = end
	announced = false
	active = false
	ended = false
	terminated_early = false
	terminated_tick = -1
	return true


# Event window only. The math stays in turn_direction; Bullet checks `active`
# before asking for a new direction, so ending the window never snaps a bullet
# back to its original launch angle.
func tick_window(match_tick: int) -> Dictionary:
	var result: Dictionary = {}
	if preview_tick < 0 or ended or terminated_early:
		return result
	if not announced and match_tick >= preview_tick:
		announced = true
		result["preview"] = true
	if not active and not ended and match_tick >= apply_tick and match_tick < end_tick:
		active = true
		result["started"] = true
	if active and match_tick >= end_tick:
		active = false
		ended = true
		result["ended"] = true
	return result


func terminate_early(match_tick: int) -> bool:
	# Only an active field can be cut short by the war ending. The natural end
	# below 405 s stays false; the war-end flag is the authority for the record.
	if not active or ended or terminated_early:
		return false
	if preview_tick < 0 or match_tick < apply_tick or match_tick >= end_tick:
		return false
	active = false
	terminated_early = true
	terminated_tick = match_tick
	return true


static func _is_number(value) -> bool:
	var kind: int = typeof(value)
	return kind == TYPE_INT or kind == TYPE_FLOAT


# Shared by import_state and the save codec. Ticks must be real integers and
# numeric parameters must not arrive as strings; no int()/float() coercion is
# allowed to turn a corrupt payload into a valid field.
static func validate_state(data, match_tick: int = -1) -> Dictionary:
	if not data is Dictionary:
		return {"ok": false, "error": "gravity field shape"}
	if typeof(data.get("version")) != TYPE_INT or int(data.get("version")) != VERSION:
		return {"ok": false, "error": "gravity field version"}
	var model_id: String = str(data.get("model", ""))
	if not model_id in MODEL_IDS or str(data.get("field_id", "")) != model_id:
		return {"ok": false, "error": "gravity field identity"}
	var raw_center = data.get("center", [])
	if not raw_center is Array or (raw_center as Array).size() != 2 \
		or not _is_number(raw_center[0]) or not _is_number(raw_center[1]):
		return {"ok": false, "error": "gravity field center"}
	var center_value := Vector2(float(raw_center[0]), float(raw_center[1]))
	if not center_value.is_finite():
		return {"ok": false, "error": "gravity field center"}
	for key in ["outer_radius", "core_radius", "turn_rate", "falloff_ratio"]:
		if not _is_number(data.get(key)):
			return {"ok": false, "error": "gravity field parameter type"}
	var outer: float = float(data.get("outer_radius"))
	var core: float = float(data.get("core_radius"))
	var rate: float = float(data.get("turn_rate"))
	var falloff: float = float(data.get("falloff_ratio"))
	if not is_finite(outer) or not is_finite(core) or not is_finite(rate) or not is_finite(falloff):
		return {"ok": false, "error": "gravity field non-finite parameter"}
	if outer <= 0.0 or core < 0.0 or core >= outer or rate < 0.0 or falloff < 0.0 or falloff >= 1.0:
		return {"ok": false, "error": "gravity field parameter range"}
	for key in ["preview_tick", "apply_tick", "end_tick"]:
		if typeof(data.get(key)) != TYPE_INT:
			return {"ok": false, "error": "gravity field tick type"}
	var preview: int = int(data.get("preview_tick"))
	var apply: int = int(data.get("apply_tick"))
	var end: int = int(data.get("end_tick"))
	var has_window: bool = preview >= 0 or apply >= 0 or end >= 0
	if has_window:
		if preview < 0 or apply <= preview or end <= apply:
			return {"ok": false, "error": "gravity field window"}
	else:
		if preview != -1 or apply != -1 or end != -1:
			return {"ok": false, "error": "gravity field window"}
	if not data.get("announced") is bool or not data.get("active") is bool or not data.get("ended") is bool:
		return {"ok": false, "error": "gravity field flags"}
	var announced_value: bool = bool(data.get("announced"))
	var active_value: bool = bool(data.get("active"))
	var ended_value: bool = bool(data.get("ended"))
	var terminated_value = data.get("terminated_early", false)
	var terminated_tick_value = data.get("terminated_tick", -1)
	if not terminated_value is bool or not terminated_tick_value is int:
		return {"ok": false, "error": "gravity field termination flags"}
	if not has_window:
		if announced_value or active_value or ended_value \
			or bool(terminated_value) or int(terminated_tick_value) != -1:
			return {"ok": false, "error": "gravity field flags without a window"}
		return {"ok": true}
	# Four mutually exclusive states: cut short by the war end, ended naturally
	# at 405 s, active inside the window, still pending before it. An early
	# termination is terminal, so it must never fall through to the pending
	# branch and be reported as a missed start.
	if bool(terminated_value):
		if active_value or ended_value:
			return {"ok": false, "error": "gravity field terminated conflict"}
		if int(terminated_tick_value) < apply or int(terminated_tick_value) >= end:
			return {"ok": false, "error": "gravity field termination tick"}
		if not announced_value:
			return {"ok": false, "error": "gravity field terminated before its preview"}
		if match_tick >= 0 and (int(terminated_tick_value) != match_tick or match_tick >= end):
			return {"ok": false, "error": "gravity field termination is not the authoritative end"}
		return {"ok": true}
	if int(terminated_tick_value) != -1:
		return {"ok": false, "error": "gravity field termination tick"}
	if ended_value:
		if active_value:
			return {"ok": false, "error": "gravity field active/ended conflict"}
		if not announced_value:
			return {"ok": false, "error": "gravity field ended without a preview"}
		if match_tick >= 0 and match_tick < end:
			return {"ok": false, "error": "gravity field ended before its tick"}
		return {"ok": true}
	if active_value:
		if not announced_value:
			return {"ok": false, "error": "gravity field active without a preview"}
		if match_tick >= 0 and (match_tick < apply or match_tick > end):
			return {"ok": false, "error": "gravity field active outside its window"}
		return {"ok": true}
	if match_tick >= 0 and match_tick > apply:
		return {"ok": false, "error": "gravity field missed its start"}
	if match_tick >= 0:
		if match_tick > preview and not announced_value:
			return {"ok": false, "error": "gravity field missed preview"}
		if match_tick < preview and announced_value:
			return {"ok": false, "error": "gravity field preview before its tick"}
	return {"ok": true}


func validate_geometry(map_size: float, cell_size: float) -> bool:
	if not is_finite(map_size) or not is_finite(cell_size) or map_size <= 0.0 or cell_size <= 0.0:
		return false
	if center.distance_to(Vector2.ONE * map_size * 0.5) > 0.001:
		return false
	if not is_finite(outer_radius) or outer_radius <= 0.0 or outer_radius > map_size * MAX_OUTER_RATIO:
		return false
	if not is_finite(core_radius) or core_radius < 0.0 or core_radius >= outer_radius or core_radius > cell_size * MAX_CORE_CELLS:
		return false
	return true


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
		"preview_tick": preview_tick,
		"apply_tick": apply_tick,
		"end_tick": end_tick,
		"announced": announced,
		"active": active,
		"ended": ended,
		"terminated_early": terminated_early,
		"terminated_tick": terminated_tick,
	}


func import_state(data: Dictionary, match_tick: int = -1) -> bool:
	var check: Dictionary = validate_state(data, match_tick)
	if not bool(check.get("ok", false)):
		return false
	var raw_center = data.get("center", [])
	if not setup(
		Vector2(float(raw_center[0]), float(raw_center[1])),
		float(data.get("outer_radius", 0.0)),
		float(data.get("core_radius", 0.0)),
		float(data.get("turn_rate", 0.0)),
		float(data.get("falloff_ratio", DEFAULT_FALLOFF_RATIO)),
		str(data.get("model", MODEL_ONE_WAY))
	):
		return false
	preview_tick = int(data.get("preview_tick"))
	apply_tick = int(data.get("apply_tick"))
	end_tick = int(data.get("end_tick"))
	announced = bool(data.get("announced"))
	active = bool(data.get("active"))
	ended = bool(data.get("ended"))
	terminated_early = bool(data.get("terminated_early", false))
	terminated_tick = int(data.get("terminated_tick", -1))
	return true
