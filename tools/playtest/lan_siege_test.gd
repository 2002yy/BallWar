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
	for panel in [sound,negotiation,plate,mail,intel,results.tableau,results.history,results,overlay,shots]:
		panel.free()
	root.content_scale_size = Vector2i(1120,720)
	RenderingServer.set_default_clear_color(Mech.BG_DEEP)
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
		gun.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		var point := Vector2(324,324)
		if f != 0:
			point += Vector2.from_angle((f-1)*TAU/6)*252
		gun.setup(f,point,field,null)
		field.add_child(gun)
		gun.set_physics_process(false)
		var bar := gun.get_node("HealthOverlay")
		bar.set_process(false)
		bar.position = gun.global_position
		bar.scale = field.scale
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
	var fx := field.effects
	_check(fx.pool.is_empty(),"wall restoration emitted fire")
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
	_advance_shots([[0,10,10,1,0,7]],0,0)
	_advance_shots([[0,30,10,1,0,7]],6,100)
	_check(_motion_point(motion[7],150)==Vector2(20,10),"intermediate position")
	_check(_motion_point(motion[7],300)==Vector2(30,10),"no overshoot")
	_advance_shots([[0,15,10,1,3142,7]],6,200)
	_check(_motion_point(motion[7],200)==Vector2(15,10),"rebound cut a corner")
	_advance_shots([[0,8,10,1,3142,7]],0,300)
	_check(_motion_point(motion[7],300)==Vector2(8,10),"reconnect streak")
	_advance_shots([],6,400)
	_check(motion.is_empty(),"ghost bullet")
	await _effects(fx)
	print("LAN siege checks=%d failures=%d"%[checks,failures])
	quit(1 if failures else 0)


func _effects(fx: Siege.Blast) -> void:
	var kinds := Siege.Blast.Kind
	var low := Siege.Style.low_effect()
	if not low:
		_check(fx.kinds == [kinds.HIT,kinds.BREACH],"wall hit or breach replayed")
	var row := {"gun":[576,324,0,0,0],"health":5,"alive":true}
	field.sync_gun(guns[1],row,false)
	row.health = 3
	field.sync_gun(guns[1],row,true)
	field.sync_gun(guns[1],row,true)
	row.gun = [324,324,0,0,0]
	row.health = 0
	row.alive = false
	field.sync_gun(guns[0],row,true)
	field.sync_gun(guns[0],row,true)
	for gun in guns:
		gun.get_node("HealthOverlay").queue_redraw()
	fx.burst(Vector2(450,342),kinds.CAPTURE)
	if low:
		_check(fx.pool.is_empty() and not fx.is_processing(),"low effects enabled fire")
		return
	_check(fx.kinds == [kinds.HIT,kinds.BREACH,kinds.HIT,kinds.WRECK,kinds.CAPTURE],"duplicate gun impact")
	if DisplayServer.get_name() != "headless" and OS.has_environment("BALLWAR_COUNCIL"):
		# Fixed client animation time for GPU inspection, separate from live matches.
		var elapsed := 0
		for ms in [60,160,360,640,900]:
			fx._process((ms-elapsed)/1000.)
			fx.set_process(false)
			elapsed = ms
			await RenderingServer.frame_post_draw
			var file := OS.get_environment("BALLWAR_COUNCIL").path_join("burst-%03d.png"%ms)
			_check(root.get_texture().get_image().save_png(file)==OK,"failed to save blast")
	fx._process(1.)
	_check(not fx.is_processing() and fx.pool.all(func(item):return not item.visible),"expired blast")
	for i in 25:
		fx.burst(Vector2.ZERO,kinds.CAPTURE)
	fx.burst(Vector2.ONE,kinds.WRECK)
	_check(fx.pool.size()==fx.LIMIT and fx.kinds.has(kinds.WRECK),"cap or priority")
	fx._process(1.)
	fx.burst(Vector2.ZERO,kinds.HIT)
	_check(fx.pool.size()==fx.LIMIT and fx.pool[0].visible,"expired slot not reused")
	fx._process(1.)
	field.sync_gun(guns[1],row,false)
	_check(not fx.is_processing(),"offline destruction replayed")
