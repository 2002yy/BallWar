extends CanvasLayer

# G4-D debug panel for the combined development mode. One authoritative
# direction per faction; every button goes through Main and reads the same
# DevelopmentState the simulation uses.

var _main = null
var _info_labels: Array = []
var _mode_buttons: Array = []   # Array[Array[Button]] indexed by faction
var _ball_buttons: Array = []
var _blast_buttons: Array = []
var _build_buttons: Array = []
var _flood_buttons: Array = []
var _gravity_buttons: Array = []
var _policy_buttons: Array = []
var _upgrade_primary_buttons: Array = []
var _upgrade_aux_buttons: Array = []
var _diplomacy_target: OptionButton = null
var _diplomacy_propose_btn: Button = null
var _diplomacy_accept_btn: Button = null
var _diplomacy_reject_btn: Button = null
var _diplomacy_betray_btn: Button = null
var _diplomacy_terms_label: Label = null
var _controller_buttons: Array = []
var _observer_buttons: Array = []
var _refresh_timer: float = 0.0
var _formal_mode: bool = false
var _human_faction: int = -1
var _formal_status_label: Label = null
var _war_review_button: Button = null
var _panel_container: PanelContainer = null
var _panel_toggle_button: Button = null
var _panel_collapsed: bool = false

const MODE_LABELS: Array[String] = ["生产", "储备", "建设"]
const GOAL_LABELS: Array[String] = ["生产", "投资加球", "准备爆炸", "建设炮台", "升级炮台"]
const ACCENT := Color(0.46, 0.78, 0.96)
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")


func setup(main, formal_mode: bool = false, human_faction: int = -1) -> void:
	_main = main
	_formal_mode = formal_mode
	_human_faction = human_faction
	layer = 85
	_build()


func set_war_review_available(available: bool) -> void:
	if _war_review_button != null and is_instance_valid(_war_review_button):
		_war_review_button.visible = bool(available)


# V07-0: live resize refit for the command/dev panel and its collapse toggle.
# Keeps every control inside the logical viewport and anchored to the right
# edge when the panel itself is wider than the available strip.
func refit(view_size: Vector2) -> void:
	if _panel_container == null or not is_instance_valid(_panel_container):
		return
	var panel_w: float = float(_panel_container.custom_minimum_size.x)
	var max_w: float = maxf(320.0, view_size.x - 24.0)
	if panel_w > max_w:
		_panel_container.custom_minimum_size.x = max_w
		panel_w = max_w
	# The panel itself starts below the V07-0 top status band; its collapse
	# toggle lives in the free left end of the top status band, clear of the
	# centered top panel, the action buttons and the enlarged battlefield.
	_panel_container.position = Vector2(16.0, 92.0)
	if _panel_toggle_button != null and is_instance_valid(_panel_toggle_button):
		var toggle_w: float = maxf(72.0, float(_panel_toggle_button.custom_minimum_size.x))
		var toggle_x: float = clampf(14.0, 8.0, maxf(8.0, view_size.x - toggle_w - 8.0))
		if _formal_mode and _main.runtime.current_layout.has("field_edge"):
			toggle_x = minf(_main.runtime.current_layout.field_edge, (view_size.x - 780) * 0.5 - toggle_w - 8)
		_panel_toggle_button.position = Vector2(toggle_x, 30.0)


func _faction_label(faction_id: int) -> String:
	if faction_id >= 0 and _main != null and _main.runtime != null:
		var map_id: String = str(_main.runtime.map_id)
		if not MapRules.faction_setup(map_id).is_empty():
			return MapRules.faction_display_name(map_id, faction_id)
	return GameConfig.faction_nickname(faction_id)


