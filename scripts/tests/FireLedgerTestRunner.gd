extends SceneTree

const P: int = WeaponRuleset.BulletType.PIERCING
const S: int = WeaponRuleset.BulletType.STANDARD
const H: int = WeaponRuleset.BulletType.HEAVY
var _checks: int = 0
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _check(value: bool, label: String) -> void:
	_checks += 1
	if not value:
		_failures += 1
		printerr("[FireLedgerTest] FAIL: " + label)


func _row(batch_id: int, type_id: int, cost_units: int, count: int) -> Dictionary:
	return {"batch_id": batch_id, "type_id": type_id, "cost_units": cost_units, "count": count}


func _run() -> void:
	_test_small_batches()
	_test_rejection()
	_test_independent_queue()
	_test_frozen_cost_and_refund()
	_test_locked_balance()
	print("[FireLedgerTest] %s (%d checks, %d failures)" % ["PASS" if _failures == 0 else "FAIL", _checks, _failures])
	quit(0 if _failures == 0 else 1)


func _test_small_batches() -> void:
	var ledger := FireLedger.new()
	var rules := WeaponRuleset.with_unlocked([P])
	var ordinary: int = 0
	var piercing: int = 0
	for i in range(20):
		var result: Dictionary = ledger.allocate(1, {P: 25}, rules)
		_check(result.get("ok", false), "small batch accepted")
		var queue: Array = result.get("rows", []).duplicate(true)
		_check(ledger.audit_pending(queue).get("ok", false), "independent queued allocation balances")
		for row in queue:
			if row.type_id == S:
				ordinary += int(row.count)
			elif row.type_id == P:
				piercing += int(row.count)
			_check(ledger.settle(row.batch_id, row.type_id, row.count, FireLedger.Outcome.FIRED), "shot receipt accepted")
		queue.clear()
		_check(ledger.audit_pending(queue).get("ok", false), "empty actual queue after firing")
	_check(ordinary == 15 and piercing == 1, "20 one-fire batches yield 15 ordinary and one piercing")
	_check(ledger.remaining_units() == 0 and ledger.snapshot().fired_units == 2000, "all 20 firepower consumed exactly")


func _test_rejection() -> void:
	var ledger := FireLedger.new()
	var rules := WeaponRuleset.with_unlocked([P, H])
	_check(ledger.allocate(1, {P: 25}, rules).get("ok", false), "seed nonempty balance")
	var before: Dictionary = ledger.snapshot()
	for bad in [{P: 75, H: 26}, {P: -1}, {P: 1.5}, {S: 25}, {"2": 25}, {99: 25}]:
		_check(not ledger.allocate(10, bad, rules).get("ok", false), "reject invalid shares")
		_check(ledger.snapshot() == before, "invalid allocation is atomic")
	_check(not ledger.allocate(1, {P: 25}, WeaponRuleset.classic()).get("ok", false), "reject locked type")
	_check(not ledger.allocate(0, {}, rules).get("ok", false), "reject zero input")
	_check(not ledger.allocate(-1, {}, rules).get("ok", false), "reject negative input")
	_check(not ledger.allocate(FireLedger.MAX_UNITS, {}, rules).get("ok", false), "reject unsafe arithmetic")
	_check(not ledger.allocate(1, {}, null).get("ok", false), "reject absent rules")
	rules.costs[P] = 0
	_check(not ledger.allocate(1, {P: 25}, rules).get("ok", false), "reject invalid cost before mutation")
	_check(ledger.snapshot() == before, "rejections preserve existing balance")


func _test_independent_queue() -> void:
	var ledger := FireLedger.new()
	var rules := WeaponRuleset.with_unlocked([P])
	var result: Dictionary = ledger.allocate(20, {P: 25}, rules)
	var batch_id: int = result.get("batch_id", 0)
	_check(batch_id > 0, "batch identity allocated")
	# Deliberately construct the fixture independently of ledger snapshot/rows.
	var queue: Array = [_row(batch_id, S, 100, 10), _row(batch_id, S, 100, 5), _row(batch_id, P, 500, 1)]
	_check(ledger.audit_pending(queue).get("pending_units", -1) == 2000, "two turret queues aggregate by commitment")
	_check(not ledger.audit_pending([]).get("ok", false), "missing queue cannot self-certify")
	var missing: Array = queue.duplicate(true)
	missing[0]["count"] = 9
	_check(not ledger.audit_pending(missing).get("ok", false), "missing shot detected")
	var duplicate: Array = queue.duplicate(true)
	duplicate.append(queue[2].duplicate())
	_check(not ledger.audit_pending(duplicate).get("ok", false), "duplicate commitment exceeds count")
	_check(not ledger.audit_pending([_row(batch_id, S, 100, 20)]).get("ok", false), "same total wrong type rejected")
	var wrong_cost: Array = queue.duplicate(true)
	wrong_cost[2]["cost_units"] = 400
	_check(not ledger.audit_pending(wrong_cost).get("ok", false), "wrong frozen cost rejected")
	var wrong_batch: Array = queue.duplicate(true)
	wrong_batch[2]["batch_id"] = batch_id + 1
	_check(not ledger.audit_pending(wrong_batch).get("ok", false), "wrong batch rejected")
	var before: Dictionary = ledger.snapshot()
	_check(not ledger.settle(batch_id, S, 16, FireLedger.Outcome.FIRED), "over-settlement rejected")
	_check(not ledger.settle(batch_id, H, 1, FireLedger.Outcome.LOST), "unknown type rejected")
	_check(ledger.snapshot() == before, "rejected receipt does not mutate")
	_check(ledger.settle(batch_id, S, 10, FireLedger.Outcome.FIRED), "accepted successful spawn count")
	_check(ledger.settle(batch_id, S, 5, FireLedger.Outcome.LOST), "accepted cancelled queue")
	_check(not ledger.settle(batch_id, S, 1, FireLedger.Outcome.FIRED), "exhausted commitment cannot settle again")
	_check(ledger.audit_pending([queue[2]]).get("pending_units", -1) == 500, "remaining actual queue balances")
	_check(ledger.settle(batch_id, P, 1, FireLedger.Outcome.FIRED), "special shot accepted")
	_check(ledger.audit_pending([]).get("ok", false), "final empty queue balances")
	_check(ledger.snapshot().fired_units == 1500 and ledger.snapshot().lost_units == 500, "fired and lost independent")


