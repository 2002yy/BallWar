extends SceneTree
## A read-only renderer. No simulation, deck, RNG or match save on this side.
const Glass = preload("res://scripts/ui/CourtGlass.gd")
const Mech = preload("res://scripts/ui/MechTheme.gd")
const GateArt = preload("res://scripts/render/CourtArt.gd")
const Ink = preload("res://scripts/render/BulletRenderer.gd")
const GATES := ["甲门", "乙门", "丙门"]
const GOLD := Color("#ffdc95")
const MINT := Color("#90ecdb")
const MUTED := Color("#adbfce")
const PANEL := Vector2(704, 18)
var invite: Dictionary
var tcp: StreamPeerTCP
var tls: StreamPeerTLS
var trust := X509Certificate.new()
var buffer := PackedByteArray()
var root_ui := Control.new()
var field := Battlefield.new()
var guns := []
var badges := []
var gates := []
var choices := []
var identity: Label
var mission: Label
var clock: Label
var hint: Label
var link: Label
var focus: Button
var declare: Button
var selected := -1
var data := {}
var authenticated := false
var last_frame := 0
var last_ping := 0
var reconnect := 0
var last_ack := 0
var last_send := -1000
var probe := OS.get_environment("BW_PROBE")
var tested := 0
var captured := false
var status_file := OS.get_environment("BW_STATUS")
var previous_status := ""
var close_file := OS.get_environment("BW_CLOSE")
var stopped := false
var interruption := false
var recovered := false
var overlay := Node2D.new()
var shots := Node2D.new()


func _initialize() -> void:
	call_deferred("_open")


func _label(pos: Vector2, width: float, size: int, tint: Color, center := false) -> Label:
	var lbl := Label.new()
	lbl.position = pos
	lbl.size = Vector2(width, size+10)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if center else HORIZONTAL_ALIGNMENT_LEFT
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", size)
	lbl.add_theme_color_override("font_color", tint)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_ui.add_child(lbl)
	return lbl


func _button(rect: Rect2, text: String, callback: Callable, primary := false) -> Button:
	var btn := Button.new()
	btn.theme_type_variation = &"PrimaryButton" if primary else &"SecondaryButton"
	btn.text = text
	btn.position = rect.position
	btn.size = rect.size
	btn.add_theme_font_size_override("font_size", 16)
	btn.pressed.connect(callback)
	root_ui.add_child(btn)
	return btn