func _build() -> void:
	var panel := PanelContainer.new()
	panel.position = Vector2(16, 92)
	var panel_fc: int = int(_main.runtime.faction_count)
	var dense: bool = panel_fc > 6
	var lab: bool = _formal_mode and _main.runtime.formal_config.get("play_mode") == FormalMatchConfigScript.PLAY_LAB
	panel.custom_minimum_size = Vector2(820 if panel_fc > 4 else 780, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.07, 0.09, 0.92)
	style.border_color = Color(0.46, 0.78, 0.96, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)
	_panel_container = panel
	# M1-6A T1: on 7/8-faction boards the command panel covers almost the whole
	# board. Keep a small always-visible toggle so the player can inspect the
	# live battlefield without losing access to the panel.
	_panel_toggle_button = Button.new()
	_panel_toggle_button.name = "PanelCollapseButton"
	_panel_toggle_button.text = "收起指挥"
	_panel_toggle_button.add_theme_font_size_override("font_size", 12)
	_panel_toggle_button.position = Vector2(14.0, 30.0)
	_panel_toggle_button.custom_minimum_size = Vector2(120, 32)
	_panel_toggle_button.tooltip_text = "收起/展开策略指挥面板，便于观察棋盘；收起时保留当前发展方向"
	_panel_toggle_button.pressed.connect(_toggle_panel_visibility)
	add_child(_panel_toggle_button)
	if _formal_mode and _main.runtime.current_layout.has("field_edge") and _main.runtime.formal_config.get("play_mode") == FormalMatchConfigScript.PLAY_LAB:
		preload("res://scripts/ui/CommandSkin.gd").dress(_panel_toggle_button)
		if _main.runtime.map_id == MapRules.RING_MAZE:
			_panel_toggle_button.tooltip_text = "环形迷宫 · 击破闸门，争夺中央 64 格。展开实验室切换控制和发展方向。"
		for ch in _main.runtime.chambers.values():
			ch.set_court_font(preload("res://assets/ui/fonts/Strong.tres"))

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)

	var title := Label.new()
	if _formal_mode:
		title.text = FormalMatchConfigScript.play_mode_label(str(_main.runtime.formal_config.get("play_mode", "")))
		if lab and _main.runtime.map_id == MapRules.RING_MAZE and _main.runtime.current_layout.has("field_edge"):
			title.text += "  ·  环形迷宫    击破闸门，争夺中央 64 格"
	else:
		title.text = "综合发展实验"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(0.78, 0.90, 0.98))
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	header.add_child(title)
	var header_spacer := Control.new()
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(header_spacer)
	_war_review_button = Button.new()
	_war_review_button.text = "战报"
	_war_review_button.add_theme_font_size_override("font_size", 11)
	_war_review_button.visible = _formal_mode and _main.has_method("has_war_review") and _main.has_war_review()
	_war_review_button.pressed.connect(Callable(_main, "open_war_review"))
	header.add_child(_war_review_button)
	box.add_child(header)

	var hint := Label.new()
	if _formal_mode:
		var formal_mode: String = str(_main.runtime.formal_config.get("play_mode", ""))
		if formal_mode == FormalMatchConfigScript.PLAY_LAB:
			hint.text = "战争实验室 · 可逐阵营切换控制者 · 观察对象只影响查看"
		elif formal_mode == FormalMatchConfigScript.PLAY_SPECTATE:
			hint.text = "战争观战 · %d 阵营 AI 自主战争 · 只读" % int(_main.runtime.faction_count)
		else:
			hint.text = "策略指挥 · 仅可操作己方 · AI 阵营只读"
	else:
		hint.text = "左门只产生当前方向收益 · 免费加球全模式关闭 · 加球/爆炸仅储备 · 建塔仅建设"
	hint.add_theme_font_size_override("font_size", 12)
	hint.add_theme_color_override("font_color", Color(0.62, 0.80, 0.90))
	box.add_child(hint)

	if _formal_mode:
		_formal_status_label = Label.new()
		_formal_status_label.add_theme_font_size_override("font_size", 12)
		_formal_status_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.36))
		box.add_child(_formal_status_label)

	if _formal_mode:
		var observe_row := HBoxContainer.new()
		observe_row.add_theme_constant_override("separation", 4)
		var observe_label := Label.new()
		observe_label.text = "观察"
		observe_label.custom_minimum_size = Vector2(36, 0)
		observe_row.add_child(observe_label)
		for faction in range(int(_main.runtime.faction_count)):
			var observe_button := Button.new()
			observe_button.text = _faction_label(faction)
			observe_button.custom_minimum_size = Vector2(42 if dense else (46 if int(_main.runtime.faction_count) > 4 else 54), 0)
			observe_button.pressed.connect(_on_observe.bind(faction))
			observe_row.add_child(observe_button)
			_observer_buttons.append(observe_button)
		box.add_child(observe_row)
		var restart := Button.new()
		restart.text = "重开"
		restart.pressed.connect(func(): _main.restart_formal_match())
		header.add_child(restart)

	# F2-C0 fire policy row: compact (label + four faction buttons) so it does not
	# widen the panel. Only shown when the match runs the shared-inventory pipeline.
	if _main.runtime != null and _main.runtime.fire_system != null:
		var policy_row := HBoxContainer.new()
		policy_row.add_theme_constant_override("separation", 4)
		var policy_label := Label.new()
		policy_label.text = "火力"
		policy_label.custom_minimum_size = Vector2(36, 0)
		policy_row.add_child(policy_label)
		for faction in range(int(_main.runtime.faction_count)):
			var policy_button := Button.new()
			policy_button.text = "%s:持续" % _faction_label(faction)
			policy_button.custom_minimum_size = Vector2(60 if dense else (66 if int(_main.runtime.faction_count) > 4 else 80), 0)
			if dense:
				policy_button.add_theme_font_size_override("font_size", 10)
			policy_button.pressed.connect(_on_policy.bind(faction))
			policy_row.add_child(policy_button)
			_policy_buttons.append(policy_button)
		box.add_child(policy_row)

	# F2-C1 upgrade row: per faction one button for the primary turret and one
	# for the auxiliary entity (disabled until built). Pays construction materials.
	if _main.runtime != null and _main.runtime.fire_system != null and _main.runtime.development != null:
		var upgrade_row := HBoxContainer.new()
		upgrade_row.add_theme_constant_override("separation", 4)
		var upgrade_label := Label.new()
		upgrade_label.text = "升级"
		upgrade_label.custom_minimum_size = Vector2(36, 0)
		upgrade_row.add_child(upgrade_label)
		for faction in range(int(_main.runtime.faction_count)):
			var primary_btn := Button.new()
			primary_btn.text = "主Lv1"
			primary_btn.custom_minimum_size = Vector2(42 if dense else (54 if int(_main.runtime.faction_count) > 4 else 72), 0)
			if dense:
				primary_btn.add_theme_font_size_override("font_size", 10)
			primary_btn.pressed.connect(_on_upgrade.bind(faction, false))
			upgrade_row.add_child(primary_btn)
			_upgrade_primary_buttons.append(primary_btn)
			var aux_btn := Button.new()
			aux_btn.text = "副—"
			aux_btn.custom_minimum_size = Vector2(42 if dense else (54 if int(_main.runtime.faction_count) > 4 else 72), 0)
			if dense:
				aux_btn.add_theme_font_size_override("font_size", 10)
			aux_btn.pressed.connect(_on_upgrade.bind(faction, true))
			upgrade_row.add_child(aux_btn)
			_upgrade_aux_buttons.append(aux_btn)
		box.add_child(upgrade_row)

	# D1 minimal diplomacy row (player/HUMAN actor): choose target, propose a
	# bilateral land-compensation alliance, accept/reject incoming proposals,
	# or betray an existing ally. V07 will replace this with the icon/relation bar.
	if _formal_mode and _main.runtime != null and _main.runtime.diplomacy != null:
		var diplo_row := HBoxContainer.new()
		diplo_row.add_theme_constant_override("separation", 4)
		var diplo_label := Label.new()
		diplo_label.text = "外交"
		diplo_label.custom_minimum_size = Vector2(36, 0)
		diplo_row.add_child(diplo_label)
		_diplomacy_target = OptionButton.new()
		for faction in range(int(_main.runtime.faction_count)):
			_diplomacy_target.add_item(_faction_label(faction), faction)
		_diplomacy_target.select(1)
		diplo_row.add_child(_diplomacy_target)
		_diplomacy_propose_btn = Button.new()
		_diplomacy_propose_btn.text = "提议"
		_diplomacy_propose_btn.pressed.connect(_on_diplomacy_propose)
		diplo_row.add_child(_diplomacy_propose_btn)
		_diplomacy_accept_btn = Button.new()
		_diplomacy_accept_btn.text = "接受"
		_diplomacy_accept_btn.pressed.connect(_on_diplomacy_respond.bind(true))
		diplo_row.add_child(_diplomacy_accept_btn)
		_diplomacy_reject_btn = Button.new()
		_diplomacy_reject_btn.text = "拒绝"
		_diplomacy_reject_btn.pressed.connect(_on_diplomacy_respond.bind(false))
		diplo_row.add_child(_diplomacy_reject_btn)
		_diplomacy_betray_btn = Button.new()
		_diplomacy_betray_btn.text = "背叛"
		_diplomacy_betray_btn.pressed.connect(_on_diplomacy_betray)
		diplo_row.add_child(_diplomacy_betray_btn)
		box.add_child(diplo_row)
		# Full terms of an incoming/outgoing proposal: proposer, compensation
		# cells, protection period and remaining response time.
		_diplomacy_terms_label = Label.new()
		_diplomacy_terms_label.name = "DiplomacyTermsLabel"
		_diplomacy_terms_label.add_theme_font_size_override("font_size", 12)
		_diplomacy_terms_label.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62))
		_diplomacy_terms_label.visible = false
		box.add_child(_diplomacy_terms_label)

	for faction_id in range(int(_main.runtime.faction_count)):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		box.add_child(row)

		var name_label := Label.new()
		name_label.text = _faction_label(faction_id)
		name_label.custom_minimum_size = Vector2(36, 0)
		name_label.add_theme_color_override("font_color", GameConfig.faction_color(faction_id).lightened(0.35))
		row.add_child(name_label)

		var info := Label.new()
		info.custom_minimum_size = Vector2(210 if dense else (190 if int(_main.runtime.faction_count) > 4 else 250), 0)
		info.add_theme_font_size_override("font_size", 12)
		info.add_theme_color_override("font_color", Color(0.84, 0.92, 0.96))
		row.add_child(info)
		_info_labels.append(info)

		var mode_row: Array = []
		for mode_value in range(3):
			var mode_button := Button.new()
			mode_button.text = MODE_LABELS[mode_value]
			mode_button.custom_minimum_size = Vector2(38 if int(_main.runtime.faction_count) > 4 else 46, 0)
			mode_button.pressed.connect(_on_mode.bind(faction_id, mode_value))
			row.add_child(mode_button)
			mode_row.append(mode_button)
		_mode_buttons.append(mode_row)

		var ball := Button.new()
		ball.text = "加球"
		ball.custom_minimum_size = Vector2(52 if int(_main.runtime.faction_count) > 4 else 62, 0)
		ball.pressed.connect(_on_ball.bind(faction_id))
		row.add_child(ball)
		_ball_buttons.append(ball)

		var blast := Button.new()
		blast.text = "爆炸"
		blast.custom_minimum_size = Vector2(52 if int(_main.runtime.faction_count) > 4 else 62, 0)
		blast.pressed.connect(_on_blast.bind(faction_id))
		row.add_child(blast)
		_blast_buttons.append(blast)

		var build := Button.new()
		build.text = "建造"
		build.custom_minimum_size = Vector2(48 if int(_main.runtime.faction_count) > 4 else 60, 0)
		build.pressed.connect(_on_build.bind(faction_id))
		row.add_child(build)
		_build_buttons.append(build)

		var flood := Button.new()
		flood.text = "泄洪"
		flood.custom_minimum_size = Vector2(52 if int(_main.runtime.faction_count) > 4 else 62, 0)
		flood.pressed.connect(_on_flood.bind(faction_id))
		row.add_child(flood)
		_flood_buttons.append(flood)

		if _formal_mode and _main.runtime != null and _main.runtime.local_gravity != null:
			var gravity := Button.new()
			gravity.text = "引力"
			gravity.custom_minimum_size = Vector2(40 if int(_main.runtime.faction_count) > 4 else 46, 0)
			gravity.pressed.connect(_on_gravity.bind(faction_id))
			row.add_child(gravity)
			_gravity_buttons.append(gravity)

		if _formal_mode:
			var controller := Button.new()
			controller.text = "AI"
			controller.custom_minimum_size = Vector2(42 if dense else (46 if int(_main.runtime.faction_count) > 4 else 58), 0)
			if dense:
				controller.add_theme_font_size_override("font_size", 10)
			controller.pressed.connect(_on_toggle_controller.bind(faction_id))
			row.add_child(controller)
			_controller_buttons.append(controller)

	if lab:
		NeutralTheme.apply_panel(panel, true, 6, 10)
		NeutralTheme.apply_button(_panel_toggle_button, 12, true)
		title.add_theme_color_override("font_color", NeutralTheme.WARN)
		title.text += "   /   " + MapRules.display_name(_main.runtime.map_id)
		if panel_fc == 4:
			for button in box.find_children("*", "Button", true, false):
				if button is OptionButton:
					continue
				NeutralTheme.apply_button(button, 12, button in _controller_buttons)
	set_process(true)


