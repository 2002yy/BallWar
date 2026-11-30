extends RefCounted
class_name LayoutCoordinator

const TURRET_MARGIN: float = 16.0
const SAFE_MARGIN: float = 10.0
const SIDE_BUTTON_WIDTH: float = 96.0
const SIDE_BUTTON_HEIGHT: float = 42.0
const SIDE_MARGIN: float = 10.0
const SIDE_GAP: float = 6.0
const CHAMBER_TOP_TURRET_GAP: float = 18.0
const CHAMBER_BOTTOM_TURRET_GAP: float = 8.0
const FPS_BG_SIZE: Vector2 = Vector2(714.0, 30.0)
const FPS_LABEL_SIZE: Vector2 = Vector2(702.0, 24.0)
const EVENT_LABEL_SIZE: Vector2 = Vector2(332.0, 24.0)
# 事件日志面板：从底栏事件行向上展开，最大 216px，最矮不低于 96px（窗口
# 太矮时继续压缩，但绝不越过最低控制仓的下沿）。原来的 EVENT_LOG_WIDTH 不再
# 需要：面板宽度直接等于事件行宽度，随窗口自适应。
const EVENT_LOG_MAX_HEIGHT: float = 168.0
const EVENT_LOG_MIN_HEIGHT: float = 96.0
const EVENT_LOG_LINE_HEIGHT: float = 20.0

# 四角 → 阵营 ID 的唯一权威映射。正式战斗的炮台/控制仓坐标与主菜单预览的
# 四象限/炮台/控制仓都从这里取，避免两处各写一份导致角落错位。
# 顺序固定为：左上、右上、左下、右下。
const CORNER_KEYS := ["top_left", "top_right", "bottom_left", "bottom_right"]

static func corner_factions() -> Dictionary:
	return {
		"top_left": GameConfig.Faction.BLUE,
		"top_right": GameConfig.Faction.RED,
		"bottom_left": GameConfig.Faction.GREEN,
		"bottom_right": GameConfig.Faction.YELLOW,
	}

static func corner_faction_order() -> Array:
	var factions := corner_factions()
	var order: Array = []
	for key in CORNER_KEYS:
		order.append(int(factions[key]))
	return order

static func get_cell_size(grid_size: int) -> float:
	match grid_size:
		10:
			return 34.0
		20:
			return 22.0
		30:
			return 16.0
		40:
			return 13.0
		50:
			return 11.0
		60:
			return 9.0
		_:
			return 13.0

static func get_chamber_base_size() -> Vector2:
	return Vector2(115.0, 286.0)

