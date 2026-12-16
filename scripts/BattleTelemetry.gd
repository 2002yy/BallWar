extends RefCounted
class_name BattleTelemetry

# G5-A1: bounded, read-only battle observation.
#
# This is not a presentation log. The 30-second territory/shot window is an
# input to faction AI, so it is simulation state: if a save loses it, a restored
# match cannot make the same decision as the continuous match. Only this compact
# window is authoritative; the full-match battle report is a separate consumer
# (G5-D) and is not built here.
#
# Ownership: Main advances the authority tick and calls record_sample() at exact
# boundaries. Nothing in this object reads the tree, RNG, or engine time.

# Version 2 (F3) distinguishes logical fire points (`production_shots` / sample
# `shots`) from physical shells (`production_entities` / sample `entities`).
# Version 1 saves are still accepted: before aggregation one shell = one point,
# so their entity counters default to the same values on import.
const VERSION: int = 2
const LEGACY_VERSION: int = 1
const FACTION_COUNT: int = 4
const MAX_FACTION_COUNT: int = 8
# One sample per simulated second. 31 points cover a full 30-second difference
# (tick T - 1800 .. tick T); the extra point is the boundary itself.
const SAMPLE_INTERVAL_TICKS: int = 60
const HISTORY_CAPACITY: int = 31
const HISTORY_WINDOW_TICKS: int = SAMPLE_INTERVAL_TICKS * (HISTORY_CAPACITY - 1)
# Far above any reachable match (a 15-minute 8-turret match fires ~10^4 bullets).
# The cap only exists so a corrupted save cannot smuggle an unbounded integer
# into the decision layer.
const MAX_SHOT_COUNT: int = 1 << 44
const MAX_TERRITORY_CELLS: int = 1 << 22

enum Buildable { UNKNOWN = 0, AVAILABLE = 1, UNAVAILABLE = 2 }

# Last simulated tick completed when the newest sample was taken.
var faction_count: int = FACTION_COUNT
var last_sampled_tick: int = -1
# Current authority tick, mirrored from Main so export does not need a parameter.
var tick: int = 0

var _samples: Array = []
# F3: _production_shots counts LOGICAL fire points emitted (sum of shell weights);
# _production_entities counts physical shells. Capability decisions use logical
# fire; entity count is an observation/report metric only.
var _production_shots: Array = [0, 0, 0, 0]
var _production_entities: Array = [0, 0, 0, 0]
# Probe cache only: UNKNOWN / AVAILABLE / UNAVAILABLE per faction. It is not
# persisted. A restored map may answer differently, and one deterministic query
# is cheaper than trusting a stale cache.
var _buildable: Array = [0, 0, 0, 0]
# First tick at which observation was known to be continuous. A legacy restore
# starts at the restore tick instead of pretending earlier history existed.
var _history_floor_tick: int = 0


static func _is_int(value) -> bool:
	return value is int


