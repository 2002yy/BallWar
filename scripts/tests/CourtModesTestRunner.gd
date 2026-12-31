extends SceneTree

const P = preload("res://scripts/CourtPresets.gd")
var failures := 0
var checks := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	for i in 5:
		var full := P.Academy.advice(i,{"budget":5,"learned":[i]})
		if i < 3:
			full.evolved = true
		for id in range(-1,10):
			var code := P.encode(full,id)
			check(P.decode(code)=={"plan":full,"card":id},"round trip")
		for budget in range(1,6):
			for school in range(-1,5):
				var stats := {"budget":budget,"learned":[school]}
				var actual := P.preview(full,stats)
				check(P.Build.can_equip(actual,stats) and actual.style==full.style,"affordable")
				check(actual==(full if budget==5 and i==school else P.Academy.advice(i,stats)),"preview")
	for bad in ["","BW2-000000000","BW1-030020111","BW1-000000100","BW1-330000000","BW1-000000200","BW1-00000a000","BW1-0000000000"]:
		check(P.decode(bad).is_empty(),"reject "+bad)
	check(P.preview({"points":[3,1,1,0,0],"style":1},{"budget":2,"learned":[]}).is_empty(),"custom")
	_trial()
	_series()
	print("CourtModes ",checks," checks, ",failures," failures")
	quit(int(failures>0))


func _trial() -> void:
	const Trial = preload("res://scripts/CourtTrial.gd")
	var trial := Trial.new()
	check(FormalMatchConfig.validate(trial.config(1)).ok,"challenge config")
	for i in range(1,1200):
		trial.advance(i,2,false,true)
	check(not trial.advance(1199,2,false,true) and trial.held==1199,"duplicate")
	check(not trial.advance(1200,1,false,true) and trial.held==0 and trial.lost==1200,"reset")
	for t in range(1201,5401):
		trial.advance(t,3 if t>4200 else 1,false,true)
	check(trial.won and trial.best==1200 and trial.elapsed==5400,"deadline wins")
	check(trial.advance(5401,0,true,false) and trial.elapsed==5400,"idempotent")
	trial = Trial.new()
	check(trial.advance(5400,1,false,true) and not trial.won,"timeout")
	check(Trial.new().advance(1,0,true,true),"early end")
	check(Trial.new().advance(1,0,false,false),"elimination")


func _series() -> void:
	const Trial = preload("res://scripts/CourtTrial.gd")
	for path in ["WW","LL","WLW","WLL","LWW","LWL"]:
		var series := Trial.Series.new()
		for i in path.length():
			check(not series.finished(),"live")
			if i>0:
				check(series.choose(1) and not series.choose(2),"single supply")
			var config := Trial.new(series).config(1)
			check(FormalMatchConfig.validate(config).ok and config.seed==Trial.Series.SEEDS[i],"round config")
			series.settle(path[i]=="W")
			check(series.supply==0,"one round only")
		series.settle(false)
		check(series.finished() and series.record==path and not series.choose(1),"two decisions end series")