func _process(delta: float) -> void:
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = 0.2
	if _panel_collapsed:
		_apply_panel_toggle_text()
	else:
		_refresh()


func _current_human_faction() -> int:
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or _main.runtime.ai_state == null:
		return -1
	if _human_faction >= 0 and _human_faction < int(_main.runtime.faction_count) \
		and int(_main.runtime.ai_state.controller_kind[_human_faction]) == int(FactionAIState.Controller.HUMAN):
		return _human_faction
	for faction_id in range(int(_main.runtime.faction_count)):
		if int(_main.runtime.ai_state.controller_kind[faction_id]) == int(FactionAIState.Controller.HUMAN):
			return faction_id
	return -1


func _panel_toggle_text() -> String:
	if not _panel_collapsed:
		return "收起指挥"
	var human: int = _current_human_faction()
	if human >= 0 and _main.runtime.development != null:
		var mode: int = clampi(int(_main.runtime.development.mode(human)), 0, MODE_LABELS.size() - 1)
		return "展开指挥·%s" % MODE_LABELS[mode]
	return "展开指挥"


func _apply_panel_toggle_text() -> void:
	if _panel_toggle_button != null and is_instance_valid(_panel_toggle_button):
		_panel_toggle_button.text = _panel_toggle_text()


func _toggle_panel_visibility() -> void:
	if _panel_container == null or not is_instance_valid(_panel_container):
		return
	_panel_collapsed = not _panel_collapsed
	_panel_container.visible = not _panel_collapsed
	if _panel_collapsed:
		_apply_panel_toggle_text()
	else:
		_refresh()


