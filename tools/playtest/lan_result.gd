extends Control
## The referee awards team wins even to eliminated members. Never infer victory
## from the local turret, gate count or final shooter.
const CommandArt = preload("res://scripts/ui/CommandSkin.gd")
const Seals = preload("res://assets/ui/court_seals.png")
const Towers = preload("res://assets/ui/court_spires.png")
const Strong = preload("res://assets/ui/fonts/Strong.tres")
const ROLES := ["君主","禁卫","叛军","野心家"]
const GOLD := Color("#ffda90")
const PAPER := Color("#f3f4ec")
const QUIET := Color("#a8bdcd")
const INK := Color("#091522")
const SKY_LIGHT := """
shader_type canvas_item;
uniform bool dusk;
uniform float reveal;
void fragment() {
	vec2 p = vec2(fract(UV.x*2.0),UV.y)*vec2(398.0,684.0);
	if (p.y<144.0 && p.x>130.0) {
		vec2 delta = p - (dusk ? vec2(287.,72.) : vec2(245.,76.));
		float glow = max(0., 1.-length(delta)/82.);
		float pulse = dusk ? .13 + .032*sin(TIME*6.) + .02*sin(TIME*11.) : .09 + .035*sin(TIME*1.6);
		vec3 light = dusk ? vec3(1.,.35,.045) : vec3(1.,.82,.32);
		COLOR.rgb += light*glow*glow*(pulse + reveal*.28);
	}
}
"""
var reports: Button
var archive: Button
var leave: Button
var tableau := Control.new()


static func summary(data: Dictionary) -> Dictionary:
	var board: Dictionary = data.public
	var me := int(data.seat)
	var won: bool = me in board.winners.map(func(f): return int(f))
	var outcome := "平局" if board.draw else ("胜利" if won else "落败")
	return {"tick":int(board.tick),"seat":me,"outcome":outcome,"result":board.result,
		"winners":board.winners,"role":data.role,"name":board.seats[me].name}


func setup(client) -> void:
	hide()
	position = client.PANEL
	size = Vector2(398,684)
	add_child(tableau)
	tableau.mouse_filter = MOUSE_FILTER_IGNORE
	archive = client._button(Rect2(20,548,174,47),"外交与情报",client._open_intel)
	reports = client._button(Rect2(204,548,174,47),"整轮战报",client._toggle_mail)
	leave = client._button(Rect2(20,606,358,54),"返回大厅" if client.status_file!="" else "关闭战场",client.quit,true)
	for node in [archive,reports,leave]:
		node.reparent(self,false)
	CommandArt.dress(archive,CommandArt.Kind.QUIET,CommandArt.Mark.MAIL)
	CommandArt.dress(reports,CommandArt.Kind.QUIET,CommandArt.Mark.JOINT)
	CommandArt.dress(leave,CommandArt.Kind.PRIMARY,CommandArt.Mark.BACK)
	leave.add_theme_font_size_override("font_size",19)


func _text(parent: Control, box: Rect2, value: String, px: int, tint: Color, bold := false, left := false) -> Label:
	var label := Label.new()
	label.position = box.position
	label.size = box.size
	label.text = value
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if left else HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size",px)
	label.add_theme_color_override("font_color",tint)
	if bold:
		label.add_theme_font_override("font",Strong)
	label.mouse_filter = MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label


func _image(parent: Control, sheet: Texture2D, region: Rect2, box: Rect2) -> TextureRect:
	var slice := AtlasTexture.new()
	slice.atlas = sheet
	slice.filter_clip = true
	slice.region = region
	var piece := TextureRect.new()
	piece.texture = slice
	piece.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	piece.position = box.position
	piece.size = box.size
	piece.mouse_filter = MOUSE_FILTER_IGNORE
	parent.add_child(piece)
	return piece


func _scene(defeat: bool) -> void:
	# The portable build keeps LAN art by the driver, outside the base PCK.
	var base: String = get_script().resource_path.get_base_dir()
	var path := base.path_join("lan_verdict.png")
	if not FileAccess.file_exists(path):
		path = base.path_join("../../assets/ui/lan_verdict.png").simplify_path()
	var image := Image.load_from_file(path)
	if image == null or image.get_size()!=Vector2i(1592,1368):
		push_error("Missing LAN result artwork")
		return
	var scene := _image(tableau,ImageTexture.create_from_image(image),Rect2(796 if defeat else 0,0,796,1368),Rect2(Vector2.ZERO,size))
	if CommandArt.motion_enabled():
		var light := ShaderMaterial.new()
		light.shader = Shader.new()
		light.shader.code = SKY_LIGHT
		light.set_shader_parameter("dusk",defeat)
		scene.material = light
		var fade := func(amount: float): light.set_shader_parameter("reveal",amount)
		create_tween().tween_method(fade,1.0,0.0,.9).set_trans(Tween.TRANS_SINE)


