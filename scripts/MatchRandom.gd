extends RefCounted
class_name MatchRandom

# Append only: old channel numbers and SHA256 seed derivation must not change.
enum Stream { CHAMBER, TURRET, PROJECTILE, EVENT, PALETTE, EXTRA_TURRET }

# Vector2i keys have signed 32-bit components. Entity IDs may never alias.
const MAX_ENTITY_ID: int = 2147483647


static func is_simulation_stream(channel: int) -> bool:
	return channel in [Stream.CHAMBER, Stream.TURRET, Stream.PROJECTILE, Stream.EVENT, Stream.EXTRA_TURRET]


func get_extra_turret_stream(turret_id: int) -> RandomNumberGenerator:
	if turret_id <= 0 or turret_id > MAX_ENTITY_ID:
		return null
	return get_stream_raw(Stream.EXTRA_TURRET, turret_id)

var root_seed: int
var _streams: Dictionary[Vector2i, RandomNumberGenerator] = {}
# 公平性实验：把阵营身份与随机流身份拆开。空数组 = 原行为（流跟着阵营）。
var _faction_stream_map: Array = []


func _init(requested_seed: int, faction_stream_map: Array = []) -> void:
	root_seed = requested_seed
	if requested_seed < 0:
		var entropy := RandomNumberGenerator.new()
		entropy.randomize()
		root_seed = entropy.seed
	set_faction_stream_map(faction_stream_map)


func set_faction_stream_map(values: Array) -> void:
	_faction_stream_map = values.duplicate()


func get_stream(channel: Stream, faction: int = -1) -> RandomNumberGenerator:
	return get_stream_raw(channel, _stream_faction(channel, faction))


func get_stream_raw(channel: int, stream_faction: int) -> RandomNumberGenerator:
	if channel == Stream.EXTRA_TURRET and (stream_faction <= 0 or stream_faction > MAX_ENTITY_ID):
		return null
	# 存档里的阵营字段已经是“映射后的流身份”，恢复时必须绕过映射，避免二次映射。
	var key := Vector2i(channel, stream_faction)
	if not _streams.has(key):
		# Fixed derivation keeps one stream independent of creation or draw order.
		var bytes := ("%d:%d:%d" % [root_seed, channel, stream_faction]).sha256_buffer()
		var stream := RandomNumberGenerator.new()
		stream.seed = bytes.decode_s64(0)
		_streams[key] = stream
	return _streams[key]


func _stream_faction(channel: int, faction: int) -> int:
	# 事件流（阵营 -1）与配色流不参与阵营映射。
	if faction < 0 or channel >= Stream.EVENT or _faction_stream_map.is_empty():
		return faction
	if faction < _faction_stream_map.size():
		return int(_faction_stream_map[faction])
	return faction


static func parse_faction_stream_map(raw: String, rotation: int = 0, faction_count: int = 4) -> Array:
	# identity | slot | reverse | rotate1..3 | explicit comma list.
	# Classic default count 4 keeps the frozen experiment semantics; multiplayer
	# callers pass the map faction_count (2..8).
	var count: int = clampi(faction_count, 2, 8)
	var value: String = raw.strip_edges().to_lower()
	if value == "" or value == "identity":
		return []
	if value == "slot":
		var slot_map: Array = []
		for faction in range(count):
			slot_map.append(posmod(faction + rotation, count))
		return slot_map
	if value == "reverse":
		var reverse_map: Array = []
		for faction in range(count):
			reverse_map.append(count - 1 - faction)
		return reverse_map
	if value == "rotate1" or value == "rotate2" or value == "rotate3":
		if count != 4:
			return []
		var offset: int = 1 if value == "rotate1" else (2 if value == "rotate2" else 3)
		var rotated: Array = []
		for faction in range(4):
			rotated.append(posmod(faction + offset, 4))
		return rotated
	var parts: PackedStringArray = value.split(",")
	if parts.size() != count:
		return []
	var seen: Dictionary = {}
	var mapped: Array = []
	for part in parts:
		var token: String = part.strip_edges()
		if not token.is_valid_int():
			return []
		var mapped_faction: int = int(token)
		if mapped_faction < 0 or mapped_faction >= count or seen.has(mapped_faction):
			return []
		seen[mapped_faction] = true
		mapped.append(mapped_faction)
	return mapped


func simulation_states() -> Array:
	var entries: Array = []
	var keys := _streams.keys()
	keys.sort()
	for key in keys:
		if is_simulation_stream(key.x):
			entries.append([key, _streams[key].state])
	return entries


func serialize_states() -> Array:
	# JSON 没有 64 位整数；状态用十进制字符串保存，避免低位被浮点截断。
	var entries: Array = []
	var keys := _streams.keys()
	keys.sort()
	for key in keys:
		if is_simulation_stream(key.x):
			entries.append([key.x, key.y, str(_streams[key].state)])
	return entries


func restore_states(entries) -> bool:
	if not (entries is Array):
		return false
	# 先完整校验，再替换：坏存档不能把当前对局的随机流清空。
	var parsed: Array = []
	for entry in entries:
		if not (entry is Array) or entry.size() < 3:
			return false
		if not (entry[0] is int or entry[0] is float) or not (entry[1] is int or entry[1] is float):
			return false
		if not is_finite(float(entry[0])) or float(entry[0]) < 0.0 or float(entry[0]) > float(Stream.EXTRA_TURRET):
			return false
		if not is_finite(float(entry[1])) or float(entry[1]) < -2147483648.0 or float(entry[1]) > float(MAX_ENTITY_ID):
			return false
		var channel: int = int(entry[0])
		var faction: int = int(entry[1])
		if float(channel) != float(entry[0]) or float(faction) != float(entry[1]) or not is_simulation_stream(channel):
			return false
		if channel == Stream.EXTRA_TURRET:
			# Entity IDs must not truncate to a Vector2i alias.
			if faction <= 0:
				return false
			if not entry[2] is String or not (entry[2] as String).is_valid_int():
				return false
			if str(int(entry[2])) != entry[2]:
				return false
		parsed.append([channel, faction, int(str(entry[2]))])
	# 不能清空字典：控制仓/炮台/事件控制器持有的是 RNG 对象引用。
	# 先把所有已存在的模拟流恢复到“刚派生”的状态，再套用存档状态。
	var saved: Dictionary = {}
	for item in parsed:
		var key := Vector2i(item[0], item[1])
		if saved.has(key):
			return false
		saved[key] = item[2]
	for key in _streams.keys():
		if not is_simulation_stream(key.x):
			continue
		var bytes := ("%d:%d:%d" % [root_seed, key.x, key.y]).sha256_buffer()
		var fresh := RandomNumberGenerator.new()
		fresh.seed = bytes.decode_s64(0)
		_streams[key].state = fresh.state
	for key in saved.keys():
		var stream := get_stream_raw(key.x, key.y)
		stream.state = saved[key]
	return true