func is_panel_collapsed() -> bool:
	return _panel_collapsed


func _diplomacy_block_reason_text(reason: String, target_id: int, proposer: int) -> String:
	var target_label: String = _faction_label(target_id)
	match reason:
		"two_left":
			return "仅剩两方，终局禁止结盟"
		"has_ally":
			if _main != null and _main.runtime != null and _main.runtime.diplomacy != null \
				and proposer >= 0 and int(_main.runtime.diplomacy.ally_of(proposer)) >= 0:
				return "你已有盟友（每方最多1名盟友）"
			return "%s 已有盟友（每方最多1名盟友）" % target_label
		"blocked":
			return "与 %s 处于背叛/解盟封锁期" % target_label
		"pending":
			return "已有待回应的结盟提案"
		"no_border":
			return "与 %s 无接壤边界" % target_label
		"no_compensation":
			return "没有可用于补偿的边界格"
		"self":
			return "不能向自己提议"
		"dead":
			return "目标已淘汰或不可用"
		"inactive":
			return "对局未启用手动外交"
		"":
			return ""
	return "当前不可提议（%s）" % reason


func _refresh() -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or not _main._development_active():
		queue_free()
		return
	_apply_panel_toggle_text()
	var development: DevelopmentState = _main.runtime.development
	var economy: ReserveEconomy = development.reserve
	if economy == null:
		return
	var blocked_switch: bool = _main.is_game_over or _main._restore_barrier_active
	for faction_id in range(int(_main.runtime.faction_count)):
		var current: int = development.mode(faction_id)
		var chamber = _main.runtime.chambers.get(faction_id)
		var ball_count: int = chamber.balls.size() if chamber != null and is_instance_valid(chamber) else 0
		var pending: int = int(chamber.pending_count) if chamber != null and is_instance_valid(chamber) else 0
		var aux_id: int = development.auxiliary_id(faction_id)
		var aux_status := "未建"
		if aux_id > 0:
			var aux = _main.runtime.combat_turrets.get(aux_id)
			aux_status = "已毁 %d" % aux_id if aux != null and is_instance_valid(aux) and bool(aux.is_destroyed) else "已建 %d" % aux_id
		var controller: int = int(FactionAIState.Controller.SCRIPT)
		var control_text := "手动"
		if _main.runtime.ai_state != null:
			controller = int(_main.runtime.ai_state.controller_kind[faction_id])
			if controller == int(FactionAIState.Controller.AI):
				var goal: int = int(_main.runtime.ai_state.goal[faction_id])
				control_text = "AI·%s" % GOAL_LABELS[clampi(goal, 0, GOAL_LABELS.size() - 1)]
			elif controller == int(FactionAIState.Controller.HUMAN):
				control_text = "人类"
		var human_blocked: bool = controller == int(FactionAIState.Controller.AI)
		if _formal_mode:
			var play_mode: String = str(_main.runtime.formal_config.get("play_mode", ""))
			if play_mode == FormalMatchConfigScript.PLAY_LAB:
				human_blocked = controller != int(FactionAIState.Controller.HUMAN)
			else:
				human_blocked = _human_faction < 0 or faction_id != _human_faction
		var info: Label = _info_labels[faction_id]
		info.text = "%s · %s · 储备 %d · 建材 %d · 球 %d/%d · %s" % [
			control_text, MODE_LABELS[current], development.reserve_balance(faction_id),
			development.material_balance(faction_id), ball_count,
			GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER, aux_status,
		]
		info.text += " · 待发 %d" % pending
		# F2-A: the chamber no longer shows a firing countdown, so the queue that
		# has left the chamber and is waiting in the turret needs its own number.
		info.text += " · 库存 %d" % _main.get_faction_fire_inventory(faction_id)
		if _main.runtime.fire_system != null:
			# F3 gear is a locked match-start rule; shown read-only (no live buttons).
			info.text += " · 聚合×%d" % _main.get_fire_aggregation_weight()
		if _main.runtime.diplomacy != null:
			var dsum: Dictionary = _main.get_diplomacy_summary(faction_id)
			if int(dsum.get("ally", -1)) >= 0:
				info.text += " · 盟%s%s" % [
					_faction_label(int(dsum.get("ally", -1))),
					("护%d" % ceili(float(dsum.get("protection_remaining", 0)) / 60.0)) if int(dsum.get("protection_remaining", 0)) > 0 else "",
				]
			else:
				info.text += " · 无盟"
			if int(dsum.get("pending_in", -1)) >= 0:
				info.text += " · 待复%s" % _faction_label(int(dsum.get("pending_in", -1)))
		if _main.runtime.local_gravity != null:
			var gsum: Dictionary = _main.get_local_gravity_summary(faction_id)
			if bool(gsum.get("active", false)):
				info.text += " · 引力%d秒" % ceili(float(gsum.get("remaining_ticks", 0)) / 60.0)
			elif int(gsum.get("cooldown_remaining", 0)) > 0:
				info.text += " · 引力冷%d" % ceili(float(gsum.get("cooldown_remaining", 0)) / 60.0)
			elif str(gsum.get("block", "")) == "reserve":
				info.text += " · 引力缺储备"
			elif str(gsum.get("block", "")) == "dead":
				info.text += " · 引力不可用"
			elif str(gsum.get("block", "")) == "inactive":
				info.text += " · 引力未启用"
			else:
				info.text += " · 引力就绪"
		if _formal_mode and faction_id < _observer_buttons.size():
			var observed: bool = int(_main.runtime.observed_faction) == faction_id
			var observer_button: Button = _observer_buttons[faction_id]
			observer_button.add_theme_color_override("font_color", ACCENT if observed else Color(0.72, 0.86, 0.94))

		var mode_row: Array = _mode_buttons[faction_id]
		for mode_value in range(3):
			var mode_button: Button = mode_row[mode_value]
			# New fire economy: a built faction may still enter CONSTRUCTION to
			# gather materials for upgrades (DevelopmentState owns the rule).
			var blocked_build: bool = not development.can_enter(faction_id, mode_value)
			mode_button.disabled = human_blocked or blocked_switch or mode_value == current or blocked_build
			mode_button.text = MODE_LABELS[mode_value]

		var ball_button: Button = _ball_buttons[faction_id]
		var ball_block: String = _main._reserve_add_ball_block(faction_id)
		var ball_ok: bool = ball_block.is_empty() and development.reserve_balance(faction_id) >= economy.add_ball_cost()
		ball_button.disabled = human_blocked or not ball_ok
		ball_button.text = "加球 %d" % economy.add_ball_cost()

		var blast_button: Button = _blast_buttons[faction_id]
		var blast_block: String = _main._reserve_blast_block(faction_id)
		var blast_ok: bool = blast_block.is_empty() and development.reserve_balance(faction_id) >= economy.lucky_blast_cost()
		blast_button.disabled = human_blocked or not blast_ok
		blast_button.text = "爆炸 %d" % economy.lucky_blast_cost()

		# F2-E: Fire Flood button. It only reflects FireSystem state; the cast
		# itself goes through Main so permissions and the review log stay in one place.
		if faction_id < _policy_buttons.size():
			var policy_button: Button = _policy_buttons[faction_id]
			var reserve_target: int = _main.get_faction_reserve_target(faction_id)
			policy_button.disabled = human_blocked or blocked_switch
			policy_button.text = "%s:%s" % [_faction_label(faction_id), ("蓄%d" % reserve_target) if reserve_target > 0 else "持续"]

		if faction_id < _upgrade_primary_buttons.size():
			var dev: DevelopmentState = _main.runtime.development
			var mats: int = dev.material_balance(faction_id)
			var rep = _main.runtime.turrets.get(faction_id)
			var rep_ok: bool = rep != null and is_instance_valid(rep)
			var p_btn: Button = _upgrade_primary_buttons[faction_id]
			var p_level: int = int(rep.upgrade_level) if rep_ok else 0
			var p_cost: int = GameConfig.get_turret_upgrade_cost(p_level)
			p_btn.text = "主Lv%d" % (p_level + 1)
			p_btn.tooltip_text = ("升级主炮台到 Lv.%d：%d 建材" % [p_level + 2, p_cost]) if p_cost > 0 else "已满级"
			p_btn.disabled = human_blocked or blocked_switch or not rep_ok or bool(rep.is_destroyed) or p_cost <= 0 or mats < p_cost
			var upgrade_aux_id: int = dev.auxiliary_id(faction_id)
			var a_btn: Button = _upgrade_aux_buttons[faction_id]
			if upgrade_aux_id <= 0:
				a_btn.text = "副—"
				a_btn.tooltip_text = "未建副炮台"
				a_btn.disabled = true
			else:
				var upgrade_aux = _main.runtime.combat_turrets.get(upgrade_aux_id)
				var aux_ok: bool = upgrade_aux != null and is_instance_valid(upgrade_aux)
				var a_level: int = int(upgrade_aux.upgrade_level) if aux_ok else 0
				var a_cost: int = GameConfig.get_turret_upgrade_cost(a_level)
				a_btn.text = "副Lv%d" % (a_level + 1)
				a_btn.tooltip_text = ("升级副炮台到 Lv.%d：%d 建材" % [a_level + 2, a_cost]) if a_cost > 0 else "已满级"
				a_btn.disabled = human_blocked or blocked_switch or not aux_ok or bool(upgrade_aux.is_destroyed) or a_cost <= 0 or mats < a_cost

		if faction_id < _flood_buttons.size():
			var flood_button: Button = _flood_buttons[faction_id]
			var fire_system = _main.runtime.fire_system
			var flood_disabled: bool = human_blocked or blocked_switch or fire_system == null
			var flood_active: bool = false
			var flood_cd: float = 0.0
			var flood_can: bool = false
			var flood_planned: int = 0
			if fire_system != null:
				flood_active = bool(fire_system.flood_active[faction_id])
				flood_cd = float(fire_system.flood_cooldown_left(faction_id))
				flood_can = bool(fire_system.can_cast_flood(faction_id).get("ok", false))
				flood_planned = int(fire_system.flood_plan_amount(faction_id))
			flood_button.disabled = flood_disabled or not flood_can
			if flood_active:
				flood_button.text = "泄洪中"
			elif flood_cd > 0.0:
				flood_button.text = "泄洪%ds" % ceili(flood_cd)
			elif flood_planned > 0:
				flood_button.text = "泄洪%d" % flood_planned
			else:
				flood_button.text = "泄洪"
			var flood_tip: String = "预计释放 %d 点逻辑火力（当前可用库存的30%%，上限512）· 冷却%d秒" % [
				flood_planned, int(GameConfig.FIRE_FLOOD_COOLDOWN)
			]
			if flood_planned > 0 and flood_planned <= GameConfig.FIRE_FLOOD_LOW_HINT_AMOUNT:
				flood_tip += "\n库存较低：仍会释放 %d 发并进入 %d 秒冷却" % [
					flood_planned, int(GameConfig.FIRE_FLOOD_COOLDOWN)
				]
			flood_button.tooltip_text = flood_tip

		var build_button: Button = _build_buttons[faction_id]
		var build_block: String = _main._construction_build_block(faction_id)
		build_button.disabled = human_blocked or not build_block.is_empty()
		if human_blocked:
			build_button.text = "AI"
		elif aux_id > 0:
			build_button.text = "已建" if not aux_status.begins_with("已毁") else "已毁"
		elif development.material_balance(faction_id) < ConstructionState.COST:
			build_button.text = "%d/%d" % [development.material_balance(faction_id), ConstructionState.COST]
		else:
			build_button.text = "建造"

		if faction_id < _gravity_buttons.size():
			var gravity_btn: Button = _gravity_buttons[faction_id]
			var gsummary: Dictionary = _main.get_local_gravity_summary(faction_id)
			var gblock: String = str(gsummary.get("block", ""))
			var is_targeting: bool = int(_main._local_gravity_target_faction) == faction_id
			gravity_btn.disabled = human_blocked or blocked_switch or (gblock != "" and not is_targeting)
			if is_targeting:
				gravity_btn.text = "取消引力"
			elif gblock == "active":
				gravity_btn.text = "引力%d" % ceili(float(gsummary.get("remaining_ticks", 0)) / 60.0)
			elif gblock == "cooldown":
				gravity_btn.text = "冷%d" % ceili(float(gsummary.get("cooldown_remaining", 0)) / 60.0)
			elif gblock == "reserve":
				gravity_btn.text = "缺储备"
			elif gblock == "dead":
				gravity_btn.text = "已毁"
			elif gblock != "":
				gravity_btn.text = "引力"
			else:
				gravity_btn.text = "引力%d" % int(gsummary.get("cost", 0))
			gravity_btn.tooltip_text = "局部引力：半径%d格 · %d秒 · 储备%d · 冷却%d秒\n%s" % [
				int(gsummary.get("radius_cells", 0)),
				int(gsummary.get("duration_ticks", 0)) / 60,
				int(gsummary.get("cost", 0)),
				GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS / 60,
				"点击后选位释放" if gblock == "" else gblock,
			]

		if _formal_mode and faction_id < _controller_buttons.size():
			var play_mode: String = str(_main.runtime.formal_config.get("play_mode", ""))
			var toggle: Button = _controller_buttons[faction_id]
			toggle.visible = play_mode == FormalMatchConfigScript.PLAY_LAB
			toggle.disabled = play_mode != FormalMatchConfigScript.PLAY_LAB or _main.is_game_over
			toggle.text = "人类" if controller == int(FactionAIState.Controller.HUMAN) else "AI"

	# D1 diplomacy controls (human-controlled faction only).
	if _diplomacy_propose_btn != null and _main.runtime.diplomacy != null:
		var human_actor: int = _diplomacy_human_actor()
		var dactor_ok: bool = human_actor >= 0
		var dsummary: Dictionary = _main.get_diplomacy_summary(human_actor) if dactor_ok else {}
		var target_id: int = _diplomacy_target.get_selected_id() if _diplomacy_target != null else -1
		var terms: Dictionary = _main.get_diplomacy_proposal_terms(human_actor, target_id) if dactor_ok else {"ok": false, "count": 0, "reason": "inactive"}
		var terms_ok: bool = bool(terms.get("ok", false))
		var block_reason_text: String = "" if terms_ok else _diplomacy_block_reason_text(str(terms.get("reason", "")), target_id, human_actor)
		_diplomacy_propose_btn.disabled = blocked_switch or not dactor_ok or not terms_ok
		_diplomacy_propose_btn.text = ("提议-%d格" % int(terms.get("count", 0))) if terms_ok else "提议"
		_diplomacy_propose_btn.tooltip_text = (
			"结盟需向目标割让边界土地（%d 格）" % int(terms.get("count", 0))
			if terms_ok else "不可提议：%s" % block_reason_text
		)
		var has_pending_in: bool = dactor_ok and int(dsummary.get("pending_in", -1)) >= 0
		_diplomacy_accept_btn.disabled = blocked_switch or not has_pending_in
		_diplomacy_reject_btn.disabled = blocked_switch or not has_pending_in
		_diplomacy_accept_btn.text = "接受"
		_diplomacy_reject_btn.text = "拒绝"
		if _diplomacy_terms_label != null:
			if has_pending_in:
				var incoming_proposer: int = int(dsummary.get("pending_in", -1))
				var in_terms: Dictionary = _main.get_diplomacy_pending_terms(incoming_proposer, human_actor)
				var in_cells: int = int(in_terms.get("cells", 0))
				var in_prot_sec: float = float(in_terms.get("protection_ticks", GameConfig.DIPLOMACY_PROTECTION_TICKS)) / 60.0
				var in_rem_sec: float = float(in_terms.get("remaining_ticks", 0)) / 60.0
				_diplomacy_terms_label.visible = true
				_diplomacy_terms_label.text = "收到 %s 提案：割让 %d 格 · 保护期 %d 秒 · 剩余响应 %.1f 秒" % [
					_faction_label(incoming_proposer), in_cells,
					int(round(in_prot_sec)), in_rem_sec,
				]
				_diplomacy_accept_btn.text = "接受(%d格)" % in_cells
			elif dactor_ok and int(dsummary.get("pending_out", -1)) >= 0:
				var outgoing_target: int = int(dsummary.get("pending_out", -1))
				var out_terms: Dictionary = _main.get_diplomacy_pending_terms(human_actor, outgoing_target)
				var out_cells: int = int(out_terms.get("cells", 0))
				var out_prot_sec: float = float(out_terms.get("protection_ticks", GameConfig.DIPLOMACY_PROTECTION_TICKS)) / 60.0
				var out_rem_sec: float = float(out_terms.get("remaining_ticks", 0)) / 60.0
				_diplomacy_terms_label.visible = true
				_diplomacy_terms_label.text = "已向 %s 提议：补偿 %d 格 · 保护期 %d 秒 · 剩余响应 %.1f 秒" % [
					_faction_label(outgoing_target), out_cells,
					int(round(out_prot_sec)), out_rem_sec,
				]
			elif dactor_ok and not terms_ok and block_reason_text != "":
				_diplomacy_terms_label.visible = true
				_diplomacy_terms_label.text = "无法向 %s 提议：%s" % [_faction_label(target_id), block_reason_text]
			else:
				_diplomacy_terms_label.visible = false
				_diplomacy_terms_label.text = ""
		var can_betray_now: bool = dactor_ok and int(dsummary.get("ally", -1)) >= 0 and int(dsummary.get("protection_remaining", 0)) <= 0
		_diplomacy_betray_btn.disabled = blocked_switch or not can_betray_now

	if _formal_mode and _formal_status_label != null:
		if _human_faction >= 0 and _main.runtime.turret_roster != null \
			and _main.runtime.turret_roster.live_ids(_human_faction).is_empty():
			_formal_status_label.text = "你已淘汰 · 可切换观察对象继续观战，或退出到菜单"
		else:
			_formal_status_label.text = ""


