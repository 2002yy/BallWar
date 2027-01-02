extends RefCounted
class_name SaveGameCodec

const SUPPORTED_SAVE_MAJOR_PREFIXES: Array[String] = ["1.9", "2.0", "2.1", "2.2"]
const SAVE_SCHEMA_VERSION: String = "2.2.0"
const BULLET_BATTLEFIELD_SPACE: String = "battlefield"
const CURRENT_SAVE_VERSION: String = SAVE_SCHEMA_VERSION
const MAX_RESTORE_CONTROL_BALLS: int = 8
# 事件重转：超过上限后再重转一次才短路，实际可达 3。
const MAX_EVENT_REROLL_COUNT: int = 3
# 普通 JSON 数字能精确表示的最大整数是 2^53；序号超过它就无法再保证
# 跨解析器逐位一致，也离 int64 自增上界太近。2^53 是包含上界。
const MAX_SPAWN_SERIAL: int = 1 << 53
const PAYLOAD_HASH_KEY: String = "payload_hash"
const FLOAT_MARKER_KEY: String = "__f64"
const INT_MARKER_KEY: String = "__i64"
const INTEGRITY_STATUS_MISSING: String = "missing"
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const CentralCollapseEventScript = preload("res://scripts/CentralCollapseEvent.gd")
const GlobalPhaseEventScript = preload("res://scripts/GlobalPhaseEvent.gd")
const GravityFieldScript = preload("res://scripts/GravityField.gd")
const BattlefieldScript = preload("res://scripts/Battlefield.gd")
const WarReviewRecorderScript = preload("res://scripts/WarReviewRecorder.gd")
const INTEGRITY_STATUS_VALID: String = "valid"
const INTEGRITY_STATUS_MISMATCH: String = "mismatch"

static func get_current_save_version() -> String:
	return CURRENT_SAVE_VERSION

static func attach_payload_hash(core_payload: Dictionary) -> Dictionary:
	var normalized_core: Dictionary = extract_core_payload(core_payload)
	var payload_with_hash: Dictionary = normalized_core.duplicate(true)
	payload_with_hash[PAYLOAD_HASH_KEY] = compute_payload_hash(normalized_core)
	return payload_with_hash

static func extract_core_payload(payload: Dictionary) -> Dictionary:
	var core_payload: Dictionary = payload.duplicate(true)
	core_payload.erase(PAYLOAD_HASH_KEY)
	return core_payload

static func compute_payload_hash(core_payload: Dictionary) -> int:
	return hash(JSON.stringify(core_payload, "", true, true))

static func inspect_payload_integrity(payload: Dictionary) -> Dictionary:
	var core_payload: Dictionary = extract_core_payload(payload)
	if not payload.has(PAYLOAD_HASH_KEY):
		return {
			"data": core_payload,
			"integrity_status": INTEGRITY_STATUS_MISSING,
			"integrity_ok": true,
			"expected_hash": 0,
			"stored_hash": null,
		}

	var stored_hash_raw = payload.get(PAYLOAD_HASH_KEY, null)
	var stored_hash = null
	if stored_hash_raw is int:
		stored_hash = stored_hash_raw
	elif stored_hash_raw is float:
		stored_hash = int(stored_hash_raw)
	elif stored_hash_raw is String and str(stored_hash_raw).is_valid_int():
		stored_hash = int(stored_hash_raw)

	var expected_hash: int = compute_payload_hash(core_payload)
	var integrity_ok: bool = stored_hash != null and int(stored_hash) == expected_hash
	return {
		"data": core_payload,
		"integrity_status": INTEGRITY_STATUS_VALID if integrity_ok else INTEGRITY_STATUS_MISMATCH,
		"integrity_ok": integrity_ok,
		"expected_hash": expected_hash,
		"stored_hash": stored_hash,
	}

static func is_supported_save_version(version: String) -> bool:
	# Preserve the known families and their numeric patch versions, but do not
	# mistake an arbitrary string sharing the prefix for a compatible schema.
	for prefix in SUPPORTED_SAVE_MAJOR_PREFIXES:
		if version == prefix:
			return true
		if not version.begins_with(prefix + "."):
			continue
		var suffix: String = version.substr(prefix.length() + 1)
		for component in suffix.split("."):
			if component.is_empty():
				return false
			for i in range(component.length()):
				var digit: int = component.unicode_at(i)
				if digit < 48 or digit > 57:
					return false
		return true
	return false

static func vec2_to_arr(v: Vector2) -> Array:
	return [v.x, v.y]

static func arr_to_vec2(value, default_value: Vector2 = Vector2.ZERO) -> Vector2:
	if value is Array and value.size() >= 2:
		return Vector2(float(value[0]), float(value[1]))
	return default_value

static func vec2i_to_arr(v: Vector2i) -> Array:
	return [v.x, v.y]

static func arr_to_vec2i(value, default_value: Vector2i = Vector2i(-999, -999)) -> Vector2i:
	if value is Array and value.size() >= 2:
		return Vector2i(int(value[0]), int(value[1]))
	return default_value

static func get_release_ball_index(chamber) -> int:
	if chamber == null or chamber.release_ball == null:
		return -1
	for i in range(chamber.balls.size()):
		if chamber.balls[i] == chamber.release_ball:
			return i
	return -1

static func float_to_text(value: float) -> String:
	# 逐位保存 float64：var_to_str + to_float 仍可能差 1 ULP。
	return var_to_bytes(value).hex_encode()


# Godot 的 JSON 写出/解析不能保证 float64 逐位往返（1/60 这类值会偏 1 ULP，
# full_precision 也一样），解析器还会把所有数字读成 float、让超过 2^53 的
# int64 丢失低位。模拟状态必须逐位一致，所以浮点和整数都通过标记对象承载。
static func encode_exact_values(value):
	if value is float:
		return {FLOAT_MARKER_KEY: var_to_bytes(value).hex_encode()}
	if value is int:
		return {INT_MARKER_KEY: str(value)}
	if value is Dictionary:
		var encoded: Dictionary = {}
		for key in value.keys():
			encoded[key] = encode_exact_values(value[key])
		return encoded
	if value is Array:
		var encoded_array: Array = []
		encoded_array.resize(value.size())
		for i in range(value.size()):
			encoded_array[i] = encode_exact_values(value[i])
		return encoded_array
	return value


static func decode_exact_values(value, errors: Array = []):
	if value is Dictionary:
		if value.size() == 1 and value.has(FLOAT_MARKER_KEY):
			var decoded_float = hex_to_float_or_null(str(value[FLOAT_MARKER_KEY]))
			if decoded_float == null:
				errors.append("float:%s" % str(value[FLOAT_MARKER_KEY]))
				return 0.0
			return decoded_float
		if value.size() == 1 and value.has(INT_MARKER_KEY):
			var int_text: String = str(value[INT_MARKER_KEY])
			if not int_text.is_valid_int():
				errors.append("int:%s" % int_text)
				return 0
			return int(int_text)
		var decoded: Dictionary = {}
		for key in value.keys():
			decoded[key] = decode_exact_values(value[key], errors)
		return decoded
	if value is Array:
		var decoded_array: Array = []
		decoded_array.resize(value.size())
		for i in range(value.size()):
			decoded_array[i] = decode_exact_values(value[i], errors)
		return decoded_array
	return value


static func hex_to_float_or_null(text: String):
	if not _is_hex_string(text):
		return null
	var bytes: PackedByteArray = text.hex_decode()
	if bytes.is_empty():
		return null
	var value = bytes_to_var(bytes)
	return value if value is float else null


static func _is_hex_string(text: String) -> bool:
	if text.is_empty() or text.length() % 2 != 0:
		return false
	for i in range(text.length()):
		var c: int = text.unicode_at(i)
		var is_digit: bool = c >= 48 and c <= 57
		var is_lower: bool = c >= 97 and c <= 102
		var is_upper: bool = c >= 65 and c <= 70
		if not (is_digit or is_lower or is_upper):
			return false
	return true


static func hex_to_float(text: String, fallback: float = 0.0) -> float:
	var value = hex_to_float_or_null(text)
	return float(value) if value != null else fallback


static func text_to_float(text: String, fallback: float) -> float:
	if text.is_empty():
		return fallback
	return hex_to_float(text, fallback)


static func collect_control_ball_states(chamber) -> Array:
	var result: Array = []
	if chamber == null:
		return result

	for ball in chamber.balls:
		if ball == null or not is_instance_valid(ball):
			continue
		var stuck: Dictionary = chamber.stuck_states.get(ball.get_instance_id(), {}) if chamber.stuck_states != null else {}
		result.append({
			"position": vec2_to_arr(ball.position),
			"velocity": vec2_to_arr(ball.velocity),
			"radius": ball.radius,
			"stay_time": chamber.get_ball_stay_time(ball),
			"stay_time_text": float_to_text(float(chamber.get_ball_stay_time(ball))),
			"stuck_state": {
				"pos": vec2_to_arr(stuck.get("pos", Vector2.ZERO)),
				"time": float(stuck.get("time", 0.0)),
				"y": float(stuck.get("y", 0.0)),
			},
		})
		if OS.get_environment("BALLWAR_T21_TRACE") == "1":
			print("[T21P1] ball=%d bits=%s value=%s" % [
				result.size() - 1,
				float_to_text(float(chamber.get_ball_stay_time(ball))),
				String.num(float(chamber.get_ball_stay_time(ball)), 17),
			])
	return result

static func validate_bullet_serials_for_version(payload: Dictionary) -> Dictionary:
	var version: String = str(payload.get("save_version", ""))
	var is_modern: bool = version.begins_with("2.2")
	var bullets = payload.get("bullets", null)
	if is_modern and not (bullets is Array):
		return {"ok": false, "error": "bullets missing or not an array"}
	if not (bullets is Array) or (bullets as Array).is_empty():
		# 空战场也要校验序号计数器：它是模拟状态，不能因为列表为空就跳过。
		if version.begins_with("1.9") or version.begins_with("2.0") or version.begins_with("2.1"):
			return {"ok": true}
		return _validate_next_spawn_serial(payload, 1)
	if version.begins_with("1.9") or version.begins_with("2.0") or version.begins_with("2.1"):
		return {"ok": true}  # 旧档没有序号，走显式迁移
	var seen: Dictionary = {}
	for entry in bullets:
		if not (entry is Dictionary):
			return {"ok": false, "error": "bullet entry is not a dictionary"}
		var serial = entry.get("spawn_serial", null)
		if not (serial is int or serial is float):
			return {"ok": false, "error": "spawn_serial missing or not numeric"}
		if serial is float and not is_finite(float(serial)):
			return {"ok": false, "error": "spawn_serial must be finite"}
		var serial_number: int = int(serial)
		if float(serial_number) != float(serial):
			return {"ok": false, "error": "spawn_serial must be integral"}
		if serial_number <= 0 or serial_number > MAX_SPAWN_SERIAL:
			return {"ok": false, "error": "spawn_serial out of range"}
		if seen.has(serial_number):
			return {"ok": false, "error": "duplicate spawn_serial %d" % serial_number}
		seen[serial_number] = true
	var max_serial: int = 0
	for serial_number in seen.keys():
		max_serial = maxi(max_serial, int(serial_number))
	var next_check: Dictionary = _validate_next_spawn_serial(payload, max_serial + 1)
	if not bool(next_check.get("ok", false)):
		return next_check
	var typed_next: int = int(next_check.get("value", 0))
	if typed_next <= max_serial:
		return {"ok": false, "error": "next_spawn_serial does not advance past %d" % max_serial}
	return {"ok": true}


