extends SceneTree
## Reuse the packaged court, typography, logo and glass panels.
const Glass = preload("res://scripts/ui/CourtGlass.gd")
const ThemeKit = preload("res://scripts/ui/MechTheme.gd")
const Art = preload("res://scripts/render/CourtArt.gd")
const Logo = preload("res://assets/ui/menu_insignia.png")
const GOLD := Color("#ffdc95")
const SOFT := Color("#bdccda")
const MINT := Color("#90ecdb")
var path := OS.get_environment("BW_LOBBY")
var test := OS.get_environment("BW_TEST")
var ui := Control.new()
var pane := Control.new()
var status := {}
var last := ""
var next := 0
var code := LineEdit.new()
var network := OptionButton.new()
var buttons := {}
var title: Label
var note: Label
var recipient: Label
var message: Label
var room_info: Label
var version: Label
var probe_stage := 0
var confirm := ConfirmationDialog.new()
var exiting := false


func _initialize() -> void:
	call_deferred("_open")


func _text(parent: Control, value: String, x: int, y: int, size: int, color: Color) -> Label:
	var lbl := Label.new()
	parent.add_child(lbl)
	lbl.position = Vector2(x,y)
	lbl.add_theme_font_size_override("font_size", size)
	lbl.add_theme_color_override("font_color",color)
	lbl.text = value
	return lbl


func _button(key: String, value: String, y: int, primary := false) -> void:
	var btn := Button.new()
	btn.theme_type_variation = &"PrimaryButton" if primary else &"SecondaryButton"
	btn.text = value
	btn.position = Vector2(36,y)
	btn.size = Vector2(382,50)
	btn.add_theme_font_size_override("font_size",18)
	pane.add_child(btn)
	buttons[key] = btn
	btn.pressed.connect(_action.bind(key))


func _open() -> void:
	root.title = "领土战争  ·  局域网大厅"
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	root.content_scale_size = Vector2i(1120,720)
	ui.size = Vector2(1120,720)
	ui.theme = ThemeKit.build()
	root.add_child(ui)
	var back := ColorRect.new()
	back.color = ThemeKit.BG_DEEP
	back.size = ui.size
	ui.add_child(back)
	var icon := TextureRect.new()
	var crest := AtlasTexture.new()
	crest.atlas = Logo
	crest.region = Rect2(0,0,384,384)
	icon.texture = crest
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.position = Vector2(52,28)
	icon.size = Vector2(68,68)
	ui.add_child(icon)
	_text(ui,"领土战争",132,33,32,GOLD)
	_text(ui,"B A L L W A R",134,77,12,SOFT)
	_text(ui,"七方王城   /   身份暗战",360,49,19,SOFT)
	_preview()
	_text(ui,"两位玩家   ·   五个电脑席位   ·   三座门楼",121,636,19,SOFT)
	version = _text(ui,"",224,674,15,MINT)
	pane.position = Vector2(610,46)
	pane.size = Vector2(454,628)
	ui.add_child(pane)
	var plate := Glass.new()
	pane.add_child(plate)
	plate.fit(Rect2(Vector2.ZERO,pane.size),Glass.FROST)
	title = _text(pane,"局域网对战",36,34,30,Color.WHITE)
	message = _text(pane,"",36,88,16,MINT)
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.size = Vector2(385,58)
	note = _text(pane,"房主  ·  选择网络",36,156,17,SOFT)
	network.position = Vector2(36,193)
	network.size = Vector2(382,46)
	network.add_theme_font_size_override("font_size",17)
	pane.add_child(network)
	_button("host","创建房间",256,true)
	recipient = _text(pane,"好友  ·  输入房主发来的邀请码",36,341,17,SOFT)
	code.position = Vector2(36,378)
	code.size = Vector2(382,48)
	code.max_length = 104
	code.placeholder_text = "在此粘贴 BW4 邀请码"
	code.add_theme_font_size_override("font_size",16)
	code.text_submitted.connect(func(_s): _action("join"))
	pane.add_child(code)
	_button("join","加入房间",441)
	_button("demo","本机双窗口练习",542)
	_button("copy","复制邀请码",262,true)
	_button("refresh","更换邀请码并作废旧码",328)
	room_info = _text(pane,"",36,163,18,GOLD)
	_button("resume","重新进入战场",260,true)
	_button("again","再开一局  ·  生成新邀请码",243,true)
	_button("rematch","原席再战",304,true)
	_button("leave","关闭房间",542)
	auto_accept_quit = false
	root.close_requested.connect(_exit)
	root.add_child(confirm)
	confirm.title = "退出联机"
	confirm.ok_button_text = "确认离开"
	confirm.cancel_button_text = "继续游戏"
	confirm.confirmed.connect(func():
		if exiting:
			quit()
		else:
			_send({"action":"leave"}))
	_update()


