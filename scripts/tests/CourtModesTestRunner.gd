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
	print("CourtModes ",checks," checks, ",failures," failures")
	quit(int(failures>0))
