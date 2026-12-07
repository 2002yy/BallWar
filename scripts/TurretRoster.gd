extends RefCounted
class_name TurretRoster

# Entity identity only. The turret remains the authority for faction and destroyed
# state; do not maintain another mutable faction/member index.
# Classic Main binds IDs 1..4 from faction identities; extra entities and their
# persistent schema are not enabled yet.
const NEUTRAL_FACTION: int = -1
const MAX_ENTITY_ID: int = MatchRandom.MAX_ENTITY_ID

var _by_id: Dictionary = {}
var _next_id: int = 1


func _valid_entity(turret) -> bool:
	if typeof(turret) != TYPE_OBJECT or not is_instance_valid(turret) or not turret is Node:
		return false
	var faction = turret.get("faction_id")
	return faction is int and faction >= NEUTRAL_FACTION and faction <= 3 and turret.get("is_destroyed") is bool


func id_of(turret: Node) -> int:
	if not is_instance_valid(turret):
		return 0
	for turret_id in _by_id:
		if is_instance_valid(_by_id[turret_id]) and _by_id[turret_id] == turret:
			return int(turret_id)
	return 0


func register(turret: Node) -> int:
	if not _valid_entity(turret):
		return 0
	var existing: int = id_of(turret)
	if existing > 0:
		return existing
	if _next_id > MAX_ENTITY_ID:
		return 0
	var turret_id: int = _next_id
	_next_id += 1
	_by_id[turret_id] = turret
	return turret_id


func next_id() -> int:
	return _next_id


func entity(turret_id: int) -> Node:
	var turret = _by_id.get(turret_id)
	return turret if is_instance_valid(turret) else null


func live_ids(faction_id: int) -> Array[int]:
	var ids: Array[int] = []
	for turret_id in _by_id:
		var turret: Node = entity(turret_id)
		if _valid_entity(turret) and turret.get("faction_id") == faction_id and not turret.get("is_destroyed"):
			ids.append(int(turret_id))
	ids.sort()
	return ids


func live_factions() -> Array[int]:
	var factions: Array[int] = []
	for turret_id in _by_id:
		var turret: Node = entity(turret_id)
		if _valid_entity(turret) and not turret.get("is_destroyed"):
			var faction: int = int(turret.get("faction_id"))
			if faction >= 0 and not factions.has(faction):
				factions.append(faction)
	factions.sort()
	return factions


func next_live_turret(faction_id: int, after_id: int = 0) -> Node:
	var ids: Array[int] = live_ids(faction_id)
	if ids.is_empty():
		return null
	for turret_id in ids:
		if turret_id > after_id:
			return entity(turret_id)
	return entity(ids[0])


func can_claim_neutral(turret_id: int, faction_id: int) -> bool:
	var turret: Node = entity(turret_id)
	return faction_id >= 0 and faction_id <= 3 and _valid_entity(turret) and not turret.get("is_destroyed") and turret.get("faction_id") == NEUTRAL_FACTION and not live_ids(faction_id).is_empty()


# Ownership change transaction. Membership is derived from turret.faction_id, so
# this is the only mutation needed: no faction index to keep in sync.
func claim_neutral(turret_id: int, faction_id: int) -> bool:
	if not can_claim_neutral(turret_id, faction_id):
		return false
	var turret: Node = entity(turret_id)
	turret.faction_id = faction_id
	return true


func restore_bindings(bindings: Array, restored_next_id: int) -> bool:
	# Runtime binding API, NOT a serialized save format. Caller reconstructs nodes
	# first and supplies validated entity IDs; all rows checked before replacement.
	# A destroyed/freed entity is never assigned a new entity's historical ID.
	if restored_next_id <= 0 or restored_next_id > MAX_ENTITY_ID + 1:
		return false
	var candidate: Dictionary = {}
	var seen: Array = []
	for row in bindings:
		if not row is Dictionary:
			return false
		var turret_id = row.get("id")
		var turret = row.get("turret")
		if not turret_id is int or turret_id <= 0 or turret_id > MAX_ENTITY_ID or turret_id >= restored_next_id:
			return false
		if candidate.has(turret_id) or not _valid_entity(turret) or seen.has(turret):
			return false
		candidate[turret_id] = turret
		seen.append(turret)
	_by_id = candidate
	_next_id = restored_next_id
	return true