func _open() -> void:
	invite = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("BW_TICKET")))
	if trust.load_from_string(invite.certificate) != OK:
		quit(1)
		return
	root.title = "领土战争 · 正在连接王城"
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	root.content_scale_size = Vector2i(1120,720)
	if OS.has_environment("BW_TILE"):
		var screen := DisplayServer.screen_get_usable_rect()
		var width := mini(1120, mini(screen.size.x/2-16, (screen.size.y-56)*1120/720))
		root.size = Vector2i(width,width*720/1120)
		root.position = screen.get_center()-Vector2i(width+8,root.size.y/2) + Vector2i((width+16)*int(OS.get_environment("BW_TILE")),0)
	root_ui.theme = Mech.build()
	root_ui.size = Vector2(1120,720)
	root.add_child(root_ui)
	root_ui.gui_input.connect(_map_input)
	var back := ColorRect.new()
	back.color = Mech.BG_DEEP
	back.size = root_ui.size
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_ui.add_child(back)
	var plate := Glass.new()
	root_ui.add_child(plate)
	plate.fit(Rect2(PANEL, Vector2(398,684)), Glass.CRYSTAL)
	field.configure(72, "hexagon_6", 7, MapRules.ROYAL_COURT)
	field.visible = false
	field.position = Vector2(28,36)
	root_ui.add_child(field)
	var specs := MapRules.wall_specs(MapRules.ROYAL_COURT,72)
	field.attach_fortress(FortressTerrain.new(72,9,false,[],specs,"hexagon_6"))
	field.add_child(overlay)
	overlay.z_index = 12
	overlay.draw.connect(_draw_markers)
	field.add_child(shots)
	shots.z_index = 30
	shots.draw.connect(_draw_shots)
	for f in 7:
		var gun := Turret.new()
		gun.setup(f, Vector2.ZERO, field, null)
		field.add_child(gun)
		gun.set_physics_process(false)
		gun.get_node("HealthOverlay").set_process(false)
		guns.append(gun)
		var label := _label(Vector2.ZERO, 108, 15, Color.WHITE, true)
		label.z_index = 40
		label.add_theme_constant_override("outline_size",5)
		label.add_theme_color_override("font_outline_color",Mech.BG_DEEP)
		badges.append(label)
		var column := f%2
		var row := f/2
		choices.append(_button(Rect2(728+column*180,219+row*49,170,42),"",_select.bind(f)))
	identity = _label(Vector2(728,42),260,25,GOLD)
	clock = _label(Vector2(992,44),90,21,Color.WHITE,true)
	mission = _label(Vector2(728,86),350,18,Color.WHITE)
	link = _label(Vector2(728,129),350,15,MINT)
	link.text = "正在加入王城…"
	_label(Vector2(728,174),340,17,MUTED).text = "选择炮塔或门楼  ·  也可直接点地图"
	for i in 3:
		var gate_name := _label(field.position + _point(7+i) - Vector2(28,77),56,16,GOLD,true)
		gate_name.text = GATES[i]
		gate_name.z_index = 40
		gate_name.add_theme_constant_override("outline_size",5)
		gate_name.add_theme_color_override("font_outline_color",Mech.BG_DEEP)
		gates.append(_button(Rect2(728+119*i,431,112,61),GATES[i],_select.bind(7+i)))
	hint = _label(Vector2(728,506),350,16,MINT)
	focus = _button(Rect2(728,551,350,52),"集火",_command.bind("focus"),true)
	declare = _button(Rect2(728,619,350,49),"公开宣言",_command.bind("say"))
	_disable()
	root.close_requested.connect(quit)
	_connect_room()


func _disable() -> void:
	for b in choices+gates+[focus,declare]:
		b.disabled = true


func _connect_room() -> void:
	tcp = StreamPeerTCP.new()
	tls = StreamPeerTLS.new()
	authenticated = false
	buffer.clear()
	last_frame = Time.get_ticks_msec()
	if tcp.connect_to_host(invite.host, int(invite.port)) != OK:
		_lost()


func _status(value: String) -> void:
	if status_file.is_empty() or previous_status == value:
		return
	var file := FileAccess.open(status_file, FileAccess.WRITE)
	if file:
		file.store_string(value)
		file.close()
		previous_status = value


func _lost() -> void:
	_status("offline")
	tcp.disconnect_from_host()
	tcp = null
	_disable()
	link.text = "连接中断 · 正在重连，离线 6 秒后托管"
	reconnect = Time.get_ticks_msec()+1600


func _send(value) -> void:
	if tls.put_data((JSON.stringify(value)+"\n").to_utf8_buffer()) != OK:
		_lost()


func _process(_delta: float) -> bool:
	if not close_file.is_empty() and FileAccess.file_exists(close_file):
		return true
	if not probe.is_empty() and FileAccess.file_exists(probe.path_join("stop")):
		return true
	if stopped or not is_instance_valid(link):
		return false
	var now := Time.get_ticks_msec()
	if tcp == null:
		if now >= reconnect:
			_connect_room()
		return false
	tcp.poll()
	if now-last_frame > 5500 or tcp.get_status() in [StreamPeerTCP.STATUS_ERROR,StreamPeerTCP.STATUS_NONE]:
		_lost()
		return false
	if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	if tls.get_status() == StreamPeerTLS.STATUS_DISCONNECTED:
		tcp.set_no_delay(true)
		if tls.connect_to_stream(tcp,"room.ballwar.test",TLSOptions.client(trust)) != OK:
			_lost()
			return false
	tls.poll()
	if tls.get_status() == StreamPeerTLS.STATUS_HANDSHAKING:
		return false
	if tls.get_status() != StreamPeerTLS.STATUS_CONNECTED:
		_lost()
		return false
	if not authenticated:
		authenticated = true
		last_ping = now
		_send(["court-1",invite.token])
		return false
	if now-last_ping > 1600:
		last_ping = now
		_send("ping")
		return false
	var n := tls.get_available_bytes()
	if n > 0:
		var read := tls.get_data(n)
		if read[0] != OK or n + buffer.size() > 524288:
			_lost()
			return false
		buffer.append_array(read[1])
	var end := buffer.find(10)
	while end >= 0:
		var msg = JSON.parse_string(buffer.slice(0,end).get_string_from_utf8())
		buffer = buffer.slice(end+1)
		last_frame = now
		if msg.has("closed"):
			_status("closed")
			_disable()
			stopped = true
			link.text = "房间已关闭"
			hint.text = "关闭战场窗口，返回大厅"
			tcp.disconnect_from_host()
			break
		elif msg.has("error"):
			hint.text = msg.error
		else:
			_render(msg)
			if tcp == null or stopped:
				break
		end = buffer.find(10)
	return false


