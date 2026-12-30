extends SceneTree
## A read-only renderer. No simulation, deck, RNG or match save on this side.
const Mail = preload("lan_mail.gd")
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
var plate := Glass.new()
const Siege = preload("lan_siege.gd")
var field := Siege.new()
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
var outage := -1
var mail := Mail.new()
var intel := preload("lan_intel.gd").new()
var results := preload("lan_result.gd").new()
var dossier: Button
var letter: Button
var guidance: Label
var mail_rev := -1
var last_summary := ""
var late_rounds := {}
var captured_salvos := {}
var review_probe := 0
var captured_blasts := {}
var last_rollup := ""
var mail_test := false
var scenario := 0
var confirm_tick := 0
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
	root_ui.add_child(plate)
	plate.fit(Rect2(PANEL, Vector2(398,684)), Glass.CRYSTAL)
	field.configure(72, "hexagon_6", 7, MapRules.ROYAL_COURT)
	field.visible = false
	field.mount(root_ui)
	var specs := MapRules.wall_specs(MapRules.ROYAL_COURT,72)
	field.attach_fortress(FortressTerrain.new(72,9,false,[],specs,"hexagon_6"))
	field.add_child(overlay)
	overlay.z_index = 12
	overlay.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	overlay.draw.connect(_draw_markers)
	field.add_child(shots)
	shots.z_index = 30
	shots.draw.connect(_draw_shots)
	for f in 7:
		var gun := Siege.Gun.new()
		gun.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		gun.setup(f, Vector2.ZERO, field, null)
		field.add_child(gun)
		gun.set_physics_process(false)
		gun.get_node("HealthOverlay").set_process(false)
		gun.get_node("HealthOverlay").scale = field.scale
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
	guidance = _label(Vector2(728,174),170,16,MUTED)
	guidance.text = "点地图或下方选目标"
	dossier = _button(Rect2(908,164,170,44),"外交与情报",_open_intel)
	letter = _button(Rect2(908,366,170,42),"密约",_toggle_mail)
	root_ui.add_child(intel)
	intel.setup(self)
	mail.dismiss.connect(_toggle_mail)
	mail.refresh.connect(func(): mail.update(data,selected))
	mail.request.connect(_send_offer)
	mail_test = probe!="" and FileAccess.file_exists(probe.get_base_dir().get_base_dir().path_join("pact-test"))
	for i in 3:
		var gate_name := _label(field.to_global(_point(7+i)) - Vector2(28,81),56,16,GOLD,true)
		gate_name.text = GATES[i]
		gate_name.z_index = 40
		gate_name.add_theme_constant_override("outline_size",5)
		gate_name.add_theme_color_override("font_outline_color",Mech.BG_DEEP)
		gates.append(_button(Rect2(728+119*i,431,112,61),GATES[i],_select.bind(7+i)))
	hint = _label(Vector2(728,506),350,16,MINT)
	focus = _button(Rect2(728,551,350,52),"集火",_command.bind("focus"),true)
	declare = _button(Rect2(728,619,350,49),"公开宣言",_command.bind("say"))
	root_ui.add_child(mail)
	root_ui.add_child(results)
	results.setup(self)
	_disable()
	root.close_requested.connect(quit)
	if invite.get("protocol")!="court-4" or invite.get("scripts")!=OS.get_environment("BW_SCRIPTS"):
		_incompatible()
		return
	_connect_room()


func _open_intel() -> void:
	_show_mail(false,true)
	intel.open(data)


func _show_mail(value: bool, reading := false) -> void:
	intel.hide()
	mail.visible = value
	var ended: bool = not data.is_empty() and data.public.finished
	results.visible = ended and not value and not reading
	for header in [identity,mission,clock,link,plate]:
		header.visible = not results.visible
	for node in choices+gates+[focus,declare,guidance,hint,letter,dossier]:
		node.visible = not value and not reading and not ended
	if value:
		mail.update(data,selected)
	else:
		mail.review = -1
		mail.last_rev = -1


func _toggle_mail() -> void:
	if not data.is_empty() and ((not stopped and tcp != null) or data.public.finished):
		_show_mail(not mail.visible)