# F3 bullet fire fields. Historical ordinary bullets omit both and default to
# fire_weight=1 / remaining_fire=1. When either field is present both must be
# explicit valid integers: weight in the fixed aggregation set, remaining within
# 1..weight. Strict: no silent clamping/repair of corrupted values.
static func validate_bullet_fire_fields(payload: Dictionary) -> Dictionary:
	var bullets = payload.get("bullets", null)
	if not (bullets is Array):
		return {"ok": true}
	for entry in bullets:
		if not (entry is Dictionary):
			continue
		if entry.has("siege_start"):
			var start = entry.siege_start
			var tick = payload.get("match_tick")
			if not start is int or start < 0 or start > 1000000000 or not tick is int \
					or tick - start < DiplomacyState.SALVO_PERIOD or entry.get("is_flood", false) \
					or _save_map_id(payload) not in [MapRules.HEXAGON_6, MapRules.THRONE, MapRules.ROYAL_COURT, MapRules.OCTAGON_8, MapRules.BRIDGEHEADS]:
				return {"ok": false, "error": "invalid siege projectile"}
		var has_weight: bool = (entry as Dictionary).has("fire_weight")
		var has_remaining: bool = (entry as Dictionary).has("remaining_fire")
		if not has_weight and not has_remaining:
			continue
		if not has_weight or not has_remaining:
			return {"ok": false, "error": "bullet fire fields must appear together"}
		var raw_weight = entry.get("fire_weight")
		var raw_remaining = entry.get("remaining_fire")
		if not (raw_weight is int) or not (raw_remaining is int):
			return {"ok": false, "error": "bullet fire fields must be integers"}
		var weight: int = int(raw_weight)
		var remaining: int = int(raw_remaining)
		# Gear values are 1/2/4; a tail shell may carry any weight 1..4
		# (e.g. a 3-point remainder at W=4).
		if not GameConfig.FIRE_BULLET_WEIGHTS.has(weight):
			return {"ok": false, "error": "bullet fire_weight out of range"}
		if remaining < 1 or remaining > weight:
			return {"ok": false, "error": "bullet remaining_fire out of range"}
	return {"ok": true}


static func _validate_next_spawn_serial(payload: Dictionary, min_required: int) -> Dictionary:
	# 先查类型再转 int：字符串 "6001" 或字典不能被 int() 静默接受。
	var raw = payload.get("next_spawn_serial", null)
	if not (raw is int or raw is float):
		return {"ok": false, "error": "next_spawn_serial missing or not numeric"}
	if raw is float and not is_finite(float(raw)):
		return {"ok": false, "error": "next_spawn_serial must be finite"}
	var next_serial: int = int(raw)
	if float(next_serial) != float(raw):
		return {"ok": false, "error": "next_spawn_serial must be integral"}
	if next_serial <= 0 or next_serial > MAX_SPAWN_SERIAL or next_serial < min_required:
		return {"ok": false, "error": "next_spawn_serial out of range"}
	return {"ok": true, "value": next_serial}


static func validate_bullet_capacity_for_version(payload: Dictionary) -> Dictionary:
	# 2.2 存档的炮弹数不能超过它自己声明的画质容量；旧档保留历史截断行为。
	var version: String = str(payload.get("save_version", ""))
	if not version.begins_with("2.2"):
		return {"ok": true}
	var bullets = payload.get("bullets", null)
	if not (bullets is Array):
		return {"ok": false, "error": "bullets missing or not an array"}
	var quality_name: String = str(payload.get("quality_name", GameConfig.QUALITY_MEDIUM))
	var capacity: int = GameConfig.get_max_active_bullets_for_quality(quality_name)
	if (bullets as Array).size() > capacity:
		return {
			"ok": false,
			"error": "bullet count %d exceeds %s capacity %d" % [(bullets as Array).size(), quality_name, capacity],
		}
	return {"ok": true}


const EVENT_EFFECT_NAMES: Array[String] = ["reroll", "bonus_10", "x2", "x3", "add_ball", "jam"]


static func validate_event_state_for_version(payload: Dictionary) -> Dictionary:
	var version: String = str(payload.get("save_version", ""))
	if not version.begins_with("2.2"):
		return {"ok": true}
	var raw_event = payload.get("event_state", null)
	if not (raw_event is Dictionary):
		return {"ok": false, "error": "event_state missing or not a dictionary"}
	var event_state: Dictionary = raw_event
	if not (event_state.get("event_history", []) is Array):
		return {"ok": false, "error": "event_history must be an array"}
	# 普通倒计时和展示倒计时都是模拟计时器：必须有限且非负，缺失也不放行。
	var next_left = event_state.get("next_event_time_left", 0.0)
	if not (next_left is int or next_left is float) or not is_finite(float(next_left)) or float(next_left) < 0.0:
		return {"ok": false, "error": "next_event_time_left invalid"}
	var interval = event_state.get("current_event_interval", 0.0)
	if not (interval is int or interval is float) or not is_finite(float(interval)) or float(interval) < 0.0:
		return {"ok": false, "error": "current_event_interval invalid"}
	var reroll_raw = event_state.get("reroll_count", 0)
	if not (reroll_raw is int or reroll_raw is float):
		return {"ok": false, "error": "reroll_count must be numeric"}
	var reroll_count: int = int(reroll_raw)
	if float(reroll_count) != float(reroll_raw) or reroll_count < 0 or reroll_count > MAX_EVENT_REROLL_COUNT:
		return {"ok": false, "error": "reroll_count out of range"}
	var presenting_raw = event_state.get("is_presenting_event", false)
	if not (presenting_raw is bool):
		return {"ok": false, "error": "is_presenting_event must be a boolean"}
	if not bool(presenting_raw):
		# 未展示时仍拒绝残留的待生效 payload，避免恢复出两个互相矛盾的来源。
		if event_state.get("pending_event", {}) is Dictionary and not (event_state.get("pending_event", {}) as Dictionary).is_empty():
			return {"ok": false, "error": "pending payload without presentation"}
		return {"ok": true}
	var pending = event_state.get("pending_event", null)
	if not (pending is Dictionary) or (pending as Dictionary).is_empty():
		return {"ok": false, "error": "presenting event without a pending payload"}
	var pending_dict: Dictionary = pending
	var faction = pending_dict.get("faction_id", -1)
	if not (faction is int or faction is float):
		return {"ok": false, "error": "pending faction must be numeric"}
	var faction_id: int = int(faction)
	if float(faction_id) != float(faction) or faction_id < 0 or faction_id > 3:
		return {"ok": false, "error": "pending faction out of range"}
	var effect: String = str(pending_dict.get("final_effect", ""))
	if not EVENT_EFFECT_NAMES.has(effect):
		return {"ok": false, "error": "unknown pending effect '%s'" % effect}
	if effect == "reroll":
		return {"ok": false, "error": "pending final effect cannot be reroll"}
	var raw_sequence = pending_dict.get("effect_sequence", null)
	if not (raw_sequence is Array) or (raw_sequence as Array).is_empty():
		return {"ok": false, "error": "effect_sequence must be a non-empty array"}
	var sequence: Array = raw_sequence
	for item in sequence:
		if not (item is String) or not EVENT_EFFECT_NAMES.has(str(item)):
			return {"ok": false, "error": "effect_sequence contains an unknown effect"}
	if str(sequence[sequence.size() - 1]) != effect:
		return {"ok": false, "error": "effect_sequence must end with the final effect"}
	var cast_left = event_state.get("presentation_time_left", 0.0)
	if not (cast_left is int or cast_left is float) or float(cast_left) < 0.0 or not is_finite(float(cast_left)):
		return {"ok": false, "error": "presentation_time_left invalid"}
	return {"ok": true}


static func sort_bullet_states_by_serial(states) -> Dictionary:
	# 恢复入口一次性校验并按生成序号排序；之后分批加载不会改变次序。
	var list: Array = states if states is Array else []
	if list.is_empty():
		return {"ok": true, "bullets": [], "migrated": false}
	var has_any_serial: bool = false
	for entry in list:
		if entry is Dictionary and entry.has("spawn_serial"):
			has_any_serial = true
			break
	if not has_any_serial:
		# 旧档迁移：按存档顺序补齐序号，不承诺与旧构建逐 tick 一致。
		var migrated: Array = []
		for index in range(list.size()):
			var copy: Dictionary = (list[index] as Dictionary).duplicate(true) if list[index] is Dictionary else {}
			copy["spawn_serial"] = index + 1
			migrated.append(copy)
		return {"ok": true, "bullets": migrated, "migrated": true}

	var seen: Dictionary = {}
	var sorted_list: Array = []
	for entry in list:
		if not (entry is Dictionary):
			return {"ok": false, "error": "non-dictionary bullet state", "bullets": []}
		var serial_value = entry.get("spawn_serial", null)
		if not (serial_value is int) and not (serial_value is float):
			return {"ok": false, "error": "spawn_serial missing or not numeric", "bullets": []}
		if serial_value is float and not is_finite(float(serial_value)):
			return {"ok": false, "error": "spawn_serial must be finite", "bullets": []}
		var serial: int = int(serial_value)
		if float(serial) != float(serial_value):
			return {"ok": false, "error": "spawn_serial must be integral", "bullets": []}
		if serial <= 0 or serial > MAX_SPAWN_SERIAL:
			return {"ok": false, "error": "spawn_serial out of range", "bullets": []}
		if seen.has(serial):
			return {"ok": false, "error": "duplicate spawn_serial %d" % serial, "bullets": []}
		seen[serial] = true
		sorted_list.append(entry)
	sorted_list.sort_custom(func(a, b): return int(a.get("spawn_serial", 0)) < int(b.get("spawn_serial", 0)))
	return {"ok": true, "bullets": sorted_list, "migrated": false}


static func collect_bullet_states(bullet_container) -> Array:
	var result: Array = []
	if bullet_container == null:
		return result

	var source_bullets: Array = bullet_container.get_active_bullets() if bullet_container.has_method("get_active_bullets") else bullet_container.get_children()
	for node in source_bullets:
		if node is Bullet and node.is_active:
			var field: Node2D = node.battlefield as Node2D
			var has_field: bool = is_instance_valid(field)
			var trail: Array = []
			for point in node.trail_points:
				trail.append(vec2_to_arr(field.to_local(point) if has_field else point))
			var entry: Dictionary = {
				"faction_id": node.faction_id,
				"position": vec2_to_arr(field.to_local(node.global_position) if has_field else node.global_position),
				"direction": vec2_to_arr(node.direction),
				"age": node.age,
				"last_cell": vec2i_to_arr(node.last_cell),
				"trail_points": trail,
				"spawn_serial": int(node.spawn_serial),
				"turret_hit_check_timer": node.turret_hit_check_timer,
			}
			# F2-E fields are only written when they differ from a normal shot so
			# historical save shapes stay byte-identical for ordinary bullets.
			if float(node.lifetime) != GameConfig.BULLET_MAX_LIFETIME:
				entry["lifetime"] = node.lifetime
			if node.siege_start >= 0:
				entry["siege_start"] = node.siege_start
			if bool(node.is_flood):
				entry["is_flood"] = true
			if bool(node.gravity_immune):
				entry["gravity_immune"] = true
			# F3: only write weight/residual fields when they differ from an
			# ordinary 1-point shot, so W=1 save shapes stay byte-identical.
			if int(node.fire_weight) != 1 or int(node.remaining_fire) != 1:
				entry["fire_weight"] = int(node.fire_weight)
				entry["remaining_fire"] = maxi(1, int(node.remaining_fire))
			if has_field:
				entry["position_space"] = BULLET_BATTLEFIELD_SPACE
			result.append(entry)
	return result

