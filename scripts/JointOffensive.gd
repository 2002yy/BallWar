extends RefCounted

# One small, serializable record per participant for this treaty only.
# Directions use projectile heading at impact, including ricochets.
const PAIR_TICKS := 90
const BREACH_TICKS := 120
const MIN_ANGLE := 60
const WARNING_TICKS := 180
const KEYS := ["damage", "kills", "breaks", "gun", "hit", "angle", "breached", "until", "carry", "risk", "runaway"]


static func fresh() -> Dictionary:
	return {"damage": 0, "kills": 0, "breaks": 0, "gun": -1, "hit": -1, "angle": 0,
		"breached": -1, "until": 0, "carry": 0, "risk": -1, "runaway": 0}


static func valid(rows, count: int, max_tick: int) -> bool:
	if not rows is Array or rows.size() != count:
		return false
	for entry in rows:
		if not entry is Dictionary or entry.size() != KEYS.size():
			return false
		for key in KEYS:
			var n = entry.get(key)
			if not n is int or n < (-1 if key in ["gun", "hit", "breached", "risk"] else 0) or n > 2147483647:
				return false
		if entry.runaway > 1 or (entry.risk < 0 and entry.runaway != 0) or entry.angle >= 360 or entry.carry >= 4 or entry.hit > max_tick or entry.risk > max_tick \
				or entry.until > max_tick + BREACH_TICKS or (entry.gun < 0) != (entry.hit < 0) \
				or (entry.breached < 0) != (entry.until == 0) or (entry.breached < 0 and entry.carry != 0) \
				or (entry.breached >= 0 and (entry.breaks == 0 or entry.until > entry.hit + BREACH_TICKS)):
			return false
	return true


static func hit(d, f: int, victim: int, slot: int, tick: int, direction: Vector2, amount: int, health: int) -> int:
	if tick < 0 or slot < 0 or health <= 0 or victim < 0 or d.goal(f) != victim:
		return amount
	var row: Dictionary = d.joint[f]
	var angle := posmod(roundi(rad_to_deg(direction.angle())), 360)
	var active := {}
	var cross := false
	for member in d.group(f):
		var peer: Dictionary = d.joint[member]
		if peer.breached == slot and peer.until > tick:
			active = peer
		if member != f and peer.gun == slot and peer.hit >= 0 and tick >= peer.hit and tick - peer.hit <= PAIR_TICKS:
			var diff := absi(angle - int(peer.angle))
			if mini(diff, 360 - diff) >= MIN_ANGLE:
				cross = true
	row.hit = tick
	row.gun = slot
	row.angle = angle
	if active.is_empty() and cross:
		row.breached = slot
		row.until = tick + BREACH_TICKS
		row.breaks += 1
		row.carry = 0
		active = row
	if not active.is_empty():
		# An aggregated shell contributes exactly as many points as singles.
		var total: int = active.carry + amount
		amount += floori(total / 4.0)
		active.carry = total % 4
	row.damage += mini(amount, health)
	if amount >= health:
		row.kills += 1
		d.lethal_attacker = f
	d.joint_changed.emit()
	return amount


static func report(d, side: int, victim: int, tick: int) -> Dictionary:
	var members: Array = d.group(side)
	var lines := PackedStringArray()
	var rows := []
	var total := 0
	var breaks := 0
	var attackers := []
	for member in members:
		var row: Dictionary = d.joint[member]
		rows.append({"side": member, "damage": row.damage, "aid": d.supplied[member], "kills": row.kills})
		total += row.damage
		breaks += row.breaks
		if row.damage > 0:
			attackers.append(member)
		var item := "%s %d 伤害" % [GameConfig.faction_name(member), row.damage]
		if row.kills > 0:
			item += " 击毁%d" % row.kills
		if d.supplied[member]:
			item += " 支援8"
		lines.append(item)
	return {"phase": "campaign_won", "partner": d.ally_of(side), "objective": victim, "damage": total,
		"joint_kill": attackers.size() >= 2 and d.lethal_attacker in members, "breaks": breaks, "attackers": attackers,
		"members": members, "rows": rows, "killer": d.lethal_attacker if d.lethal_attacker in members else -1,
		"duration": maxi(0, tick - int(d.alliance_started_tick[side])), "contribution": "  /  ".join(lines)}


static func personality(main, f: int) -> String:
	return ["逐利", "守约", "制衡", "谨慎"][int(main.runtime.ai_state.personality[f])]


# Conditions must remain true across multiple AI reviews. A warning can
# subside if a weakened partner recovers or the common threat returns.
static func weighs_betrayal(main, f: int, partner: int, weak: bool, runaway: bool, safe: bool) -> bool:
	var d = main.runtime.diplomacy
	var row: Dictionary = d.joint[f]
	var trust: int = d.goodwill[f][partner]
	var threat := safe and (weak or runaway)
	var delay := WARNING_TICKS
	match personality(main, f):
		"守约":
			threat = threat and (runaway or trust < 0)
			delay += 120
		"制衡":
			threat = threat and (runaway or (weak and trust <= 0))
		"谨慎":
			threat = threat and main.get_faction_fire_inventory(f) >= 8
	row.runaway = int(threat and runaway)
	if not threat:
		row.risk = -1
		return false
	if row.risk < 0:
		row.risk = main.match_tick
		return false
	return main.match_tick - row.risk >= delay + maxi(0, trust) * 60