func _send_offer(kind: String, target: int, rev: int) -> void:
	if stopped or tcp == null or int(data.mail.rev)!=rev:
		return
	if kind=="retaliate":
		_show_mail(false)
		_select(int(data.mail.peer))
		_command("focus")
		return
	_send([int(data.public.tick),kind,target,rev])


func _sync_mail() -> void:
	var m: Dictionary = data.mail
	var me := int(data.seat)
	var ally := int(m.peer)
	var peer := _name(ally)
	var now := int(data.public.tick)
	var changed := int(m.rev) != mail_rev
	mail_rev = int(m.rev)
	letter.disabled = false
	letter.text = "密约  ·  "+peer
	letter.theme_type_variation = &"SecondaryButton"
	if m.phase in ["invited","sealed"]:
		var seconds := maxi(0,ceili((m.until-now)/60.0))
		letter.theme_type_variation = &"PrimaryButton"
		letter.text = ("换约邀请" if m.phase=="invited" else "已密签")+"  %d 秒"%seconds
		if m.phase=="invited" and seconds<=5:
			letter.text = "换约待答  ·  剩 %d 秒"%seconds
		if changed:
			hint.text = peer+"邀你反攻"+_name(m.foe) if m.phase=="invited" else "已密签  ·  合击"+_name(m.foe)
		if m.phase=="sealed":
			if changed:
				selected = int(m.foe)
			focus.text = "已锁定%s  ·  %d 秒后齐射"%[_name(m.foe),seconds]
			focus.disabled = true
	elif m.phase in ["pending","armed","firing"]:
		var secs := ceili((m.until-now)/60.0)
		letter.theme_type_variation = &"PrimaryButton"
		letter.text = ("等待答复" if int(m.sender)==me else "收到密信") if m.phase=="pending" else "约定齐射"
		if m.phase=="firing":
			letter.text = "正在开火"
		letter.text += "  %d 秒"%maxi(0,secs)
		if m.phase=="pending" and int(m.sender)!=me and secs<=5:
			letter.text = "提案待答  ·  剩 %d 秒"%maxi(0,secs)
		if m.phase=="armed":
			if m.has("waiting"):
				letter.text = "等答复  ·  %d 秒"%secs
			elif m.has("replacement"):
				letter.text = "已密签%s  %d 秒"%[_name(m.replacement),secs]
			elif m.actions.has("poach"):
				letter.text = "挖角密信  %d 秒"%maxi(0,secs)
		if changed and m.phase!="firing":
			var target := int(m.foe)
			if m.phase=="pending" and int(m.sender)!=me:
				hint.text = peer+"邀你合击"+_name(target)+"，点「收到密信」"
			elif m.phase=="armed":
				selected = target
				hint.text = "密约已签  ·  合击"+_name(target)
				if m.has("waiting"):
					hint.text = "等待%s确认换约"%_name(m.waiting)
				elif m.has("replacement"):
					selected = ally
					hint.text = "已与%s密签  ·  反攻%s"%[_name(m.replacement),peer]
				elif m.notice!="":
					hint.text = m.notice
		if m.phase=="armed":
			var dest := ally if m.has("replacement") else int(m.foe)
			focus.text = "已锁定%s  ·  %d 秒后齐射"%[_name(dest),maxi(0,secs)]
			focus.disabled = true
	elif m.phase=="result":
		var result: String = m.report
		if m.mutual:
			result = "双方都换约了"
		elif m.defector>=0:
			result = "换约成功"
		elif int(m.traitor)>=0:
			result = "你已倒戈" if int(m.traitor)==me else peer+"倒戈！"
		letter.text = result if result.length()<=7 else "密约结果"
		if changed:
			if int(m.traitor)>=0:
				selected = ally
				_actions()
				overlay.queue_redraw()
			hint.text = result+"  ·  剩余额度 %d"%int(m.balance)
	if not m.salvos.is_empty():
		var last: Dictionary = m.salvos.back()
		var summary := Mail.summary(data,last,true)
		if summary != last_summary or (changed and m.phase=="result" and m.fired>0):
			last_summary = summary
			hint.text = "首发  "+summary
		# Late ricochets belong to the original salvo even during a new offer.
		for salvo in m.salvos:
			for shot in salvo.shots:
				if shot.kind=="flying":
					late_rounds[shot.serial] = true
				elif late_rounds.erase(shot.serial) and salvo.start != m.salvos.back().start:
					hint.text = "前约  "+Mail.summary(data,salvo,true)
		if last.get("sample",-1)>=0 and not last.get("unknown",false):
			var hp := 0
			var held := 0
			var air := 0
			for row in last.totals.values():
				hp += int(row.hp)
				held += int(row.held)
				air += int(row.air)
			var text := "攻%s  ·  扣血%d  ·  守住%d格"%[_name(last.target),hp,held]
			if air>0 and not data.public.finished:
				text += "  ·  在途%d"%air
			if text!=last_rollup and m.phase in ["idle","result"]:
				hint.text = text
			last_rollup = text
			if m.phase=="idle":
				letter.text = "密约  /  战报"
		else:
			last_rollup = ""
	if mail.visible:
		mail.update(data,selected)


