extends RefCounted

# A declaration costs no ammunition and does not turn the gun. Only a
# deliberate hit during a focus order can prove or contradict it.
const PROTECT := 7
const TERM := 32 * MatchClock.TICKS_PER_SECOND
const RETRY := 12 * MatchClock.TICKS_PER_SECOND
const AGREED := 1
const DECLINED := 2
const BROKEN := 3
const FINISHED := 4

var words := []
var pact := {}
# Transient feedback only. A loaded receipt cannot tell who broke the pact.
signal pact_broken(breaker: int, partner: int, tick: int)
# Private, presentation only. Older saves retain proof bits but no damage
# totals. Never show a partial sum as the whole pact after continuing.
var losses := [0, 0]
var exact := true
var last_hit := -1
var hit_point := Vector2.INF
var hitter := -1
var last_loss := 0
var breach := ""
var streak := 0
var streak_loss := 0
# Identifies the winning public appeal for the current decision only.
var last_speaker := -1
var private_trust := [0, 0, 0, 0, 0, 0, 0]


func _init(data := {}) -> void:
	if data.is_empty():
		for f in 7:
			words.append({"at": -1, "target": -1, "proof": 0, "trust": 0})
	else:
		words = data.words.duplicate(true)
		pact = data.pact.duplicate()
		exact = pact.get("proof", 0) == 0
		private_trust = data.private_trust.duplicate()


func save() -> Dictionary:
	return {"words": words.duplicate(true), "pact": pact.duplicate(), "private_trust": private_trust.duplicate()}


static func _ints(row, keys: Array) -> bool:
	if not row is Dictionary or row.size() != keys.size():
		return false
	for key in keys:
		if not row.get(key) is int:
			return false
	return true


static func valid(data, tick: int, human: int, lure_at := -1) -> bool:
	if not data is Dictionary or data.size() != 3 or not data.get("pact") is Dictionary:
		return false
	for key in ["words", "private_trust"]:
		if not data.get(key) is Array or data[key].size() != 7:
			return false
	for f in 7:
		var row = data.words[f]
		if not _ints(row, ["at", "target", "proof", "trust"]):
			return false
		if row.at < -1 or row.at > tick or row.target < -1 or row.target > PROTECT or row.target == f:
			return false
		if row.proof not in [-2, -1, 0, 1] or row.trust < -2 or row.trust > 2:
			return false
		if row.proof == -2 and (f != human or lure_at < 0 or row.at != lure_at or row.target == PROTECT):
			return false
		if (row.at == -1) != (row.target == -1) or (row.at == -1 and (row.trust != 0 or row.proof != 0)):
			return false
		if row.proof == -1 and (row.target != PROTECT or f == 0):
			return false
		var trust = data.private_trust[f]
		if not trust is int or trust < -2 or trust > 2 or (f == human and trust != 0):
			return false
	var p: Dictionary = data.pact
	if p.is_empty():
		return true
	var fields := ["partner", "foe", "at", "status", "proof"]
	if p.has("funded"):
		if p.funded not in [4, 8] or p.get("status") == DECLINED or human == 0:
			return false
		fields.append("funded")
	if p.has("shared"):
		if not p.shared is int or p.shared not in [2, 4] or p.get("foe") != 0 or p.get("funded") != 2 * p.shared:
			return false
		fields.append("shared")
	if not _ints(p, fields):
		return false
	return p.at >= 0 and p.at <= tick and p.partner >= 0 and p.partner < 7 and p.partner != human \
		and p.foe >= 0 and p.foe < 7 and p.foe not in [human, p.partner] and p.proof in [0, 1, 2, 3] \
		and p.status in [AGREED, DECLINED, BROKEN, FINISHED] and (p.status != DECLINED or p.proof == 0)


func speaking(f: int, tick: int) -> bool:
	return words[f].at >= 0 and tick < words[f].at + TERM


func announce(f: int, target: int, tick: int) -> bool:
	if target == f or target < 0 or target > PROTECT or speaking(f, tick):
		return false
	words[f] = {"target": target, "at": tick, "proof": 0, "trust": words[f].trust}
	return true


func statement(f: int) -> String:
	var t: int = words[f].target
	if t == -1:
		return "未表态"
	if t == PROTECT:
		return "召集护驾" if f == 0 else "护驾"
	return "讨伐" + GameConfig.faction_name(t)