func _name(i: int) -> String:
	if i < 0:
		return "中立"
	return GATES[i-7] if i >= 7 else data.public.seats[i].name


func _select(index: int) -> void:
	if data.is_empty() or stopped or tcp == null or not data.public.started:
		return
	if index == int(data.seat) or not data.public.seats[int(data.seat)].alive:
		return
	if index < 7 and not data.public.seats[index].alive:
		return
	selected = index
	hint.text = "已选  ·  "+_name(index)
	_actions()
	overlay.queue_redraw()


func _command(kind: String) -> void:
	if data.is_empty() or stopped or tcp == null or Time.get_ticks_msec()-last_send < 120:
		return
	var target := selected if kind == "focus" or selected in range(7) else 7
	if target < 0 or not target in data.options[kind]:
		return
	last_send = Time.get_ticks_msec()
	_send([int(data.public.tick),kind,int(target)])


func _map_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not data.is_empty():
		var pos: Vector2 = event.position - field.position
		for i in 10:
			if pos.distance_to(_point(i)) < 32 or (i >= 7 and GateArt.gate_sprite(_point(i), 27).has_point(pos)):
				_select(i)
				root_ui.accept_event()
				return


func _point(i: int) -> Vector2:
	return guns[i].position if i < 7 else Rect2(MapRules.COURT_GATES[i-7]).get_center()*9


func _actions() -> void:
	var me: int = data.seat
	var remain: int = data.public.seats[me].remaining
	focus.disabled = selected < 0 or not selected in data.options.focus
	focus.text = "集火冷却  ·  %d 秒" % ceili(remain/60.0) if remain > 0 else ("集火  ·  "+_name(selected) if selected >= 0 else "请选择集火目标")
	var call := selected if selected in range(7) else 7
	declare.disabled = not call in data.options.say
	declare.text = ("公开讨伐  ·  "+_name(call) if call != 7 else "公开护驾") if not declare.disabled else "宣言生效中"