func _disable() -> void:
	_show_mail(false)
	for b in choices+gates+[focus,declare,letter,dossier]:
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


func _incompatible() -> void:
	stopped = true
	_status("incompatible")
	link.text = "联机版本不一致，请使用同版完整包"
	if tcp != null:
		tcp.disconnect_from_host()


func _lost() -> void:
	if outage < 0:
		outage = Time.get_ticks_msec()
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
	if outage >= 0 and now-outage >= 18000:
		if tcp != null:
			tcp.disconnect_from_host()
		stopped = true
		_status("timeout")
		_disable()
		link.text = "主机长时间无回应，已停止重连"
		hint.text = "关闭战场回大厅重试，或联系房主。"
		if probe!="":
			_capture("timeout")
		return false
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
		_send([invite.protocol,invite.token,invite.scripts,invite.pack])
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
		if msg.has("incompatible"):
			_incompatible()
			break
		elif msg.has("closed"):
			_status("closed")
			_disable()
			stopped = true
			link.text = "房间已关闭"
			hint.text = "关闭战场窗口，返回大厅"
			tcp.disconnect_from_host()
			break
		elif msg.has("error"):
			_show_mail(false)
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
	_sync_mail()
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
		var pos: Vector2 = field.to_local(event.position)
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
	var first := data.is_empty()
	var elapsed := 0 if first else int(msg.public.tick) - int(data.public.tick)
	var continuous := outage < 0 and elapsed > 0 and elapsed <= 18
	outage = -1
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
	var connection := "waiting" if not state.started else ("live" if msg.online.size()==2 else "alone")
	if not state.finished:
		_status(connection)
	link.text = "两席在线  ·  主机同步中" if connection=="live" else ("等待另一位玩家加入" if connection=="waiting" else "另一席离线  ·  6 秒后自动托管")
	for f in 7:
		var row: Dictionary = state.seats[f]
		var gun = guns[f]
		field.sync_gun(gun,row,continuous)
		gun.get_node("HealthOverlay").position = gun.global_position
		gun.get_node("HealthOverlay").queue_redraw()
		var call: String = row.call
		var label := "我方" if f==me else _name(f)
		badges[f].text = label+(" · "+str(int(row.health)) if row.alive else " · 败")
		badges[f].position = gun.global_position - Vector2(54,54)
		choices[f].disabled = not row.alive or f==me
		choices[f].text = label+"  "+(call if call!="" else ("待命" if row.last<0 or row.remaining<=360 else "攻"+_name(row.last))) if row.alive else label+"  "+row.role
		choices[f].add_theme_color_override("font_color", GameConfig.faction_color(f).lightened(.4))
	for i in 3:
		gates[i].disabled = false
		gates[i].text = GATES[i]+"\n"+_name(state.gates[i])
	var captures := []
	for x in 72:
		for y in 72:
			var owner: int = state.land.unicode_at(x*72+y)-65
			if first or field.owners[x][y] != owner:
				if continuous and owner >= 0 and captures.size() < 9:
					captures.append(Vector2(x+.5,y+.5)*9.)
				field.owners[x][y] = owner
				field._paint_cached_cell(Vector2i(x,y), owner)
	field.flush_visual_update()
	field.sync_walls(state.walls,continuous)
	# Bulk ownership transfers should not look like a carpet of shell hits.
	if captures.size() <= 8:
		for point in captures:
			field.effects.burst(point,Siege.Blast.Kind.CAPTURE)
	overlay.queue_redraw()
	shots.queue_redraw()
	if msg.ack != null and int(msg.ack[0]) > last_ack:
		last_ack = int(msg.ack[0])
		if not msg.ack[1]:
			_show_mail(false)
			hint.text = "局势已变，请重新选择"
		elif msg.ack[3] in ["focus","say"]:
			hint.text = "集火令已下达  ·  "+_name(msg.ack[4]) if msg.ack[3]=="focus" else "宣言已发布"
	_actions()
	_sync_mail()
	if not state.started or state.finished or not state.seats[me].alive:
		if state.started and not data.mail.salvos.is_empty() and data.mail.salvos.back().has("totals") and not data.mail.salvos.back().get("unknown",false):
			for b in choices+gates+[focus,declare]:
				b.disabled = true
			letter.disabled = false
			letter.text = "整轮战报"
		elif intel.visible and state.started:
			for b in choices+gates+[focus,declare,letter]:
				b.disabled = true
		else:
			_disable()
	dossier.disabled = not state.started or not data.mail.has("ledger")
	if intel.visible:
		intel.refresh(data)
	if state.finished:
		stopped = true
		var final: Dictionary = results.summary(data)
		identity.text = "%s  ·  %s / %s"%[final.outcome,final.name,final.role]
		mission.text = state.result
		link.text = "七方结算    /    身份、存活与阵营胜负"
		letter.text = "整轮战报" if not letter.disabled else "暂无战报"
		results.fill(self)
		_show_mail(false)
		if not status_file.is_empty():
			var receipt := FileAccess.open(status_file.get_base_dir().path_join("settlement.json"),FileAccess.WRITE)
			if receipt:
				receipt.store_string(JSON.stringify(final))
				receipt.close()
		_status("finished")
		tcp.disconnect_from_host()
	elif not state.seats[me].alive:
		hint.text = "我方已出局  ·  正在观战"
	if probe != "" and state.started:
		for i in field.effects.pool.size():
			var kind := field.effects.kinds[i]
			if kind < Siege.Blast.Kind.BREACH or captured_blasts.has(kind) or field.effects.remaining[i] <= 0:
				continue
			captured_blasts[kind] = true
			_capture_blast("breach" if kind == Siege.Blast.Kind.BREACH else "wreck")
		if mail_test:
			_test_pact(me,state)
		else:
			_test_input(me,state)