static func validate_multi_entity_state(clean: Dictionary) -> Dictionary:
	var mode: String = str(clean.get("entity_mode", "classic"))
	if not mode in ["classic", "multi_turret", "fortress", "fortress_multi", "facility_multi", "construction"]:
		return {"ok": false, "error": "unknown entity mode"}
	var facility_mode: bool = mode == "facility_multi"
	var construction_mode: bool = mode == "construction"
	var development_mode: bool = construction_mode and str(clean.get("economy_mode", "")) == "development"
	var facility_map: bool = construction_mode and MapRules.facility_layout(_save_map_id(clean)) != ""
	var wants_multi: bool = mode in ["multi_turret", "fortress_multi", "facility_multi", "construction"]
	var wants_fortress: bool = mode in ["fortress", "fortress_multi"] \
		or (construction_mode and MapRules.fortress_layout(_save_map_id(clean)) != "")
	var has_fortress: bool = clean.has("fortress")
	if wants_fortress != has_fortress:
		return {"ok": false, "error": "entity mode/fortress mismatch"}

	var grid_size: int = int(clean.get("grid_size", 40))
	var cell_size: int = Battlefield.cell_size_for_grid(grid_size)
	var board_size: float = float(grid_size * cell_size)
	var fc: int = _expected_factions(clean)
	var map_shape: String = MapRules.shape_id(_save_map_id(clean))
	var construction_aux_max: int = ceili(float(GameConfig.get_turret_max_health(grid_size)) / 2.0)
	var facility_max: int = GameConfig.get_turret_max_health(grid_size)
	var aux_max: int = MapRules.auxiliary_max_id(str(clean.get("map_id", MapRules.DEFAULT_MAP)))
	var facility_points: Array = MapRules.facility_points(_save_map_id(clean), grid_size) if facility_map else []
	var seen_ids: Dictionary = {}
	var entity_faction: Dictionary = {}
	var entity_destroyed: Dictionary = {}
	var entity_positions: Array = []
	if wants_multi:
		var expected_entities: int = 6 if facility_mode else fc * 2
		var entities = clean.get("combat_entities", [])
		if construction_mode:
			var min_entities: int = 6 if facility_map else fc
			var max_entities: int = 10 if facility_map else aux_max
			if not entities is Array or entities.size() < min_entities or entities.size() > max_entities:
				return {"ok": false, "error": "construction entity list size"}
		elif not entities is Array or entities.size() != expected_entities:
			return {"ok": false, "error": "combat entity list size"}
		var max_id: int = 0
		var faction_counts: Array[int] = []
		var faction_has_live: Array[bool] = []
		var auxiliary_counts: Array[int] = []
		for _f in range(fc):
			faction_counts.append(0)
			faction_has_live.append(false)
			auxiliary_counts.append(0)
		for row in entities:
			if not row is Dictionary:
				return {"ok": false, "error": "combat entity row"}
			var entity_id = row.get("entity_id")
			var faction_id = row.get("faction_id")
			var position = row.get("position", [])
			var max_health = row.get("max_health")
			var health = row.get("turret_health")
			if not entity_id is int or entity_id <= 0 or entity_id > TurretRoster.MAX_ENTITY_ID:
				return {"ok": false, "error": "combat entity id"}
			if seen_ids.has(entity_id):
				return {"ok": false, "error": "duplicate combat entity id"}
			seen_ids[entity_id] = true
			max_id = maxi(max_id, int(entity_id))
			if not faction_id is int or faction_id < (-1 if (facility_mode or facility_map) else 0) or faction_id >= fc:
				return {"ok": false, "error": "combat entity faction"}
			if not position is Array or position.size() != 2 or not is_finite(float(position[0])) or not is_finite(float(position[1])):
				return {"ok": false, "error": "combat entity position"}
			if map_shape != "":
				var rel_x: float = (float(position[0]) / board_size) * 2.0 - 1.0
				var rel_y: float = (float(position[1]) / board_size) * 2.0 - 1.0
				if not MapDefinition.polygon_contains(map_shape, Vector2(rel_x, rel_y), 0.0001):
					return {"ok": false, "error": "combat entity outside map shape"}
			if not max_health is int or max_health <= 0 or not health is int or health < 0 or health > max_health:
				return {"ok": false, "error": "combat entity health"}
			if not row.get("turret_destroyed") is bool:
				return {"ok": false, "error": "combat entity destroyed flag"}
			if row.has("turret_upgrade_level"):
				var upgrade_level = row.get("turret_upgrade_level")
				if not (upgrade_level is int) or int(upgrade_level) < 0 or int(upgrade_level) > GameConfig.TURRET_UPGRADE_MAX_LEVEL:
					return {"ok": false, "error": "combat entity upgrade level"}
			var destroyed: bool = bool(row.get("turret_destroyed"))
			# Health and destroyed are two encodings of the same lifecycle fact.
			# A zero-HP living turret (or a destroyed turret with HP) would make
			# the restore path guess which field is authoritative.
			if destroyed and int(health) != 0:
				return {"ok": false, "error": "destroyed entity with health"}
			if not destroyed and int(health) <= 0:
				return {"ok": false, "error": "living entity with zero health"}
			if facility_mode:
				# G4-A state machine: neutral = full HP, alive, no queue;
				# owned = may fire; destroyed = no queue.
				var burst_remaining = row.get("turret_burst_remaining", 0)
				var burst_total = row.get("turret_burst_total", 0)
				var burst_locked = row.get("turret_burst_locked", false)
				if not burst_remaining is int or int(burst_remaining) < 0 or int(burst_remaining) > GameConfig.get_max_pending_count():
					return {"ok": false, "error": "facility burst remaining"}
				if not burst_total is int or int(burst_total) < 0 or int(burst_total) > GameConfig.get_max_pending_count():
					return {"ok": false, "error": "facility burst total"}
				if not burst_locked is bool:
					return {"ok": false, "error": "facility burst lock flag"}
				if int(faction_id) == -1:
					if destroyed or int(health) != int(max_health):
						return {"ok": false, "error": "neutral facility must be alive at full health"}
					if int(burst_remaining) != 0 or int(burst_total) != 0 or bool(burst_locked):
						return {"ok": false, "error": "neutral facility must not have a fire queue"}
				elif destroyed and int(burst_remaining) != 0:
					return {"ok": false, "error": "destroyed facility must not keep a fire queue"}
			# Fixed entity modes: IDs 1..4 are primaries and ID-faction is part of
			# the contract, not an incidental saved value. facility_multi adds two
			# fixed slots (5,6) whose owner may be neutral or any live faction.
			if int(entity_id) <= fc and int(faction_id) != int(entity_id) - 1:
				return {"ok": false, "error": "primary entity faction mapping"}
			if facility_mode and int(entity_id) > 6:
				return {"ok": false, "error": "facility entity id"}
			if construction_mode and int(entity_id) > fc:
				if facility_map and int(entity_id) <= 6:
					# G4-A lifecycle, not a full-health snapshot: a neutral
					# facility waits at full HP with no queue; an owned facility
					# may be damaged and firing; a destroyed one keeps its stable
					# id/owner with an empty queue and never comes back.
					if int(max_health) != facility_max:
						return {"ok": false, "error": "construction facility max health"}
					var expected_point: Vector2 = facility_points[int(entity_id) - 5] * float(cell_size)
					var saved_point := Vector2(float(position[0]), float(position[1]))
					if saved_point.distance_to(expected_point) > 0.01:
						return {"ok": false, "error": "construction facility position"}
					var facility_burst_remaining = row.get("turret_burst_remaining", 0)
					var facility_burst_total = row.get("turret_burst_total", 0)
					var facility_burst_locked = row.get("turret_burst_locked", false)
					if not facility_burst_remaining is int or int(facility_burst_remaining) < 0 or int(facility_burst_remaining) > GameConfig.get_max_pending_count():
						return {"ok": false, "error": "construction facility burst remaining"}
					if not facility_burst_total is int or int(facility_burst_total) < 0 or int(facility_burst_total) > GameConfig.get_max_pending_count():
						return {"ok": false, "error": "construction facility burst total"}
					if not facility_burst_locked is bool:
						return {"ok": false, "error": "construction facility burst lock flag"}
					var queue_empty: bool = int(facility_burst_remaining) == 0 and int(facility_burst_total) == 0 and not bool(facility_burst_locked)
					if int(faction_id) == -1:
						if destroyed or int(health) != facility_max:
							return {"ok": false, "error": "neutral construction facility must be alive at full health"}
						if not queue_empty:
							return {"ok": false, "error": "neutral construction facility must not keep a fire queue"}
					elif destroyed and not queue_empty:
						return {"ok": false, "error": "destroyed construction facility must not keep a fire queue"}
				else:
					var aux_min_id: int = 6 if facility_map else fc
					if int(entity_id) <= aux_min_id or int(entity_id) > aux_max or int(faction_id) < 0:
						return {"ok": false, "error": "construction auxiliary id"}
					auxiliary_counts[int(faction_id)] += 1
					if auxiliary_counts[int(faction_id)] > 1:
						return {"ok": false, "error": "construction auxiliary count"}
					if int(max_health) != construction_aux_max:
						return {"ok": false, "error": "construction auxiliary max health"}
					var aux_burst_remaining = row.get("turret_burst_remaining", 0)
					var aux_burst_total = row.get("turret_burst_total", 0)
					var aux_burst_locked = row.get("turret_burst_locked", false)
					if not aux_burst_remaining is int or int(aux_burst_remaining) < 0 \
						or not aux_burst_total is int or int(aux_burst_total) < 0 \
						or not aux_burst_locked is bool:
						return {"ok": false, "error": "construction auxiliary queue shape"}
					if destroyed and (int(aux_burst_remaining) != 0 or int(aux_burst_total) != 0 or bool(aux_burst_locked)):
						return {"ok": false, "error": "destroyed construction auxiliary queue"}
			entity_faction[int(entity_id)] = int(faction_id)
			entity_destroyed[int(entity_id)] = destroyed
			if int(faction_id) < 0:
				pass
			else:
				faction_counts[int(faction_id)] += 1
				if not destroyed:
					faction_has_live[int(faction_id)] = true
			entity_positions.append([Vector2(float(position[0]), float(position[1])), int(faction_id), int(entity_id)])
		if construction_mode:
			var max_faction_entities: int = 4 if facility_map else 2
			for faction_id in range(fc):
				if faction_counts[faction_id] < 1 or faction_counts[faction_id] > max_faction_entities:
					return {"ok": false, "error": "construction faction entity count"}
			if int(max_id) != entities.size():
				return {"ok": false, "error": "construction entity ids not contiguous"}
			for entity_id in range(1, int(max_id) + 1):
				if not seen_ids.has(entity_id):
					return {"ok": false, "error": "construction entity id gap"}
			for primary_id in range(1, fc + 1):
				if not seen_ids.has(primary_id):
					return {"ok": false, "error": "missing primary entity"}
			if facility_map:
				for facility_id in [5, 6]:
					if not seen_ids.has(facility_id):
						return {"ok": false, "error": "missing facility entity"}
		elif facility_mode:
			for faction_id in range(fc):
				if faction_counts[faction_id] < 1 or faction_counts[faction_id] > 3:
					return {"ok": false, "error": "faction entity count"}
			for primary_id in range(1, fc + 1):
				if not seen_ids.has(primary_id):
					return {"ok": false, "error": "missing primary entity"}
			for facility_id in range(5, 7):
				if not seen_ids.has(facility_id):
					return {"ok": false, "error": "missing facility entity"}
		else:
			for faction_id in range(fc):
				if faction_counts[faction_id] != 2:
					return {"ok": false, "error": "faction entity count"}
			for primary_id in range(1, fc + 1):
				if not seen_ids.has(primary_id):
					return {"ok": false, "error": "missing primary entity"}
		var next_id = clean.get("next_entity_id", max_id + 1)
		if construction_mode:
			if not next_id is int or int(next_id) != int(max_id) + 1 or int(next_id) > aux_max + 1:
				return {"ok": false, "error": "construction next entity id"}
		elif not next_id is int or next_id <= max_id or next_id > TurretRoster.MAX_ENTITY_ID + 1:
			return {"ok": false, "error": "next entity id"}
		var reps = clean.get("representative_entity_ids", {})
		if not reps is Dictionary:
			return {"ok": false, "error": "representative_entity_ids shape"}
		for faction_id in range(fc):
			var rep_id = reps.get(str(faction_id), null)
			if not rep_id is int or not entity_faction.has(rep_id) or int(entity_faction[rep_id]) != faction_id:
				return {"ok": false, "error": "representative faction mismatch"}
			# facility_multi: a living faction must point at a living turret.
			# A fully destroyed faction may keep its last (destroyed) representative.
			if (facility_mode or construction_mode) and faction_has_live[faction_id] and bool(entity_destroyed.get(rep_id, true)):
				return {"ok": false, "error": "representative must be live"}
		for key in ["selected_next_turret", "last_dispatched_turret", "chamber_linked_turrets"]:
			var raw = clean.get(key, {})
			if not raw is Dictionary:
				return {"ok": false, "error": "%s shape" % key}
			for faction_key in raw.keys():
				var fid: int = int(str(faction_key))
				var turret_id: int = int(raw[faction_key])
				if fid < 0 or fid >= fc or turret_id < 0 or turret_id > TurretRoster.MAX_ENTITY_ID:
					return {"ok": false, "error": "%s value" % key}
				if turret_id > 0:
					if not entity_faction.has(turret_id):
						return {"ok": false, "error": "%s dangling id" % key}
					if int(entity_faction[turret_id]) != fid:
						return {"ok": false, "error": "%s faction mismatch" % key}
		if development_mode:
			var dev_check: Dictionary = _validate_development_state_block(clean, entity_faction, entity_destroyed)
			if not bool(dev_check.get("ok", false)):
				return dev_check
		elif construction_mode:
			var state_block = clean.get("construction_state", null)
			if not state_block is Dictionary:
				return {"ok": false, "error": "construction_state missing"}
			var balances = state_block.get("balances", [])
			var auxiliary_ids = state_block.get("auxiliary_ids", [])
			var gate_enabled = state_block.get("gate_enabled", [])
			if not balances is Array or (balances as Array).size() != fc:
				return {"ok": false, "error": "construction balances"}
			if not auxiliary_ids is Array or (auxiliary_ids as Array).size() != fc:
				return {"ok": false, "error": "construction auxiliary_ids"}
			if not gate_enabled is Array or (gate_enabled as Array).size() != fc:
				return {"ok": false, "error": "construction gate_enabled"}
			for value in balances:
				if not value is int or int(value) < 0 or int(value) > ConstructionState.CAPACITY:
					return {"ok": false, "error": "construction balance"}
			for value in gate_enabled:
				if not value is bool:
					return {"ok": false, "error": "construction gate"}
			var referenced: Dictionary = {}
			for faction_id in range(fc):
				var aux_id = auxiliary_ids[faction_id]
				if not aux_id is int or int(aux_id) < 0 or int(aux_id) > ConstructionState.MAX_AUXILIARY_ID:
					return {"ok": false, "error": "construction auxiliary id"}
				if int(aux_id) == 0:
					continue
				if not entity_faction.has(int(aux_id)) or int(entity_faction[int(aux_id)]) != faction_id:
					return {"ok": false, "error": "construction auxiliary faction"}
				if int(aux_id) <= fc:
					return {"ok": false, "error": "construction auxiliary is primary"}
				if referenced.has(int(aux_id)):
					return {"ok": false, "error": "construction duplicate auxiliary"}
				referenced[int(aux_id)] = true
				if bool(gate_enabled[faction_id]):
					return {"ok": false, "error": "built faction still gathering"}
			for entity_id in entity_faction.keys():
				if int(entity_id) > fc and not referenced.has(int(entity_id)):
					return {"ok": false, "error": "construction orphan auxiliary"}
			var factions = clean.get("factions", [])
			if not factions is Array:
				return {"ok": false, "error": "construction factions"}
			var faction_rows: Dictionary = {}
			for faction_row in factions:
				if faction_row is Dictionary:
					faction_rows[int(faction_row.get("faction_id", -1))] = faction_row
			var linked_map = clean.get("chamber_linked_turrets", {})
			if linked_map is Dictionary:
				for key in linked_map.keys():
					var linked_fid: int = int(key)
					var linked_tid: int = int(linked_map[key])
					if linked_tid <= 0 or not bool(entity_destroyed.get(linked_tid, false)):
						continue
					var faction_row = faction_rows.get(linked_fid, {})
					if bool(faction_row.get("chamber_is_locked", false)) \
						or int(faction_row.get("chamber_locked_remaining", 0)) > 0 \
						or int(faction_row.get("chamber_state_locked_remaining", 0)) > 0:
						return {"ok": false, "error": "destroyed linked turret with locked chamber"}
		elif clean.has("construction_state"):
			return {"ok": false, "error": "construction_state without construction mode"}
		if development_mode and clean.has("construction_state"):
			return {"ok": false, "error": "development cannot include construction_state"}
		if development_mode and clean.has("reserve_state"):
			return {"ok": false, "error": "development cannot include reserve_state"}
		if construction_mode and clean.has("reserve_state"):
			return {"ok": false, "error": "construction cannot combine reserve"}
	else:
		if clean.has("combat_entities"):
			return {"ok": false, "error": "classic save has combat entities"}
		if clean.has("construction_state"):
			return {"ok": false, "error": "classic save has construction state"}
		if clean.has("development_state"):
			return {"ok": false, "error": "development_state without construction mode"}
		for key in ["next_entity_id", "representative_entity_ids", "selected_next_turret", "last_dispatched_turret", "chamber_linked_turrets"]:
			if clean.has(key):
				return {"ok": false, "error": "classic save has %s" % key}

	var wall_rects: Array = []
	var active_wall_rects: Array = []
	if has_fortress:
		var fortress = clean.get("fortress")
		if not fortress is Dictionary:
			return {"ok": false, "error": "fortress shape"}
		var specs = fortress.get("specs", [])
		var health = fortress.get("wall_health", [])
		if not specs is Array or specs.is_empty() or not health is Array or health.size() != specs.size():
			return {"ok": false, "error": "fortress specs/health size"}
		var occupied: Dictionary = {}
		var normalized_specs: Array = []
		for spec in specs:
			if not spec is Dictionary:
				return {"ok": false, "error": "fortress spec"}
			var origin = spec.get("origin", [])
			var size = spec.get("size", [])
			if not origin is Array or origin.size() != 2 or not size is Array or size.size() != 2:
				return {"ok": false, "error": "fortress origin/size"}
			if not origin[0] is int or not origin[1] is int or not size[0] is int or not size[1] is int:
				return {"ok": false, "error": "fortress integer cells"}
			if int(size[0]) <= 0 or int(size[1]) <= 0:
				return {"ok": false, "error": "fortress size"}
			if int(origin[0]) < 0 or int(origin[1]) < 0:
				return {"ok": false, "error": "fortress origin"}
			if int(origin[0]) + int(size[0]) > grid_size or int(origin[1]) + int(size[1]) > grid_size:
				return {"ok": false, "error": "fortress bounds"}
			if not spec.get("breakable") is bool:
				return {"ok": false, "error": "fortress breakable flag"}
			for dx in range(int(size[0])):
				for dy in range(int(size[1])):
					var cell := Vector2i(int(origin[0]) + dx, int(origin[1]) + dy)
					if occupied.has(cell):
						return {"ok": false, "error": "fortress spec overlap"}
					occupied[cell] = true
			normalized_specs.append({
				"origin": Vector2i(int(origin[0]), int(origin[1])),
				"size": Vector2i(int(size[0]), int(size[1])),
				"breakable": bool(spec.get("breakable")),
			})
			wall_rects.append(Rect2(
				float(origin[0]) * float(cell_size), float(origin[1]) * float(cell_size),
				float(size[0]) * float(cell_size), float(size[1]) * float(cell_size)
			))
		var fortress_map_shape: String = MapRules.shape_id(_save_map_id(clean))
		if fortress_map_shape != "" and not FortressTerrain.specs_fit_map(normalized_specs, grid_size, fortress_map_shape):
			return {"ok": false, "error": "fortress outside map shape"}
		# A formal fortress map owns its wall layout. The save may carry wall
		# health, but not a different layout, a breakable wall or a re-shaped
		# rectangle. Legacy fortress experiments keep the permissive rules.
		var formal_layout: String = ""
		if construction_mode:
			formal_layout = MapRules.fortress_layout(_save_map_id(clean))
		if not formal_layout.is_empty():
			var canonical: Array = MapRules.wall_specs(_save_map_id(clean), grid_size)
			if canonical.size() != specs.size():
				return {"ok": false, "error": "formal fortress layout mismatch"}
			for index in range(canonical.size()):
				var expected: Dictionary = canonical[index]
				var actual = specs[index]
				var actual_origin = actual.get("origin", [])
				var actual_size = actual.get("size", [])
				var expected_origin: Vector2i = expected["origin"]
				var expected_size: Vector2i = expected["size"]
				var expected_breakable: bool = bool(expected.get("breakable", false))
				if int(actual_origin[0]) != expected_origin.x or int(actual_origin[1]) != expected_origin.y \
					or int(actual_size[0]) != expected_size.x or int(actual_size[1]) != expected_size.y:
					return {"ok": false, "error": "formal fortress wall position"}
				if bool(actual.get("breakable", true)) != expected_breakable:
					if not expected_breakable and bool(actual.get("breakable", false)):
						return {"ok": false, "error": "formal fortress wall must be permanent"}
					return {"ok": false, "error": "formal fortress wall type mismatch"}
		for index in range(health.size()):
			var hp = health[index]
			if not hp is int or hp < 0 or hp > FortressTerrain.WALL_HEALTH:
				return {"ok": false, "error": "fortress wall hp"}
			if not bool(specs[index].get("breakable", false)) and int(hp) != FortressTerrain.WALL_HEALTH:
				return {"ok": false, "error": "permanent wall hp"}
		for index in range(wall_rects.size()):
			if int(health[index]) > 0:
				active_wall_rects.append(wall_rects[index])

	for entry in entity_positions:
		var position: Vector2 = entry[0]
		if position.x < 0.0 or position.y < 0.0 or position.x > board_size or position.y > board_size:
			return {"ok": false, "error": "entity outside board"}
		if map_shape != "":
			var rel_x: float = (position.x / board_size) * 2.0 - 1.0
			var rel_y: float = (position.y / board_size) * 2.0 - 1.0
			if not MapDefinition.polygon_contains(map_shape, Vector2(rel_x, rel_y), 0.0001):
				return {"ok": false, "error": "entity outside map shape"}
		for wall in active_wall_rects:
			var nearest: Vector2 = position.clamp(wall.position, wall.end)
			if nearest.distance_squared_to(position) <= GameConfig.TURRET_RADIUS * GameConfig.TURRET_RADIUS:
				return {"ok": false, "error": "entity overlaps wall"}
	return {"ok": true}


