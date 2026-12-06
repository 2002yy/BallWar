extends Node2D

const BulletCollisionSparkScript = preload("res://scripts/render/BulletCollisionSpark.gd")

# G3-A debug-only bullet duel lab. It reuses the real Battlefield/BulletPool/
# Bullet nodes but disables normal chamber fire. No walls, no save, no formal
# match rules. Scenarios:
#   A: equal fire, head-on
#   B: left side has more fire
#   C: manual fire, adjustable right-side delay/angle (stagger / bypass)
#
# Keys: A/B/C switch scenario, T toggle collision, R restart, Space fire,
#       Q/E adjust right angle, Z/X adjust right delay.

const FIRE_INTERVAL: float = 1.0
const MAX_VOLLEYS: int = 5
const SPAWN_INSET: float = 70.0
# Manual fire with a delay keeps requests in a queue. Cap it so holding/repeating
# Space cannot grow the queue without bound while the lab is paused or busy.
const MAX_PENDING_SHOTS: int = 16
# Keep the duel in the top half so faction 0/1 start in their own territory;
# the exact map centre is a faction border and would consume spawned bullets.
const DUEL_Y_RATIO: float = 0.35

var _main = null
var _bf = null
var _pool = null
var _scenario: String = "A"
var _collision_enabled: bool = true
var _time: float = 0.0
var _volley_timer: float = FIRE_INTERVAL
var _volleys: int = 0
var _shots: int = 0
var _reached_left: int = 0
var _reached_right: int = 0
var _pending: Array = []
var _right_angle: float = 0.0
var _right_delay: float = 0.0
var _label: Label = null
var _hint: Label = null
var _duel_turrets: Array = []


func setup(main, scenario: String, collision_enabled: bool) -> void:
	_main = main
	_bf = main.runtime.battlefield
	_pool = main.runtime.bullet_pool
	_scenario = scenario if scenario in ["A", "B", "C"] else "A"
	_collision_enabled = collision_enabled
	_create_visual_turrets()
	_create_ui()
	# Lab-only presentation metrics (breakthrough count). Classic matches keep
	# this false so no extra signal work runs in the production path.
	_pool.lab_metrics_enabled = true
	_pool.bullets_collided.connect(_on_bullets_collided)
	_pool.bullet_reached_enemy_cell.connect(_on_bullet_reached_enemy_cell)
	set_process_unhandled_input(true)
	_volley_timer = FIRE_INTERVAL


func _create_visual_turrets() -> void:
	var map_size: float = float(_bf.grid_size * _bf.cell_size)
	var center: float = map_size * DUEL_Y_RATIO
	for faction_id in [0, 1]:
		var x: float = SPAWN_INSET if faction_id == 0 else map_size - SPAWN_INSET
		var turret = Turret.new()
		turret.setup(faction_id, _bf.to_global(Vector2(x, center)), _bf, _pool)
		turret.show_lab_aim = true
		turret.name = "DuelTurret_%d" % faction_id
		_main.board_root.add_child(turret)
		turret.set_physics_process(false)
		_duel_turrets.append(turret)


func _create_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "DuelLabUI"
	layer.layer = 80
	add_child(layer)

	var panel := PanelContainer.new()
	panel.position = Vector2(16, 16)
	panel.custom_minimum_size = Vector2(560, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.07, 0.11, 0.92)
	style.border_color = Color(0.30, 0.52, 0.68, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	panel.add_theme_stylebox_override("panel", style)
	layer.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var title := Label.new()
	title.text = "炮弹对决实验"
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(0.78, 0.94, 1.0))
	box.add_child(title)

	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", Color(0.86, 0.92, 0.98))
	box.add_child(_label)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	for scenario_id in ["A", "B", "C"]:
		var button := Button.new()
		button.text = "场景 %s" % scenario_id
		button.pressed.connect(_on_scenario_pressed.bind(scenario_id))
		row.add_child(button)
	var toggle := Button.new()
	toggle.text = "互撞：开" if _collision_enabled else "互撞：关"
	toggle.pressed.connect(_on_toggle_pressed)
	row.add_child(toggle)
	var restart := Button.new()
	restart.text = "重开"
	restart.pressed.connect(_on_restart_pressed)
	row.add_child(restart)

	_hint = Label.new()
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.74, 0.86))
	box.add_child(_hint)
	_update_label()


func _on_scenario_pressed(scenario_id: String) -> void:
	_request_restart(scenario_id, _collision_enabled)


func _on_toggle_pressed() -> void:
	_request_restart(_scenario, not _collision_enabled)


func _on_restart_pressed() -> void:
	_request_restart(_scenario, _collision_enabled)


func _request_restart(scenario_id: String, collision_enabled: bool) -> void:
	if _main == null or not is_instance_valid(_main):
		return
	_main.call_deferred("start_bullet_collision_lab", 40, scenario_id, collision_enabled)


