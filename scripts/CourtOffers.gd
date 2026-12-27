extends RefCounted

# One private round of bids. Persist the sender, objective and actual bid,
# never the reply UI or the sender's role. A negative bid requests protection
# terms from the king. Non-negative bids recruit the player.
const START := 18 * MatchClock.TICKS_PER_SECOND
const PERIOD := 48 * MatchClock.TICKS_PER_SECOND
const LIFE := 20 * MatchClock.TICKS_PER_SECOND
const ASK := -1

var at := -1
var bids := []


func _init(state: Dictionary) -> void:
	if not state.is_empty():
		at = state.at
		bids = state.bids.duplicate(true)


static func valid(state, tick: int, me: int) -> bool:
	if not state is Dictionary or state.size() != 2 or not state.get("at") is int or not state.get("bids") is Array:
		return false
	if state.at < START or state.at > tick or (state.at - START) % PERIOD != 0 or tick - state.at >= LIFE:
		return false
	if me < 0 or me >= 7 or state.bids.size() not in [1, 2]:
		return false
	var seen := []
	var fronts := []
	for b in state.bids:
		if not b is Array or b.size() != 3 or not b[0] is int or not b[1] is int or not b[2] is int:
			return false
		if b[0] < 0 or b[0] >= 7 or b[0] == me or b[0] in seen or b[1] < 0 or b[1] >= 7 or b[1] in [me, b[0]]:
			return false
		if b[2] not in [ASK, 0, 4, 8] or (me == 0) != (b[2] == ASK) or (b[1] == 0) in fronts:
			return false
		seen.append(b[0])
		fronts.append(b[1] == 0)
	return true


func left(tick: int) -> int:
	return 0 if bids.is_empty() else maxi(0, at + LIFE - tick)


func update(c, main) -> void:
	var tick: int = main.match_tick
	if not bids.is_empty() and (left(tick) == 0 or c.diplomacy.remaining(tick) > 0):
		bids.clear()
	if tick < START or (tick - START) % PERIOD != 0 or at == tick or c.diplomacy.remaining(tick) > 0:
		return
	var rt = main.runtime
	var me: int = rt.human_faction
	if not c._can_speak(main):
		return
	at = tick
	# Leave every second round to material offers so free calls to arms
	# cannot keep interrupting the player throughout a long siege.
	var paid_only := (tick - START) % (2 * PERIOD) != 0
	var defence := []
	var assault := []
	var best := -1
	for f in 7:
		if f == me or not rt.ai_state.is_ai(f) or not main._diplomacy_faction_alive(f):
			continue
		# Each bidder knows its own role. Identify besiegers by public
		# action alone, even if the player happens to be a rebel or pretender.
		var guards: bool = c.protects(f)
		var target: int = c._rescue_target(rt, f, tick) if guards else 0
		if target < 0 or target == me:
			continue
		if guards and not (c._attacking(target, 0, tick) or rt.diplomacy.goal(target) == 0):
			continue
		if me == 0:
			var q: Dictionary = c.bargain(main, f, target)
			if not q.has("gate") or not c.bargain_block(rt, q).is_empty():
				continue
			if paid_only and q.gate < 0 and q.aid == 0:
				continue
			var value: int = int(q.risk) * 2 + int(c.roles[f] == c.CLAIMANT)
			if value > best:
				best = value
				defence = [f, target, ASK]
			continue
		if not _eligible(c, main, f, target):
			continue
		var stock: int = rt.development.reserve_balance(f)
		var room: int = rt.fire_system.inventory_cap() - rt.fire_system.inventory[me]
		# An active siege or a proven partner warrants spending more.
		var urgent: bool = guards or c._attacking(f, 0, tick) or c.diplomacy.private_trust[f] > 0
		var budget := mini(stock, room)
		var bid := 8 if urgent and budget >= 8 else (4 if budget >= 4 else 0)
		if paid_only and bid == 0:
			continue
		if guards and (defence.is_empty() or bid > defence[2]):
			defence = [f, target, bid]
		elif not guards and (assault.is_empty() or bid > assault[2]):
			assault = [f, target, bid]
	for b in [defence, assault]:
		if not b.is_empty():
			bids.append(b)