# A destroyed linked turret with a still-locked chamber is impossible in the live
# simulation: the burst can no longer drain. Shared by construction and the
# combined development save.
static func _validate_destroyed_linked_lock(clean: Dictionary, entity_destroyed: Dictionary) -> Dictionary:
	var factions = clean.get("factions", [])
	if not factions is Array:
		return {"ok": false, "error": "development factions"}
	var faction_rows: Dictionary = {}
	for faction_row in factions:
		if faction_row is Dictionary:
			faction_rows[int(faction_row.get("faction_id", -1))] = faction_row
	var linked_map = clean.get("chamber_linked_turrets", {})
	if linked_map is Dictionary:
		for key in linked_map.keys():
			var linked_fid: int = int(key)
			var linked_tid: int = int(linked_map[key])
			if linked_tid <= 0 or not bool(entity_destroyed.get(linked_tid, false)):
				continue
			var faction_row = faction_rows.get(linked_fid, {})
			if bool(faction_row.get("chamber_is_locked", false)) \
				or int(faction_row.get("chamber_locked_remaining", 0)) > 0 \
				or int(faction_row.get("chamber_state_locked_remaining", 0)) > 0:
				return {"ok": false, "error": "destroyed linked turret with locked chamber"}
	return {"ok": true}


# G4-D combined save. entity_mode="construction" only carries the dynamic 4-8
# entity shape; development_state is the single economy authority. Fixed preset
# and income model are implied and never persisted.
static func _validate_development_state_block(clean: Dictionary, entity_faction: Dictionary, entity_destroyed: Dictionary) -> Dictionary:
	var block = clean.get("development_state", null)
	if not block is Dictionary:
		return {"ok": false, "error": "development_state missing"}
	var aux_max: int = MapRules.auxiliary_max_id(_save_map_id(clean))
	var facility_map: bool = MapRules.facility_layout(_save_map_id(clean)) != ""
	var fc: int = _expected_factions(clean)
	var aux_min_id: int = 6 if facility_map else fc
	# F2-C1: the new fire pipeline (fire_system block present) keeps material
	# production usable after the auxiliary is built, so a built faction may be
	# in CONSTRUCTION to fund upgrades. Historical saves without that block keep
	# the legacy rule rejecting a built faction in CONSTRUCTION.
	var raw_fire_block = clean.get("fire_system", null)
	var fire_mode: bool = raw_fire_block is Dictionary and not (raw_fire_block as Dictionary).is_empty()
	var modes = block.get("modes", [])
	var reserve_balances = block.get("reserve_balances", [])
	var material_balances = block.get("material_balances", [])
	var auxiliary_ids = block.get("auxiliary_ids", [])
	var raw_blast = block.get("blast_state", null)
	if not modes is Array or (modes as Array).size() != fc:
		return {"ok": false, "error": "development modes"}
	if not reserve_balances is Array or (reserve_balances as Array).size() != fc:
		return {"ok": false, "error": "development reserve balances"}
	if not material_balances is Array or (material_balances as Array).size() != fc:
		return {"ok": false, "error": "development material balances"}
	if not auxiliary_ids is Array or (auxiliary_ids as Array).size() != fc:
		return {"ok": false, "error": "development auxiliary ids"}
	if not raw_blast is String:
		return {"ok": false, "error": "development blast state type"}
	for value in modes:
		if not value is int or int(value) < 0 or int(value) > int(DevelopmentState.Mode.CONSTRUCTION):
			return {"ok": false, "error": "development mode value"}
	for value in reserve_balances:
		if not value is int or int(value) < 0 or int(value) > DevelopmentState.BALANCE_CAPACITY:
			return {"ok": false, "error": "development reserve balance"}
	for value in material_balances:
		if not value is int or int(value) < 0 or int(value) > ConstructionState.CAPACITY:
			return {"ok": false, "error": "development material balance"}
	if not bool(ReserveEconomy.parse_signed_state(raw_blast).get("ok", false)):
		return {"ok": false, "error": "development blast state"}
	var parsed_prices: Dictionary = DevelopmentState.parse_prices(block)
	if not bool(parsed_prices.get("ok", false)):
		return {"ok": false, "error": "development price pair"}
	var referenced: Dictionary = {}
	for faction_id in range(fc):
		var aux_id = auxiliary_ids[faction_id]
		if not aux_id is int or int(aux_id) < 0 or int(aux_id) > aux_max:
			return {"ok": false, "error": "development auxiliary id"}
		if int(aux_id) > 0 and int(aux_id) <= aux_min_id:
			return {"ok": false, "error": "development auxiliary id range"}
		var mode_value: int = int(modes[faction_id])
		if int(aux_id) > 0:
			if int(aux_id) <= fc:
				return {"ok": false, "error": "development auxiliary is primary"}
			if not entity_faction.has(int(aux_id)) or int(entity_faction[int(aux_id)]) != faction_id:
				return {"ok": false, "error": "development auxiliary faction"}
			if referenced.has(int(aux_id)):
				return {"ok": false, "error": "development duplicate auxiliary"}
			referenced[int(aux_id)] = true
			if mode_value == int(DevelopmentState.Mode.CONSTRUCTION) and not fire_mode:
				return {"ok": false, "error": "built faction still construction"}
	for entity_id in entity_faction.keys():
		if int(entity_id) > fc and not referenced.has(int(entity_id)):
			if facility_map and int(entity_id) <= 6:
				continue
			return {"ok": false, "error": "development orphan auxiliary"}
	return _validate_destroyed_linked_lock(clean, entity_destroyed)


