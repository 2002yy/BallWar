extends RefCounted

# Optional solo bundles. Equipped loadout belongs to the deployment, spent
# triggers belong to the match. Never consult the career file on restore.
const Build = preload("res://scripts/CourtBuild.gd")
const SECOND := MatchClock.TICKS_PER_SECOND
var route: int
var state: Dictionary


func _init(selected: int, saved: Dictionary) -> void:
	route = selected
	state = saved.duplicate()
	if state.is_empty():
		state = {"hit": false, "gate": -1, "tax": 0, "aid": false, "minute": 0}


static func valid(data, route_id: int, tick: int) -> bool:
	if not data is Dictionary or data.size() != 5 or not data.get("hit") is bool or not data.get("aid") is bool:
		return false
	if not data.get("gate") is int or data.gate < -1 or data.gate > tick or not data.get("tax") is int \
			or data.tax < 0 or data.tax > 2 or not data.get("minute") is int:
		return false
	if data.minute < 0 or data.minute > mini(2 if route_id == Build.FORTRESS else 1, tick / (60 * SECOND)):
		return false
	if data.tax > 0 and (route_id != Build.ASSAULT or data.gate < 0):
		return false
	return (not data.aid or route_id == Build.FORTRESS) and (data.gate == -1 or route_id != Build.FORTRESS)


func aid_fee() -> int:
	return 2 if route == Build.FORTRESS and not state.aid else 0


func withhold(amount: int, tick: int) -> int:
	if route != Build.ASSAULT or state.gate < 0 or tick <= state.gate or tick > state.gate + 30 * SECOND:
		return 0
	# Never turn an accepted production hit into a multiplier fallback.
	var deduction := mini(2-state.tax, maxi(0, amount-1))
	state.tax += deduction
	return deduction


func settle(rt, owners: Array, tick: int) -> String:
	var me: int = rt.human_faction
	var gun = rt.turrets[me]
	if gun.is_destroyed:
		return ""
	var fire := 0
	var mats := 0
	var stock := 0
	if route != Build.FORTRESS and state.gate < 0 and me in owners:
		state.gate = tick
		if route == Build.ASSAULT:
			fire = 2
		else:
			mats += 4
	if not state.hit and gun.health < gun.max_health:
		state.hit = true
		mats += 5 if route == Build.FORTRESS else 4
	if tick == 60 * SECOND and state.minute == 0:
		state.minute = 1
		stock = 6 if route == Build.ECONOMY else 4
	if tick == 120 * SECOND and route == Build.FORTRESS and state.minute < 2:
		state.minute = 2
		stock = 6
	if not (fire or mats or stock):
		return ""
	var items := PackedStringArray()
	var dev = rt.development
	if fire:
		items.append("火力 +%d" % rt.fire_system.add(me, fire))
	if mats:
		items.append("建材 +%d" % dev.construction.credit_materials(me, mats))
	if stock:
		var credited := mini(stock, dev.reserve.CAPACITY - dev.reserve_balance(me))
		dev.reserve.commit_divert(me, credited)
		items.append("储备 +%d" % credited)
	return "  ·  ".join(items)
