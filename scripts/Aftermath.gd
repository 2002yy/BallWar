extends RefCounted

# Only two contributing signatories can negotiate. Relief retains its separate
# contract. The common enemy must already be eliminated, never a living donor.
const WINDOW := 600
const SHARE := 0
const GIVE := 1
const PRESS := 2
const CAP := 12
const KEYS := ["a", "b", "foe", "start", "first", "second"]


static func valid(rows, count: int, tick := -1, alive := []) -> bool:
	if not rows is Array or rows.size() > count / 2 or (not rows.is_empty() and count not in [6, 7, 8]):
		return false
	var used := {}
	var victims := {}
	for row in rows:
		if not row is Dictionary or row.size() != KEYS.size():
			return false
		for key in KEYS:
			if not row.get(key) is int or row[key] < 0:
				return false
		if row.a >= count or row.b >= count or row.foe >= count or row.start > 1000000000 \
				or row.first > PRESS or row.second > PRESS or row.a == row.b or row.foe in [row.a, row.b] \
				or used.has(row.a) or used.has(row.b) or victims.has(row.foe):
			return false
		if tick >= 0 and (row.start > tick or tick - row.start >= WINDOW or not alive[row.a] \
				or not alive[row.b] or alive[row.foe] or alive.count(true) <= 2):
			return false
		used[row.a] = true
		used[row.b] = true
		victims[row.foe] = true
	return true


static func find_for(d, side: int) -> Dictionary:
	for row in d.talks:
		if side in [row.a, row.b]:
			return row
	return {}


static func _bid(rt, side: int, other: int) -> int:
	var d = rt.diplomacy
	var trust: int = d.goodwill[side][other]
	var trait_id: int = rt.ai_state.personality[side]
	if trust < 0:
		return PRESS
	if trust > 0 and (trait_id == FactionAIState.Personality.ECONOMY or d.supplied[other]):
		return GIVE
	if trust == 0 and (d.joint[side].damage > d.joint[other].damage * 2 \
			or (trait_id == FactionAIState.Personality.ASSAULT and d.joint[side].damage >= d.joint[other].damage)):
		return PRESS
	return SHARE


static func begin(main, side: int, report: Dictionary) -> void:
	var rt = main.runtime
	var d = rt.diplomacy
	var partner: int = report.partner
	if not report.joint_kill or side not in report.attackers or partner not in report.attackers \
			or main._diplomacy_live_count() <= 2 or not find_for(d, side).is_empty() or not find_for(d, partner).is_empty():
		return
	var a := partner if partner == rt.human_faction else side
	var b := side if a == partner else partner
	var row := {"a": a, "b": b, "foe": report.objective, "start": main.match_tick,
		"first": _bid(rt, a, b), "second": _bid(rt, b, a)}
	var land := borders(main, row)
	if not land[0].is_empty() and not land[1].is_empty():
		d.talks.append(row)


static func borders(main, row: Dictionary) -> Array:
	return [main._diplomacy_border_cells(row.foe, row.a), main._diplomacy_border_cells(row.foe, row.b)]


static func quote(row: Dictionary, choice: int, land: Array) -> Dictionary:
	var rival: int = row.second
	var conflict := choice == PRESS and rival == PRESS
	# Matched bids split evenly. Opposite bids make the largest concession.
	var share: int = [[6, 9, 3], [3, 6, 1], [9, 11, 0]][choice][rival]
	var target := [share, CAP - share]
	var cells := [[], []]
	var used := {}
	if not conflict:
		# Prefer non-overlapping cells, then alternate for contested ones.
		for i in 2:
			for cell in land[i]:
				if cells[i].size() >= target[i]:
					break
				if not land[1 - i].has(cell):
					cells[i].append(cell)
					used[cell] = true
		for turn in CAP * 2:
			var i := turn % 2
			if cells[i].size() < target[i]:
				for cell in land[i]:
					if not used.has(cell):
						cells[i].append(cell)
						used[cell] = true
						break
	return {"cells": cells, "conflict": conflict, "choice": choice}


static func _trust(choice: int) -> int:
	return [0, 1, -2][choice]


static func _settle(main, row: Dictionary, deal: Dictionary) -> void:
	var rt = main.runtime
	var d = rt.diplomacy
	d.talks.erase(row)
	var field = rt.battlefield
	var own: int = field.transfer_cells(deal.cells[0], row.foe, row.a)
	var other: int = field.transfer_cells(deal.cells[1], row.foe, row.b)
	if own > 0 or other > 0 or deal.conflict:
		d.remember(row.b, row.a, _trust(deal.choice))
		d.remember(row.a, row.b, _trust(row.second))
	var label := "%s得%d格 · %s得%d格" % [GameConfig.faction_name(row.a), own, GameConfig.faction_name(row.b), other]
	if deal.conflict:
		label = "%s与%s争抢，双方空手而归" % [GameConfig.faction_name(row.a), GameConfig.faction_name(row.b)]
	main._war_review_record("diplomacy", row.a, "settlement", row.b,
		{"phase": "settlement", "partner": row.b, "objective": row.foe, "cells": own,
		"other_cells": other, "choice": deal.choice, "demand": row.second, "outcome": label})
	if row.a == rt.human_faction:
		main._show_center_banner("谈判破裂" if deal.conflict else "边境划分", label, Color("#ffd48a"), true)
		main._confirm_player_action(row.a, int(FactionAIState.Controller.HUMAN), "战后")


static func choose(main, side: int, choice: int, expected: Dictionary) -> bool:
	if choice not in [SHARE, GIVE, PRESS] or not preload("res://scripts/FieldOrders.gd").allowed(main, side):
		return false
	var row := find_for(main.runtime.diplomacy, side)
	if row.is_empty() or row.a != side or main.match_tick >= row.start + WINDOW:
		return false
	var deal := quote(row, choice, borders(main, row))
	if expected.get("start") != row.start or expected.get("foe") != row.foe or expected.get("deal") != deal:
		return false
	_settle(main, row, deal)
	return true


static func tick(main) -> void:
	var rt = main.runtime
	for row in rt.diplomacy.talks.duplicate():
		var human: bool = row.a == rt.human_faction
		if main.match_tick - row.start >= (WINDOW if human else 180):
			_settle(main, row, quote(row, SHARE if human else row.first, borders(main, row)))