func _test_frozen_cost_and_refund() -> void:
	var ledger := FireLedger.new()
	var rules := WeaponRuleset.with_unlocked([P])
	var first: Dictionary = ledger.allocate(10, {P: 100}, rules)
	var a: int = first.get("batch_id", 0)
	rules.costs[P] = 4
	var second: Dictionary = ledger.allocate(4, {P: 100}, rules)
	var b: int = second.get("batch_id", 0)
	_check(a != b and b > 0, "new allocation has different identity")
	_check(ledger.audit_pending([_row(a, P, 500, 2), _row(b, P, 400, 1)]).get("ok", false), "old and new frozen cost coexist")
	_check(ledger.settle(a, P, 1, FireLedger.Outcome.FIRED), "old price fired")
	_check(ledger.settle(a, P, 1, FireLedger.Outcome.RETURNED), "old price returned")
	_check(ledger.snapshot().fired_units == 500 and ledger.remaining_units() == 500, "refund is original commitment cost")
	_check(ledger.audit_pending([_row(b, P, 400, 1)]).get("ok", false), "refund and outstanding queue balance")
	_check(ledger.settle(b, P, 1, FireLedger.Outcome.LOST), "new price lost")
	var third: Dictionary = ledger.allocate(1, {}, rules)
	var c: int = third.get("batch_id", 0)
	_check(ledger.audit_pending([_row(c, S, 100, 1), _row(c, P, 400, 1)]).get("ok", false), "typed refund can be redeemed at current cost")
	_check(ledger.remaining_units() == 100, "refund remainder retained")
	_check(ledger.settle(c, S, 1, FireLedger.Outcome.FIRED) and ledger.settle(c, P, 1, FireLedger.Outcome.FIRED), "settle reallocated batch")
	_check(ledger.audit_pending([]).get("ok", false), "cumulative refund equation holds")
	var state: Dictionary = ledger.snapshot()
	_check(state.input_units == 1500 and state.returned_units == 500 and state.converted_units == 1900, "refund counted once in allocation equation")
	_check(state.fired_units == 1000 and state.lost_units == 400, "frozen costs settle exactly")


func _test_locked_balance() -> void:
	var ledger := FireLedger.new()
	var rules := WeaponRuleset.with_unlocked([P])
	var result: Dictionary = ledger.allocate(4, {P: 100}, rules)
	_check(result.get("ok", false) and result.get("batch_id", -1) == 0, "subcost allocation creates no batch")
	_check(ledger.remaining_units() == 400, "typed carry persists")
	var ordinary: Dictionary = ledger.allocate(1, {}, WeaponRuleset.classic())
	var a: int = ordinary.get("batch_id", 0)
	_check(ledger.audit_pending([_row(a, S, 100, 1)]).get("ok", false), "locked special balance does not convert")
	_check(ledger.settle(a, S, 1, FireLedger.Outcome.FIRED), "ordinary settlement")
	var special: Dictionary = ledger.allocate(1, {P: 100}, rules)
	var b: int = special.get("batch_id", 0)
	_check(ledger.audit_pending([_row(b, P, 500, 1)]).get("ok", false), "unlock retains historical carry")
	var rows: Array = special.get("rows", [])
	if not rows.is_empty():
		rows[0]["count"] = 999
	_check(ledger.audit_pending([_row(b, P, 500, 1)]).get("ok", false), "returned rows cannot mutate ledger")
	var snapshot: Dictionary = ledger.snapshot()
	snapshot.open.clear()
	_check(ledger.audit_pending([_row(b, P, 500, 1)]).get("ok", false), "diagnostic snapshot cannot mutate ledger")