static func validate_state(data, expected_count: int = FACTION_COUNT) -> Dictionary:
	if expected_count < 2 or expected_count > MAX_FACTION_COUNT:
		return {"ok": false, "error": "battle telemetry faction count"}
	if not data is Dictionary:
		return {"ok": false, "error": "battle telemetry is not a dictionary"}
	var version = data.get("version", null)
	if not _is_int(version) or (int(version) != VERSION and int(version) != LEGACY_VERSION):
		return {"ok": false, "error": "battle telemetry version"}
	var state_tick = data.get("tick", null)
	if not _is_int(state_tick) or int(state_tick) < 0:
		return {"ok": false, "error": "battle telemetry tick"}
	var last_tick = data.get("last_sampled_tick", null)
	if not _is_int(last_tick) or int(last_tick) < -1 or int(last_tick) > int(state_tick):
		return {"ok": false, "error": "battle telemetry last sample tick"}
	if int(last_tick) >= 0 and int(last_tick) % SAMPLE_INTERVAL_TICKS != 0:
		return {"ok": false, "error": "battle telemetry sample phase"}
	var floor_tick = data.get("history_floor_tick", null)
	if not _is_int(floor_tick) or int(floor_tick) < 0 or int(floor_tick) > int(state_tick):
		return {"ok": false, "error": "battle telemetry history floor"}
	var shots = data.get("production_shots", null)
	if not shots is Array or (shots as Array).size() != expected_count:
		return {"ok": false, "error": "battle telemetry shot counters"}
	for value in shots:
		if not _is_int(value) or int(value) < 0 or int(value) > MAX_SHOT_COUNT:
			return {"ok": false, "error": "battle telemetry shot counter"}
	var entities: Array = shots
	if int(version) >= VERSION:
		var raw_entities = data.get("production_entities", null)
		if not raw_entities is Array or (raw_entities as Array).size() != expected_count:
			return {"ok": false, "error": "battle telemetry entity counters"}
		for index in range(expected_count):
			var value = raw_entities[index]
			if not _is_int(value) or int(value) < 0 or int(value) > int(shots[index]):
				return {"ok": false, "error": "battle telemetry entity counter"}
		entities = raw_entities
	var samples = data.get("samples", null)
	if not samples is Array:
		return {"ok": false, "error": "battle telemetry samples"}
	if (samples as Array).size() > HISTORY_CAPACITY:
		return {"ok": false, "error": "battle telemetry too many samples"}
	var previous_tick: int = -1
	var previous_shots: Array = []
	var previous_entities: Array = []
	for _i in range(expected_count):
		previous_shots.append(0)
		previous_entities.append(0)
	for entry in samples:
		if not entry is Dictionary:
			return {"ok": false, "error": "battle telemetry sample shape"}
		var entry_tick = entry.get("tick", null)
		if not _is_int(entry_tick) or int(entry_tick) < 0 or int(entry_tick) > int(state_tick):
			return {"ok": false, "error": "battle telemetry sample tick"}
		if int(entry_tick) % SAMPLE_INTERVAL_TICKS != 0:
			return {"ok": false, "error": "battle telemetry sample phase"}
		if int(entry_tick) <= previous_tick:
			return {"ok": false, "error": "battle telemetry sample order"}
		if previous_tick >= 0 and int(entry_tick) - previous_tick != SAMPLE_INTERVAL_TICKS:
			# Strictly increasing is not enough: a saved window with a hole cannot
			# answer "what changed in the last N seconds" the way a continuous one
			# does, so it must be rejected instead of reported as full coverage.
			return {"ok": false, "error": "battle telemetry sample gap"}
		var territory = entry.get("territory", null)
		if not territory is Array or (territory as Array).size() != expected_count:
			return {"ok": false, "error": "battle telemetry sample territory"}
		for value in territory:
			if not _is_int(value) or int(value) < 0 or int(value) > MAX_TERRITORY_CELLS:
				return {"ok": false, "error": "battle telemetry territory value"}
		var entry_shots = entry.get("shots", null)
		if not entry_shots is Array or (entry_shots as Array).size() != expected_count:
			return {"ok": false, "error": "battle telemetry sample shots"}
		for faction in range(expected_count):
			var value = entry_shots[faction]
			if not _is_int(value) or int(value) < int(previous_shots[faction]):
				return {"ok": false, "error": "battle telemetry shot counter regression"}
			if int(value) > int(shots[faction]):
				return {"ok": false, "error": "battle telemetry sample exceeds counter"}
		if int(version) >= VERSION:
			var entry_entities = entry.get("entities", null)
			if not entry_entities is Array or (entry_entities as Array).size() != expected_count:
				return {"ok": false, "error": "battle telemetry sample entities"}
			for faction in range(expected_count):
				var value = entry_entities[faction]
				if not _is_int(value) or int(value) < int(previous_entities[faction]):
					return {"ok": false, "error": "battle telemetry entity counter regression"}
				if int(value) > int(entities[faction]):
					return {"ok": false, "error": "battle telemetry sample entities exceed counter"}
				if int(value) > int(entry_shots[faction]):
					return {"ok": false, "error": "battle telemetry sample entities exceed shots"}
		previous_tick = int(entry_tick)
		for faction in range(expected_count):
			previous_shots[faction] = int(entry_shots[faction])
			if int(version) >= VERSION:
				previous_entities[faction] = int((entry.get("entities", []) as Array)[faction])
	if (samples as Array).size() > 0:
		if int(floor_tick) > int(samples[0].get("tick", 0)):
			return {"ok": false, "error": "battle telemetry floor after first sample"}
		if int(samples[0].get("tick", 0)) - int(floor_tick) >= SAMPLE_INTERVAL_TICKS:
			return {"ok": false, "error": "battle telemetry floor too far behind first sample"}
		if int(last_tick) != previous_tick:
			return {"ok": false, "error": "battle telemetry last sample mismatch"}
		# The newest sample must be the boundary at or just before the authority
		# tick. A block that lags further behind has lost samples it claims to own.
		if int(state_tick) - int(last_tick) >= SAMPLE_INTERVAL_TICKS:
			return {"ok": false, "error": "battle telemetry stale last sample"}
	elif int(last_tick) != -1:
		return {"ok": false, "error": "battle telemetry missing samples"}
	return {"ok": true, "error": ""}