static func calculate_layout(grid_size: int, viewport_size: Vector2, is_mobile: bool = false) -> Dictionary:
	var cell_size: float = get_cell_size(grid_size)
	var profile := LayoutProfiles.get_profile(grid_size)
	var map_pixel_size: float = float(grid_size) * cell_size
	var bf_x: float = (viewport_size.x - map_pixel_size) * 0.5
	var bf_y: float = profile.get("map_y", 96.0)
	var bf_rect := Rect2(Vector2(bf_x, bf_y), Vector2(map_pixel_size, map_pixel_size))

	var turret_positions := _calculate_turret_positions(bf_rect)

	var chamber_base_size := get_chamber_base_size()
	var chamber_scale: float = profile.get("chamber_scale", 0.80)
	var chamber_size := chamber_base_size * chamber_scale
	var chamber_gap: float = profile.get("chamber_gap", 10.0)
	var chamber_positions := _calculate_chamber_positions(bf_rect, turret_positions, chamber_size, chamber_gap)
	# Blend profile manual Y values with calculated positions:
	# profile values have been hand-tuned per grid size; only override if
	# they would cause the chamber to overlap the battlefield vertically.
	var profile_top_y: float = profile.get("left_chamber_y_top", chamber_positions[GameConfig.Faction.BLUE].y)
	var profile_bottom_y: float = profile.get("left_chamber_y_bottom", chamber_positions[GameConfig.Faction.GREEN].y)
	var calc_top_y: float = chamber_positions[GameConfig.Faction.BLUE].y
	var calc_bottom_y: float = chamber_positions[GameConfig.Faction.GREEN].y
	var top_y: float = minf(profile_top_y, calc_top_y)
	var bottom_y: float = maxf(profile_bottom_y, calc_bottom_y)
	chamber_positions[GameConfig.Faction.BLUE] = Vector2(chamber_positions[GameConfig.Faction.BLUE].x, top_y)
	chamber_positions[GameConfig.Faction.RED] = Vector2(chamber_positions[GameConfig.Faction.RED].x, top_y)
	chamber_positions[GameConfig.Faction.GREEN] = Vector2(chamber_positions[GameConfig.Faction.GREEN].x, bottom_y)
	chamber_positions[GameConfig.Faction.YELLOW] = Vector2(chamber_positions[GameConfig.Faction.YELLOW].x, bottom_y)

	var button_size: Vector2 = profile.get("button_size", Vector2(88.0, 46.0))
	if is_mobile:
		button_size += Vector2(16.0, 10.0)
	var button_gap: float = profile.get("button_gap", 11.0) + (4.0 if is_mobile else 0.0)
	var add_ball_button_positions := _calculate_add_ball_positions(chamber_positions, chamber_size, button_size, button_gap, viewport_size)

	var side_button_size: Vector2 = Vector2(114.0, 46.0) if is_mobile else Vector2(SIDE_BUTTON_WIDTH, SIDE_BUTTON_HEIGHT)
	var side_x: float = viewport_size.x - side_button_size.x - SIDE_MARGIN
	var side_button_positions := _calculate_side_buttons(side_x, side_button_size)

	var hud_positions := _calculate_hud_positions(viewport_size, profile, is_mobile, side_button_positions, side_button_size, chamber_positions, chamber_size)
	var roulette_stage_rect := _calculate_roulette(grid_size, viewport_size, is_mobile, bf_rect)
	var start_menu_layout := _calculate_start_menu_layout(viewport_size, is_mobile)

	return {
		"viewport_size": viewport_size,
		"grid_size": grid_size,
		"is_mobile": is_mobile,
		"cell_size": cell_size,
		"safe_margin": SAFE_MARGIN,
		"battlefield_rect": bf_rect,
		"turret_positions": turret_positions,
		"chamber_positions": chamber_positions,
		"chamber_size": chamber_size,
		"add_ball_positions": add_ball_button_positions,
		"add_ball_button_positions": add_ball_button_positions,
		"add_ball_button_size": button_size,
		"side_button_positions": side_button_positions,
		"side_button_size": side_button_size,
		"hud_positions": hud_positions,
		"roulette_stage_rect": roulette_stage_rect,
		"start_menu_layout": start_menu_layout,
	}

static func _calculate_turret_positions(bf_rect: Rect2) -> Dictionary:
	var size := bf_rect.size.x
	var m := TURRET_MARGIN
	var c := corner_factions()
	return {
		c["top_left"]: bf_rect.position + Vector2(m, m),
		c["top_right"]: bf_rect.position + Vector2(size - m, m),
		c["bottom_left"]: bf_rect.position + Vector2(m, size - m),
		c["bottom_right"]: bf_rect.position + Vector2(size - m, size - m),
	}

