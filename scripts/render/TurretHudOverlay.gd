extends Node2D

# V07-2 presentation-only health bar overlay for miniature turrets.
# Turret nodes rotate with their barrel, so a bar drawn inside Turret._draw would
# rotate (or mismatch cached draw commands vs current transform). This child is
# top_level, stays axis-aligned and follows the turret's position each frame.
# It reads health/upgrade/destroyed presentation state only; it never writes
# simulation state and draws nothing in legacy A/B styles.

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")
const TurretRenderer = preload("res://scripts/render/TurretRenderer.gd")

var turret = null
var _last_ratio: float = -2.0
var _last_level: int = -99
var _last_destroyed: bool = false
var _last_miniature: bool = true


func setup(owner_turret) -> void:
	turret = owner_turret


func _ready() -> void:
	top_level = true
	z_index = 16
	position = (turret as Node2D).position if turret is Node2D else Vector2.ZERO
	if turret != null and is_instance_valid(turret):
		var r: float = float(turret.health) / float(maxi(1, int(turret.max_health)))
		_last_ratio = r
		_last_level = int(turret.upgrade_level)
		_last_destroyed = bool(turret.is_destroyed)
	queue_redraw()


func _process(_delta: float) -> void:
	if turret == null or not is_instance_valid(turret):
		return
	if turret is Node2D:
		position = (turret as Node2D).position
	rotation = -get_canvas_transform().get_rotation()
	var ratio: float = float(turret.health) / float(maxi(1, int(turret.max_health)))
	var level: int = int(turret.upgrade_level)
	var dead: bool = bool(turret.is_destroyed)
	var mini: bool = ArtStyle.slot_style(ArtStyle.SLOT_TURRET) == ArtStyle.MINIATURE_MODERN
	if absf(ratio - _last_ratio) > 0.001 or level != _last_level or dead != _last_destroyed or mini != _last_miniature:
		_last_ratio = ratio
		_last_level = level
		_last_destroyed = dead
		_last_miniature = mini
		queue_redraw()


func _draw() -> void:
	if turret == null or not is_instance_valid(turret):
		return
	if not ArtStyle.miniature_enabled() or bool(turret.is_destroyed):
		return
	var ratio: float = float(turret.health) / float(maxi(1, int(turret.max_health)))
	# Put bottom-edge health bars on the inward side, clear of the HUD.
	var field = turret.battlefield
	if field is Battlefield:
		var screen_offset := get_canvas_transform().basis_xform(position - field.position - Vector2.ONE * field.map_pixel_size() * 0.5)
		if screen_offset.y > get_canvas_transform().get_scale().x * (field.map_pixel_size() * 0.5 - 38.0):
			draw_set_transform(Vector2(0, -65))
	TurretRenderer.draw_health_overlay(self, ratio, float(GameConfig.TURRET_RADIUS))