func _zero_array(count: int, value = 0) -> Array:
	var out: Array = []
	for _i in range(count):
		out.append(value)
	return out


func begin_match(count: int = FACTION_COUNT) -> void:
	faction_count = clampi(count, 2, MAX_FACTION_COUNT)
	tick = 0
	last_sampled_tick = -1
	_samples.clear()
	_production_shots = _zero_array(faction_count, 0)
	_production_entities = _zero_array(faction_count, 0)
	_buildable = _zero_array(faction_count, int(Buildable.UNKNOWN))
	_history_floor_tick = 0


# A restore that has no telemetry block cannot reconstruct history. Start a fresh
# window at the restored tick and report only post-restore coverage from now on.
func begin_at(restored_tick: int, count: int = FACTION_COUNT) -> void:
	begin_match(count)
	tick = maxi(0, restored_tick)
	_history_floor_tick = tick


func note_tick(current_tick: int) -> void:
	tick = maxi(0, current_tick)


# One physical shell was emitted carrying `logical_amount` logical fire points
# (1..4 with F3 aggregation; default 1 keeps historical callers/tests valid).
func note_production_shot(faction_id: int, logical_amount: int = 1) -> void:
	if faction_id < 0 or faction_id >= faction_count:
		return
	var amount: int = maxi(1, logical_amount)
	if _production_shots[faction_id] <= MAX_SHOT_COUNT - amount:
		_production_shots[faction_id] += amount
	if _production_entities[faction_id] < MAX_SHOT_COUNT:
		_production_entities[faction_id] += 1


