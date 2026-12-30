extends Battlefield
## The LAN client paints authoritative snapshots in the original 648-unit space.
const Style = preload("res://scripts/render/ArtStyle.gd")
const Court = preload("res://scripts/render/CourtArt.gd")
const Blast = preload("lan_blast.gd")
const SIDE := 684.0
const ORIGIN := Vector2(10, 18)
const WATER := """
shader_type canvas_item;
render_mode unshaded;
uniform sampler2D land : filter_nearest, repeat_disable;
uniform vec2 origin;
uniform float side;

float coast(vec2 p) {
	if (any(lessThan(p,vec2(0.))) || any(greaterThanEqual(p,vec2(1.)))) {
		return 0.;
	}
	return texture(land, p).a;
}

void fragment() {
	vec2 uv = (UV * vec2(704., 720.) - origin) / side;
	vec2 p = (uv - .5) * 72.;
	vec2 d = abs(p);
	float r = max(d.x, dot(d, vec2(.5, .8660254)));
	float tide = sin(p.y * 4.7 + TIME * .72 + sin(p.x * .9 + TIME * .38));
	float chop = sin(p.x * 2.7 + p.y * 7.8 + tide * 1.9);
	float wake = 1. - smoothstep(.0, .15, abs(sin(r * 1.56 - TIME * .75 + tide * .24)));
	float surf = 1. - smoothstep(30.5, 35.5, r + tide * .31 + chop * .08);
	vec3 sea = mix(vec3(.051,.092,.139), vec3(.092,.38,.45), surf);
	sea += (tide * .025 + chop * .017 + wake * .09) * (surf + .12);
	float foam = coast(uv - vec2(0., .017 + .001 * tide)) +
			coast(uv + vec2(sign(-p.x) * .004, .003));
	sea += vec3(.32,.49,.48) * min(1., foam) * (.68 + chop * .24);
	float rock = coast(uv - vec2(0., .013));
	float cut = fract(p.x * 2. + .07 * sin(p.y * 3.));
	float face = .56 + .25 * cut + .17 * sin(floor(p.x * 2.) * 46.2);
	face += coast(uv - vec2(0., .006)) * .38;
	sea = mix(sea, vec3(.18,.23,.29) * face, rock);
	COLOR = vec4(sea, 1. - smoothstep(34.8, 41., r));
}
"""

var atlas: Texture2D
var masonry := Node2D.new()
var effects := Blast.new()


func mount(parent: Control) -> void:
	scale = Vector2.ONE * (SIDE / (grid_size * cell_size))
	position = ORIGIN
	var folder: String = get_script().resource_path.get_base_dir()
	var path := folder.path_join("lan_siege.png")
	if not FileAccess.file_exists(path):
		path = folder.path_join("../../assets/ui/lan_siege.png").simplify_path()
	var source := Image.load_from_file(path)
	if source != null and source.get_size() == Vector2i(1024,512):
		source.generate_mipmaps()
		atlas = ImageTexture.create_from_image(source)
	# Battlefield._ready creates the ownership texture used by the coast.
	parent.add_child(self)
	if not Style.low_effect():
		var water := ColorRect.new()
		water.size = Vector2(704,720)
		water.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ocean := ShaderMaterial.new()
		ocean.shader = Shader.new()
		ocean.shader.code = WATER
		ocean.set_shader_parameter("land",cell_texture)
		ocean.set_shader_parameter("origin",ORIGIN)
		ocean.set_shader_parameter("side",SIDE)
		water.material = ocean
		parent.add_child(water)
		parent.move_child(water,get_index())
		visibility_changed.connect(func(): water.visible = visible)
		water.visible = visible
		var grove := Node2D.new()
		grove.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		grove.draw.connect(_draw_shore.bind(grove))
		add_child(grove)
	masonry.z_index = 11
	masonry.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	masonry.draw.connect(_draw_keep)
	add_child(masonry)
	add_child(effects)


