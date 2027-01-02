extends RefCounted

signal feedback(kind: StringName, side: int, wall: int)
signal keep_landed(side: int, tick: int)

# Track two real pool serials, never a reusable bullet instance. A keep
# breach allows one pursuit shot per gun. Outside the keep the first
# confirmed hit gives only the opposite gun one follow-up.
const SECOND := MatchClock.TICKS_PER_SECOND
const Envoys = preload("res://scripts/CourtDiplomacy.gd")
const PURSUIT := 5 * SECOND
const IMPACT := 2 * SECOND
const FLIGHT := 3 * SECOND
var state := {}
var me := -1
var ally := -1
var objective := 0
var blocked_at := -1
var blocked_wall := 0
var relay_at := -1
var broken_walls := {}
var focus := 0
var bonus_at := -1
var core_at := -1
var core_side := -1
var core_loss := 0
# Presentation only. Count observed HP loss on the tracked shells, never
# extrapolate from the pact's proof (which includes ordinary fire).
var core_total := 0
var core_sides := {}
var opener := -1
var follow_hit := -1
var follow_wall := 0
var _plan_stamp := -1
var _contacts := -1


static func valid(s, p: Dictionary, tick: int, human: int) -> bool:
	if not s is Dictionary or human < 0 or not p.has("foe") or human == p.foe or p.status != Envoys.AGREED:
		return false
	var keys := ["stamp", "paired", "hit", "side", "wall", "opened", "gap"]
	if s.size() != keys.size() + 3:
		return false
	for key in keys:
		if not s.get(key) is int:
			return false
	var ids := []
	for key in ["rounds", "fired", "follow"]:
		if not s.get(key) is Array or s[key].size() != 2:
			return false
		for n in s[key]:
			if not n is int:
				return false
			if key == "fired":
				if n < -1 or n > tick or (n >= 0 and n < p.at):
					return false
			elif n < -1 or n > SaveGameCodec.MAX_SPAWN_SERIAL or (n > 0 and n in ids):
				return false
			elif n > 0:
				ids.append(n)
	if s.stamp != p.at or s.paired < -1 or s.paired > tick or s.fired.max() < 0:
		return false
	for i in 2:
		if (s.fired[i] < 0) != (s.rounds[i] == 0):
			return false
	if s.paired == -1:
		if s.hit != -1 or s.opened != -1 or (s.fired.min() >= 0 and s.fired.max() - s.fired.min() <= SECOND):
			return false
	elif s.fired.min() < 0 or s.paired != s.fired.max() or s.paired - s.fired.min() > SECOND:
		return false
	# Outside the keep, hit/side mark the first turret impact. Only the
	# opposite gun can follow it. Wall and door state must remain absent.
	if p.foe != 0:
		if s.wall != 0 or s.opened != -1 or s.gap != 0:
			return false
		if s.hit == -1:
			return s.side == -1 and s.follow == [0, 0]
		if s.paired < 0 or s.side not in [human, p.partner] or s.hit < s.paired or s.hit > mini(tick, s.paired + FLIGHT):
			return false
		var first := int(s.side == p.partner)
		var follow: int = s.follow[1 - first]
		return s.rounds[first] > 0 and (p.proof & (1 << first)) != 0 and s.follow[first] == 0 \
			and (follow <= 0 or follow > s.rounds.max())
	if s.hit == -1:
		if s.wall != 0 or s.side != -1:
			return false
	elif s.hit < s.paired or s.hit > tick or s.side not in [human, p.partner] or not _door(s.wall):
		return false
	if s.opened == -1:
		return s.gap == 0 and s.follow == [0, 0]
	return s.opened >= s.paired and s.opened <= s.hit and s.opened <= s.paired + FLIGHT and _door(s.gap)


static func _door(id: int) -> bool:
	var specs := FortressLayouts.specs("royal", 72)
	return id > 0 and id <= specs.size() and specs[id - 1].breakable


