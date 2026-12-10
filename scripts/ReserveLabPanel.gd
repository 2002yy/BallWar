extends CanvasLayer

# G4-B debug panel: reserve balance, gate toggle and the two paid items.
# It is a lab-only overlay; it never mutates simulation state directly and it
# does not exist in classic matches or trial builds.

var _main = null
var _info_labels: Array = []
var _gate_buttons: Array = []
var _ball_buttons: Array = []
var _blast_buttons: Array = []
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
	style.border_color = Color(0.26, 0.72, 0.64, 0.9)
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
	title.text = "储备经济实验"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(0.78, 0.94, 0.90))
	box.add_child(title)

	_model_label = Label.new()
	_model_label.text = "收入：左侧倍率门 → 固定储备"
	_model_label.add_theme_font_size_override("font_size", 12)
	_model_label.add_theme_color_override("font_color", Color(0.56, 0.86, 0.78))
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
		info.custom_minimum_size = Vector2(230, 0)
		info.add_theme_font_size_override("font_size", 12)
		info.add_theme_color_override("font_color", Color(0.84, 0.92, 0.96))
		row.add_child(info)
		_info_labels.append(info)

		var gate := Button.new()
		gate.text = "储备门：关"
		gate.custom_minimum_size = Vector2(92, 0)
		gate.pressed.connect(_on_gate.bind(faction_id))
		row.add_child(gate)
		_gate_buttons.append(gate)

		var ball := Button.new()
		ball.text = "加球"
		ball.custom_minimum_size = Vector2(64, 0)
		ball.pressed.connect(_on_ball.bind(faction_id))
		row.add_child(ball)
		_ball_buttons.append(ball)

		var blast := Button.new()
		blast.text = "爆炸"
		blast.custom_minimum_size = Vector2(64, 0)
		blast.pressed.connect(_on_blast.bind(faction_id))
		row.add_child(blast)
		_blast_buttons.append(blast)

	set_process(true)


func _process(delta: float) -> void:
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = 0.2
	_refresh()


func _refresh() -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or not _main.runtime.reserve_lab:
		queue_free()
		return
	var economy = _main.runtime.reserve_economy
	if economy == null:
		return
	if _model_label != null:
		_model_label.text = "收入：左侧倍率门 → 固定储备" if economy.income_model() == int(ReserveEconomy.IncomeModel.MULTIPLIER) else "收入：pending 转存（历史对照）"
	for faction_id in range(4):
		var chamber = _main.runtime.chambers.get(faction_id)
		var ball_count: int = chamber.balls.size() if chamber != null and is_instance_valid(chamber) else 0
		var pending: int = int(chamber.pending_count) if chamber != null and is_instance_valid(chamber) else 0
		var balance: int = economy.balance(faction_id)
		var gate_on: bool = bool(_main.runtime.reserve_gates[faction_id])
		var info: Label = _info_labels[faction_id]
		info.text = "球 %d/%d · 待发 %d · 储备 %d/%d" % [
			ball_count, GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER, pending,
			balance, ReserveEconomy.CAPACITY,
		]
		var gate: Button = _gate_buttons[faction_id]
		gate.text = "储备门：开" if gate_on else "储备门：关"
		gate.disabled = _main.is_game_over or _main._restore_barrier_active

		var ball_button: Button = _ball_buttons[faction_id]
		var ball_block: String = _main._reserve_add_ball_block(faction_id)
		var ball_ok: bool = ball_block.is_empty() and balance >= economy.add_ball_cost()
		ball_button.disabled = not ball_ok
		ball_button.text = "加球 %d" % economy.add_ball_cost()

		var blast_button: Button = _blast_buttons[faction_id]
		var blast_block: String = _main._reserve_blast_block(faction_id)
		var blast_ok: bool = blast_block.is_empty() and balance >= economy.lucky_blast_cost()
		blast_button.disabled = not blast_ok
		blast_button.text = "爆炸 %d" % economy.lucky_blast_cost()


func _on_gate(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main._toggle_reserve_gate(faction_id)


func _on_ball(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main._buy_add_ball(faction_id, int(FactionAIState.Controller.HUMAN))


func _on_blast(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main._buy_lucky_blast(faction_id, int(FactionAIState.Controller.HUMAN))