func _sync_court_ground() -> void:
	if Style.low_effect() or not court_art_enabled():
		super._sync_court_ground()
		return
	if _court_ground == null:
		_court_ground = ShaderMaterial.new()
		_court_ground.shader = Shader.new()
		var folder: String = get_script().resource_path.get_base_dir()
		_court_ground.shader.code = FileAccess.get_file_as_string(folder.path_join("lan_relief.gdshader"))
	material = _court_ground


func stamp(canvas: CanvasItem, tile: int, box: Rect2, tint := Color.WHITE) -> void:
	canvas.draw_texture_rect_region(atlas, box, Rect2(tile%4*256,tile/4*256,256,256),tint)


func _draw_shore(canvas: Node2D) -> void:
	if atlas == null:
		return
	# Fixed clumps of pines and scree, set back from the six gun emplacements.
	for i in 36:
		var angle := (i + .5) * TAU / 36.0
		var ray := Vector2.from_angle(angle)
		var radius := (29.0 + sin(i*67.1)) / maxf(absf(ray.x), absf(ray.x)*.5 + absf(ray.y)*.8660254)
		var anchor := Vector2(324,324) + ray * radius * 9
		var close := false
		for f in 6:
			var delta := (anchor - Vector2(324,324) - Vector2.from_angle(f*TAU/6)*252).abs()
			if delta.x < 62 and delta.y < 74:
				close = true
		if close:
			continue
		for k in 3:
			var base := anchor + Vector2((k-1)*9, k*3 + 4*sin(i*1.9+k))
			if not is_inside(Vector2i(base/9)):
				continue
			var size := 14.0 + 12.0 * absf(sin(i*13.37 + k))
			var rock := (i+k*3)%5 < 2
			stamp(canvas,5 if rock else 4,Rect2(base-Vector2(.5,.86)*size,Vector2.ONE*size),Color(1,1,1,.77))


func _draw_keep() -> void:
	if atlas == null or fortress == null:
		return
	for id in range(1,fortress.wall_count()+1):
		if fortress.is_wall_breakable(id):
			continue
		var rect: Rect2 = fortress.wall_rect(id)
		var step := Vector2.RIGHT if rect.size.x > rect.size.y else Vector2.DOWN
		for n in roundi(rect.size.dot(step)/9):
			var corner := rect.position + step*n*9
			stamp(masonry,6,Rect2(corner,Vector2.ONE*9))
			masonry.draw_rect(Rect2(corner+Vector2(1,6),Vector2(7,1)),Color("#ad824b"))
	for corner in Court.CORNERS:
		stamp(masonry,3,Rect2(corner*9-Vector2(19,25),Vector2.ONE*38))


func sync_gun(gun: Turret, row: Dictionary, animate: bool) -> void:
	gun.position = Vector2(row.gun[0],row.gun[1])
	gun.rotation = row.gun[2]
	gun.muzzle_flash = row.gun[3]
	gun.damage_flash = row.gun[4]
	if animate and not gun.is_destroyed:
		if not row.alive:
			effects.burst(gun.position,Blast.Kind.WRECK)
		elif int(row.health) < gun.health:
			effects.burst(gun.position,Blast.Kind.HIT)
	gun.health = int(row.health)
	gun.is_destroyed = not row.alive
	gun.queue_redraw()


func sync_walls(values: Array, animate: bool) -> void:
	var hp: Array[int] = []
	for v in values:
		hp.append(int(v))
	var before: Array = fortress.export_wall_health()
	if before == hp or not fortress.restore_wall_health(hp):
		return
	fortress_renderer.queue_redraw()
	if animate:
		for i in hp.size():
			if hp[i] == 0 and before[i] > 0:
				fortress.wall_destroyed.emit(i+1)
				effects.burst(fortress.wall_rect(i+1).get_center(),Blast.Kind.BREACH)
			elif hp[i] < before[i]:
				fortress.wall_damaged.emit(i+1,hp[i])
				var brick: Rect2 = fortress.wall_rect(i+1)
				var axis := Vector2.RIGHT * brick.size.x if brick.size.x > brick.size.y else Vector2.DOWN * brick.size.y
				effects.burst(brick.get_center() + axis * ((hp[i]-1)/3.),Blast.Kind.HIT)