# Expended shells need not be present. A serial from the future would
# grant the effect to a completely different projectile after a restore.
static func valid_links(s: Dictionary, save: Dictionary, me: int, partner: int) -> bool:
	var next = save.get("next_spawn_serial", null)
	if not next is int or not save.get("fortress") is Dictionary or not save.get("bullets") is Array:
		return false
	var hp = save.fortress.get("wall_health", null)
	if not hp is Array or (s.gap > 0 and (hp.size() < s.gap or hp[s.gap - 1] != 0)):
		return false
	var owners := {}
	for row in [s.rounds, s.follow]:
		for i in 2:
			if row[i] >= next:
				return false
			if row[i] > 0:
				owners[row[i]] = me if i == 0 else partner
	for bullet in save.get("bullets", []):
		if bullet is Dictionary and owners.has(bullet.get("spawn_serial")):
			if owners[bullet.spawn_serial] != bullet.get("faction_id") or bullet.get("is_flood", false):
				return false
			if s.hit >= 0 and s.wall == 0 and bullet.spawn_serial == s.rounds[int(s.side == partner)]:
				return false # A round that already hit the target must be consumed.
	return true


func sync(c, main) -> void:
	var rt = main.runtime
	var p: Dictionary = c.diplomacy.pact
	if p.get("status") != c.Envoys.AGREED or c.diplomacy.remaining(main.match_tick) == 0:
		rt.diplomacy.court_siege = null
		state.clear()
		if _plan_stamp >= 0:
			_plan_stamp = -1
			_reset_feedback()
		focus = 0
		return
	rt.diplomacy.court_siege = self
	me = rt.human_faction
	ally = p.partner
	objective = p.foe
	# Hold only the last drawable round during the sweep to the wall.
	# Manual sectors, campaigns and the ordinary inventory limits still win.
	if objective == 0 and state.get("paired", -1) >= 0 and state.opened < 0 and main.match_tick - state.paired < IMPACT:
		for side in [me, ally]:
			if not rt.diplomacy.orders.has(side) and c._attacking(side, 0, main.match_tick) \
					and rt.fire_system.available(side) <= rt.fire_system.aggregation_weight:
				rt.diplomacy.holding[side] = rt.turrets[side].get_instance_id()
	if _plan_stamp == p.at:
		var terrain = rt.battlefield.fortress
		if objective == 0 and state.get("paired", -1) < 0 and terrain != null and _contacts != terrain.total_absorbed:
			_plan(rt)
		return
	_plan_stamp = p.at
	_reset_feedback()
	if state.get("stamp") != p.at:
		state.clear()
	else:
		for i in 2:
			if state.fired[i] >= 0:
				c.volley.shots[me if i == 0 else ally] = state.fired[i]
	_plan(rt)


func _reset_feedback() -> void:
	blocked_at = -1
	blocked_wall = 0
	relay_at = -1
	broken_walls.clear()
	bonus_at = -1
	follow_hit = -1
	follow_wall = 0
	core_at = -1
	core_side = -1
	core_loss = 0
	core_total = 0
	core_sides.clear()
	opener = -1


func _plan(rt) -> void:
	if objective != 0:
		focus = 0
		return
	var terrain = rt.battlefield.fortress
	_contacts = terrain.total_absorbed if terrain != null else -1
	focus = common_wall(rt.battlefield, rt.turrets[me].global_position, rt.turrets[ally].global_position)


# A door facing one cannon can be hidden behind permanent stone from the
# other. Use the same swept contact test as the shells to reject those rays.
static func common_wall(field, a: Vector2, b: Vector2) -> int:
	var terrain = field.fortress
	if terrain == null:
		return 0
	var best := 0
	var cost := INF
	var keep: Vector2 = Vector2.ONE * field.map_pixel_size() * 0.5
	for pos in [field.to_local(a), field.to_local(b)]:
		if terrain.first_contact(pos, keep - pos).get("wall_id") == 0:
			return 0 # Never pull a clear shot away from an exposed keep.
	for id in terrain.active_wall_ids():
		if not terrain.is_wall_breakable(id):
			continue
		var center: Vector2 = terrain.wall_rect(id).get_center()
		var distance := 0.0
		for pos in [field.to_local(a), field.to_local(b)]:
			var ray: Vector2 = center - pos
			if terrain.first_contact(pos, ray).get("wall_id") != id:
				distance = INF
				break
			distance += ray.length()
		if distance < cost:
			best = id
			cost = distance
	return best


