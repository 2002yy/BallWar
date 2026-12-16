extends RefCounted
class_name LocalGravitySystem

# D2 active local gravity: per-faction at most one active field plus cooldown
# state, dynamic in faction_count (2..8) like DiplomacyState for M1 prep.
# The system owns only field geometry/lifetime/cooldown; Main owns permissions,
# reserve cost and war-review records, Bullet owns the direction application.

const VERSION: int = 1
const MIN_FACTIONS: int = 2
const MAX_FACTIONS: int = 8
const DEFAULT_FACTION_COUNT: int = 4
const MAX_TICK: int = 1_000_000_000

var faction_count: int = DEFAULT_FACTION_COUNT
# Array length faction_count: LocalGravityField or null.
var fields: Array = []
var cooldown_until: Array[int] = []


func _init(count: int = DEFAULT_FACTION_COUNT) -> void:
	faction_count = clampi(count, MIN_FACTIONS, MAX_FACTIONS)
	reset()


func reset() -> void:
	fields.clear()
	cooldown_until.clear()
	for i in range(faction_count):
		fields.append(null)
		cooldown_until.append(0)


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < faction_count


func field_for_faction(faction: int) -> LocalGravityField:
	if not _valid_faction(faction):
		return null
	var value = fields[faction]
	return value if value is LocalGravityField else null


func has_active_field(faction: int) -> bool:
	return field_for_faction(faction) != null


func cooldown_remaining(faction: int, tick: int) -> int:
	if not _valid_faction(faction):
		return 0
	return maxi(0, int(cooldown_until[faction]) - tick)


# Build (without committing) a field with the experimental GameConfig geometry.
# Returns null when the center/geometry is invalid for this map.
func create_field(faction: int, center_local: Vector2, map_size: float, cell_size: float):
	if not _valid_faction(faction):
		return null
	var radius: float = float(cell_size) * GameConfig.LOCAL_GRAVITY_RADIUS_CELLS
	var core: float = float(cell_size) * GameConfig.LOCAL_GRAVITY_CORE_CELLS
	var field := LocalGravityField.new()
	if not field.setup_local(
		faction, center_local, radius, core,
		GameConfig.LOCAL_GRAVITY_TURN_RATE,
		GameConfig.LOCAL_GRAVITY_FALLOFF_RATIO,
		GameConfig.LOCAL_GRAVITY_MODEL,
		0, GameConfig.LOCAL_GRAVITY_DURATION_TICKS
	):
		return null
	if not field.validate_geometry(map_size, cell_size):
		return null
	return field


# Assign lifetimes/cooldown and publish the field. One active field per faction.
# Invariant: cooldown_until is strictly the field's end tick + cooldown ticks;
# the cooldown starts after the active field ends, never at cast tick.
func commit_field(field: LocalGravityField, tick: int) -> bool:
	if field == null or not _valid_faction(field.faction_id):
		return false
	if field.faction_id >= GameConfig.FACTION_ID_MAX + 1:
		return false
	if fields[field.faction_id] != null:
		return false
	if tick < 0 or tick > MAX_TICK:
		return false
	var end_tick: int = tick + GameConfig.LOCAL_GRAVITY_DURATION_TICKS
	var cooldown_end: int = end_tick + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS
	if end_tick > MAX_TICK or cooldown_end > MAX_TICK:
		return false
	field.start_tick = tick
	field.end_tick = end_tick
	fields[field.faction_id] = field
	cooldown_until[field.faction_id] = cooldown_end
	return true


# Expire fields strictly after end_tick (field is active inclusive start..end).
# Returns the faction ids whose field just ended.
func tick(match_tick: int) -> Array:
	var expired: Array = []
	for faction in range(faction_count):
		var field = fields[faction]
		if field != null and field is LocalGravityField and match_tick > int(field.end_tick):
			fields[faction] = null
			expired.append(faction)
	return expired


func cancel_for_faction(faction: int) -> bool:
	if not _valid_faction(faction):
		return false
	if fields[faction] != null:
		fields[faction] = null
		return true
	return false


# Cancel every active field (match end). Returns faction ids that were active.
func cancel_all() -> Array:
	var cancelled: Array = []
	for faction in range(faction_count):
		if fields[faction] != null:
			fields[faction] = null
			cancelled.append(faction)
	return cancelled


func export_state() -> Dictionary:
	var fields_out: Dictionary = {}
	for faction in range(faction_count):
		var field = fields[faction]
		if field != null and field is LocalGravityField:
			fields_out[str(faction)] = field.export_state()
	var cooldown_out: Array[int] = []
	for faction in range(faction_count):
		cooldown_out.append(int(cooldown_until[faction]))
	return {
		"version": VERSION,
		"faction_count": faction_count,
		"cooldown_until": cooldown_out,
		"fields": fields_out,
	}


static func _is_int(value) -> bool:
	return typeof(value) == TYPE_INT


