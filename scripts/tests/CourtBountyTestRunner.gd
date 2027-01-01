extends SceneTree

const Raid = preload("res://scripts/CourtBounty.gd")
const Trial = preload("res://scripts/CourtTrial.gd")
var t := TestAssert.new()


func _initialize() -> void:
	var raid := Raid.new()
	t.that(FormalMatchConfig.validate(raid.config(1)).ok, "fixed seat and seed")
	t.eq(raid.config(1), Trial.new().config(1), "same borrowed loadout")
	raid.hit(1, 3, 10)
	raid.hit(2, 1, -1)
	t.eq(raid.total(), 0, "third parties and negative losses")
	raid.hit(2, 3, 50)
	raid.hit(2, 3, 10)
	t.eq(raid.total(), 20, "one target cannot win")
	raid.withdraw()
	t.eq(raid.leaving, -1, "insufficient gold")
	raid.hit(2, 0, 6)
	t.eq(raid.total(), 32, "royal bounty")
	raid.advance(3360, 0, false, true)
	t.that(raid.can_leave(), "last possible launch")
	raid.withdraw()
	raid.hit(2, 1, 9)
	raid.hit(1, 2, 14)
	t.eq(raid.total(), 32, "haul locked")
	for tick in range(3361, 3600):
		t.that(not raid.advance(tick, 0, false, true), "must survive all four seconds")
	raid.withdraw()
	t.eq(raid.leaving, 3360, "cannot restart escape")
	var saved := {"bounty":raid.snapshot(), "formal_state":{"initial_config":raid.config(1)}, "match_tick":3599}
	var restored := Raid.new()
	t.that(restored.restore(saved), "continue during escape")
	t.that(restored.advance(3600, 0, false, true) and restored.won, "deadline success")
	restored.hit(1, 2, 1)
	t.that(restored.advance(3601, 0, true, false) and restored.won and restored.damage == 14, "finality")
	for loss in ["damage", "death", "early"]:
		var r := Raid.new()
		t.that(r.restore(saved), "load at deadline")
		if loss == "damage":
			r.hit(3, 2, 1)
		t.that(r.advance(3600, 0, loss == "early", loss != "death") and not r.won, "failure before escape " + loss)
	for invalid in [{"version":2}, {"damage":15}, {"damage":0.5}, {"elapsed":3600}, {"leaving":3361},
			{"haul":[0]}, {"haul":[0,20,20,0,0,0,0]}, {"haul":[21,20,0,0,0,0,0]}, {"haul":[0,0,0,0,0,0,0]}]:
		var bad := saved.duplicate(true)
		bad.bounty.merge(invalid, true)
		t.that(not Raid.new().restore(bad), "reject " + str(invalid))
	t.that(not Raid.new().restore({}) and not Raid.new().restore({"formal_state":saved.formal_state}), "not a regular slot")
	var late := Raid.new()
	late.hit(2, 0, 15)
	late.hit(2, 1, 14)
	late.advance(3361, 0, false, true)
	t.that(not late.can_leave(), "too late")
	t.that(late.advance(3600, 0, false, true) and not late.won, "gold alone is not a win")
	t.report("CourtBountyTest")
	quit(0 if t.failures.is_empty() else 1)