func _test_pact(me: int, state: Dictionary) -> void:
	var t: int = state.tick
	var phase: String = data.mail.phase
	if state.finished:
		await create_timer(.75).timeout
		_capture("end")
		await RenderingServer.frame_post_draw
		if results.visible and not results.reports.disabled:
			_click(results.reports.get_global_rect().get_center())
			_capture("end-report")
			await RenderingServer.frame_post_draw
			_click(mail.back.get_global_rect().get_center())
			_click(results.archive.get_global_rect().get_center())
			_capture("end-archive")
			await RenderingServer.frame_post_draw
			_click(intel.back.get_global_rect().get_center())
			_capture("end-return")
		return
	if review_probe==0 and phase=="result" and data.mail.traitor<0 and t>900:
		_click(mail.later.get_global_rect().get_center())
		review_probe = 1
	elif review_probe==1 and phase=="result" and t>980 and mail.review==0:
		_capture("in-progress")
		review_probe = 10
	elif review_probe==10 and t>1040:
		_click(mail.later.get_global_rect().get_center())
		review_probe = 2
	elif review_probe==2 and data.mail.salvos.size()==2 and data.mail.salvos.back().sample>=0:
		if not mail.visible:
			_click(letter.get_global_rect().get_center())
		_click(mail.later.get_global_rect().get_center())
		review_probe = 3
	elif review_probe==3 and mail.review==1:
		_capture("betray-total")
		review_probe = 4
	elif review_probe==4:
		_click(mail.other.get_global_rect().get_center())
		review_probe = 5
	elif review_probe==5 and mail.review==0:
		_capture("total")
		var file := FileAccess.open(probe.path_join("total.json"),FileAccess.WRITE)
		file.store_string(JSON.stringify([t,me,data.mail.salvos,mail.detail.text,mail.note.text]))
		review_probe = 6
	elif review_probe==6:
		_click(mail.main.get_global_rect().get_center())
		review_probe = 7
	elif review_probe==7:
		_capture("first-review")
		review_probe = 8
	elif review_probe==8:
		_click(mail.back.get_global_rect().get_center())
		review_probe = 9
	if phase=="result" and data.mail.fired>0 and not captured_salvos.has(data.mail.rev):
		var salvo: Dictionary = data.mail.salvos.back()
		if salvo.shots.all(func(s): return s.kind!="flying"):
			captured_salvos[data.mail.rev] = true
			var name := "impact" if salvo.traitor<0 else "betray-impact"
			_capture(name)
			var log_file := FileAccess.open(probe.path_join(name+".json"),FileAccess.WRITE)
			log_file.store_string(JSON.stringify([t,me,salvo,mail.detail.text]))
	if me == 0:
		if scenario == 0 and t>=120:
			_click(field.to_global(_point(4)))
			_click(letter.get_global_rect().get_center())
			_capture("proposal")
			scenario = 1
		elif scenario == 1 and t>=180:
			_click(mail.main.get_global_rect().get_center())
			scenario = 2
		elif scenario == 2 and phase=="pending" and data.mail.sender==2 and t>=330:
			_capture("price")
			scenario = 3
		elif scenario == 3 and t>=380:
			_click(mail.main.get_global_rect().get_center())
			scenario = 4
		elif scenario == 4 and phase=="result":
			_capture("paired")
			scenario = 5
		elif scenario == 5 and phase=="pending" and t>1200:
			_click(mail.main.get_global_rect().get_center())
			scenario = 6
		elif scenario == 6 and phase=="result":
			_capture("betrayed")
			scenario = 7
		elif scenario == 7 and t>1770 and not mail.main.disabled:
			_click(mail.main.get_global_rect().get_center())
			scenario = 8
	else:
		if scenario == 0 and phase=="pending":
			_capture("letter")
			scenario = 1
		elif scenario == 1 and t>=228:
			_click(letter.get_global_rect().get_center())
			_capture("counter")
			scenario = 2
		elif scenario == 2 and t>=286:
			_click(mail.other.get_global_rect().get_center())
			scenario = 3
		elif scenario == 3 and phase=="armed":
			_capture("armed")
			scenario = 4
		elif scenario == 4 and phase=="idle" and t>1200:
			# Use a different second target: 4 may cease to be legal during cooldown.
			_click(field.to_global(_point(1)))
			_click(mail.other.get_global_rect().get_center())
			scenario = 5
		elif scenario == 5 and phase=="armed" and t>=2620 and data.mail.actions.has("betray"):
			_click(mail.other.get_global_rect().get_center())
			_capture("confirm")
			confirm_tick = t
			scenario = 6
		elif scenario == 6 and t>=confirm_tick+42 and phase=="armed":
			_click(mail.other.get_global_rect().get_center())
			scenario = 7


