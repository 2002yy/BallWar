extends CanvasLayer

# G4-C debug panel: materials balance, per-faction materials gate and the build
# button. It never mutates simulation state directly; all actions go through
# Main. It is lab-only and does not exist in classic matches.

var _main = null
var _info_labels: Array = []
var _gate_buttons: Array = []
var _build_buttons: Array = []
var _model_label: Label = null
var _refresh_timer: float = 0.0


func setup(main) -> void:
	_main = main
	layer = 85
	_build()


func _build() -> void:
	var panel := PanelContainer.new()
	panel.position = Vector2(16, 84)
	panel.custom_minimum_size = Vector2(560, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.07, 0.09, 0.92)
	style.border_color = Color(0.94, 0.72, 0.24, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)

	var title := Label.new()
	title.text = "建设实验"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(1.0, 0.88, 0.58))
	box.add_child(title)

	_model_label = Label.new()
	_model_label.text = "建材：左侧倍率门 → 固定 10"
	_model_label.add_theme_font_size_override("font_size", 12)
	_model_label.add_theme_color_override("font_color", Color(0.94, 0.72, 0.24))
	box.add_child(_model_label)

	for faction_id in range(4):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		box.add_child(row)

		var name_label := Label.new()
		name_label.text = GameConfig.faction_nickname(faction_id)
		name_label.custom_minimum_size = Vector2(36, 0)
		name_label.add_theme_color_override("font_color", GameConfig.faction_color(faction_id).lightened(0.35))
		row.add_child(name_label)

		var info := Label.new()
		info.custom_minimum_size = Vector2(250, 0)
		info.add_theme_font_size_override("font_size", 12)
		info.add_theme_color_override("font_color", Color(0.84, 0.92, 0.96))
		row.add_child(info)
		_info_labels.append(info)

		var gate := Button.new()
		gate.text = "建材：关"
		gate.custom_minimum_size = Vector2(92, 0)
		gate.pressed.connect(_on_gate.bind(faction_id))
		row.add_child(gate)
		_gate_buttons.append(gate)

		var build := Button.new()
		build.text = "建造"
		build.custom_minimum_size = Vector2(72, 0)
		build.pressed.connect(_on_build.bind(faction_id))
		row.add_child(build)
		_build_buttons.append(build)

	set_process(true)


func _process(delta: float) -> void:
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = 0.2
	_refresh()


func _refresh() -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or not _main.runtime.construction_lab:
		queue_free()
		return
	var state = _main.runtime.construction
	if state == null:
		return
	for faction_id in range(4):
		var balance: int = state.balance(faction_id)
		var aux_id: int = state.auxiliary_id(faction_id)
		var info: Label = _info_labels[faction_id]
		var status := "未建"
		if aux_id > 0:
			var aux = _main.runtime.combat_turrets.get(aux_id)
			status = "已毁 %d" % aux_id if aux != null and is_instance_valid(aux) and bool(aux.is_destroyed) else "已建 %d" % aux_id
		info.text = "建材 %d/%d · %s" % [balance, ConstructionState.CAPACITY, status]

		var gate: Button = _gate_buttons[faction_id]
		gate.text = "建材：开" if state.gate_enabled(faction_id) else "建材：关"
		gate.disabled = _main.is_game_over or _main._restore_barrier_active or aux_id > 0

		var build: Button = _build_buttons[faction_id]
		var block: String = _main._construction_build_block(faction_id)
		build.disabled = not block.is_empty()
		if aux_id > 0:
			build.text = "已建" if status.begins_with("已建") else "已毁"
		elif balance < ConstructionState.COST:
			build.text = "%d/%d" % [balance, ConstructionState.COST]
		else:
			build.text = "建造"


func _on_gate(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main._toggle_construction_gate(faction_id)


func _on_build(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main._begin_construction_placement(faction_id)