static func validate_reserve_state(clean: Dictionary) -> Dictionary:
	var mode: String = str(clean.get("economy_mode", ""))
	var has_block: bool = clean.has("reserve_state")
	if mode == "":
		if has_block:
			return {"ok": false, "error": "reserve_state without economy_mode"}
		if clean.has("development_state"):
			return {"ok": false, "error": "development_state without economy_mode"}
		return {"ok": true}
	if mode == "development":
		if has_block:
			return {"ok": false, "error": "development cannot include reserve_state"}
		if clean.has("construction_state"):
			return {"ok": false, "error": "development cannot include construction_state"}
		if not clean.has("development_state"):
			return {"ok": false, "error": "development mode without development_state"}
		if str(clean.get("entity_mode", "classic")) != "construction":
			return {"ok": false, "error": "development mode requires construction entities"}
		return {"ok": true}
	if mode != "reserve":
		return {"ok": false, "error": "unknown economy mode"}
	if clean.has("development_state"):
		return {"ok": false, "error": "reserve mode cannot include development_state"}
	if not has_block:
		return {"ok": false, "error": "reserve mode without reserve_state"}
	if str(clean.get("entity_mode", "classic")) != "classic":
		return {"ok": false, "error": "reserve mode only supports classic entities"}
	var block = clean.get("reserve_state")
	if not block is Dictionary:
		return {"ok": false, "error": "reserve_state shape"}
	var preset = block.get("preset")
	var income_model = block.get("income_model", int(ReserveEconomy.IncomeModel.PENDING_DIVERT))
	var balances = block.get("balances", [])
	var gates = block.get("gates", [])
	var fc_reserve: int = _expected_factions(clean)
	var raw_blast = block.get("blast_state", null)
	if not preset is int or int(preset) < 0 or int(preset) > 1:
		return {"ok": false, "error": "reserve preset"}
	if not income_model is int or int(income_model) < 0 or int(income_model) > int(ReserveEconomy.IncomeModel.MULTIPLIER):
		return {"ok": false, "error": "reserve income model"}
	# A JSON number has already lost 64-bit precision; require decimal text.
	if not raw_blast is String:
		return {"ok": false, "error": "reserve blast state type"}
	var blast_state: String = raw_blast
	if not balances is Array or (balances as Array).size() != fc_reserve:
		return {"ok": false, "error": "reserve balances"}
	for value in balances:
		if not value is int or int(value) < 0 or int(value) > 400:
			return {"ok": false, "error": "reserve balance"}
	if not gates is Array or (gates as Array).size() != fc_reserve:
		return {"ok": false, "error": "reserve gates"}
	for value in gates:
		if not value is bool:
			return {"ok": false, "error": "reserve gate"}
	var parsed_blast: Dictionary = ReserveEconomy.parse_signed_state(blast_state)
	if not bool(parsed_blast.get("ok", false)):
		return {"ok": false, "error": "reserve blast state"}
	return {"ok": true}


static func validate_battle_telemetry_block(clean: Dictionary) -> Dictionary:
	var has_tick: bool = clean.has("match_tick")
	var has_block: bool = clean.has("battle_telemetry")
	if has_tick and not has_block:
		# A tick without its window would silently lose AI history on load.
		return {"ok": false, "error": "match tick without telemetry"}
	if has_block and not has_tick:
		return {"ok": false, "error": "telemetry without match tick"}
	if has_tick:
		var raw_tick = clean.get("match_tick")
		if not raw_tick is int or int(raw_tick) < 0:
			return {"ok": false, "error": "match tick"}
	if not has_block:
		return {"ok": true}
	var block = clean.get("battle_telemetry")
	var fc_tel: int = _expected_factions(clean)
	var check: Dictionary = BattleTelemetry.validate_state(block, fc_tel)
	if not bool(check.get("ok", false)):
		return {"ok": false, "error": str(check.get("error", "battle telemetry"))}
	# A sampled territory count can never exceed the board it was taken from, and
	# the four factions together cannot cover more cells than exist.
	var grid_size: int = int(clean.get("grid_size", 40))
	var map_shape_tel: String = MapRules.shape_id(_save_map_id(clean))
	var max_cells: int = MapDefinition.mask_cell_count(map_shape_tel, grid_size) if map_shape_tel != "" else grid_size * grid_size
	for entry in (block as Dictionary).get("samples", []):
		var total: int = 0
		for value in (entry as Dictionary).get("territory", []):
			if int(value) > max_cells:
				return {"ok": false, "error": "telemetry territory exceeds the grid"}
			total += int(value)
		if total > max_cells:
			return {"ok": false, "error": "telemetry territory total exceeds the grid"}
	if has_tick and int(clean.get("match_tick")) != int((block as Dictionary).get("tick", -1)):
		return {"ok": false, "error": "match tick does not match telemetry"}
	# The AI tick and the rule clock must name the same instant. A whole tick of
	# drift is already too much for income gates and event timers.
	if has_tick:
		var elapsed = clean.get("game_elapsed_time", null)
		if elapsed is int or elapsed is float:
			var expected_tick: float = float(elapsed) * 60.0
			if absf(expected_tick - float(int(clean.get("match_tick")))) > 0.5:
				return {"ok": false, "error": "match tick does not match elapsed time"}
	return {"ok": true}


static func validate_ai_state_block(clean: Dictionary) -> Dictionary:
	if not clean.has("ai_state"):
		return {"ok": true}
	var max_tick: int = -1
	if clean.has("match_tick") and clean.get("match_tick") is int:
		max_tick = int(clean.get("match_tick"))
	var block = clean.get("ai_state")
	var fc_ai: int = _expected_factions(clean)
	var check: Dictionary = FactionAIState.validate_state(block, max_tick, fc_ai)
	if not bool(check.get("ok", false)):
		return {"ok": false, "error": str(check.get("error", "ai_state"))}
	var state: Dictionary = block
	var any_ai: bool = false
	var last_decided: bool = false
	for faction in range(fc_ai):
		if int(state["controller_kind"][faction]) == int(FactionAIState.Controller.AI):
			any_ai = true
		if int(state["last_decision_tick"][faction]) >= 0:
			last_decided = true
	if any_ai:
		# Active AI needs the combined economy and the observation window it
		# decides from; a classic save with an AI controller is a contradiction.
		if str(clean.get("economy_mode", "")) != "development" or not clean.has("development_state"):
			return {"ok": false, "error": "active AI without development economy"}
		if not clean.has("battle_telemetry") or not clean.has("match_tick"):
			return {"ok": false, "error": "active AI without observation state"}
		if last_decided:
			var samples = (clean["battle_telemetry"] as Dictionary).get("samples", [])
			if not samples is Array or (samples as Array).is_empty():
				return {"ok": false, "error": "active AI without observed history"}
		if max_tick >= 0:
			for faction in range(fc_ai):
				if int(state["retry_after_tick"][faction]) > max_tick + FactionAIPlanner.FAILURE_BACKOFF_TICKS:
					return {"ok": false, "error": "ai_state retry beyond the backoff bound"}
	return {"ok": true}