func _test_input(me: int, state: Dictionary) -> void:
	if tested == 0 and state.tick >= 180 and state.tick < 600:
		tested = 1
		_click(field.to_global(_point(2 if me==0 else 0)))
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
		_click(field.to_global(_point(8)))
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


func _capture_blast(name: String) -> void:
	await create_timer(.12).timeout
	_capture(name)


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
		field.draw_arch(overlay,path,int(data.public.gates[i]),selected==7+i)
	for i in [int(data.seat),selected]:
		if i >= 0:
			overlay.draw_arc(_point(i),28,0,TAU,72,MINT if i==int(data.seat) else GOLD,3,true)


func _draw_shots() -> void:
	var trails := not Siege.Style.low_effect()
	for shot in data.public.shots:
		shots.draw_set_transform(Vector2(shot[1],shot[2]))
		var color := GameConfig.faction_color(shot[0])
		if trails and shot.size() >= 5:
			var tail := Vector2.from_angle(float(shot[4])*.001) * -14
			var edge := tail.orthogonal().normalized() * 3
			shots.draw_colored_polygon(PackedVector2Array([tail,edge,-edge]),Color(color,.66))
			shots.draw_line(tail*.72,Vector2.ZERO,Color(color.lightened(.65),.86),1.6,true)
			shots.draw_circle(Vector2.ZERO,7,Color(color,.22))
		Ink.draw(shots,{"color":color,"radius":3.8,"weight":shot[3]})