static func _calculate_chamber_positions(bf_rect: Rect2, turret_positions: Dictionary, chamber_size: Vector2, chamber_gap: float) -> Dictionary:
	var blue_turret: Vector2 = turret_positions.get(GameConfig.Faction.BLUE, Vector2.ZERO)
	var red_turret: Vector2 = turret_positions.get(GameConfig.Faction.RED, Vector2.ZERO)
	var green_turret: Vector2 = turret_positions.get(GameConfig.Faction.GREEN, Vector2.ZERO)
	var _yellow_turret: Vector2 = turret_positions.get(GameConfig.Faction.YELLOW, Vector2.ZERO)

	var left_x: float = blue_turret.x - chamber_size.x - chamber_gap
	var bf_left: float = bf_rect.position.x
	if left_x + chamber_size.x > bf_left - chamber_gap:
		left_x = bf_left - chamber_gap - chamber_size.x
	if left_x < SIDE_MARGIN:
		left_x = SIDE_MARGIN

	var right_x: float = red_turret.x + chamber_gap
	var bf_right: float = bf_rect.position.x + bf_rect.size.x
	if right_x < bf_right + chamber_gap:
		right_x = bf_right + chamber_gap

	var top_y: float = blue_turret.y - CHAMBER_TOP_TURRET_GAP
	var bottom_y: float = green_turret.y - chamber_size.y - CHAMBER_BOTTOM_TURRET_GAP

	return {
		GameConfig.Faction.BLUE: Vector2(left_x, top_y),
		GameConfig.Faction.RED: Vector2(right_x, top_y),
		GameConfig.Faction.GREEN: Vector2(left_x, bottom_y),
		GameConfig.Faction.YELLOW: Vector2(right_x, bottom_y),
	}

static func _calculate_add_ball_positions(chamber_positions: Dictionary, chamber_size: Vector2, button_size: Vector2, button_gap: float, viewport_size: Vector2) -> Dictionary:
	var result: Dictionary = {}
	for faction_id in chamber_positions.keys():
		var chamber_pos: Vector2 = chamber_positions[faction_id]
		var y_pos: float = chamber_pos.y + chamber_size.y * 0.5 - button_size.y * 0.5
		var x_pos: float
		if faction_id == GameConfig.Faction.BLUE or faction_id == GameConfig.Faction.GREEN:
			x_pos = chamber_pos.x - button_size.x - button_gap
		else:
			x_pos = chamber_pos.x + chamber_size.x + button_gap
		x_pos = clampf(x_pos, SAFE_MARGIN, viewport_size.x - button_size.x - SAFE_MARGIN)
		y_pos = clampf(y_pos, 64.0, viewport_size.y - button_size.y - 12.0)
		result[faction_id] = Vector2(x_pos, y_pos)
	return result

static func _calculate_side_buttons(side_x: float, side_button_size: Vector2) -> Dictionary:
	return {
		"settings": Vector2(side_x, 84.0),
		"pause": Vector2(side_x, 84.0 + side_button_size.y + SIDE_GAP),
		"exit": Vector2(side_x, 84.0 + (side_button_size.y + SIDE_GAP) * 2.0),
	}

