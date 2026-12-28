extends RefCounted

# CourtSiege owns the serialized flight links. These local observations
# drive presentation only and never award damage or extra ammunition.
const SECOND := MatchClock.TICKS_PER_SECOND
const AIM := 2 * SECOND
const GRACE := 5 * SECOND
const PAIR := SECOND
var launch := -1
var released := -1
var paired := -1
var confirmed := -1
var shots := {}
var captures := {}
var signature := -1
# Transient explanation only. Keep the release-time observation even if a
# waiting cannon receives ammunition on the next simulation tick.
var release_shortage := ""


static func delay(c, partner: int, target: int, tick: int) -> int:
	var age: int = tick - c.times[partner]
	if c.targets[partner] == target and age + AIM + 12 < c.DURATION:
		return AIM
	return maxi(AIM, c.RESET - age)


func schedule(c, main) -> void:
	var now: int = main.match_tick
	var p: Dictionary = c.diplomacy.pact
	if c.ai_level != c.STRATEGIC or p.get("status") != c.Envoys.AGREED or p.foe != c.pending:
		return
	var wait := delay(c, p.partner, p.foe, now)
	if c.diplomacy.remaining(now) <= wait + SECOND:
		return
	launch = now + wait
	release_shortage = ""
	released = -1
	paired = -1
	confirmed = -1
	shots.clear()
	captures.clear()
	signature = p.at


func armed(rt, side: int) -> bool:
	return rt.fire_system.has_inventory(side) or rt.fire_system.emit_accum[side] > 0


# AllianceCampaign rebuilds orders and holds each tick. Never override a
# formal coalition, a manual sector, a legacy burst or a destroyed gun.
func prepare(c, main) -> void:
	var rt = main.runtime
	var me: int = rt.human_faction
	var now: int = main.match_tick
	var p: Dictionary = c.diplomacy.pact
	if p.get("status") != c.Envoys.AGREED or c.diplomacy.remaining(now) == 0:
		launch = -1
		return
	if launch < 0:
		return
	var ally: int = p.partner
	var d = rt.diplomacy
	if c.pending != p.foe or not c._possible(rt, ally, p.foe):
		launch = -1
		return
	for side in [me, ally]:
		var gun = rt.turrets[side]
		if gun.is_destroyed or gun.burst_remaining > 0 or d.orders.has(side) or d.holding.has(side) or d.preparing_gun == gun.get_instance_id():
			launch = -1
			return
	# A partner already firing at this target may have only a short window.
	var limit := mini(launch + GRACE, p.at + c.Envoys.TERM - 1)
	if c.times[ally] + c.RESET > launch:
		limit = mini(limit, c.times[ally] + c.DURATION - 1)
	var wait_for_ammo := now < limit and (not armed(rt, me) or not armed(rt, ally))
	if now < launch or wait_for_ammo:
		for side in [me, ally]:
			# Leave the partner free to defend with surplus ammunition until
			# final approach. A heavy salvo could consume the entire share.
			if side == ally and launch - now > AIM:
				if not p.has("shared") or rt.fire_system.available(ally) >= p.shared + rt.fire_system.aggregation_weight:
					continue
			var gun = rt.turrets[side]
			d.holding[side] = gun.get_instance_id()
			if launch - now <= AIM:
				var enemy = rt.turrets[p.foe]
				if enemy.is_destroyed:
					enemy = rt.turret_roster.next_live_turret(p.foe)
				var point: Vector2 = c.siege.aim_point(rt, side, p.foe, enemy.global_position)
				d.orders[side] = {"gun": gun.get_instance_id(), "angle": gun.global_position.angle_to_point(point),
					"weight": 1.0, "sector": true, "focus": true, "queued_target": c.NONE}
		return
	launch = -1
	released = now
	signature = p.at
	release_shortage = ""
	if not armed(rt, ally):
		release_shortage = GameConfig.faction_name(ally) + "缺弹" if armed(rt, me) else "双方缺弹"
	elif not armed(rt, me):
		release_shortage = "我方缺弹"
	if c.ready(main, ally):
		c._commit(ally, p.foe, now)


func observe(c, gun, heading: Vector2) -> void:
	if not is_instance_valid(c.battle) or c.battle.runtime.contest != c or launch >= 0:
		return
	var main = c.battle
	var now: int = main.match_tick
	var p: Dictionary = c.diplomacy.pact
	var rt = main.runtime
	var me: int = rt.human_faction
	var side: int = gun.faction_id
	if p.get("status") != c.Envoys.AGREED or c.diplomacy.remaining(now) == 0 or side not in [me, p.partner]:
		return
	var order: Dictionary = rt.diplomacy.orders.get(side, {})
	if order.get("gun") != gun.get_instance_id() or not order.get("focus", false):
		return
	if absf(angle_difference(heading.angle(), order.angle)) > 0.01:
		return
	if order.get("queued_target") != p.foe and not c._attacking(side, p.foe, now):
		return
	if signature != p.at:
		shots.clear()
		captures.clear()
		paired = -1
		confirmed = -1
		released = -1
		release_shortage = ""
		signature = p.at
	shots[side] = now
	var other: int = p.partner if side == me else me
	if paired < 0 and shots.has(other) and now - shots[other] <= PAIR:
		paired = now
		main.presentation_events.siege.emit(&"volley", side, 0)
		for cell in captures.keys():
			if captures[cell].fired < now - PAIR:
				captures.erase(cell)
	# shot is emitted synchronously after spawning. Follow precisely these
	# shells, never a ricochet from before the order or an unrelated tower.
	if gun.bullet_container is BulletPool:
		var active: Array = gun.bullet_container.active_bullets
		if not active.is_empty() and active.back().faction_id == side:
			if rt.diplomacy.court_siege != null and c.siege.objective == p.foe:
				c.siege.fire(side, active.back().spawn_serial, now)
			if paired < 0 or now <= paired + SECOND:
				active.back().capture_feedback = _mark.bind(main, now, signature)


func _mark(cell: Vector2i, side: int, main, fired: int, stamp: int) -> void:
	if not is_instance_valid(main) or signature != stamp:
		return
	if paired >= 0 and (fired < paired - PAIR or main.match_tick > paired + 3 * SECOND):
		return
	captures[cell] = {"side": side, "at": main.match_tick, "fired": fired}


func confirm_hits(p: Dictionary, tick: int) -> void:
	if paired >= 0 and signature == p.at and p.proof == 3 and confirmed < 0:
		confirmed = tick