func _preview() -> void:
	var board := Battlefield.new()
	board.configure(72,"hexagon_6",7,MapRules.ROYAL_COURT)
	board.position = Vector2(57,108)
	board.scale = Vector2(.79,.79)
	ui.add_child(board)
	board.attach_fortress(FortressTerrain.new(72,9,false,[],MapRules.wall_specs(MapRules.ROYAL_COURT,72),"hexagon_6"))
	for f in 7:
		var gun := Turret.new()
		gun.setup(f,Vector2.ZERO,board,null)
		board.add_child(gun)
		gun.set_physics_process(false)
		gun.get_node("HealthOverlay").hide()
		var angle := (f-1)*PI/3.0
		gun.position = Vector2(324,324) + (Vector2.ZERO if f==0 else Vector2.RIGHT.rotated(angle)*252)
		gun.rotation = -.6 if f == 0 else angle+PI
	var marks := Node2D.new()
	board.add_child(marks)
	marks.z_index = 11
	marks.draw.connect(func():
		for gate in MapRules.COURT_GATES:
			var r := Rect2(gate)
			Art.draw_gate(marks, PackedVector2Array([r.position*9, Vector2(r.end.x,r.position.y)*9,
				r.end*9,Vector2(r.position.x,r.end.y)*9,r.position*9]),-1,0.0,false))


func _exit() -> void:
	if status.get("page","home") in ["home","finished","closed"]:
		quit()
	else:
		_confirm(true)


func _confirm(full: bool) -> void:
	exiting = full
	confirm.dialog_text = "离开后将关闭你创建的房间，当前对局无法恢复。" if status.get("owner",false) else "确定离开？离开后将无法用原邀请码重返本局。"
	confirm.popup_centered()


func _action(key: String) -> void:
	if not buttons[key].visible:
		return
	match key:
		"host":
			_send({"action":key,"ip":status.ips[network.selected]})
		"join":
			if code.text.strip_edges().is_empty():
				message.text = "请先粘贴房主发来的邀请码"
				code.grab_focus()
			else:
				_send({"action":key,"code":code.text.strip_edges()})
		"copy":
			DisplayServer.clipboard_set(status.code)
			buttons.copy.text = "已复制  ·  发给同一网络的好友"
		"leave":
			if status.page in ["waiting","finished","closed"]:
				_send({"action":key})
			else:
				_confirm(false)
		_:
			_send({"action":key})