func aim_point(rt, side: int, target: int, fallback: Vector2) -> Vector2:
	if focus <= 0 or target != 0 or side not in [me, ally] or state.get("paired", -1) >= 0:
		return fallback
	var field = rt.battlefield
	if not field.fortress.is_wall_active(focus):
		return fallback
	return field.to_global(field.fortress.wall_rect(focus).get_center())


func fire(side: int, serial: int, tick: int) -> void:
	if serial <= 0 or side not in [me, ally] or _plan_stamp < 0:
		return
	if state.is_empty():
		state = {"stamp": _plan_stamp, "paired": -1, "rounds": [0, 0], "fired": [-1, -1],
			"hit": -1, "side": -1, "wall": 0, "opened": -1, "gap": 0, "follow": [0, 0]}
	var i := int(side == ally)
	if state.paired < 0:
		state.rounds[i] = serial
		state.fired[i] = tick
		if state.fired[1 - i] >= 0 and tick - state.fired[1 - i] <= SECOND:
			state.paired = tick
	elif state.follow[i] == 0 and (remaining(tick) > 0 or can_relay(side, tick)):
		state.follow[i] = serial


func can_relay(side: int, tick: int) -> bool:
	return objective != 0 and state.get("hit", -1) >= 0 and side in [me, ally] and side != state.side \
		and tick >= state.hit and tick < state.hit + PURSUIT and state.follow[int(side == ally)] == 0


func remaining(tick: int) -> int:
	return maxi(0, state.opened + PURSUIT - tick) if state.get("opened", -1) >= 0 else 0


func pierces(side: int, serial: int, tick: int) -> bool:
	if serial <= 0 or state.is_empty() or state.paired < 0 or side not in [me, ally]:
		return false
	var i := int(side == ally)
	var start: int = state.opened if objective == 0 else state.hit
	return (serial == state.rounds[i] and tick >= state.paired and tick - state.paired <= FLIGHT) or \
		(serial == state.follow[i] and start >= 0 and tick >= start and tick - start <= PURSUIT + FLIGHT)


func deflect(serial: int) -> void:
	for key in ["rounds", "follow"]:
		var i: int = state[key].find(serial)
		if i >= 0:
			state[key][i] = -1


func raid_hit(side: int, serial: int, tick: int, loss: int) -> void:
	if objective == 0 or loss <= 0 or not pierces(side, serial, tick):
		return
	if state.hit < 0:
		state.hit = tick
		state.side = side
	elif state.follow.has(serial):
		relay_at = tick
	core_loss = loss
	keep_landed.emit(side, tick)


func core_hit(side: int, serial: int, tick: int, loss: int) -> void:
	if objective == 0 and loss > 0 and pierces(side, serial, tick):
		core_side = side
		core_loss = loss
		core_total += loss
		core_sides[side] = true
		core_at = tick
		keep_landed.emit(side, tick)
		feedback.emit(&"keep", side, 0)


func strike(terrain, wall: int, side: int, damage: int, tick: int, serial: int) -> void:
	if objective != 0:
		terrain.damage_wall(wall, damage)
		blocked_at = tick
		blocked_wall = wall
		return
	var crossfire: bool = state.hit >= 0 and state.wall == wall and state.side != side and tick - state.hit <= IMPACT
	var result: Dictionary = terrain.damage_wall(wall, damage + int(crossfire))
	if not result.ok:
		return
	state.hit = tick
	state.side = side
	state.wall = wall
	if crossfire:
		bonus_at = tick
	if result.hp == 0 and state.opened < 0:
		opener = side
		state.opened = tick
		state.gap = wall
	if result.hp == 0:
		broken_walls[wall] = [tick, side]
	if serial == state.follow[0]:
		follow_hit = tick
		follow_wall = wall
	feedback.emit(&"breach" if result.hp == 0 else &"stone", side, wall)