static func _calculate_hud_positions(
	viewport_size: Vector2,
	profile: Dictionary,
	is_mobile: bool,
	side_button_positions: Dictionary,
	side_button_size: Vector2,
	chamber_positions: Dictionary = {},
	chamber_size: Vector2 = Vector2.ZERO
) -> Dictionary:
	var top_panel_w: float = float(profile.get("top_panel_w", 710.0))
	var top_panel_h: float = float(profile.get("top_panel_h", 90.0))
	if is_mobile:
		top_panel_w = minf(top_panel_w, 660.0)
		top_panel_h = 98.0

	var top_panel_rect := Rect2(Vector2((viewport_size.x - top_panel_w) * 0.5, 8.0), Vector2(top_panel_w, top_panel_h))

	# V03.2C: the persistent title, brand badge and palette name are gone from the
	# battle screen, so the same panel height now carries one 22 px info row plus
	# noticeably taller faction cards. The panel height and the board position are
	# untouched - only the split inside the panel moved.
	#
	# header  6..28   (22)   leader | timer | stage + mode
	# gap     28..30  (2)
	# cards   30..80  (50)   bar_bg, bar_inner inset 3 -> 44 px card
	# pad     80..88  (8)
	var header_h: float = 22.0
	var header_y: float = top_panel_rect.position.y + 6.0
	var leader_label_rect := Rect2(Vector2(top_panel_rect.position.x + 16.0, header_y), Vector2(212.0, header_h))
	var timer_label_rect := Rect2(Vector2(top_panel_rect.position.x + (top_panel_w - 110.0) * 0.5, header_y - 3.0), Vector2(110.0, 26.0))
	# Right block: stage then mode, both right aligned, 10 px apart. Sized so the
	# whole block ends 16 px inside the panel and never reaches the control
	# chambers on the right (they start past the panel edge).
	var stage_w: float = 104.0 if is_mobile else 120.0
	var mode_w: float = 96.0 if is_mobile else 112.0
	var header_right: float = top_panel_rect.position.x + top_panel_w - 16.0
	var mode_label_rect := Rect2(Vector2(header_right - mode_w, header_y), Vector2(mode_w, header_h))
	var stage_label_rect := Rect2(Vector2(header_right - mode_w - 10.0 - stage_w, header_y), Vector2(stage_w, header_h))
	var bar_h: float = maxf(float(profile.get("bar_h", 36.0)), top_panel_h - header_h - 16.0)
	var bar_bg_rect := Rect2(
		Vector2(top_panel_rect.position.x + 18.0, header_y + header_h + 2.0),
		Vector2(top_panel_w - 36.0, bar_h)
	)
	var bar_inner_rect := Rect2(bar_bg_rect.position + Vector2(3.0, 3.0), bar_bg_rect.size - Vector2(6.0, 6.0))
	var winner_label_rect := Rect2(Vector2(0.0, float(profile.get("winner_y", 666.0))), Vector2(viewport_size.x, 34.0))

	# Bottom row. Player event line on the left, developer readout on the right,
	# both pinned BELOW the tallest battlefield. The previous version put the
	# event line at y=621 and the fps bar at y=652; at 1120x720 the grid-50 arena
	# ends at y=659, so both were drawn straight over the territory.
	#
	# bottom_dock_y is the one number that matters: viewport.y - 44 = 676 leaves
	# 7 px of clearance under a grid-50 arena and still sits inside the plinth.
	# Two rows, not one: the dev readout needs the full inner width or its
	# numbers get clipped, and stacking it under the player line is a stronger
	# separation than splitting the row in half.
	var row_margin: float = maxf(SAFE_MARGIN, (viewport_size.x - top_panel_w) * 0.5)
	var row_inner: float = maxf(120.0, viewport_size.x - row_margin * 2.0)
	var event_row_y: float = viewport_size.y - 48.0
	var dev_row_y: float = viewport_size.y - 26.0

	var event_label_rect := Rect2(Vector2(row_margin, event_row_y), Vector2(row_inner, 20.0))
	var fps_bg_rect := Rect2(Vector2(row_margin, dev_row_y - 2.0), Vector2(row_inner, 20.0))
	var fps_label_rect := Rect2(Vector2(row_margin + 6.0, dev_row_y - 1.0), Vector2(row_inner - 12.0, 18.0))

	# 事件日志：开关放底栏事件行右端，日志本体是从底栏向上展开的独立面板。
	#
	# 原来开关挂在视口右缘（x = viewport.x - 290 - 10 - 22），而机架右侧控制仓
	# 在 grid40/60 已经伸到那里：grid60 开关 100% 落在舱体矩形内，grid40 是
	# 77%；日志面板本体与 grid40 红方舱重叠 20×219 px，一旦有文字就压在舱体
	# 右缘上。这是 HUD 与机架的横向分配缺陷，不是控制仓的问题。
	#
	# 约束（裁定）：不缩棋盘、不挪控制仓、不改模拟坐标。所以面板只能向下
	# 找空间——底栏两行是唯一永远空着的横向地带。面板上沿取"最低一间控制仓
	# 的下沿 + 8px"与"事件行上方 216px"两者的较小值，保证任何网格下都不压
	# 控制仓；它必然覆盖棋盘下沿，这是底栏抽屉的固有代价，面板打开时由玩家
	# 自己关掉。
	var toggle_size: Vector2 = Vector2(18.0, 18.0) if is_mobile else Vector2(20.0, 20.0)
	var toggle_gap: float = 8.0

	var log_bottom: float = event_row_y - 6.0
	var log_top: float = log_bottom - EVENT_LOG_MAX_HEIGHT
	# 横向先让：面板带的纵向区间 [log_top, log_bottom] 内，如果有控制仓伸进来
	# （小窗口 + 大网格时会这样），就把左右边界收到仓体内侧，面板改走"仓与仓
	# 之间那条空档"。仓体整段在带子之上或之下时不参与约束——1120×720 下四间
	# 仓都在带子上方，面板就还是通栏。
	var log_left: float = row_margin
	var log_right: float = viewport_size.x - row_margin
	var clamped: bool = false
	for fid in chamber_positions.keys():
		var cpos: Vector2 = chamber_positions[fid]
		var ch_bottom: float = cpos.y + chamber_size.y
		if ch_bottom <= log_top + 1.0 or cpos.y >= log_bottom - 1.0:
			continue
		if cpos.x + chamber_size.x * 0.5 < viewport_size.x * 0.5:
			log_left = maxf(log_left, cpos.x + chamber_size.x + toggle_gap)
		else:
			log_right = minf(log_right, cpos.x - toggle_gap)
		clamped = true
	if log_right - log_left < 200.0:
		# 空档太窄（极端窗口）：退回通栏，宁可压棋盘也不做一条读不了的细缝。
		log_left = row_margin
		log_right = viewport_size.x - row_margin
		clamped = false

	# 纵向：横向已经让到仓间空档里时，那条缝上下都没有控制仓，面板可以一直
	# 长到 216px；只有退回通栏时才需要拿最低一间仓的下沿去夹它（否则会压仓）。
	if not clamped:
		var chamber_bottom: float = 0.0
		for fid2 in chamber_positions.keys():
			var cpos2: Vector2 = chamber_positions[fid2]
			chamber_bottom = maxf(chamber_bottom, cpos2.y + chamber_size.y)
		log_top = maxf(log_top, chamber_bottom + 8.0)
	var log_h: float = log_bottom - log_top
	if log_h < 24.0:
		# 极端窗口（底栏本身已经在仓体下方）：保底留一行，宁可压棋盘。
		log_h = 24.0
	var event_log_rect := Rect2(Vector2(log_left, log_bottom - log_h), Vector2(log_right - log_left, log_h))

	# 开关在事件行右端、面板右边界之内：两者永远同一条竖线，且都不会碰到
	# 右侧控制仓（面板右边界已经让到仓体内侧了）。
	var event_log_toggle_rect := Rect2(
		Vector2(log_right - toggle_size.x, event_row_y + (20.0 - toggle_size.y) * 0.5),
		toggle_size
	)
	# 事件行文字给开关让位，两段绝不重叠。
	event_label_rect.size.x = maxf(96.0, event_log_toggle_rect.position.x - toggle_gap - event_label_rect.position.x)

	var bottom_hud_rect := Rect2(
		Vector2(minf(fps_bg_rect.position.x, event_label_rect.position.x), minf(event_label_rect.position.y, fps_bg_rect.position.y)),
		Vector2(
			maxf(fps_bg_rect.position.x + fps_bg_rect.size.x, event_label_rect.position.x + event_label_rect.size.x) - minf(fps_bg_rect.position.x, event_label_rect.position.x),
			maxf(fps_bg_rect.position.y + fps_bg_rect.size.y, event_label_rect.position.y + event_label_rect.size.y) - minf(event_label_rect.position.y, fps_bg_rect.position.y)
		)
	)

	# Tall enough for the three volume rows added in A4. The panel hangs below the
	# exit button, so the size is bounded by the viewport height rather than by a
	# fixed constant.
	var settings_panel_size: Vector2 = Vector2(278.0, 236.0) if is_mobile else Vector2(300.0, 244.0)
	var exit_button_pos: Vector2 = side_button_positions.get("exit", Vector2.ZERO)
	var settings_panel_x: float = clampf(
		exit_button_pos.x - settings_panel_size.x + side_button_size.x,
		SAFE_MARGIN,
		viewport_size.x - settings_panel_size.x - SAFE_MARGIN
	)
	var settings_panel_top: float = exit_button_pos.y + side_button_size.y + 10.0
	var settings_panel_height: float = minf(settings_panel_size.y, viewport_size.y - settings_panel_top - SAFE_MARGIN)
	var settings_panel_rect := Rect2(
		Vector2(settings_panel_x, settings_panel_top),
		Vector2(settings_panel_size.x, maxf(settings_panel_height, 120.0))
	)

	return {
		"top_panel_rect": top_panel_rect,
		"leader_label_rect": leader_label_rect,
		"timer_label_rect": timer_label_rect,
		"stage_label_rect": stage_label_rect,
		"mode_label_rect": mode_label_rect,
		"bar_bg_rect": bar_bg_rect,
		"bar_inner_rect": bar_inner_rect,
		"winner_label_rect": winner_label_rect,
		"fps_bg_rect": fps_bg_rect,
		"fps_label_rect": fps_label_rect,
		"event_label_rect": event_label_rect,
		"bottom_hud_rect": bottom_hud_rect,
		"settings_panel_rect": settings_panel_rect,
		"event_log_rect": event_log_rect,
		"event_log_toggle_rect": event_log_toggle_rect,
	}