func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	var key_event: InputEventKey = event
	if not key_event.pressed or key_event.echo:
		return
	match key_event.keycode:
		KEY_A:
			_request_restart("A", _collision_enabled)
		KEY_B:
			_request_restart("B", _collision_enabled)
		KEY_C:
			_request_restart("C", _collision_enabled)
		KEY_T:
			_request_restart(_scenario, not _collision_enabled)
		KEY_R:
			_request_restart(_scenario, _collision_enabled)
		KEY_SPACE:
			_fire_manual()
		KEY_Q:
			_right_angle = clampf(_right_angle - deg_to_rad(5.0), deg_to_rad(-45.0), deg_to_rad(45.0))
			_update_label()
		KEY_E:
			_right_angle = clampf(_right_angle + deg_to_rad(5.0), deg_to_rad(-45.0), deg_to_rad(45.0))
			_update_label()
		KEY_Z:
			_right_delay = clampf(_right_delay - 0.1, 0.0, 2.0)
			_update_label()
		KEY_X:
			_right_delay = clampf(_right_delay + 0.1, 0.0, 2.0)
			_update_label()
		_:
			return
	get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	if _main == null or not is_instance_valid(_main) or _pool == null:
		return
	_time += delta
	if _scenario in ["A", "B"]:
		_volley_timer -= delta
		if _volley_timer <= 0.0 and _volleys < MAX_VOLLEYS:
			_fire_volley()
			_volleys += 1
			_volley_timer = FIRE_INTERVAL
	for index in range(_pending.size() - 1, -1, -1):
		var entry: Dictionary = _pending[index]
		entry["time"] = float(entry["time"]) - delta
		if float(entry["time"]) <= 0.0:
			_fire(int(entry["faction"]), float(entry["y_offset"]), float(entry["angle"]))
			_pending.remove_at(index)
	_update_label()


func _fire_volley() -> void:
	if _scenario == "A":
		_fire(0, 0.0, 0.0)
		_fire(1, 0.0, 0.0)
	elif _scenario == "B":
		_fire(0, -6.0, 0.0)
		_fire(0, 6.0, 0.0)
		_fire(1, 0.0, 0.0)
	else:
		_fire_manual()


func _fire_manual() -> void:
	_fire(0, 0.0, 0.0)
	if _right_delay <= 0.0:
		_fire(1, 0.0, _right_angle)
	elif _pending.size() < MAX_PENDING_SHOTS:
		_pending.append({
			"time": _right_delay,
			"faction": 1,
			"y_offset": 0.0,
			"angle": _right_angle,
		})
	_update_label()


func _fire(faction_id: int, y_offset: float, angle: float) -> void:
	if _pool == null or _bf == null:
		return
	if _pool.get_active_count() >= GameConfig.get_max_active_bullets():
		# The pool would recycle the oldest bullet; in a controlled duel that
		# silently changes the experiment, so refuse the shot instead.
		return
	var map_size: float = float(_bf.grid_size * _bf.cell_size)
	var center: float = map_size * DUEL_Y_RATIO
	var origin := Vector2(SPAWN_INSET, center + y_offset) if faction_id == 0 else Vector2(map_size - SPAWN_INSET, center + y_offset)
	var direction := Vector2.RIGHT if faction_id == 0 else Vector2.LEFT
	direction = direction.rotated(angle)
	var bullet = _pool.spawn_bullet(faction_id, _bf.to_global(origin), direction, _bf, {})
	if bullet != null:
		bullet.turret_hit_check_timer = 999.0
	_shots += 1


func _on_bullets_collided(point: Vector2, first_faction: int, second_faction: int) -> void:
	if _bf == null or _main == null or _main.board_root == null:
		return
	var spark = BulletCollisionSparkScript.new()
	spark.name = "G3CollisionSpark"
	_main.board_root.add_child(spark)
	spark.setup(_bf.to_global(point), first_faction, second_faction)


func _update_label() -> void:
	if _label == null or _pool == null or _bf == null:
		return
	var pairs: int = int(_pool.bullet_collision_pairs_total)
	var active: int = int(_pool.get_active_count())
	_label.text = "场景 %s · 互撞 %s\n发射 %d · 抵消 %d 发（%d 对）· 在途 %d\n左方突破占格 %d · 右方突破占格 %d · 炮台伤害未启用" % [
		_scenario,
		"开" if _collision_enabled else "关",
		_shots, pairs * 2, pairs, active,
		_reached_left, _reached_right,
	]
	if _scenario == "C":
		_label.text += "\n右方延时 %.1fs · 角度 %d°（Q/E 每次 5°，Z/X 每次 0.1s）" % [_right_delay, int(round(rad_to_deg(_right_angle)))]
		_hint.text = "空格发射；Q/E 调角度；Z/X 调延时；A/B/C 场景；T 开关；R 重开"
	else:
		_hint.text = "A/B 自动齐射；空格追加一轮；A/B/C 场景；T 开关；R 重开"


func _on_bullet_reached_enemy_cell(faction_id: int) -> void:
	# Counts bullets that broke through and captured an enemy cell. The lab
	# disables turret hit checks, so this is NOT "hit the enemy turret".
	if faction_id == 0:
		_reached_left += 1
	elif faction_id == 1:
		_reached_right += 1