func proof_label(f: int, tick: int) -> String:
	if words[f].proof or words[f].at < 0:
		return evidence(f)
	if not speaking(f, tick):
		return "到期未兑现"
	return "待命中%d秒" % ceili((words[f].at + TERM - tick) / float(MatchClock.TICKS_PER_SECOND))


func evidence(f: int) -> String:
	match words[f].proof:
		-2: return "转火失信"
		1: return "已践言"
		-1: return "反攻王城"
		_: return "待证" if words[f].at >= 0 else "—"


func remaining(tick: int) -> int:
	if pact.is_empty():
		return 0
	var duration := TERM if pact.status == AGREED else RETRY
	return maxi(0, pact.at + duration - tick)


# One private correspondence. Neither offers nor replies are written
# to the shared diplomacy state, public clues or war review.
func letter(viewer: int, human: int, tick: int) -> Dictionary:
	if remaining(tick) == 0 or viewer not in [human, pact.partner]:
		return {}
	return pact.duplicate()


func objection(court, me: int, partner: int, tick: int) -> String:
	if words[me].trust + private_trust[partner] < 0:
		return "上次失信，先兑现公开宣言。"
	if (court.targets[me] == partner and tick - court.times[me] < court.DURATION) \
			or (court.targets[partner] == me and tick - court.times[partner] < court.DURATION):
		return "双方还在交火，等集火结束再谈。"
	return ""


func offer(court, me: int, partner: int, foe: int, tick: int) -> void:
	var refuse: bool = court.conflicts(partner, me, foe) or not objection(court, me, partner, tick).is_empty()
	reply(partner, foe, tick, refuse)


func reply(partner: int, foe: int, tick: int, refuse: bool) -> void:
	losses = [0, 0]
	exact = true
	last_hit = -1
	hit_point = Vector2.INF
	hitter = -1
	last_loss = 0
	breach = ""
	streak = 0
	streak_loss = 0
	pact = {"partner": partner, "foe": foe, "at": tick, "status": DECLINED if refuse else AGREED, "proof": 0}


func maintain(main) -> void:
	if pact.is_empty() or pact.status != AGREED or remaining(main.match_tick) == 0:
		return
	var me: int = main.runtime.human_faction
	var d = main.runtime.diplomacy
	if not main._diplomacy_faction_alive(me) or not main._diplomacy_faction_alive(pact.partner) \
			or not main._diplomacy_faction_alive(pact.foe) or d.are_allies(me, pact.foe) or d.are_allies(pact.partner, pact.foe):
		pact.status = FINISHED
		pact.at = main.match_tick


func hit(court, me: int, attacker: int, victim: int, tick: int, loss := 0, point := Vector2.INF) -> void:
	if attacker < 0 or attacker >= 7 or victim < 0 or victim >= 7 or victim == attacker:
		return
	if court.targets[attacker] != victim or tick - court.times[attacker] >= court.DURATION:
		return
	if speaking(attacker, tick):
		var row: Dictionary = words[attacker]
		if attacker == me and row.at == court.lure_at and row.target != victim and row.proof != -2 and court.times[attacker] >= row.at:
			row.trust = maxi(-2, row.trust - 1)
			row.proof = -2
		elif row.target == PROTECT and victim == 0 and row.proof != -1:
			row.trust = maxi(-2, row.trust - 2)
			row.proof = -1
		elif row.proof == 0 and (row.target == victim or (row.target == PROTECT and court.sieges[victim] > 0)):
			row.trust = mini(2, row.trust + 1)
			row.proof = 1
	if remaining(tick) == 0 or pact.status != AGREED or attacker not in [me, pact.partner]:
		return
	var partner: int = pact.partner
	if victim in [me, partner]:
		break_pact(me, attacker, tick)
	elif victim == pact.foe:
		credit(me, attacker)
		record_loss(me, attacker, tick, loss, point)


func break_pact(me: int, breaker: int, tick: int) -> void:
	if pact.get("status") != AGREED:
		return
	pact.status = BROKEN
	pact.at = tick
	var partner: int = pact.partner
	if breaker == me:
		private_trust[partner] = maxi(-2, private_trust[partner] - 2)
	pact_broken.emit(breaker, partner, tick)


