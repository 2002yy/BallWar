extends "lan_client.gd"
## Isolated client. Run via --main-pack with the same scripts as a LAN session.
var checks := 0
var failures := 0
var hits := []


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)


func _initialize() -> void:
	call_deferred("_exercise")


func _process(_delta: float) -> bool:
	return false


func _select(index: int) -> void:
	selected = index


func _exercise() -> void:
	# This fixture skips the normal lobby and therefore never mounts the panels.
	for panel in [plate,mail,intel,results.tableau,results,overlay,shots]:
		panel.free()
	root.content_scale_size = Vector2i(1120,720)
	root_ui.size = Vector2(1120,720)
	root.add_child(root_ui)
	root_ui.gui_input.connect(_map_input)
	field.configure(72,"hexagon_6",7,MapRules.ROYAL_COURT)
	field.mount(root_ui)
	var specs := MapRules.wall_specs(MapRules.ROYAL_COURT,72)
	var walls := FortressTerrain.new(72,9,false,[],specs,"hexagon_6")
	field.attach_fortress(walls)
	_check(field.atlas != null,"siege atlas not loaded")
	_check(field.to_global(Vector2(324,324)).is_equal_approx(Vector2(352,360)),"centre moved")
	_check(field.to_global(Vector2(648,648)).is_equal_approx(Vector2(694,702)),"panel clearance")
	data = {"seat":0}
	for f in 7:
		var gun := Siege.Gun.new()
		var point := Vector2(324,324)
		if f != 0:
			point += Vector2.from_angle((f-1)*TAU/6)*252
		gun.setup(f,point,field,null)
		field.add_child(gun)
		gun.set_physics_process(false)
		guns.append(gun)
	await process_frame
	for i in 10:
		selected = -1
		var screen := field.to_global(_point(i))
		# Click just inside the far rim, where an unscaled hit test would miss.
		_click(screen + (screen-Vector2(352,360)).normalized()*30)
		_check(selected == i,"selection at outer rim %d"%i)
		if i >= 7:
			selected = -1
			_click(field.to_global(GateArt.gate_sprite(_point(i),27).get_center()))
			_check(selected == i,"arch %d"%i)
	selected = -1
	_click(Vector2(705,360))
	_check(selected == -1,"right panel should be outside map")
	walls.wall_damaged.connect(func(id,hp): hits.append([id,hp]))
	walls.wall_destroyed.connect(func(id): hits.append([id,0]))
	var health := walls.export_wall_health()
	var index := -1
	for i in health.size():
		if walls.is_wall_breakable(i+1):
			index = i
			break
	_check(index >= 0,"missing gate wall")
	health[index] = 2
	field.sync_walls(health,false)
	_check(hits.is_empty() and walls.wall_hp(index+1)==2,"catch-up replayed an impact")
	health[index] = 1
	field.sync_walls(health,true)
	field.sync_walls(health,true)
	_check(hits == [[index+1,1]],"duplicate or missing damage")
	health[index] = 0
	field.sync_walls(health,true)
	field.sync_walls(health,true)
	_check(hits == [[index+1,1],[index+1,0]],"duplicate or missing breach")
	_check(walls.export_wall_health()==health,"renderer changed snapshot health")
	field.sync_walls([1],true)
	_check(walls.export_wall_health()==health and hits.size()==2,"bad snapshot accepted")
	print("LAN siege checks=%d failures=%d"%[checks,failures])
	quit(1 if failures else 0)