func _on_toggle_controller(faction_id: int) -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime.ai_state == null:
		return
	var current: int = int(_main.runtime.ai_state.controller_kind[faction_id])
	var target: int = int(FactionAIState.Controller.AI) if current == int(FactionAIState.Controller.HUMAN) else int(FactionAIState.Controller.HUMAN)
	_main.set_faction_controller(faction_id, target)


func _on_observe(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main.set_observed_faction(faction_id)


func _on_mode(faction_id: int, mode_value: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main.set_development_mode(faction_id, mode_value, int(FactionAIState.Controller.HUMAN))


func _on_ball(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main._buy_add_ball(faction_id, int(FactionAIState.Controller.HUMAN))


func _on_blast(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main._buy_lucky_blast(faction_id, int(FactionAIState.Controller.HUMAN))


func _on_flood(faction_id: int) -> void:
	if _main == null or not is_instance_valid(_main):
		return
	var actor: int = int(FactionAIState.Controller.HUMAN)
	var result = _main._request_fire_flood(faction_id, actor)
	if result is Dictionary and bool(result.get("ok", false)):
		var amount: int = int(result.get("amount", 0))
		if amount > 0 and amount <= GameConfig.FIRE_FLOOD_LOW_HINT_AMOUNT:
			_main._show_center_banner(
				"火力泄洪",
				"%s 释放 %d 发 · 库存较低，仍进入 %d 秒冷却" % [
					GameConfig.faction_nickname(faction_id), amount, int(GameConfig.FIRE_FLOOD_COOLDOWN)
				],
				GameConfig.faction_color(faction_id),
				true
			)


func _on_gravity(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main._begin_local_gravity_targeting(faction_id, int(FactionAIState.Controller.HUMAN))


func _on_policy(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		var next: bool = not _main.is_faction_stockpiling(faction_id)
		_main.set_fire_policy(faction_id, int(FactionAIState.Controller.HUMAN), next)


func _diplomacy_human_actor() -> int:
	if _main == null or _main.runtime == null or _main.runtime.ai_state == null:
		return -1
	if _human_faction >= 0 and int(_main.runtime.ai_state.controller_kind[_human_faction]) == int(FactionAIState.Controller.HUMAN):
		return _human_faction
	for faction_id in range(int(_main.runtime.faction_count)):
		if int(_main.runtime.ai_state.controller_kind[faction_id]) == int(FactionAIState.Controller.HUMAN):
			return faction_id
	return -1


func _on_diplomacy_propose() -> void:
	var actor: int = _diplomacy_human_actor()
	if actor < 0 or _diplomacy_target == null:
		return
	var target_id: int = _diplomacy_target.get_selected_id()
	_main.propose_alliance(actor, target_id, int(FactionAIState.Controller.HUMAN))


func _on_diplomacy_respond(accept: bool) -> void:
	var actor: int = _diplomacy_human_actor()
	if actor < 0:
		return
	var summary: Dictionary = _main.get_diplomacy_summary(actor)
	var proposer: int = int(summary.get("pending_in", -1))
	if proposer >= 0:
		_main.respond_alliance(proposer, actor, accept, int(FactionAIState.Controller.HUMAN))


func _on_diplomacy_betray() -> void:
	var actor: int = _diplomacy_human_actor()
	if actor < 0:
		return
	_main.betray_alliance(actor, int(FactionAIState.Controller.HUMAN))


func _on_upgrade(faction_id: int, auxiliary: bool) -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime.development == null:
		return
	var entity_id: int = 0
	if auxiliary:
		entity_id = _main.runtime.development.auxiliary_id(faction_id)
	else:
		var rep = _main.runtime.turrets.get(faction_id)
		if rep != null and is_instance_valid(rep) and _main.runtime.turret_roster != null:
			entity_id = int(_main.runtime.turret_roster.id_of(rep))
	if entity_id > 0:
		_main.upgrade_turret(entity_id, faction_id, int(FactionAIState.Controller.HUMAN))


func _on_build(faction_id: int) -> void:
	if _main != null and is_instance_valid(_main):
		_main._begin_construction_placement(faction_id, int(FactionAIState.Controller.HUMAN))