static func _calculate_roulette(grid_size: int, viewport_size: Vector2, is_mobile: bool, battlefield_rect: Rect2) -> Rect2:
	var compact: bool = grid_size >= 40
	var stage_size: Vector2 = Vector2(500.0, 182.0)
	if compact:
		stage_size = Vector2(448.0, 168.0)
	elif grid_size <= 20:
		stage_size = Vector2(540.0, 194.0)

	if is_mobile:
		stage_size = Vector2(minf(stage_size.x, 430.0), stage_size.y + 10.0)

	var stage_y: float = battlefield_rect.position.y - stage_size.y - 10.0
	stage_y = clampf(stage_y, 92.0, 126.0)
	return Rect2(Vector2((viewport_size.x - stage_size.x) * 0.5, stage_y), stage_size)

# PreviewScene 的内容包围盒：机身 672×540（含上下仪表带、左右散热带、
# 四控制仓、四炮台），节点原点就是机身中心。这两个常数只用于把预览台居中，
# 不参与任何战场坐标换算 —— 战场坐标仍然只在 Main / 模拟层里算。
const START_MENU_PREVIEW_CONTENT := Vector2(672.0, 540.0)
const START_MENU_PREVIEW_CONTENT_CENTER := Vector2.ZERO


static func _calculate_start_menu_layout(viewport_size: Vector2, is_mobile: bool) -> Dictionary:
	# 主菜单 = 一块机械控制台，整屏利用率优先。
	#
	# 旧的算法把面板缩到视口的 86%×88% 并夹在 1400×820 以内，结果 1120×720 上
	# 四边各留 78px 纯黑，中心棋盘只剩 291px —— 读作"飘在背景上的一张卡片"，
	# 而不是一台占满屏幕的机器。现在外留白只留一圈机框：桌面 26px、手机 14px，
	# 面板直接等于视口减两倍留白，不再设上限。
	var outer_margin: float = 14.0 if is_mobile else 26.0
	outer_margin = clampf(outer_margin, 8.0, minf(viewport_size.x, viewport_size.y) * 0.06)
	var panel_size := (viewport_size - Vector2(outer_margin, outer_margin) * 2.0).max(Vector2(480.0, 360.0))
	panel_size.x = minf(panel_size.x, viewport_size.x - outer_margin * 2.0)
	panel_size.y = minf(panel_size.y, viewport_size.y - outer_margin * 2.0)

	var pad: float = 14.0 if is_mobile else 16.0
	var footer_h: float = 22.0 if is_mobile else 26.0
	var footer_gap: float = 8.0
	var inner := Vector2(
		maxf(320.0, panel_size.x - pad * 2.0),
		maxf(240.0, panel_size.y - pad * 2.0)
	)
	# 双栏之上再切一条通栏状态条：版本号、操作提示、平台说明都归它，
	# 不再挤在左栏最底部（那正是旧版左下角空一大块的原因之一）。
	var columns_h: float = maxf(200.0, inner.y - footer_h - footer_gap)

	# 左栏约 30%，右栏吃掉剩下的全部。不设 1400 上限之后这里不用再防"太宽"。
	var action_width: float = clampf(round(inner.x * 0.30), 248.0, 420.0)
	var column_gap: float = 12.0 if is_mobile else 16.0
	var stage_width: float = maxf(240.0, inner.x - action_width - column_gap)

	var columns_rect := Rect2(Vector2(pad, pad), Vector2(inner.x, columns_h))
	var footer_rect := Rect2(
		Vector2(pad, pad + columns_h + footer_gap),
		Vector2(inner.x, footer_h)
	)
	var action_column_rect := Rect2(Vector2.ZERO, Vector2(action_width, columns_h))
	var stage_rect := Rect2(Vector2(action_width + column_gap, 0.0), Vector2(stage_width, columns_h))

	# 预览台内部：表头放标题，底部只留一条细刻度（全局状态条已经承担了版本号）。
	var header_height: float = 30.0 if is_mobile else 34.0
	var footer_height: float = 10.0 if is_mobile else 12.0
	var side_pad: float = 8.0 if is_mobile else 10.0
	var preview_size := Vector2(
		maxf(80.0, stage_width - side_pad * 2.0),
		maxf(60.0, columns_h - header_height - footer_height)
	)

	# 预览缩放由监控窗决定，保证整台机器完整可见再留一点气口。
	var fit: float = minf(
		preview_size.x / START_MENU_PREVIEW_CONTENT.x,
		preview_size.y / START_MENU_PREVIEW_CONTENT.y
	)
	var preview_scale_value: float = clampf(fit * 0.97, 0.30, 2.20)
	# 内容包围盒以机身中心为原点，所以直接把原点放到监控窗中心即可。
	var preview_center := Vector2(
		preview_size.x * 0.5 - START_MENU_PREVIEW_CONTENT_CENTER.x * preview_scale_value,
		preview_size.y * 0.5 - START_MENU_PREVIEW_CONTENT_CENTER.y * preview_scale_value
	)

	return {
		"shade_rect": Rect2(Vector2.ZERO, viewport_size),
		"root_panel_rect": Rect2(Vector2(outer_margin, outer_margin), panel_size),
		"outer_margin": outer_margin,
		"panel_pad": pad,
		"columns_rect": columns_rect,
		"footer_rect": footer_rect,
		"footer_height": footer_h,
		"columns_margin": columns_rect.position,
		"columns_margin_bottom": footer_h + footer_gap,
		"column_gap": column_gap,
		"action_column_rect": action_column_rect,
		"stage_rect": stage_rect,
		"preview_header_height": header_height,
		"preview_footer_height": footer_height,
		"preview_side_pad": side_pad,
		"preview_size": preview_size,
		"preview_center": preview_center,
		"preview_scale": Vector2(preview_scale_value, preview_scale_value),
	}