static func validate_formal_state_block(clean: Dictionary) -> Dictionary:
	if not clean.has("formal_state"):
		return {"ok": true}
	var block = clean.get("formal_state")
	if not block is Dictionary or (block as Dictionary).is_empty():
		return {"ok": false, "error": "formal_state is not a non-empty dictionary"}
	var config = block.get("initial_config", null)
	var check: Dictionary = FormalMatchConfigScript.validate(config)
	if not bool(check.get("ok", false)):
		return {"ok": false, "error": str(check.get("error", "formal config"))}
	var clean_config: Dictionary = check.get("config", {})
	if clean_config.get("scenario") == "court":
		var court = preload("res://scripts/RoyalCourt.gd")
		if not court.valid_court(block.get("contest"), int(clean.get("match_tick", -1)), clean_config.human_faction, clean_config.has("training"), clean_config.get("stratagem", -1), clean_config.get("court_ai", court.STANDARD), clean_config.get("training", {})):
			return {"ok": false, "error": "invalid court"}
		var royal: Dictionary = block.contest
		if royal.has("siege") and not court.Siege.valid_links(royal.siege, clean, clean_config.human_faction, royal.envoys.pact.partner):
			return {"ok": false, "error": "invalid court siege"}
	elif not preload("res://scripts/Contest.gd").valid(clean_config, block.get("contest"), int(clean.get("match_tick", -1))):
		return {"ok": false, "error": "invalid contest"}
	var identity: Dictionary = MapRules.parse_save_identity(clean)
	if not bool(identity.get("ok", false)):
		return {"ok": false, "error": str(identity.get("error", "map identity"))}
	var territory: Dictionary = MapRules.parse_territory_rule(clean)
	if not bool(territory.get("ok", false)):
		return {"ok": false, "error": str(territory.get("error", "territory rule"))}
	var play_raw = block.get("play_mode", "")
	if not play_raw is String:
		return {"ok": false, "error": "formal play mode type"}
	var play_mode: String = str(play_raw)
	if play_mode != str(clean_config.get("play_mode", "")):
		return {"ok": false, "error": "formal play mode mismatch"}
	var human_raw = block.get("human_faction", -1)
	var observed_raw = block.get("observed_faction", 0)
	if not human_raw is int or not observed_raw is int:
		return {"ok": false, "error": "formal faction types"}
	var human: int = int(human_raw)
	var observed: int = int(observed_raw)
	var expected_factions: int = MapRules.faction_count(str(clean_config.get("map_id", MapRules.DEFAULT_MAP)))
	if observed < 0 or observed >= expected_factions:
		return {"ok": false, "error": "formal observed faction"}
	if play_mode == FormalMatchConfigScript.PLAY_SPECTATE and human != -1:
		return {"ok": false, "error": "spectate human faction"}
	if play_mode == FormalMatchConfigScript.PLAY_COMMAND and human != int(clean_config.get("human_faction", -1)):
		return {"ok": false, "error": "command human faction mismatch"}
	# A formal match is a development match with live AI/economy/observation.
	if str(clean.get("economy_mode", "")) != "development" or not clean.has("development_state"):
		return {"ok": false, "error": "formal match needs the development economy"}
	if not clean.has("ai_state") or not clean.has("battle_telemetry") or not clean.has("match_tick"):
		return {"ok": false, "error": "formal match needs AI and observation state"}
	if int(clean.get("grid_size", -1)) != int(clean_config.get("grid_size", -2)):
		return {"ok": false, "error": "formal grid mismatch"}
	if int(clean.get("match_seed", -1)) != int(clean_config.get("seed", -2)):
		return {"ok": false, "error": "formal seed mismatch"}
	var rule_preset: String = str(clean_config.get("rule_preset", FormalMatchConfigScript.RULE_STANDARD))
	var formal_event_id: String = str(clean_config.get("event_id", ""))
	if rule_preset == FormalMatchConfigScript.RULE_DYNAMIC:
		var live_state = clean.get("gravity_lens", {}) \
			if formal_event_id == FormalMatchConfigScript.EVENT_GRAVITY_LENS \
			else (clean.get("global_event", {}) \
				if formal_event_id == FormalMatchConfigScript.EVENT_INDUSTRIALIZATION \
				else clean.get("central_collapse", {}))
		var event_check: Dictionary = FormalMatchConfigScript.check_live_event_state(
			clean_config, live_state, int(clean.get("grid_size", -1))
		)
		if not bool(event_check.get("ok", false)):
			return {"ok": false, "error": str(event_check.get("error", "dynamic war event"))}
		if formal_event_id == FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE:
			var extra_global = clean.get("global_event", {})
			var extra_gravity = clean.get("gravity_lens", {})
			if (extra_global is Dictionary and not (extra_global as Dictionary).is_empty()) \
				or (extra_gravity is Dictionary and not (extra_gravity as Dictionary).is_empty()):
				return {"ok": false, "error": "central collapse cannot carry another event"}
		elif formal_event_id == FormalMatchConfigScript.EVENT_INDUSTRIALIZATION:
			var extra_central = clean.get("central_collapse", {})
			var extra_gravity_2 = clean.get("gravity_lens", {})
			if (extra_central is Dictionary and not (extra_central as Dictionary).is_empty()) \
				or (extra_gravity_2 is Dictionary and not (extra_gravity_2 as Dictionary).is_empty()):
				return {"ok": false, "error": "industrialization cannot carry another event"}
		elif formal_event_id == FormalMatchConfigScript.EVENT_GRAVITY_LENS:
			var extra_central_2 = clean.get("central_collapse", {})
			var extra_global_2 = clean.get("global_event", {})
			if (extra_central_2 is Dictionary and not (extra_central_2 as Dictionary).is_empty()) \
				or (extra_global_2 is Dictionary and not (extra_global_2 as Dictionary).is_empty()):
				return {"ok": false, "error": "gravity lens cannot carry another event"}
			# Same state machine as the restore path: the Codec must not accept a
			# live block that Main._restore_gravity_lens() would refuse.
			if live_state is Dictionary:
				var state_check: Dictionary = GravityFieldScript.validate_state(
					live_state, int(clean.get("match_tick", -1))
				)
				if not bool(state_check.get("ok", false)):
					return {"ok": false, "error": str(state_check.get("error", "gravity lens live state"))}
				# An early termination is only real if the war itself ended: a
				# mid-war save can never carry the flag, even at the same tick.
				if bool((live_state as Dictionary).get("terminated_early", false)) \
					and not bool(clean.get("is_game_over", false)):
					return {"ok": false, "error": "gravity termination without a finished war"}
	var expected_mode: String = GameConfig.GAME_MODE_TIMED if str(clean_config.get("win_condition", "")) == FormalMatchConfigScript.WIN_TIME_LIMIT else GameConfig.GAME_MODE_BASIC
	if str(clean.get("game_mode_name", "")) != expected_mode:
		return {"ok": false, "error": "formal win condition mismatch"}
	if str(clean_config.get("win_condition", "")) == FormalMatchConfigScript.WIN_TIME_LIMIT \
		and int(clean.get("time_limit_minutes", -1)) != int(clean_config.get("time_limit_minutes", -2)):
		return {"ok": false, "error": "formal time limit mismatch"}
	if clean.has("global_event"):
		var event = clean.get("global_event")
		var formal_industrial: bool = rule_preset == FormalMatchConfigScript.RULE_DYNAMIC \
			and formal_event_id == FormalMatchConfigScript.EVENT_INDUSTRIALIZATION
		if event is Dictionary and bool((event as Dictionary).get("enabled", false)) and not formal_industrial:
			return {"ok": false, "error": "formal match cannot enable the experiment event"}
	var state: Dictionary = clean["ai_state"]
	if int(state.get("profile_version", -1)) != int(clean_config.get("ai_profile", -2)):
		return {"ok": false, "error": "formal profile mismatch"}
	var controllers = state.get("controller_kind", [])
	if not controllers is Array or (controllers as Array).size() != expected_factions:
		return {"ok": false, "error": "formal live controllers shape"}
	var humans: int = 0
	for value in controllers:
		if not value is int or int(value) < int(FactionAIState.Controller.HUMAN) or int(value) > int(FactionAIState.Controller.AI):
			return {"ok": false, "error": "formal live controller value"}
		if int(value) == int(FactionAIState.Controller.HUMAN):
			humans += 1
	if play_mode == FormalMatchConfigScript.PLAY_SPECTATE:
		for value in controllers:
			if int(value) != int(FactionAIState.Controller.AI):
				return {"ok": false, "error": "spectate live state must be four AI"}
	elif play_mode == FormalMatchConfigScript.PLAY_COMMAND:
		if humans != 1 or int(controllers[human]) != int(FactionAIState.Controller.HUMAN):
			return {"ok": false, "error": "command live state needs one human"}
		for index in range(expected_factions):
			if index != human and int(controllers[index]) != int(FactionAIState.Controller.AI):
				return {"ok": false, "error": "command live state others must be AI"}
	elif play_mode == FormalMatchConfigScript.PLAY_LAB:
		# Lab authority is the live controller array; the initial human_faction
		# may legitimately point at a faction that has since switched to AI.
		pass
	return {"ok": true}


static func validate_central_collapse_block(clean: Dictionary) -> Dictionary:
	if not clean.has("central_collapse"):
		return {"ok": true}
	var block = clean.get("central_collapse")
	if not block is Dictionary or (block as Dictionary).is_empty():
		return {"ok": false, "error": "central collapse is not a non-empty dictionary"}
	if str(clean.get("map_id", MapRules.DEFAULT_MAP)) != MapRules.CLASSIC_PLAINS:
		return {"ok": false, "error": "central collapse map"}
	if str(clean.get("territory_rule", MapRules.TERRITORY_CLASSIC)) != MapRules.TERRITORY_NEUTRAL_EXPERIMENT:
		return {"ok": false, "error": "central collapse territory rule"}
	var gravity_block = clean.get("gravity_lens", {})
	if gravity_block is Dictionary and not (gravity_block as Dictionary).is_empty():
		return {"ok": false, "error": "central collapse cannot combine with the gravity lens"}
	var global_event = clean.get("global_event", {})
	if global_event is Dictionary and not (global_event as Dictionary).is_empty():
		return {"ok": false, "error": "central collapse cannot combine with the industrial event"}
	var grid_size: int = int(clean.get("grid_size", 40))
	var match_tick: int = int(clean.get("match_tick", -1))
	var state_check: Dictionary = CentralCollapseEventScript.validate_state(block, grid_size, match_tick)
	if not bool(state_check.get("ok", false)):
		return state_check
	return {"ok": true}


static func validate_fire_system_block(clean: Dictionary) -> Dictionary:
	if not clean.has("fire_system"):
		return {"ok": true}
	var check: Dictionary = FireSystem.validate_state(clean.get("fire_system"), _expected_factions(clean))
	if not bool(check.get("ok", false)):
		return {"ok": false, "error": str(check.get("error", "invalid"))}
	return {"ok": true}


static func validate_diplomacy_block(clean: Dictionary) -> Dictionary:
	if not clean.has("diplomacy"):
		return {"ok": true}
	var block = clean.get("diplomacy")
	if not block is Dictionary or (block as Dictionary).is_empty():
		return {"ok": false, "error": "diplomacy block invalid"}
	if not clean.has("formal_state"):
		return {"ok": false, "error": "diplomacy requires a formal match"}
	# Match faction count comes from the saved faction rows (4 today; dynamic
	# for future M1 maps), never from the diplomacy block alone.
	var faction_rows = clean.get("factions", [])
	if not faction_rows is Array or (faction_rows as Array).is_empty():
		return {"ok": false, "error": "diplomacy match factions missing"}
	var expected_count: int = (faction_rows as Array).size()
	if expected_count < DiplomacyState.MIN_FACTIONS or expected_count > DiplomacyState.MAX_FACTIONS:
		return {"ok": false, "error": "diplomacy match faction count"}
	var check: Dictionary = DiplomacyState.validate_state(block, expected_count)
	if not bool(check.get("ok", false)):
		return {"ok": false, "error": "diplomacy block invalid: %s" % str(check.get("error", "unknown"))}
	var match_tick_raw = clean.get("match_tick", -1)
	if not match_tick_raw is int or int(match_tick_raw) < 0:
		return {"ok": false, "error": "diplomacy requires match tick"}
	# Alive status: combat_entities is authoritative when present (formal
	# matches use the construction/development entity mode); otherwise use the
	# representative faction rows.
	var alive: Array = []
	for i in range(expected_count):
		alive.append(false)
	var entities = clean.get("combat_entities", null)
	if entities is Array and not (entities as Array).is_empty():
		for row in entities:
			if not row is Dictionary:
				continue
			var fid = row.get("faction_id", -1)
			if not fid is int or int(fid) < 0 or int(fid) >= expected_count:
				continue
			if not bool(row.get("turret_destroyed", false)):
				alive[int(fid)] = true
	else:
		for row in faction_rows:
			if not row is Dictionary:
				continue
			var fid = row.get("faction_id", -1)
			if not fid is int or int(fid) < 0 or int(fid) >= expected_count:
				continue
			if not bool(row.get("turret_destroyed", false)):
				alive[int(fid)] = true
	var temp = DiplomacyState.new(expected_count)
	if not temp.import_state(block, expected_count):
		return {"ok": false, "error": "diplomacy import failed"}
	if not temp.compatible_terms(_save_map_id(clean)):
		return {"ok": false, "error": "treaty terms on unsupported map"}
	if not temp.talks.is_empty():
		if not clean.formal_state is Dictionary:
			return {"ok": false, "error": "settlement requires formal match"}
		var human = clean.formal_state.get("human_faction", -1)
		for row in temp.talks:
			if row.b == human or _save_map_id(clean) not in [MapRules.HEXAGON_6, MapRules.THRONE, MapRules.ROYAL_COURT, MapRules.OCTAGON_8, MapRules.BRIDGEHEADS]:
				return {"ok": false, "error": "settlement map or commander"}
	if not temp.sector.is_empty():
		var formal = clean.get("formal_state")
		var order: Dictionary = temp.sector
		var grid := int(clean.get("grid_size", 0))
		if not formal is Dictionary or formal.get("play_mode") != FormalMatchConfigScript.PLAY_COMMAND \
				or order.side != formal.get("human_faction") or order.x >= grid or order.y >= grid:
			return {"ok": false, "error": "sector commander or cell"}
		var shape := MapRules.shape_id(_save_map_id(clean))
		if not shape.is_empty() and not MapDefinition.effective_mask(shape, grid)[order.x][order.y]:
			return {"ok": false, "error": "sector outside map"}
	var match_check: Dictionary = temp.validate_against_match(int(match_tick_raw), alive)
	if not bool(match_check.get("ok", false)):
		return {"ok": false, "error": "diplomacy match mismatch: %s" % str(match_check.get("error", "unknown"))}
	return {"ok": true}


