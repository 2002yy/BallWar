extends Area2D
class_name ControlBall

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")

var velocity = Vector2.ZERO
var radius = 5.8
var faction_id = 0

func setup(fid: int, pos: Vector2, vel: Vector2) -> void:
    faction_id = fid
    position = pos
    velocity = vel

func _ready() -> void:
    var shape = CircleShape2D.new()
    shape.radius = radius
    var cs = CollisionShape2D.new()
    cs.shape = shape
    add_child(cs)
    z_index = 12
    queue_redraw()

func _draw() -> void:
    var c = GameConfig.faction_color(faction_id)
    if ArtStyle.miniature_enabled():
        c = ArtStyle.bullet_color(c)
        # Crisp tabletop bead: soft drop shadow, dark rim, bright body, white
        # specular and a small lower shade. Radius is the physics radius.
        draw_circle(Vector2(1.2, 1.6), radius + 1.2, Color(0, 0, 0, 0.22))
        draw_circle(Vector2.ZERO, radius + 0.9, Color("#18222B"))
        draw_circle(Vector2.ZERO, radius, c)
        draw_circle(Vector2(radius * 0.20, radius * 0.26), radius * 0.56, Color(c.darkened(0.24), 0.52))
        if not ArtStyle.low_effect():
            draw_arc(Vector2.ZERO, radius * 0.80, 0.65, 2.35, 9, Color(c.lightened(0.54), 0.92), 1.0)
            draw_arc(Vector2.ZERO, radius * 0.82, 3.44, 5.68, 9, Color.WHITE, 0.8)
        draw_circle(Vector2(-radius * 0.30, -radius * 0.32), radius * 0.30, Color(1, 1, 1, 0.86))
        return
    draw_circle(Vector2(1.6, 1.8), radius + 1.4, Color(0, 0, 0, 0.25))
    draw_circle(Vector2.ZERO, radius + 0.8, Color(0.03, 0.03, 0.03, 0.85))
    draw_circle(Vector2.ZERO, radius, c.lightened(0.08))
    draw_circle(Vector2(1.0, 1.0), radius * 0.62, c.darkened(0.18))
    draw_circle(Vector2(-1.7, -1.7), radius * 0.30, Color(1, 1, 1, 0.80))