static func validate_state(
	data,
	expected_count: int = -1,
	map_size: float = 0.0,
	cell_size: float = 0.0,
	match_tick: int = -1
) -> Dictionary:
	if not data is Dictionary:
		return {"ok": false, "error": "local gravity is not a dictionary"}
	var block: Dictionary = data
	if not _is_int(block.get("version")) or int(block.get("version")) != VERSION:
		return {"ok": false, "error": "local gravity version"}
	var count_raw = block.get("faction_count")
	if not _is_int(count_raw):
		return {"ok": false, "error": "local gravity faction_count type"}
	var count: int = int(count_raw)
	if count < MIN_FACTIONS or count > MAX_FACTIONS:
		return {"ok": false, "error": "local gravity faction_count range"}
	if expected_count > 0 and count != expected_count:
		return {"ok": false, "error": "local gravity faction_count mismatch"}
	var cooldown = block.get("cooldown_until", null)
	if not cooldown is Array or (cooldown as Array).size() != count:
		return {"ok": false, "error": "local gravity cooldown shape"}
	for value in cooldown:
		if not _is_int(value) or int(value) < 0 or int(value) > MAX_TICK:
			return {"ok": false, "error": "local gravity cooldown value"}
		if match_tick >= 0 and int(value) > match_tick + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS:
			return {"ok": false, "error": "local gravity cooldown out of range"}
	var raw_fields = block.get("fields", null)
	if not raw_fields is Dictionary:
		return {"ok": false, "error": "local gravity fields shape"}
	if (raw_fields as Dictionary).size() > count:
		return {"ok": false, "error": "local gravity too many fields"}
	for key in (raw_fields as Dictionary).keys():
		if not key is String:
			return {"ok": false, "error": "local gravity field key type"}
		var key_text: String = str(key)
		if key_text.is_empty() or not key_text.is_valid_int():
			return {"ok": false, "error": "local gravity field key"}
		var key_faction: int = int(key_text)
		if key_faction < 0 or key_faction >= count or str(key_faction) != key_text:
			return {"ok": false, "error": "local gravity field key range"}
		var field_data = (raw_fields as Dictionary)[key]
		if not field_data is Dictionary:
			return {"ok": false, "error": "local gravity field shape"}
		if int(field_data.get("faction_id", -2)) != key_faction:
			return {"ok": false, "error": "local gravity field key mismatch"}
		var field_check: Dictionary = LocalGravityField.validate_state(field_data, map_size, cell_size, match_tick)
		if not bool(field_check.get("ok", false)):
			return {"ok": false, "error": str(field_check.get("error", "local gravity field invalid"))}
		# Strict pairing: an active field's cooldown end is derived from its end_tick.
		if int(cooldown[key_faction]) != int(field_data.get("end_tick")) + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS:
			return {"ok": false, "error": "local gravity active field cooldown mismatch"}
	return {"ok": true, "error": ""}


# Cross-validation against the live match after restore.
func validate_against_match(tick: int, alive_flags: Array) -> Dictionary:
	if tick < 0 or tick > MAX_TICK:
		return {"ok": false, "error": "local gravity match tick"}
	if alive_flags.size() != faction_count:
		return {"ok": false, "error": "local gravity alive shape"}
	for faction in range(faction_count):
		if not (alive_flags[faction] is bool):
			return {"ok": false, "error": "local gravity alive type"}
		var field = fields[faction]
		if field != null and field is LocalGravityField:
			if not bool(alive_flags[faction]):
				return {"ok": false, "error": "local gravity dead faction field"}
			if int(field.start_tick) > tick:
				return {"ok": false, "error": "local gravity field starts in future"}
			if int(field.end_tick) < tick:
				return {"ok": false, "error": "local gravity field expired at save"}
			if int(cooldown_until[faction]) != int(field.end_tick) + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS:
				return {"ok": false, "error": "local gravity active field cooldown mismatch"}
		var cooldown: int = int(cooldown_until[faction])
		if cooldown < 0 or cooldown > MAX_TICK:
			return {"ok": false, "error": "local gravity cooldown value"}
		if cooldown > tick + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS:
			return {"ok": false, "error": "local gravity cooldown out of range"}
	return {"ok": true, "error": ""}


# Strict structural/geometry/tick validation followed by state assignment.
func import_state(data, expected_count: int = -1, map_size: float = 0.0, cell_size: float = 0.0, match_tick: int = -1) -> bool:
	if not bool(validate_state(data, expected_count, map_size, cell_size, match_tick).get("ok", false)):
		return false
	faction_count = int(data.get("faction_count"))
	fields.clear()
	cooldown_until.clear()
	for i in range(faction_count):
		fields.append(null)
		cooldown_until.append(int(data["cooldown_until"][i]))
	var raw_fields: Dictionary = data.get("fields")
	for key in raw_fields.keys():
		var field_data: Dictionary = raw_fields[key]
		var field = LocalGravityField.create_from_state(field_data, map_size, cell_size, match_tick)
		if field == null:
			fields.clear()
			cooldown_until.clear()
			return false
		fields[int(field.faction_id)] = field
	return true