func draw_arch(canvas: Node2D, path: PackedVector2Array, owner: int, hover: bool) -> void:
	if atlas == null:
		Court.draw_gate(canvas,path,owner,0.0,hover)
		return
	var tint := Court.STONE if owner < 0 else GameConfig.faction_color(owner)
	if hover:
		canvas.draw_polyline(path,Color("#baffef",.6),6,true)
	canvas.draw_polyline(path,Court.INK,3,true)
	canvas.draw_polyline(path,tint.lightened(.25),1.25,true)
	for i in [1,2]:
		var t: float = i / 3.0
		canvas.draw_line(path[0].lerp(path[1],t),path[3].lerp(path[2],t),Court.SHADE,1,true)
		canvas.draw_line(path[0].lerp(path[3],t),path[1].lerp(path[2],t),Court.SHADE,1,true)
	var sprite := Court.gate_sprite((path[0]+path[2])*.5,27)
	stamp(canvas,7,sprite)
	if owner >= 0:
		var shield := PackedVector2Array()
		for v in [Vector2(110,90),Vector2(146,90),Vector2(146,115),Vector2(128,132),Vector2(110,115)]:
			shield.append(sprite.position + v * (sprite.size.x / 256.0))
		canvas.draw_colored_polygon(shield,tint)


class Gun extends Turret:
	func _draw() -> void:
		if battlefield.atlas == null:
			super._draw()
			return
		if is_destroyed:
			draw_set_transform(Vector2.ZERO,-rotation)
			battlefield.stamp(self,0,Rect2(-24,-24,48,48),Color("#736978"))
			battlefield.stamp(self,5,Rect2(-15,-13,26,26),Color("#ab9490"))
			battlefield.stamp(self,5,Rect2(1,0,16,16),Color("#826c6c"))
			draw_set_transform(Vector2.ZERO)
			return
		var tint := GameConfig.faction_color(faction_id)
		var flash := clampf(muzzle_flash,0,1) if not Style.low_effect() else 0.0
		draw_set_transform(Vector2.ZERO,-rotation)
		draw_circle(Vector2(2,4),25,Color("#10182370"))
		battlefield.stamp(self,0,Rect2(-26,-26,52,52))
		draw_arc(Vector2.ZERO,23,0,TAU,64,tint,1.6,true)
		draw_set_transform(Vector2.LEFT*flash*3)
		battlefield.stamp(self,1,Rect2(-36,-36,72,72))
		battlefield.stamp(self,2,Rect2(-36,-36,72,72),tint.lightened(.16))
		draw_circle(Vector2(-4,-3).rotated(-rotation),2.25,Color("#ffffffdf"),true,-1,true)
		if damage_flash > 0:
			draw_circle(Vector2.ZERO,22,Color(1,.82,.6,.55*damage_flash))
			draw_arc(Vector2.ZERO,24,0,TAU,48,Color(1,.4,.12,damage_flash),3,true)
		if flash > .01:
			draw_set_transform(Vector2.RIGHT*(33-flash*3),0,Vector2.ONE*sqrt(flash))
			for r in [15,10,7]:
				draw_circle(Vector2(3,0),r,Color(1,.56,.12,.15*flash))
			var burst := PackedVector2Array([Vector2(0,-4),Vector2(12,-7),Vector2(8,-2),
				Vector2(23,0),Vector2(9,2),Vector2(11,7),Vector2(0,4)])
			draw_colored_polygon(burst,Color(1,.77,.25,flash))
			draw_line(Vector2.ZERO,Vector2(12,0),Color(1,1,.89,flash),4,true)
		draw_set_transform(Vector2.ZERO)
