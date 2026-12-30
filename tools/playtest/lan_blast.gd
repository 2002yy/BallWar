extends Node2D
## Cosmetic only. No timers, random draws or callbacks into the host.
const Style = preload("res://scripts/render/ArtStyle.gd")
enum Kind { CAPTURE, HIT, BREACH, WRECK }
const RADII := [12.,26.,42.,59.]
const LIFETIMES := [.21,.36,.58,.82]
const LIMIT := 16

var shader := Shader.new()
var pool: Array[ColorRect] = []
var remaining: Array[float] = []
var kinds: Array[int] = []


func _ready() -> void:
	z_index = 22
	set_process(false)
	if not Style.low_effect():
		var folder: String = get_script().resource_path.get_base_dir()
		shader.code = FileAccess.get_file_as_string(folder.path_join("lan_blast.gdshader"))


func _slot(kind: Kind) -> int:
	var victim := -1
	for i in pool.size():
		if remaining[i] <= 0.:
			return i
		if kinds[i] < kind and (victim < 0 or kinds[i] < kinds[victim] or
				(kinds[i] == kinds[victim] and remaining[i] < remaining[victim])):
			victim = i
	if pool.size() >= LIMIT:
		return victim
	var sprite := ColorRect.new()
	sprite.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fx := ShaderMaterial.new()
	fx.shader = shader
	sprite.material = fx
	add_child(sprite)
	pool.append(sprite)
	remaining.append(0.)
	kinds.append(kind)
	return pool.size()-1


func burst(at: Vector2, kind: Kind) -> void:
	if Style.low_effect() or shader.code.is_empty():
		return
	var i := _slot(kind)
	if i < 0:
		return
	kinds[i] = kind
	remaining[i] = LIFETIMES[kind]
	var sprite := pool[i]
	sprite.size = Vector2.ONE * (2. * RADII[kind])
	sprite.position = at - sprite.size*.5
	sprite.material.set_shader_parameter("age",0.)
	sprite.material.set_shader_parameter("power",.18 + .27*kind)
	sprite.material.set_shader_parameter("salt",fposmod(at.dot(Vector2(.17,.69)),97.))
	sprite.show()
	set_process(true)


func _process(delta: float) -> void:
	var running := false
	for i in pool.size():
		if remaining[i] <= 0.:
			continue
		remaining[i] -= delta
		if remaining[i] <= 0.:
			pool[i].hide()
			continue
		running = true
		pool[i].material.set_shader_parameter("age",1. - remaining[i]/LIFETIMES[kinds[i]])
	set_process(running)
