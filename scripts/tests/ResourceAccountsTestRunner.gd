extends SceneTree

var _checks: int = 0
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _check(value: bool, label: String) -> void:
	_checks += 1
	if not value:
		_failures += 1
		printerr("[ResourceAccountsTest] FAIL: " + label)


func _run() -> void:
	_test_reserve()
	_test_blast()
	_test_construction()
	print("[ResourceAccountsTest] %s (%d checks, %d failures)" % ["PASS" if _failures == 0 else "FAIL", _checks, _failures])
	quit(0 if _failures == 0 else 1)


func _test_reserve() -> void:
	var r := ReserveEconomy.new(123)
	_check(r.convert_pending(3, 0) == 3 and r.balance(0) == 0, "small input does not divert")
	_check(r.convert_pending(1600, 0) == 1200 and r.balance(0) == 400, "quarter diverted at cap")
	_check(r.convert_pending(50, 0) == 50 and r.balance(0) == 400, "full reserve returns all pending")
	_check(r.convert_pending(400, 1) == 300 and r.balance(1) == 100, "faction independent")
	var before: Dictionary = r.snapshot()
	_check(r.convert_pending(100, -1) == 100 and r.convert_pending(-1, 0) == -1, "invalid conversion unchanged")
	_check(not r.try_buy_control_ball(2, true, func(): return true), "insufficient reserve")
	_check(not r.try_buy_control_ball(0, false, func(): return true), "blocked purchase")
	_check(not r.try_buy_control_ball(0, true, func(): return false), "failed effect refunded")
	_check(r.snapshot() == before, "rejected requests preserve account and RNG")
	var observations: Array = []
	var accepted: bool = r.try_buy_control_ball(0, true, func():
		observations.append(r.balance(0))
		observations.append(r.try_buy_control_ball(1, true, func(): return true))
		observations.append(r.convert_pending(400, 2))
		return true)
	_check(accepted and observations == [300, false, 400], "debit before callback and reentry denied")
	_check(r.balance(0) == 300 and r.balance(1) == 100 and r.balance(2) == 0, "only successful buyer charged")
	var half := ReserveEconomy.new(123, ReserveEconomy.PricePreset.HALF_PRICE)
	half.convert_pending(200, 0)
	_check(half.add_ball_cost() == 50 and half.lucky_blast_cost() == 100, "half-price preset isolated")
	_check(half.try_buy_control_ball(0, true, func(): return true) and half.balance(0) == 0 and r.add_ball_cost() == 100, "half-price does not affect standard account")


func _test_blast() -> void:
	var a := ReserveEconomy.new(456)
	var b := ReserveEconomy.new(456)
	a.convert_pending(1600, 0)
	b.convert_pending(1600, 0)
	var cells: Array = [Vector2i(5, 6), Vector2i(2, 3), Vector2i(3, 2)]
	var before: Dictionary = a.snapshot()
	_check(a.try_buy_lucky_blast(0, true, [], func(_c, _r): return 1) == 0, "empty eligible list does not draw")
	_check(a.try_buy_lucky_blast(0, true, [cells[0], cells[0]], func(_c, _r): return 1) == 0, "duplicate candidate rejected")
	_check(a.try_buy_lucky_blast(0, true, [Vector2i(-1, 0)], func(_c, _r): return 1) == 0, "negative candidate rejected")
	_check(a.try_buy_lucky_blast(0, true, cells, func(_c, _r): return 0) == 0, "unsuccessful blast returns zero")
	_check(a.snapshot() == before, "failed blast rolls back reserve and RNG")
	var aa: Array = []
	var bb: Array = []
	var reversed: Array = cells.duplicate()
	reversed.reverse()
	var applied_a: int = a.try_buy_lucky_blast(0, true, cells, func(center, radius):
		aa.append([center, radius])
		return 5)
	var applied_b: int = b.try_buy_lucky_blast(0, true, reversed, func(center, radius):
		bb.append([center, radius])
		return 5)
	_check(applied_a == 5 and applied_b == 5 and aa == bb, "candidate ordering cannot change blast draw")
	_check(aa.size() == 1 and cells.has(aa[0][0]) and aa[0][1] == 3, "radius and chosen center")
	_check(a.balance(0) == 200 and a.snapshot() == b.snapshot(), "one purchase commits exact price and RNG")


func _test_construction() -> void:
	var c := ConstructionState.new()
	var r := ReserveEconomy.new(123)
	for i in range(40):
		c.claim_multiplier_materials(0)
	_check(c.balance(0) == 400 and r.balance(0) == 0, "building account separate from reserve")
	for i in range(5):
		c.claim_multiplier_materials(1)
	_check(c.balance(1) == 50, "other faction has separate materials")
	_check(c.claim_multiplier_materials(0) == 0 and c.balance(0) == 400, "full construction balance grants nothing")
	_check(c.set_gate_enabled(0, true) and c.gate_enabled(0), "unbuilt faction can open materials gate")
	_check(not bool(c.plan_build(2, true).get("ok", true)), "cannot build without materials")
	_check(not bool(c.plan_build(0, false).get("ok", true)), "frozen or eliminated faction cannot build")
	var plan: Dictionary = c.plan_build(0, true)
	_check(bool(plan.get("ok", false)) and int(plan.get("cost", 0)) == 50, "plan accepts a funded build")
	_check(c.commit_build(0, 5), "successful build commits")
	_check(c.balance(0) == 350 and c.auxiliary_id(0) == 5, "debit and identity committed once")
	_check(not c.gate_enabled(0), "successful build closes materials gate")
	_check(not bool(c.plan_build(0, true).get("ok", true)), "one auxiliary per match")
	_check(not c.commit_build(1, 5) and c.balance(1) == 50 and c.auxiliary_id(1) == 0, "duplicate auxiliary ID rejected")
	_check(c.commit_build(1, 6) and c.balance(1) == 0, "other faction can build fresh ID")
	_check(c.auxiliary_cell(0, 10) == Vector2i(4, 4) and c.auxiliary_cell(3, 40) == Vector2i(34, 34), "prototype auxiliary positions")
	_check(c.auxiliary_cell(4, 40) == Vector2i(-1, -1) and c.auxiliary_cell(0, 4) == Vector2i(-1, -1), "invalid layout rejected")