func _eligible(c, main, f: int, foe: int) -> bool:
	var rt = main.runtime
	var me: int = rt.human_faction
	if foe not in c.secret_choices(main, f) or c.conflicts(f, me, foe):
		return false
	if not c.diplomacy.objection(c, me, f, main.match_tick).is_empty():
		return false
	var d = rt.diplomacy
	return d.goal(f) in [-1, foe] and d.goal(me) in [-1, foe]


func quote(c, main, index: int, counter := false) -> Dictionary:
	if index < 0 or index >= bids.size() or left(main.match_tick) == 0 or c.ai_level != c.STRATEGIC:
		return {}
	var b: Array = bids[index]
	var q := {}
	if b[2] == ASK:
		q = c.bargain(main, b[0], b[1], counter)
		if not q.has("partner"):
			return {}
	else:
		if counter or not _eligible(c, main, b[0], b[1]):
			return {}
		q = {"partner": b[0], "foe": b[1], "grant": b[2], "gate": -1, "aid": 0, "cells": [], "counter": false, "alternative": -1}
	q.index = index
	q.sent = at
	return q


static func can_share(q: Dictionary) -> bool:
	return q.has("sent") and q.get("foe") == 0 and q.get("grant") in [4, 8]


func blocked(c, main, q: Dictionary, share := false) -> String:
	if not q.get("index") is int or not q.get("counter") is bool or q.get("sent") != at or left(main.match_tick) == 0:
		return "来信已失效，未成交。"
	if quote(c, main, q.index, q.counter) != q:
		return "战况已变，请重新查看来信。"
	if share and not can_share(q):
		return "仅攻城援军可平分火力。"
	var rt = main.runtime
	if not q.has("grant"):
		return c.bargain_block(rt, q)
	if c.pending != c.NONE:
		return "已有待发命令，请先处理。"
	if not c.ready(main, rt.human_faction):
		return "我方集火冷却中。"
	if rt.development.reserve_balance(q.partner) < q.grant:
		return "对方储备不足，暂不能兑现。"
	var retained: int = q.grant / 2 if share else 0
	if share and rt.fire_system.inventory[q.partner] + retained > rt.fire_system.inventory_cap():
		return "对方弹仓空间不足。"
	if rt.fire_system.inventory[rt.human_faction] + q.grant - retained > rt.fire_system.inventory_cap():
		return "我方弹仓空间不足。"
	return ""


func accept(c, main, q: Dictionary, share := false) -> bool:
	if not blocked(c, main, q, share).is_empty():
		return false
	var rt = main.runtime
	var me: int = rt.human_faction
	if not q.has("grant"):
		var ordinary := q.duplicate(true)
		ordinary.erase("index")
		ordinary.erase("sent")
		if not c.accept_bargain(main, ordinary):
			return false
	else:
		if q.grant > 0:
			if not rt.development.spend_reserve(q.partner, q.grant):
				return false
			var retained: int = q.grant / 2 if share else 0
			rt.fire_system.add(me, q.grant - retained)
			if share:
				rt.fire_system.add(q.partner, retained)
		# Use the usual queued player order. It becomes public only on launch.
		c.pending = q.foe
		c.diplomacy.reply(q.partner, q.foe, main.match_tick, false)
		if q.grant > 0:
			c.diplomacy.pact.funded = q.grant
			if share:
				c.diplomacy.pact.shared = q.grant / 2
		c.volley.schedule(c, main)
		if q.grant > 0 and is_instance_valid(main.battle_fx):
			main.battle_fx.aid_transfer(q.partner, me)
	bids.clear()
	return true