func record_loss(me: int, attacker: int, tick: int, loss: int, point := Vector2.INF) -> void:
	if loss <= 0:
		exact = false
		return
	losses[int(attacker != me)] += loss
	if last_hit < 0 or tick - last_hit > 2 * MatchClock.TICKS_PER_SECOND:
		streak = 0
		streak_loss = 0
	streak += 1
	streak_loss += loss
	last_loss = loss
	last_hit = tick
	hit_point = point
	hitter = attacker


func contribution(ended := false) -> String:
	if not pact.get("proof", 0):
		if not breach.is_empty():
			return breach + " · 未伤主炮"
		return "双方均未命中" if ended else "主炮尚未命中"
	if not exact:
		return ["", "我方命中", "对方命中", "双方命中"][pact.proof]
	var partner := GameConfig.faction_name(pact.partner)
	if losses[0] == 0 and breach == "我方破墙":
		return "我破墙 · %s −%d" % [partner, losses[1]]
	if losses[1] == 0 and breach == partner + "破墙":
		return "%s破墙 · 我 −%d" % [partner, losses[0]]
	return "我方 %d · %s %d" % [losses[0], partner, losses[1]]


func receipt(tick: int) -> String:
	if pact.is_empty() or pact.status == DECLINED:
		return ""
	var ended: bool = pact.status != AGREED or remaining(tick) == 0
	var status := "密约结束" if ended else "密约中"
	if pact.status == BROKEN:
		status = "密约破裂"
	var partner := GameConfig.faction_name(pact.partner)
	var result := contribution(ended)
	if pact.proof and exact:
		result = (breach + "  ·  " if not breach.is_empty() else "") + "伤害  我方 %d · %s %d" % [losses[0], partner, losses[1]]
	return "%s  ·  与%s攻%s  ·  %s" % [status, partner, GameConfig.faction_name(pact.foe), result]


func credit(me: int, attacker: int) -> void:
	if attacker == me and (pact.proof & 1) == 0:
		private_trust[pact.partner] = mini(2, private_trust[pact.partner] + 1)
	pact.proof |= 1 if attacker == me else 2


# Public persuasion is weaker than an active private commitment. The bot
# only queries its own objectives, never another seat's hidden role.
func suggested(court, rt, f: int, tick: int) -> int:
	last_speaker = -1
	var mail := letter(f, rt.human_faction, tick)
	if not mail.is_empty() and mail.status == AGREED and court._possible(rt, f, mail.foe):
		return mail.foe
	# Keep independent turns. A public accusation cannot redirect the whole
	# board on every volley, even if everyone believes the speaker.
	if (tick / court.RESET + f) % 2 != 0:
		return -1
	var best := -1
	var weight := 0
	for speaker in 7:
		if speaker == f or not speaking(speaker, tick) or rt.turret_roster.live_ids(speaker).is_empty():
			continue
		var row: Dictionary = words[speaker]
		var strategic: bool = court.ai_level == court.STRATEGIC
		if row.trust < 0 or (court.targets[speaker] == f and (not strategic or court._attacking(speaker, f, tick))):
			continue
		var id: int = row.target
		if id == PROTECT:
			if not court.protects(f):
				continue
			if strategic and (court._attacking(speaker, 0, tick) or court.owners.count(speaker) >= 2):
				continue
			id = -1
			for candidate in range(1, 7):
				if court.targets[candidate] != 0 or (strategic and not court._attacking(candidate, 0, tick)):
					continue
				if court._possible(rt, f, candidate):
					id = candidate
					break
		if id < 0 or not court._possible(rt, f, id) or court.conflicts(f, speaker, id):
			continue
		var committed := 0
		for gun in 7:
			if gun != f and court.targets[gun] == id and tick - court.times[gun] < court.RESET \
					and not rt.turrets[gun].is_destroyed:
				committed += 1
		if committed >= 3:
			continue
		var score: int = int(row.trust) + int(rt.diplomacy.are_allies(f, speaker)) + int(speaker == 0)
		if strategic and row.proof == 1:
			score += 1
		if speaker == rt.human_faction and court.luring(speaker, tick):
			score += 1
		# An unproven call can still persuade a neighbour of the accused.
		if f > 0 and id > 0 and posmod(id - f, 6) in [1, 5] and (tick / TERM + f) % 2 == 0:
			score += 1
		if court.targets[id] == f or (court.protects(f) and court.targets[id] == 0):
			score += 1
		if score > weight:
			last_speaker = speaker
			best = id
			weight = score
	return best