static func validate_local_gravity_block(clean: Dictionary) -> Dictionary:
	if not clean.has("local_gravity"):
		return {"ok": true}
	var block = clean.get("local_gravity")
	if not block is Dictionary or (block as Dictionary).is_empty():
		return {"ok": false, "error": "local gravity block invalid"}
	if not clean.has("formal_state"):
		return {"ok": false, "error": "local gravity requires a formal match"}
	var faction_rows = clean.get("factions", [])
	if not faction_rows is Array or (faction_rows as Array).is_empty():
		return {"ok": false, "error": "local gravity match factions missing"}
	var expected_count: int = (faction_rows as Array).size()
	var grid_size: int = int(clean.get("grid_size", 40))
	var cell_size: float = float(BattlefieldScript.cell_size_for_grid(grid_size))
	var map_size: float = float(grid_size) * cell_size
	var match_tick_raw = clean.get("match_tick", -1)
	if not match_tick_raw is int or int(match_tick_raw) < 0:
		return {"ok": false, "error": "local gravity requires match tick"}
	var check: Dictionary = LocalGravitySystem.validate_state(
		block, expected_count, map_size, cell_size, int(match_tick_raw)
	)
	if not bool(check.get("ok", false)):
		return {"ok": false, "error": "local gravity block invalid: %s" % str(check.get("error", "unknown"))}
	var lg_shape: String = MapRules.shape_id(_save_map_id(clean))
	if lg_shape != "":
		var lg_fields = block.get("fields", {})
		if lg_fields is Dictionary:
			for key in (lg_fields as Dictionary).keys():
				var raw_center = (lg_fields as Dictionary)[key].get("center", [])
				if raw_center is Array and (raw_center as Array).size() == 2:
					var rel := Vector2(
						float(raw_center[0]) / map_size * 2.0 - 1.0,
						float(raw_center[1]) / map_size * 2.0 - 1.0
					)
					if not MapDefinition.polygon_contains(lg_shape, rel, 0.0001):
						return {"ok": false, "error": "local gravity center outside map shape"}
	# Active fields may only belong to living factions (same alive source as D1).
	var alive: Array = []
	for i in range(expected_count):
		alive.append(false)
	var entities = clean.get("combat_entities", null)
	if entities is Array and not (entities as Array).is_empty():
		for row in entities:
			if not row is Dictionary:
				continue
			var fid = row.get("faction_id", -1)
			if not fid is int or int(fid) < 0 or int(fid) >= expected_count:
				continue
			if not bool(row.get("turret_destroyed", false)):
				alive[int(fid)] = true
	else:
		for row in faction_rows:
			if not row is Dictionary:
				continue
			var fid = row.get("faction_id", -1)
			if not fid is int or int(fid) < 0 or int(fid) >= expected_count:
				continue
			if not bool(row.get("turret_destroyed", false)):
				alive[int(fid)] = true
	var fields = block.get("fields", {})
	if fields is Dictionary:
		for key in (fields as Dictionary).keys():
			var faction_id: int = int(str(key))
			if faction_id < 0 or faction_id >= expected_count or not bool(alive[faction_id]):
				return {"ok": false, "error": "local gravity dead faction field"}
	return {"ok": true}


static func validate_gravity_lens_block(clean: Dictionary) -> Dictionary:
	if not clean.has("gravity_lens"):
		return {"ok": true}
	var block = clean.get("gravity_lens")
	if not block is Dictionary or (block as Dictionary).is_empty():
		return {"ok": false, "error": "gravity lens is not a non-empty dictionary"}
	if str(clean.get("map_id", MapRules.DEFAULT_MAP)) != MapRules.CLASSIC_PLAINS:
		return {"ok": false, "error": "gravity lens map"}
	var central_block = clean.get("central_collapse", {})
	if central_block is Dictionary and not (central_block as Dictionary).is_empty():
		return {"ok": false, "error": "gravity lens cannot combine with the central collapse"}
	var global_event = clean.get("global_event", {})
	if global_event is Dictionary and not (global_event as Dictionary).is_empty():
		return {"ok": false, "error": "gravity lens cannot combine with the industrial event"}
	return GravityFieldScript.validate_state(block, int(clean.get("match_tick", -1)))


static func validate_war_review_block(clean: Dictionary) -> Dictionary:
	if not clean.has("war_review"):
		return {"ok": true}
	var block = clean.get("war_review")
	if not block is Dictionary:
		return {"ok": false, "error": "war review is not a dictionary"}
	if (block as Dictionary).is_empty():
		# Recorder disabled: an empty block is a valid "no history" state.
		return {"ok": true}
	return WarReviewRecorderScript.validate_state(block, int(clean.get("match_tick", -1)))


static func validate_global_event_block(clean: Dictionary) -> Dictionary:
	if not clean.has("global_event"):
		return {"ok": true}
	var block = clean.get("global_event")
	if not block is Dictionary or (block as Dictionary).is_empty():
		return {"ok": false, "error": "global event is not a non-empty dictionary"}
	var fc_event: int = _expected_factions(clean)
	var shared_check: Dictionary = GlobalPhaseEventScript.validate_state(block, int(clean.get("match_tick", -1)), fc_event)
	if not bool(shared_check.get("ok", false)):
		return shared_check
	var version = block.get("version", null)
	if not version is int or int(version) != 1:
		return {"ok": false, "error": "global event version"}
	var enabled = block.get("enabled", null)
	if not enabled is bool:
		return {"ok": false, "error": "global event enabled flag"}
	var preview = block.get("preview_tick", null)
	var apply = block.get("apply_tick", null)
	if not preview is int or not apply is int or int(preview) < 0 or int(apply) <= int(preview):
		return {"ok": false, "error": "global event ticks"}
	if str(block.get("event_id", "")) != GlobalPhaseEventScript.EVENT_INDUSTRIALIZATION:
		return {"ok": false, "error": "global event id"}
	var announced = block.get("announced", null)
	var triggered = block.get("triggered", null)
	if not announced is bool or not triggered is bool:
		return {"ok": false, "error": "global event flags"}
	var factions = block.get("factions", null)
	if not factions is Dictionary:
		return {"ok": false, "error": "global event factions"}
	for key in (factions as Dictionary).keys():
		if not (factions as Dictionary)[key] is Dictionary:
			return {"ok": false, "error": "global event faction record"}
	var log = block.get("log", null)
	if not log is Array:
		return {"ok": false, "error": "global event log"}
	var triggered_tick = block.get("triggered_tick", -1)
	if not triggered_tick is int:
		return {"ok": false, "error": "global event trigger tick"}
	var match_tick = int(clean.get("match_tick", -1))
	if not bool(enabled) and (bool(announced) or bool(triggered)):
		return {"ok": false, "error": "disabled event has state"}
	if bool(triggered) and not bool(announced):
		return {"ok": false, "error": "triggered before preview"}
	if bool(triggered):
		if int(triggered_tick) < int(preview) or int(triggered_tick) < int(apply) or (match_tick >= 0 and int(triggered_tick) > match_tick):
			return {"ok": false, "error": "trigger tick out of range"}
		if (factions as Dictionary).size() != fc_event:
			return {"ok": false, "error": "triggered event needs one record per faction"}
		for expected_index in range(fc_event):
			if not (factions as Dictionary).has(str(expected_index)):
				return {"ok": false, "error": "global event faction keys"}
	else:
		if int(triggered_tick) != -1:
			return {"ok": false, "error": "untriggered event has a trigger tick"}
		if not (factions as Dictionary).is_empty():
			return {"ok": false, "error": "untriggered event has faction records"}
	var queue_counts: Array[int] = []
	for _f in range(fc_event):
		queue_counts.append(0)
	var faction_rows = clean.get("factions", [])
	if faction_rows is Array:
		for row in faction_rows:
			if not row is Dictionary:
				continue
			var fid = row.get("faction_id", -1)
			if not fid is int or int(fid) < 0 or int(fid) >= fc_event:
				continue
			for modifier in row.get("queued_round_modifiers", []):
				if modifier is Dictionary and str((modifier as Dictionary).get("type", "")) == "add_ball" \
					and str((modifier as Dictionary).get("source", "")) == "industrialization":
					queue_counts[int(fid)] += 1
	for key in (factions as Dictionary).keys():
		var record: Dictionary = (factions as Dictionary)[key]
		var status: String = str(record.get("status", ""))
		if not ["not_alive", "queued", "added", "pending", "blocked", "cancelled", "delivered"].has(status):
			return {"ok": false, "error": "global event faction status"}
		var delivered = record.get("delivered_tick", -1)
		if not delivered is int:
			return {"ok": false, "error": "global event delivery tick"}
		if int(delivered) >= 0 and match_tick >= 0 and int(delivered) > match_tick:
			return {"ok": false, "error": "global event delivery ahead of match"}
		var faction_id: int = int(key)
		if status == "queued":
			if queue_counts[faction_id] != 1:
				return {"ok": false, "error": "queued reward has no unique queue item"}
			if int(delivered) != -1:
				return {"ok": false, "error": "queued reward already has a delivery tick"}
		else:
			if queue_counts[faction_id] != 0:
				return {"ok": false, "error": "settled reward still has a queue item"}
			if status in ["added", "pending", "cancelled", "blocked"] and int(delivered) < int(triggered_tick):
				return {"ok": false, "error": "settled reward lacks a delivery tick"}
		if status == "added" and int(record.get("actual_amount", 1)) != 1:
			return {"ok": false, "error": "added reward amount"}
		if status == "pending" and int(record.get("actual_amount", -1)) < 0:
			return {"ok": false, "error": "pending reward amount"}
	for count in queue_counts:
		if count > 1:
			return {"ok": false, "error": "duplicate industrialization queue items"}
	return {"ok": true}


static func _expected_factions(clean: Dictionary) -> int:
	var identity: Dictionary = MapRules.parse_save_identity(clean)
	if not bool(identity.get("ok", false)):
		return 4
	return MapRules.faction_count(str(identity.get("map_id", MapRules.DEFAULT_MAP)))


static func _save_map_id(clean: Dictionary) -> String:
	var identity: Dictionary = MapRules.parse_save_identity(clean)
	if not bool(identity.get("ok", false)):
		return MapRules.DEFAULT_MAP
	return str(identity.get("map_id", MapRules.DEFAULT_MAP))


static func _save_territory_rule(clean: Dictionary) -> String:
	var parsed: Dictionary = MapRules.parse_territory_rule(clean)
	if not bool(parsed.get("ok", false)):
		return MapRules.TERRITORY_CLASSIC
	return str(parsed.get("territory_rule", MapRules.TERRITORY_CLASSIC))


