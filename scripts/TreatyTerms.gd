extends RefCounted

# An amendment never reopens a treaty, resets an aid quota, or shifts a salvo.
const Campaign = preload("res://scripts/AllianceCampaign.gd")
const WINDOW := 900
const EXTRA := 1800
const GUARANTEE := 600
const LABELS := {"peace": "和平解盟", "renew": "续约 30 秒", "mutual": "约定互援"}
const HUMAN := int(FactionAIState.Controller.HUMAN)
const AI := int(FactionAIState.Controller.AI)


static func fresh() -> Dictionary:
	return {"renewed": -1, "mutual": false, "aid": 0, "peace": 0, "renewals": 0}


static func valid(block: Dictionary, n: int) -> bool:
	if not block.has("terms"):
		return true
	var rows = block.terms
	if not rows is Array or rows.size() != n:
		return false
	for row in rows:
		if not row is Dictionary or row.size() != 5 or not row.get("mutual") is bool:
			return false
		for key in ["renewed", "aid", "peace", "renewals"]:
			if not row.get(key) is int or row[key] < (-1 if key == "renewed" else 0) or row[key] > DiplomacyState.MAX_TICK:
				return false
	for f in n:
		var row: Dictionary = rows[f]
		var other: int = block.ally[f]
		if row.renewed < 0 and not row.mutual:
			continue
		if n not in [6, 7, 8] or other < 0 or not block.has("objective") or block.objective[f] < 0 \
				or not block.has("supplied") or rows[other].renewed != row.renewed or rows[other].mutual != row.mutual:
			return false
		var expiry: int = block.alliance_started_tick[f] + DiplomacyState.CAMPAIGN_TICKS
		if row.renewed >= 0 and (row.renewals == 0 or row.renewed < expiry - WINDOW or row.renewed >= expiry):
			return false
	return true


static func credit(d, f: int) -> String:
	var row: Dictionary = d.terms[f]
	return "增援 %d  续约 %d  和解 %d  背盟 %d" % [row.aid, row.renewals, row.peace, d.betrayal_count[f]]


# Return a reason before charging or mutating anything. Only AI partners
# answer automatically. Never infer human consent from a previous treaty.
static func reason(main, f: int, other: int, kind: String) -> String:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	if d == null or not rt.formal_mode or not Campaign.enabled(rt) or main.is_game_over \
			or main.is_simulation_frozen() or main._restore_barrier_active or not d._valid_faction(f) \
			or not d._valid_faction(other) or d.ally[f] != other or not rt.ai_state.is_ai(other):
		return "盟约已变化"
	var tick: int = main.match_tick
	var left := d.remaining(f, tick)
	if d.goal(f) >= 0 and left <= 0:
		return "合围已结束"
	if kind == "peace":
		var wait := maxi(d.protection_remaining(f, tick), d.protection_remaining(other, tick))
		if wait > 0:
			return "保护期还剩 %d 秒" % ceili(wait / 60.0)
		if d.helper(f) >= 0:
			return "援军履约中，等本轮结束"
		if d.goal(f) >= 0 and left > WINDOW and d.joint[other].risk < 0:
			var target = rt.turrets.get(d.goal(f))
			if is_instance_valid(target) and not target.is_destroyed and target.health * 4 <= target.max_health:
				return "盟友要先攻下残血目标"
		return ""
	if d.goal(f) < 0:
		return "仅合围可用"
	if d.joint[other].risk >= 0 or d.joint[f].risk >= 0:
		return "盟约动摇，暂不加约"
	if d.goodwill[other][f] < 0:
		return "盟友存有旧怨"
	if kind == "renew":
		if d.terms[f].renewed >= 0:
			return "本次合围已续约"
		if d.helper(f) >= 0:
			return "不能替援军续约"
		if left > WINDOW:
			return "最后 15 秒可续约"
		if d.joint[f].damage == 0 and not d.supplied[f] and d.goodwill[other][f] <= 0:
			return "请先参战或增援"
		return ""
	if kind == "mutual":
		if d.terms[f].mutual:
			return "互援已生效"
		if d.supplied[f] or d.supplied[other]:
			return "已有一方用过援助"
		return ""
	return "未知条款"


static func agree(main, f: int, other: int, kind: String, actor: int, start: int) -> bool:
	if not reason(main, f, other, kind).is_empty() or not main._actor_allowed(f, actor):
		return false
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	if d.alliance_started_tick[f] != start or (actor == HUMAN and (rt.human_faction != f \
			or rt.formal_config.get("play_mode") != "command")) or actor not in [AI, HUMAN]:
		return false
	if actor == AI and not rt.ai_state.is_ai(f):
		return false
	var tick: int = main.match_tick
	var foe := d.goal(f)
	if kind == "peace":
		if not d.break_alliance(f, tick, false, 0).ok:
			return false
		for side in [f, other]:
			d.terms[side].peace = mini(d.terms[side].peace + 1, DiplomacyState.MAX_TICK)
			d.set_proposal_block(side, other if side == f else f, tick + Campaign.REPEAT_BLOCK)
	else:
		for side in [f, other]:
			if kind == "renew":
				d.terms[side].renewed = tick
				d.terms[side].renewals = mini(d.terms[side].renewals + 1, DiplomacyState.MAX_TICK)
			else:
				d.terms[side].mutual = true
	main._war_review_record("diplomacy", f, kind, other, {"phase": kind, "partner": other, "objective": foe})
	d.joint_changed.emit()
	main._on_scores_changed(main.current_score_counts)
	main._confirm_player_action(f, actor, {"peace": "解盟", "renew": "续约", "mutual": "互援"}[kind])
	return true


static func ai_review(main, f: int) -> void:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	var other := d.ally[f]
	if other < 0 or f > other or not rt.ai_state.is_ai(f) or not rt.ai_state.is_ai(other) or d.goal(f) < 0:
		return
	# Only two willing AI signatories can extend their campaign.
	var left := d.remaining(f, main.match_tick)
	if left > 0 and left <= WINDOW and d.terms[f].renewed < 0 and d.helper(f) < 0 \
			and reason(main, other, f, "renew").is_empty():
		agree(main, f, other, "renew", AI, d.alliance_started_tick[f])


static func deliver(main, f: int) -> void:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	var other := d.ally[f]
	if other < 0 or not d.terms[f].mutual or d.supplied[f] or d.remaining(f, main.match_tick) <= 0:
		return
	if rt.fire_system.inventory[other] != 0 or rt.fire_system.is_stockpiling(other) or d.holding.has(other):
		return
	if rt.development.reserve.balance(f) < Campaign.aid_cost(rt, f):
		return
	# The original transfer path still owns the debit, quota, goodwill and ledger.
	var actor := AI if rt.ai_state.is_ai(f) else HUMAN
	if actor == HUMAN and (rt.human_faction != f or rt.formal_config.get("play_mode") != "command"):
		return
	Campaign.send_aid(main, f, other, actor)