func _seal(parent: Control, role: String, box: Rect2) -> void:
	var index := ROLES.find(role)
	if index>=0:
		_image(parent,Seals,Rect2(index%3*128,index/3*128,128,128),box)


func _flag(i: int, row: Dictionary, mine: bool, verdict: String) -> void:
	var flag := Control.new()
	flag.mouse_filter = MOUSE_FILTER_IGNORE
	flag.position = Vector2(19+i*52,224)
	tableau.add_child(flag)
	var color := GameConfig.faction_color(i)
	var light := color.lightened(.67)
	var edge := GOLD if verdict=="胜方" else QUIET.darkened(.38)
	# Keep the heraldry, the survival marker and the team result independent.
	var silk := Polygon2D.new()
	silk.polygon = PackedVector2Array([Vector2(0,0),Vector2(48,0),Vector2(48,123),Vector2(24,136),Vector2(0,123)])
	var top := INK.lerp(color,.46)
	var bottom := INK.lerp(color,.12)
	silk.vertex_colors = PackedColorArray([top,top,bottom,INK,bottom])
	flag.add_child(silk)
	var trim := Line2D.new()
	trim.points = silk.polygon
	trim.closed = true
	trim.width = 1.6 if mine else .9
	trim.default_color = PAPER if mine else edge
	trim.antialiased = true
	flag.add_child(trim)
	var band := ColorRect.new()
	band.color = color.lightened(.12)
	band.size = Vector2(48,3)
	band.mouse_filter = MOUSE_FILTER_IGNORE
	flag.add_child(band)
	_seal(flag,row.role,Rect2(10,8,28,28))
	_text(flag,Rect2(0,37,48,21),"我方" if mine else row.name,16,PAPER if mine else light,true)
	_text(flag,Rect2(0,60,48,19),row.role,14,PAPER)
	_text(flag,Rect2(0,81,48,18),"存活" if row.alive else "出局",13,Color("#c7d3dd") if row.alive else Color("#ff9873"))
	_text(flag,Rect2(0,102,48,20),verdict,15,GOLD if verdict=="胜方" else QUIET,true)
	if CommandArt.motion_enabled():
		var reveal := create_tween().set_parallel()
		reveal.tween_property(flag,"position:y",224.0,.32).from(207.0).set_delay(.045*i).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		reveal.tween_property(flag,"modulate:a",1.0,.24).from(0.0).set_delay(.045*i)


func fill(client) -> void:
	var data: Dictionary = client.data
	var board: Dictionary = data.public
	var mail: Dictionary = data.mail
	var final := summary(data)
	_scene(final.outcome=="落败")
	_text(tableau,Rect2(25,16,170,23),"七 方 王 城",15,GOLD,true,true)
	var title := _text(tableau,Rect2(24,44,200,64),final.outcome,50,Color("#ffb89d") if final.outcome=="落败" else Color("#ffe59c"),true,true)
	title.add_theme_color_override("font_shadow_color",Color("#050b19bb"))
	title.add_theme_constant_override("shadow_offset_y",3)
	if CommandArt.motion_enabled():
		var enter := create_tween().set_parallel()
		enter.tween_property(title,"position:x",24.0,.44).from(11.0).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		enter.tween_property(title,"modulate:a",1.0,.26).from(.18)
	_text(tableau,Rect2(27,106,275,30),final.result,17,PAPER,true,true)
	_seal(tableau,final.role,Rect2(23,151,28,28))
	_text(tableau,Rect2(60,147,210,36),"%s   /   %s"%[final.name,final.role],17,PAPER,true,true)
	_text(tableau,Rect2(268,147,110,36),"用时  "+client.clock.text,15,QUIET)
	for i in 2:
		_text(tableau,Rect2(145,192+i*174,108,26),["七方揭晓","门楼归属"][i],17,GOLD,true)
	var winners: Array = final.winners.map(func(f): return int(f))
	for i in 7:
		_flag(i,board.seats[i],i==int(final.seat),"平局" if board.draw else ("胜方" if i in winners else "负方"))
	for i in 3:
		var x := 20+122*i
		var owner := int(board.gates[i])
		var tint := GameConfig.faction_color(owner).lightened(.48) if owner>=0 else QUIET
		_image(tableau,Towers,Rect2(192,0,192,192),Rect2(x+4,405,47,47))
		_text(tableau,Rect2(x+53,402,55,22),client.GATES[i],14,QUIET)
		_text(tableau,Rect2(x+53,424,55,29),client._name(owner),17,tint,true)
		var n: int = [mail.ledger.honored,mail.broken,mail.salvos.size()][i]
		_text(tableau,Rect2(x,479,114,29),str(n),23,GOLD if n>0 else PAPER,true)
		_text(tableau,Rect2(x,506,114,22),["履约","背约","战报轮次"][i],14,QUIET)
	reports.disabled = client.letter.disabled
	if reports.disabled:
		reports.text = "暂无战报"