static func validate_save_data(data: Dictionary) -> Dictionary:
	var clean: Dictionary = extract_core_payload(data)

	clean["grid_size"] = LayoutProfiles.sanitize_grid_size(clean.get("grid_size", 40))

	var version: String = str(clean.get("save_version", ""))
	if version == "" or not is_supported_save_version(version):
		clean["_invalid_reason"] = "存档版本不兼容：%s" % version
		return clean
	var is_modern: bool = version.begins_with("2.2")
	if is_modern:
		# 2.2 的结构必须严格：非数组、非法序号、非法事件状态都直接失败，
		# 不能交给后面的清洗逻辑“修”成一个看起来合法的状态。
		var serial_check: Dictionary = validate_bullet_serials_for_version(clean)
		if not bool(serial_check.get("ok", false)):
			clean["_invalid_reason"] = "存档炮弹序号损坏：%s" % str(serial_check.get("error", "unknown"))
			return clean
		var event_check: Dictionary = validate_event_state_for_version(clean)
		if not bool(event_check.get("ok", false)):
			clean["_invalid_reason"] = "存档事件状态损坏：%s" % str(event_check.get("error", "unknown"))
			return clean
	var fire_field_check: Dictionary = validate_bullet_fire_fields(clean)
	if not bool(fire_field_check.get("ok", false)):
		clean["_invalid_reason"] = "存档炮弹火力权重损坏：%s" % str(fire_field_check.get("error", "unknown"))
		return clean

	if not (str(clean.get("quality_name", GameConfig.QUALITY_MEDIUM)) in GameConfig.get_quality_names()):
		clean["quality_name"] = GameConfig.QUALITY_MEDIUM

	var multi_check: Dictionary = validate_multi_entity_state(clean)
	if not bool(multi_check.get("ok", false)):
		clean["_invalid_reason"] = "存档多实体状态损坏：%s" % str(multi_check.get("error", "unknown"))
		return clean
	var reserve_check: Dictionary = validate_reserve_state(clean)
	if not bool(reserve_check.get("ok", false)):
		clean["_invalid_reason"] = "存档储备经济状态损坏：%s" % str(reserve_check.get("error", "unknown"))
		return clean
	var telemetry_check: Dictionary = validate_battle_telemetry_block(clean)
	if not bool(telemetry_check.get("ok", false)):
		clean["_invalid_reason"] = "存档战况观测损坏：%s" % str(telemetry_check.get("error", "unknown"))
		return clean
	var ai_check: Dictionary = validate_ai_state_block(clean)
	if not bool(ai_check.get("ok", false)):
		clean["_invalid_reason"] = "存档 AI 状态损坏：%s" % str(ai_check.get("error", "unknown"))
		return clean
	var formal_check: Dictionary = validate_formal_state_block(clean)
	if not bool(formal_check.get("ok", false)):
		clean["_invalid_reason"] = "存档正式对局状态损坏：%s" % str(formal_check.get("error", "unknown"))
		return clean
	var event_check: Dictionary = validate_global_event_block(clean)
	if not bool(event_check.get("ok", false)):
		clean["_invalid_reason"] = "存档阶段事件损坏：%s" % str(event_check.get("error", "unknown"))
		return clean
	var gravity_check: Dictionary = validate_gravity_lens_block(clean)
	if not bool(gravity_check.get("ok", false)):
		clean["_invalid_reason"] = "存档引力透镜损坏：%s" % str(gravity_check.get("error", "unknown"))
		return clean
	var fire_system_check: Dictionary = validate_fire_system_block(clean)
	if not bool(fire_system_check.get("ok", false)):
		clean["_invalid_reason"] = "fire_system block invalid: %s" % str(fire_system_check.get("error", "unknown"))
		return clean
	var diplomacy_check: Dictionary = validate_diplomacy_block(clean)
	if not bool(diplomacy_check.get("ok", false)):
		clean["_invalid_reason"] = "diplomacy block invalid: %s" % str(diplomacy_check.get("error", "unknown"))
		return clean
	var local_gravity_check: Dictionary = validate_local_gravity_block(clean)
	if not bool(local_gravity_check.get("ok", false)):
		clean["_invalid_reason"] = "local gravity block invalid: %s" % str(local_gravity_check.get("error", "unknown"))
		return clean
	var war_review_check: Dictionary = validate_war_review_block(clean)
	if not bool(war_review_check.get("ok", false)):
		clean["_invalid_reason"] = "存档战报损坏：%s" % str(war_review_check.get("error", "unknown"))
		return clean
	if clean.has("map_id") or clean.has("map_version"):
		var identity: Dictionary = MapRules.parse_save_identity(clean)
		if not bool(identity.get("ok", false)):
			clean["_invalid_reason"] = "存档地图身份损坏：%s" % str(identity.get("error", "unknown"))
			return clean
	var territory_check: Dictionary = MapRules.parse_territory_rule(clean)
	if not bool(territory_check.get("ok", false)):
		clean["_invalid_reason"] = "存档领土规则损坏：%s" % str(territory_check.get("error", "unknown"))
		return clean
	var central_check: Dictionary = validate_central_collapse_block(clean)
	if not bool(central_check.get("ok", false)):
		clean["_invalid_reason"] = "存档中央崩塌损坏：%s" % str(central_check.get("error", "unknown"))
		return clean
	if clean.has("lab_time_limit_seconds"):
		var lab_seconds = clean.get("lab_time_limit_seconds")
		if not (lab_seconds is int or lab_seconds is float) or not is_finite(float(lab_seconds)) or float(lab_seconds) <= 0.0:
			clean["_invalid_reason"] = "存档实验室时长损坏"
			return clean

	if not (str(clean.get("game_mode_name", GameConfig.GAME_MODE_BASIC)) in GameConfig.get_game_mode_names()):
		clean["game_mode_name"] = GameConfig.GAME_MODE_BASIC
	clean["time_limit_minutes"] = clampi(int(clean.get("time_limit_minutes", GameConfig.DEFAULT_TIMED_MODE_MINUTES)), GameConfig.TIMED_MODE_MIN_MINUTES, GameConfig.TIMED_MODE_MAX_MINUTES)
	clean["match_seed"] = int(clean.get("match_seed", -1))
	var random_states = clean.get("match_random_states", [])
	if not (random_states is Array):
		clean["match_random_states"] = []
	elif random_states.size() > 32:
		clean["match_random_states"] = random_states.slice(0, 32)

	var owners = clean.get("owners", [])
	var grid_size: int = int(clean["grid_size"])
	if not clean.has("owners"):
		# Only explicitly old schemas may omit the owner grid. Modern saves
		# must carry it; otherwise a corrupt payload would silently restore the
		# default quadrants.
		if is_modern:
			clean["_invalid_reason"] = "modern save missing owner grid"
			return clean
	else:
		var owners_ok: bool = owners is Array and owners.size() == grid_size
		if owners_ok:
			for x in range(grid_size):
				if not (owners[x] is Array) or owners[x].size() != grid_size:
					owners_ok = false
					break
		if not owners_ok:
			clean["_invalid_reason"] = "save owner grid shape"
			return clean
		var map_id_owner: String = _save_map_id(clean)
		var allow_neutral: bool = MapRules.neutral_allowed_for_map(map_id_owner, _save_territory_rule(clean))
		var fc_owner: int = _expected_factions(clean)
		var shape_owner: String = MapRules.shape_id(map_id_owner)
		var neutral_owner_value: int = MapDefinition.neutral_owner_for_faction_count(fc_owner)
		var max_owner: int = neutral_owner_value if allow_neutral else fc_owner - 1
		if (grid_size == 72 or MapRules.is_scenario(map_id_owner)) and (not clean.has("formal_state") or not MapRules.is_scenario(map_id_owner) or grid_size != 72):
			clean["_invalid_reason"] = "throne map identity"
			return clean
		if shape_owner != "" and allow_neutral and not MapRules.is_scenario(map_id_owner):
			clean["_invalid_reason"] = "polygon map cannot use neutral owner"
			return clean
		var faction_counts: Array[int] = []
		for _f in range(fc_owner):
			faction_counts.append(0)
		var neutral_cells: int = 0
		var effective_total: int = 0
		var mask: Array = MapDefinition.effective_mask(shape_owner, grid_size) if shape_owner != "" else []
		for x in range(grid_size):
			for y in range(grid_size):
				var raw_owner = owners[x][y]
				if not raw_owner is int:
					clean["_invalid_reason"] = "save owner value type"
					return clean
				var owner_value: int = int(raw_owner)
				if shape_owner != "":
					var inside: bool = bool(mask[x][y])
					if not inside:
						if owner_value != MapDefinition.CELL_EXCLUDED:
							clean["_invalid_reason"] = "save excluded cell owned %d" % owner_value
							return clean
						continue
					effective_total += 1
				else:
					effective_total += 1
				if owner_value < 0 or owner_value > max_owner:
					clean["_invalid_reason"] = "save owner out of range %d" % owner_value
					return clean
				if owner_value == neutral_owner_value:
					neutral_cells += 1
				else:
					if owner_value >= fc_owner:
						clean["_invalid_reason"] = "save owner faction out of range %d" % owner_value
						return clean
					faction_counts[owner_value] += 1
		var owned_total: int = neutral_cells
		for c in faction_counts:
			owned_total += c
		if owned_total != effective_total:
			clean["_invalid_reason"] = "save territory counts disagree with map area"
			return clean

	var bullets = clean.get("bullets", [])
	if bullets is Array:
		# 容量必须取存档自己的画质，否则高画质存档在低画质菜单里会被截断。
		var capacity_check: Dictionary = validate_bullet_capacity_for_version(clean)
		if not bool(capacity_check.get("ok", false)):
			# 2.2 新档超出自身画质容量说明存档与画质字段已经不一致；
			# 静默截断会少掉炮弹并改变对局结果，必须失败。
			clean["_invalid_reason"] = "存档炮弹数量超过容量：%s" % str(capacity_check.get("error", "unknown"))
			return clean
		var saved_quality: String = str(clean.get("quality_name", GameConfig.get_quality_name()))
		var bullet_capacity: int = GameConfig.get_max_active_bullets_for_quality(saved_quality)
		clean["bullets"] = bullets.slice(0, mini(bullets.size(), bullet_capacity))
	else:
		clean["bullets"] = []

	var event_state = clean.get("event_state", {})
	if event_state is Dictionary:
		var raw_history = event_state.get("event_history", [])
		var fixed_history: Array = []
		if raw_history is Array:
			for entry in raw_history:
				if entry is Dictionary:
					fixed_history.append({
						"log_text": str(entry.get("log_text", "")),
						"game_time": maxf(0.0, float(entry.get("game_time", 0.0))),
					})
					if fixed_history.size() >= 24:
						break
		var event_fc_owner: int = _expected_factions(clean)
		clean["event_state"] = {
			"event_roulette_enabled": bool(event_state.get("event_roulette_enabled", true)),
			"next_event_time_left": maxf(0.0, float(event_state.get("next_event_time_left", 0.0))),
			"current_event_interval": maxf(0.0, float(event_state.get("current_event_interval", 0.0))),
			"last_event_faction": clampi(int(event_state.get("last_event_faction", -1)), -1, event_fc_owner - 1),
			"last_event_effect": str(event_state.get("last_event_effect", "")),
			"reroll_count": clampi(int(event_state.get("reroll_count", 0)), 0, MAX_EVENT_REROLL_COUNT),
			"event_history": fixed_history,
			"is_presenting_event": false,
			"presentation_time_left": 0.0,
			"pending_event": {},
		}
		var pending_state = event_state.get("pending_event", {})
		if bool(event_state.get("is_presenting_event", false)) and pending_state is Dictionary and not (pending_state as Dictionary).is_empty():
			var pending_sequence: Array = []
			for item in (pending_state as Dictionary).get("effect_sequence", []):
				pending_sequence.append(str(item))
			var pending_faction_raw = (pending_state as Dictionary).get("faction_id", -1)
			var pending_faction: int = int(pending_faction_raw) if (pending_faction_raw is int or pending_faction_raw is float) else -1
			var pending_effect: String = str((pending_state as Dictionary).get("final_effect", ""))
			# 非法阵营不钳到别的阵营，直接丢掉待生效事件（严格校验已在读取阶段拒绝）。
			if pending_faction >= 0 and pending_faction < _expected_factions(clean) and pending_effect != "":
				clean["event_state"]["is_presenting_event"] = true
				clean["event_state"]["presentation_time_left"] = maxf(0.0, float(event_state.get("presentation_time_left", 0.0)))
				clean["event_state"]["pending_event"] = {
					"faction_id": pending_faction,
					"final_effect": pending_effect,
					"effect_sequence": pending_sequence,
				}
	else:
		clean["event_state"] = {}

	var factions = clean.get("factions", [])
	var fixed_factions: Array = []
	if factions is Array:
		for state in factions:
			if not (state is Dictionary):
				continue
			var fixed = state.duplicate(true)
			var fixed_fc_owner: int = _expected_factions(clean)
			fixed["faction_id"] = clampi(int(fixed.get("faction_id", 0)), 0, fixed_fc_owner - 1)
			fixed["chamber_pending_count"] = clampi(int(fixed.get("chamber_pending_count", 1)), 1, GameConfig.get_max_pending_count())
			fixed["chamber_locked_remaining"] = clampi(int(fixed.get("chamber_locked_remaining", 0)), 0, GameConfig.get_max_pending_count())
			fixed["chamber_jammed_time_left"] = maxf(0.0, float(fixed.get("chamber_jammed_time_left", 0.0)))
			fixed["chamber_submit_cd_left"] = clampf(
				float(fixed.get("chamber_submit_cd_left", 0.0)),
				0.0,
				GameConfig.CHAMBER_SUBMIT_COOLDOWN_MAX
			)
			fixed["turret_burst_remaining"] = clampi(int(fixed.get("turret_burst_remaining", 0)), 0, GameConfig.get_max_pending_count())
			fixed["turret_burst_total"] = clampi(int(fixed.get("turret_burst_total", 0)), 0, GameConfig.get_max_pending_count())
			fixed["turret_burst_index"] = clampi(int(fixed.get("turret_burst_index", 0)), 0, GameConfig.get_max_pending_count())

			var queued_modifiers = fixed.get("queued_round_modifiers", [])
			if queued_modifiers is Array:
				var clean_modifiers: Array = []
				for mod in queued_modifiers:
					if mod is Dictionary:
						var clean_mod: Dictionary = {}
						for key in mod.keys():
							clean_mod[str(key)] = mod.get(key, null)
						clean_modifiers.append(clean_mod)
				fixed["queued_round_modifiers"] = clean_modifiers
			else:
				fixed["queued_round_modifiers"] = []
			var control_balls = fixed.get("control_balls", [])
			if control_balls is Array:
				var clean_balls: Array = []
				for ball in control_balls:
					if ball is Dictionary and ball.has("position") and ball.has("velocity"):
						clean_balls.append({
							"position": ball.get("position", []),
							"velocity": ball.get("velocity", []),
							"radius": maxf(0.0, float(ball.get("radius", 0.0))),
							"stay_time": maxf(0.0, float(ball.get("stay_time", 0.0))),
							"stay_time_text": str(ball.get("stay_time_text", "")),
							"stuck_state": ball.get("stuck_state", {}),
						})
				fixed["control_balls"] = clean_balls.slice(0, mini(clean_balls.size(), MAX_RESTORE_CONTROL_BALLS))
			else:
				fixed["control_balls"] = []

			fixed_factions.append(fixed)
	clean["factions"] = fixed_factions
	return clean