# Logical fire points emitted (capability/throughput metric).
func production_shots(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count:
		return 0
	return int(_production_shots[faction_id])


# Physical shells emitted (entity/performance metric).
func production_entities(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count:
		return 0
	return int(_production_entities[faction_id])


func set_buildable(faction_id: int, state: int) -> void:
	if faction_id < 0 or faction_id >= faction_count:
		return
	if state < int(Buildable.UNKNOWN) or state > int(Buildable.UNAVAILABLE):
		return
	_buildable[faction_id] = state


func buildable(faction_id: int) -> int:
	if faction_id < 0 or faction_id >= faction_count:
		return int(Buildable.UNKNOWN)
	return int(_buildable[faction_id])


func reset_buildable() -> void:
	_buildable = _zero_array(faction_count, int(Buildable.UNKNOWN))


# Returns true only when the sample was accepted. Duplicate or off-phase ticks
# are rejected instead of silently overwriting history.
func record_sample(sample_tick: int, territory: Array) -> bool:
	if sample_tick < 0 or sample_tick % SAMPLE_INTERVAL_TICKS != 0:
		return false
	# History cannot describe a tick the match has not reached yet; accepting it
	# would write a payload that the codec must reject on load.
	if sample_tick > tick:
		return false
	if sample_tick <= last_sampled_tick:
		return false
	if not territory is Array or (territory as Array).size() != faction_count:
		return false
	var cells: Array = []
	for value in territory:
		if not value is int or int(value) < 0:
			return false
		cells.append(int(value))
	_samples.append({
		"tick": sample_tick,
		"territory": cells,
		"shots": _production_shots.duplicate(),
		"entities": _production_entities.duplicate(),
	})
	while _samples.size() > HISTORY_CAPACITY:
		_samples.pop_front()
	if _samples.size() > 0:
		# The authoritative window starts where the oldest retained sample
		# starts; an evicted floor would claim history the window no longer has.
		_history_floor_tick = maxi(_history_floor_tick, int(_samples[0].get("tick", 0)))
	last_sampled_tick = sample_tick
	# The mirrored authority tick never moves backwards through an observation.
	tick = maxi(tick, sample_tick)
	return true


func sample_count() -> int:
	return _samples.size()


# Window coverage actually available for decisions. `full` is true only when the
# window is the complete 30 seconds.
func window_description() -> Dictionary:
	if _samples.is_empty():
		return {
			"points": 0,
			"from_tick": -1,
			"to_tick": last_sampled_tick,
			"window_ticks": 0,
			"full": false,
			"floor_tick": _history_floor_tick,
		}
	var first_tick: int = int(_samples[0].get("tick", 0))
	var last_tick: int = int(_samples[_samples.size() - 1].get("tick", 0))
	var window: int = last_tick - first_tick
	return {
		"points": _samples.size(),
		"from_tick": first_tick,
		"to_tick": last_tick,
		"window_ticks": window,
		# Full means the complete contiguous 30-second window, not merely a
		# first-to-last span that happens to be 1800 ticks wide.
		"full": window == HISTORY_WINDOW_TICKS and _samples.size() == HISTORY_CAPACITY,
		"floor_tick": _history_floor_tick,
	}


func _window_base() -> Dictionary:
	# Newest sample is the window end. Pick the oldest sample inside the window;
	# with a full window that is exactly end - 1800.
	if _samples.is_empty():
		return {"ok": false, "reason": "no_history"}
	var end_entry: Dictionary = _samples[_samples.size() - 1]
	var end_tick: int = int(end_entry.get("tick", 0))
	var desired: int = end_tick - HISTORY_WINDOW_TICKS
	var base: Dictionary = _samples[0]
	for entry in _samples:
		if int(entry.get("tick", 0)) >= desired:
			base = entry
			break
	var base_tick: int = int(base.get("tick", 0))
	return {
		"ok": true,
		"base": base,
		"end": end_entry,
		"from_tick": base_tick,
		"to_tick": end_tick,
		"window_ticks": end_tick - base_tick,
		"full": base_tick <= desired,
	}


func territory_delta(faction_id: int) -> Dictionary:
	if faction_id < 0 or faction_id >= faction_count:
		return {"ok": false, "reason": "faction", "value": 0, "window_ticks": 0, "full": false}
	var window: Dictionary = _window_base()
	if not bool(window.get("ok", false)):
		return {"ok": false, "reason": "no_history", "value": 0, "window_ticks": 0, "full": false}
	var base: Dictionary = window.get("base", {})
	var end: Dictionary = window.get("end", {})
	var base_cells: int = int((base.get("territory", []) as Array)[faction_id])
	var end_cells: int = int((end.get("territory", []) as Array)[faction_id])
	return {
		"ok": true,
		"value": end_cells - base_cells,
		"window_ticks": int(window.get("window_ticks", 0)),
		"full": bool(window.get("full", false)),
	}


func shots_delta(faction_id: int) -> Dictionary:
	if faction_id < 0 or faction_id >= faction_count:
		return {"ok": false, "reason": "faction", "value": 0, "window_ticks": 0, "full": false}
	var window: Dictionary = _window_base()
	if not bool(window.get("ok", false)):
		return {"ok": false, "reason": "no_history", "value": 0, "window_ticks": 0, "full": false}
	var base: Dictionary = window.get("base", {})
	var end: Dictionary = window.get("end", {})
	var base_shots: int = int((base.get("shots", []) as Array)[faction_id])
	var end_shots: int = int((end.get("shots", []) as Array)[faction_id])
	return {
		"ok": true,
		"value": end_shots - base_shots,
		"window_ticks": int(window.get("window_ticks", 0)),
		"full": bool(window.get("full", false)),
	}


func entities_delta(faction_id: int) -> Dictionary:
	if faction_id < 0 or faction_id >= faction_count:
		return {"ok": false, "reason": "faction", "value": 0, "window_ticks": 0, "full": false}
	var window: Dictionary = _window_base()
	if not bool(window.get("ok", false)):
		return {"ok": false, "reason": "no_history", "value": 0, "window_ticks": 0, "full": false}
	var base: Dictionary = window.get("base", {})
	var end: Dictionary = window.get("end", {})
	var base_entities = base.get("entities", base.get("shots", []))
	var end_entities = end.get("entities", end.get("shots", []))
	var base_count: int = int((base_entities as Array)[faction_id])
	var end_count: int = int((end_entities as Array)[faction_id])
	return {
		"ok": true,
		"value": end_count - base_count,
		"window_ticks": int(window.get("window_ticks", 0)),
		"full": bool(window.get("full", false)),
	}


func export_state() -> Dictionary:
	return {
		"version": VERSION,
		"tick": tick,
		"last_sampled_tick": last_sampled_tick,
		"history_floor_tick": _history_floor_tick,
		"production_shots": _production_shots.duplicate(),
		"production_entities": _production_entities.duplicate(),
		"samples": _samples.duplicate(true),
	}


# Strict, pure state assignment. No simulation is replayed and no sample is
# fabricated. The probe cache is intentionally not imported.
func import_state(data, expected_count: int = -1) -> bool:
	var target_count: int = faction_count if expected_count <= 0 else clampi(expected_count, 2, MAX_FACTION_COUNT)
	var check: Dictionary = validate_state(data, target_count)
	if not bool(check.get("ok", false)):
		return false
	faction_count = target_count
	tick = int(data.get("tick", 0))
	last_sampled_tick = int(data.get("last_sampled_tick", -1))
	_history_floor_tick = int(data.get("history_floor_tick", 0))
	var version: int = int(data.get("version", LEGACY_VERSION))
	_production_shots = []
	for value in data.get("production_shots", []):
		_production_shots.append(int(value))
	_production_entities = []
	if version >= VERSION:
		for value in data.get("production_entities", []):
			_production_entities.append(int(value))
	else:
		# Pre-F3 saves: one shell carried one logical point.
		for value in _production_shots:
			_production_entities.append(int(value))
	_samples = []
	for entry in data.get("samples", []):
		var territory: Array = []
		for value in entry.get("territory", []):
			territory.append(int(value))
		var shots: Array = []
		for value in entry.get("shots", []):
			shots.append(int(value))
		var entities: Array = []
		var raw_entities = entry.get("entities", entry.get("shots", []) if version < VERSION else [])
		for value in raw_entities:
			entities.append(int(value))
		_samples.append({
			"tick": int(entry.get("tick", 0)),
			"territory": territory,
			"shots": shots,
			"entities": entities,
		})
	reset_buildable()
	return true