func _render(msg: Dictionary) -> void:
	_status("finished" if msg.public.finished else "live")
	var first := data.is_empty()
	# Godot JSON parses numbers as floats. Array.has requires matching types.
	for kind in ["focus", "say"]:
		msg.options[kind] = msg.options[kind].map(func(v): return int(v))
	data = msg
	var state: Dictionary = msg.public
	var me: int = msg.seat
	if first:
		GameConfig.set_palette_by_name(state.palette)
		field.local_player = me
		field.visible = true
		root.title = "领土战争 · 七方王城 · "+_name(me)
		identity.text = _name(me)+"  /  "+msg.role
		identity.add_theme_color_override("font_color", GameConfig.faction_color(me).lightened(.28))
		mission.text = msg.mission
		hint.text = "点选目标，再下达集火令"
	var seconds := int(state.tick)/60
	clock.text = "%02d:%02d"%[seconds/60,seconds%60]
	link.text = "两席在线  ·  主机同步中" if msg.online.size()==2 else ("等待另一位玩家加入" if not state.started else "另一席离线  ·  6 秒后自动托管")
	for f in 7:
		var row: Dictionary = state.seats[f]
		var gun = guns[f]
		gun.position = Vector2(row.gun[0],row.gun[1])
		gun.rotation = row.gun[2]
		gun.muzzle_flash = row.gun[3]
		gun.damage_flash = row.gun[4]
		gun.health = int(row.health)
		gun.is_destroyed = not row.alive
		gun.queue_redraw()
		gun.get_node("HealthOverlay").position = gun.global_position
		gun.get_node("HealthOverlay").queue_redraw()
		var call: String = row.call
		var label := "我方" if f==me else _name(f)
		badges[f].text = label+(" · "+str(int(row.health)) if row.alive else " · 败")
		badges[f].position = field.position + gun.position - Vector2(54,50)
		choices[f].disabled = not row.alive or f==me
		choices[f].text = label+"  "+(call if call!="" else ("待命" if row.last<0 or row.remaining<=360 else "攻"+_name(row.last))) if row.alive else label+"  "+row.role
		choices[f].add_theme_color_override("font_color", GameConfig.faction_color(f).lightened(.4))
	for i in 3:
		gates[i].disabled = false
		gates[i].text = GATES[i]+"\n"+_name(state.gates[i])
	for x in 72:
		for y in 72:
			var owner: int = state.land.unicode_at(x*72+y)-65
			if first or field.owners[x][y] != owner:
				field.owners[x][y] = owner
				field._paint_cached_cell(Vector2i(x,y), owner)
	field.flush_visual_update()
	var hp := []
	for v in state.walls:
		hp.append(int(v))
	if field.fortress.restore_wall_health(hp):
		field.fortress_renderer.queue_redraw()
	overlay.queue_redraw()
	shots.queue_redraw()
	if msg.ack != null and int(msg.ack[0]) > last_ack:
		last_ack = int(msg.ack[0])
		hint.text = ("集火令已下达  ·  "+_name(msg.ack[4]) if msg.ack[3]=="focus" else "宣言已发布") if msg.ack[1] else "目标已经失效"
	_actions()
	if not state.started or state.finished or not state.seats[me].alive:
		_disable()
	if state.finished:
		link.text = state.result
		hint.text = "对局结束  ·  关闭窗口离开"
		for f in 7:
			choices[f].text = _name(f)+"  "+state.seats[f].role
		stopped = true
		tcp.disconnect_from_host()
	elif not state.seats[me].alive:
		hint.text = "我方已出局  ·  正在观战"
	if probe != "" and state.started:
		_test_input(me,state)


func _test_input(me: int, state: Dictionary) -> void:
	if tested == 0 and state.tick >= 180 and state.tick < 600:
		tested = 1
		_click(field.position + _point(2 if me==0 else 0))
		_click(focus.get_rect().get_center())
	elif tested == 1 and state.tick >= 300:
		tested = 2
		_click(declare.get_rect().get_center())
	if not captured and state.tick > 420:
		captured = true
		_capture("live")
	if me == 2 and state.tick > 720 and not interruption:
		interruption = true
		_lost()
		reconnect = Time.get_ticks_msec()+9300
	elif me == 2 and interruption and not recovered and tcp != null and state.tick > 1330:
		recovered = true
		_capture("rejoined")
	if tested == 2 and state.tick > 2260 and not focus.disabled:
		tested = 3
		_click(field.position + _point(8))
		_click(focus.get_rect().get_center())
	if state.finished:
		_capture("end")


func _click(pos: Vector2) -> void:
	for down in [true,false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event, true)


func _capture(name: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(probe.path_join(name+".png"))


func _draw_markers() -> void:
	if data.is_empty():
		return
	for i in 3:
		var p := _point(7+i)
		var path := PackedVector2Array()
		for corner in [Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1),Vector2(-1,-1)]:
			path.append(p+corner*13.5)
		GateArt.draw_gate(overlay,path,int(data.public.gates[i]),0.0,selected==7+i)
	for i in [int(data.seat),selected]:
		if i >= 0:
			overlay.draw_arc(_point(i),27,0,TAU,72,MINT if i==int(data.seat) else GOLD,3,true)


func _draw_shots() -> void:
	for shot in data.public.shots:
		shots.draw_set_transform(Vector2(shot[1],shot[2]))
		Ink.draw(shots,{"color":GameConfig.faction_color(shot[0]),"radius":3.8,"weight":shot[3]})