func _send(data: Dictionary) -> void:
	if FileAccess.file_exists(path+"/request.json"):
		return
	var file := FileAccess.open(path+"/request.tmp",FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()
	DirAccess.rename_absolute(path+"/request.tmp",path+"/request.json")


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() >= next:
		next = Time.get_ticks_msec()+150
		if FileAccess.file_exists(path+"/stop"):
			return true
		_update()
	return false


func _update() -> void:
	var text := FileAccess.get_file_as_string(path+"/state.json")
	if last != text and not text.is_empty():
		status = JSON.parse_string(text)
		last = text
		_layout()
	if test != "" and not status.is_empty():
		_probe()


func _layout() -> void:
	var home: bool = status.page == "home"
	var waiting: bool = status.page == "waiting"
	if not network.item_count:
		for ip in status.ips:
			network.add_item("仅限本机" if ip=="127.0.0.1" else "局域网    "+ip)
	version.text = status.version+"   ·   BW4   /   局域网"
	title.text = {"home":"局域网对战","waiting":"房间已创建","playing":"七方王城","resume":"返回对局","busy":"连接中","finished":"本局结束","closed":"连接已结束"}[status.page]
	room_info.visible = status.page in ["playing","resume","finished"]
	room_info.text = ("房主   /   "+status.address) if status.owner else "好友席   /   已加入房间"
	if status.demo:
		room_info.text = "本机双窗口练习"
	message.text = status.message if status.message!="" else "与好友连接同一网络，双方准备后开战。"
	network.visible = home
	note.visible = home or waiting
	recipient.visible = home or waiting or status.page in ["playing","resume","finished"]
	recipient.position.y = 405 if waiting else (374 if status.page=="finished" else 341)
	note.text = "房主  ·  选择网络" if home else "一次性邀请码  ·  只发给一位好友"
	recipient.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	recipient.size = Vector2(378,145)
	recipient.text = "好友  ·  输入房主发来的邀请码"
	if waiting:
		message.text = "%s    ·    %s    ·    1 / 2"%[status.message,status.address]
		recipient.text = "请好友使用同版完整包，粘贴邀请码加入。\n双方准备后倒计时 3 秒开战。"
		if status.address=="127.0.0.1":
			recipient.text = "此地址仅供本机测试。\n跨电脑对战请关闭房间，选择局域网地址后重新创建。"
	elif status.page=="finished":
		recipient.text = "结算后 30 秒内，房主先点原席再战，好友再点即可免输码加入。超时请使用新邀请码。" if not status.demo else "可在战场查看身份、战报与战局回顾。"
		if status.owner and not status.demo:
			recipient.text += "\n更换邀请码会取消原席再战。"
	elif not home:
		recipient.text = "保留大厅窗口即可重返本局。\n断线 6 秒后，电脑会暂时接手集火。"
	code.visible = home or waiting
	code.position.y = 378 if home else 193
	code.editable = home
	code.secret = waiting
	code.text = status.code if waiting else ""
	code.caret_column = 0
	for key in buttons:
		buttons[key].visible = (home and key in ["host","join","demo"]) or (waiting and key in ["copy","refresh"]) or (status.page=="resume" and key=="resume") or (key=="leave" and status.page not in ["home","busy"])
	buttons.copy.text = "复制邀请码"
	buttons.copy.disabled = waiting and status.code.is_empty()
	buttons.refresh.text = "撤销旧票并重发" if waiting and status.code.is_empty() else "刷新邀请码"
	buttons.rematch.visible = status.page=="finished" and not status.demo
	buttons.again.visible = status.page=="finished" and status.owner
	buttons.again.text = "再练一局" if status.demo else "再开一局  ·  生成新邀请码"
	buttons.leave.text = "返回大厅" if status.page in ["finished","closed"] else ("关闭房间" if status.owner else "离开房间")


func _probe() -> void:
	if probe_stage==0 and status.page=="home":
		probe_stage = 1
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(path+"/home.png")
		if test=="loop":
			network.select(status.ips.find("127.0.0.1"))
		if test in ["host","loop","demo"]:
			buttons["demo" if test == "demo" else "host"].pressed.emit()
	elif probe_stage==1 and test=="guest" and FileAccess.file_exists(path+"/paste"):
		probe_stage=2
		code.text = FileAccess.get_file_as_string(path+"/paste")
		buttons.join.pressed.emit()
	elif probe_stage<3 and status.page=="playing" and status.message=="战斗进行中":
		probe_stage=3
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(path+"/playing.png")
	elif probe_stage==3 and status.page=="resume" and FileAccess.file_exists(path+"/resume"):
		probe_stage=4
		buttons.resume.pressed.emit()
	elif status.page=="waiting" and FileAccess.file_exists(path+"/rotate"):
		DirAccess.remove_absolute(path+"/rotate")
		buttons.refresh.pressed.emit()
	elif status.page in ["finished","waiting"] and not FileAccess.file_exists(path+"/"+status.page+".png"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(path+"/"+status.page+".png")
	elif status.page=="finished" and FileAccess.file_exists(path+"/rematch"):
		DirAccess.remove_absolute(path+"/rematch")
		buttons.rematch.pressed.emit()
	elif status.page=="finished" and FileAccess.file_exists(path+"/next-game"):
		DirAccess.remove_absolute(path+"/next-game")
		buttons["again" if status.owner else "leave"].pressed.emit()
