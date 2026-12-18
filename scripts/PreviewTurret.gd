extends Node2D
class_name PreviewTurret

# V07-2 menu preview turret: reuses the exact battle miniature turret renderer
# so menu and battle share one model language. Faction colour comes live from
# GameConfig.faction_color(faction_id). Presentation only.

const TurretRenderer = preload("res://scripts/render/TurretRenderer.gd")

@export var faction_id: int = 0
@export var barrel_angle_deg: float = 45.0
@export var radius: float = 26.0
@export var show_bolts: bool = true


func _draw() -> void:
	if radius <= 2.0:
		return
	draw_set_transform(Vector2.ZERO, deg_to_rad(barrel_angle_deg), Vector2.ONE)
	TurretRenderer.draw(self, {
		"color": GameConfig.faction_color(faction_id),
		"radius": radius,
		"health_ratio": 1.0,
		"destroyed": false,
		"neutral": false,
		"damage_flash": 0.0,
		"destroy_time": -1.0,
		"muzzle_flash": 0.0,
		"burst_ratio": 0.0,
		"locked": false,
		"stockpile_enabled": false,
		"stockpile_ratio": 0.0,
		"stockpile_ready": false,
		"stockpile_ready_flash": 0.0,
		"upgrade_level": 0 if not show_bolts else 1,
		"upgrade_flash": 0.0,
		"auxiliary": false,
	})
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
