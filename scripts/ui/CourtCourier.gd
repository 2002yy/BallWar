extends TextureRect

enum Mood { LETTER, SWEAT, SALUTE, CHEER, ANGRY, SCOUT }
var mood := -1
var _face := AtlasTexture.new()
var _nod := 0.0


func _init() -> void:
	_face.atlas = preload("res://assets/ui/court_courier.png")
	texture = _face
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	pose(Mood.LETTER)


func pose(expression: int, delta := 0.0, motion := false) -> void:
	if expression != mood:
		mood = expression
		_face.region = Rect2(192 * mood, 0, 192, 192)
		_nod = 0.0
	_nod = minf(1.0, _nod + delta * 4.0)
	var lift := sin(_nod * PI) * 0.075 if motion else 0.0
	scale = Vector2(1.0 - lift * 0.5, 1.0 + lift)
