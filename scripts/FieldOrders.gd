extends RefCounted

# The saved order identifies a sector, never a node or a precomputed rotation.
const Campaign = preload("res://scripts/AllianceCampaign.gd")
const HUMAN := int(FactionAIState.Controller.HUMAN)
const AI := int(FactionAIState.Controller.AI)
const DURATION := 240
const INTERVAL := 720


static func allowed(main, side: int) -> bool:
	var rt = main.runtime
	return rt.formal_mode and str(rt.formal_config.get("play_mode", "")) == "command" \
		and rt.human_faction == side and side >= 0 and side < rt.faction_count \
		and not main.is_game_over and not main.is_simulation_frozen() \
		and rt.diplomacy != null and main._actor_allowed(side, HUMAN) and main._diplomacy_faction_alive(side)


static func aid_reason(main, me: int, donor: int) -> String:
	var rt = main.runtime
	if not allowed(main, me) or not Campaign.enabled(rt) or not rt.diplomacy.are_allies(me, donor) \
			or not main._diplomacy_faction_alive(donor) or not rt.ai_state.is_ai(donor):
		return "需要存活的 AI 盟友"
	if rt.diplomacy.joint[donor].risk >= 0:
		return "盟友正在动摇，拒绝支援"
	if rt.diplomacy.terms[donor].mutual and rt.diplomacy.ally[donor] != me:
		return "盟友已向签约方承诺互援"
	if rt.diplomacy.supplied[donor]:
		return "盟友本次盟约已提供过援助"
	if rt.development.reserve_balance(donor) < Campaign.AID * 2:
		return "盟友需保留 8 储备，暂时无法支援"
	if rt.fire_system.inventory[me] + Campaign.AID > rt.fire_system.inventory_cap():
		return "我方火力仓空间不足"
	return ""


static func request_aid(main, me: int, donor: int) -> bool:
	if not aid_reason(main, me, donor).is_empty():
		return false
	if not Campaign.send_aid(main, donor, me, AI):
		return false
	main._confirm_player_action(me, HUMAN, "援护")
	return true


static func strike(main, f: int, partner: int, actor: int) -> bool:
	var rt = main.runtime
	var d = rt.diplomacy
	if actor != HUMAN or not allowed(main, f):
		return false
	if partner < 0 or d.ally[f] != partner or d.goal(f) < 0 or not d.can_betray(f, main.match_tick) \
			or not rt.fire_system.has_inventory(f) or not d.sector.is_empty():
		return false
	var gun = rt.turrets.get(f)
	var target = rt.turrets.get(partner)
	if not is_instance_valid(gun) or gun.is_destroyed or not is_instance_valid(target) or target.is_destroyed:
		return false
	var field = rt.battlefield
	var cell := Vector2i((field.to_local(target.global_position) / float(field.cell_size)).floor())
	if not field.is_effective_cell(cell):
		return false
	if not main.betray_alliance(f, actor).ok:
		return false
	# Use the existing manual firing window. AI never borrows the human slot.
	d.sector = {"side": f, "enemy": partner, "x": cell.x, "y": cell.y, "start": main.match_tick}
	main._confirm_player_action(f, actor, "突袭")
	return true


static func on_border(field, cell: Vector2i, side: int, enemy: int) -> bool:
	if field.owner_at(cell) != enemy:
		return false
	for step in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if field.owner_at(cell + step) == side:
			return true
	return false


# Allow a few cells of pointing error on a dense grid. Never cross from the
# chosen opponent to a different faction or to a distant disconnected enclave.
static func border_at(main, side: int, cell: Vector2i) -> Vector2i:
	var field = main.runtime.battlefield
	var enemy: int = field.owner_at(cell)
	if enemy < 0 or enemy >= main.runtime.faction_count or enemy == side \
			or main.runtime.diplomacy.are_allies(side, enemy):
		return Vector2i(-1, -1)
	var queue := [cell]
	var seen := {cell: true}
	for i in 4:
		var next := []
		for c in queue:
			if on_border(field, c, side, enemy):
				return c
			for step in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var n: Vector2i = c + step
				if not seen.has(n) and field.owner_at(n) == enemy:
					seen[n] = true
					next.append(n)
		queue = next
	return Vector2i(-1, -1)


# After picking, retain the exact heading through minor border movement.
# Never redirect a confirmed order to another opponent or a distant frontier.
static func contested(field, cell: Vector2i, side: int, enemy: int) -> bool:
	if field.owner_at(cell) not in [side, enemy]:
		return false
	for dx in range(-3, 4):
		var span := 3 - absi(dx)
		for dy in range(-span, span + 1):
			if on_border(field, cell + Vector2i(dx, dy), side, enemy):
				return true
	return false


static func reason(main, side: int, enemy: int, cell: Vector2i) -> String:
	var rt = main.runtime
	if not allowed(main, side) or enemy == side or enemy < 0 or enemy >= rt.faction_count \
			or not main._diplomacy_faction_alive(enemy) or rt.diplomacy.are_allies(side, enemy):
		return "无法向该阵营进攻"
	if not is_instance_valid(rt.turrets.get(side)) or rt.turrets[side].is_destroyed:
		return "主炮已毁"
	if not contested(rt.battlefield, cell, side, enemy):
		return "战线已变，请重选边境"
	var order: Dictionary = rt.diplomacy.sector
	if not order.is_empty():
		var left: int = order.start + INTERVAL - main.match_tick
		if left > 0:
			return "%.1f 秒后可再次下令" % (left / 60.0)
	if rt.fire_system.assignable(side) <= 0:
		return "没有可用火力，请检查生产或蓄力"
	return ""


static func direct(main, side: int, enemy: int, cell: Vector2i) -> bool:
	if not reason(main, side, enemy, cell).is_empty():
		return false
	main.runtime.diplomacy.sector = {"side": side, "enemy": enemy, "x": cell.x, "y": cell.y, "start": main.match_tick}
	main._confirm_player_action(side, HUMAN, "定向进攻")
	return true


static func update(main) -> void:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	if not Campaign.enabled(rt):
		d.orders.clear()
	var order := d.sector
	if order.is_empty():
		return
	# Keep the full attack window for an order placed during initial loading.
	if rt.fire_system.opening_ticks_left > 0:
		order.start = main.match_tick
	var elapsed: int = main.match_tick - order.start
	if elapsed >= INTERVAL:
		d.sector = {}
		return
	var side: int = order.side
	var gun = rt.turrets.get(side)
	if elapsed < 0 or elapsed >= DURATION or order.get("ended", false):
		return
	if not is_instance_valid(gun) or gun.is_destroyed or not main._diplomacy_faction_alive(order.enemy) \
			or d.are_allies(side, order.enemy):
		order.ended = true
		return
	# The alliance has first claim on the primary during its synchronized salvo.
	if d.orders.has(side):
		return
	var field = rt.battlefield
	var point: Vector2 = field.to_global((Vector2(order.x, order.y) + Vector2.ONE * 0.5) * field.cell_size)
	var angle: float = gun.global_position.angle_to_point(point)
	var weight := clampf(mini(elapsed, DURATION - elapsed) / 10.0, 0.0, 1.0)
	# A player's explicit target takes priority over saving the next volley.
	d.holding.erase(side)
	d.orders[side] = {"gun": gun.get_instance_id(), "angle": angle + 0.09 * sin(TAU * elapsed / 90.0), "weight": weight, "sector": true}
