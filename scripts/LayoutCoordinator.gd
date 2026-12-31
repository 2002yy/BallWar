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
const EVENT_LOG_WIDTH: float = 290.0
const EVENT_LOG_MAX_HEIGHT: float = 230.0
const EVENT_LOG_SIDE_GAP: float = 8.0
const EVENT_LOG_TOP_GAP: float = 54.0
const EVENT_LOG_LINE_HEIGHT: float = 20.0

# V07-0 desktop adaptive regions. The logical viewport is the stretched canvas
# (1280x720 on every 16:9 physical resolution; Godot scales physical pixels).
# Explicit bands instead of scattered constants:
#   top status band     y 0 .. 86        (top panel at y=4, height 82)
#   battlefield region  y 90 .. view-40  (board fills this; 1080p ~850-900 px)
#   bottom feedback     y view-40 .. view (event + perf rows on the left)
#   player command      reserved on the right end of the bottom band for V07-1
#   left / right rails  control chambers + add-ball / action buttons
const DESKTOP_TOP_STATUS_H: float = 88.0
const DESKTOP_TOP_RESERVE: float = 92.0
const DESKTOP_BOTTOM_FEEDBACK_H: float = 40.0
# 2 px breathing gap between the board region (ends at view.y - 42) and the
# feedback text band (starts at view.y - 40), so 7/8-faction chambers never
# touch the bottom band edge.
const DESKTOP_BOTTOM_RESERVE: float = 42.0

# Court command view, in logical pixels. The well has a 7 px outer rim.
const COURT_SIDE := 14.0
const COURT_COLUMN_TOP := 94.0
const COURT_COLUMN_WIDTH := 182.0
const COURT_RAIL_GAP := 20.0
const COURT_LOCAL_HEIGHT := 227.0
const COURT_EDGE := 10.0
const COURT_SCORE_H := 58.0
const COURT_BAR_H := 56.0
const COURT_BAR_EDGE := 14.0
const COURT_TOP := COURT_EDGE + COURT_SCORE_H + 8.0
const COURT_BOTTOM := COURT_BAR_EDGE + COURT_BAR_H + 16.0
const DESKTOP_TOP_PANEL_Y: float = 4.0
const DESKTOP_TOP_PANEL_H: float = 84.0
const LEGACY_MOBILE_TOP_RESERVE: float = 100.0
const LEGACY_MOBILE_BOTTOM_RESERVE: float = 62.0
const LEGACY_MOBILE_FEEDBACK_H: float = 48.0
const SETTINGS_PANEL_SIZE_DESKTOP := Vector2(300.0, 400.0)
const SETTINGS_PANEL_SIZE_MOBILE := Vector2(278.0, 388.0)


# The central battlefield region: the authority for how much room the board
# display transform may use. Kept in LayoutCoordinator so the board transform,
# HUD, chassis and probes all share one contract.
static func board_display_rect(viewport_size: Vector2, is_mobile: bool) -> Rect2:
	var top: float = LEGACY_MOBILE_TOP_RESERVE if is_mobile else DESKTOP_TOP_RESERVE
	var bottom_reserve: float = LEGACY_MOBILE_BOTTOM_RESERVE if is_mobile else DESKTOP_BOTTOM_RESERVE
	var bottom: float = maxf(top + 120.0, viewport_size.y - bottom_reserve)
	return Rect2(
		Vector2(SIDE_MARGIN, top),
		Vector2(maxf(320.0, viewport_size.x - SIDE_MARGIN * 2.0), bottom - top)
	)


# Screen-space HUD positions recomputed against the transformed board geometry
# (chambers / add-ball buttons are screen-space for HUD collision avoidance).
static func recalculate_hud_positions(
	viewport_size: Vector2,
	layout: Dictionary,
	is_mobile: bool,
	chamber_positions: Dictionary,
	chamber_size: Vector2,
	add_ball_positions: Dictionary,
	add_ball_size: Vector2
) -> Dictionary:
	var side_positions: Dictionary = layout.get("side_button_positions", _calculate_side_buttons(
		viewport_size.x - SIDE_BUTTON_WIDTH - SIDE_MARGIN,
		Vector2(SIDE_BUTTON_WIDTH, SIDE_BUTTON_HEIGHT)
	))
	var side_size: Vector2 = layout.get("side_button_size", Vector2(SIDE_BUTTON_WIDTH, SIDE_BUTTON_HEIGHT))
	return _calculate_hud_positions(
		viewport_size,
		layout,
		is_mobile,
		side_positions,
		side_size,
		chamber_positions,
		chamber_size,
		add_ball_positions,
		add_ball_size
	)


static func calculate_regions(
	viewport_size: Vector2,
	is_mobile: bool,
	hud_positions: Dictionary,
	chamber_positions: Dictionary,
	chamber_size: Vector2,
	add_ball_positions: Dictionary,
	add_ball_size: Vector2,
	side_button_positions: Dictionary = {},
	side_button_size: Vector2 = Vector2.ZERO
) -> Dictionary:
	var top_h: float = LEGACY_MOBILE_TOP_RESERVE if is_mobile else DESKTOP_TOP_STATUS_H
	var feedback_h: float = LEGACY_MOBILE_FEEDBACK_H if is_mobile else DESKTOP_BOTTOM_FEEDBACK_H
	var feedback_y: float = maxf(0.0, viewport_size.y - feedback_h)
	var center_x: float = viewport_size.x * 0.5
	var left_has: bool = false
	var right_has: bool = false
	var left_rect := Rect2()
	var right_rect := Rect2()
	var left_items: Array = []
	var right_items: Array = []
	for pos in chamber_positions.values():
		var r := Rect2(pos, chamber_size)
		if r.position.x + r.size.x * 0.5 < center_x:
			left_items.append(r)
		else:
			right_items.append(r)
	for pos in add_ball_positions.values():
		var r := Rect2(pos, add_ball_size)
		if r.position.x + r.size.x * 0.5 < center_x:
			left_items.append(r)
		else:
			right_items.append(r)
	for r in left_items:
		if not left_has:
			left_rect = r
			left_has = true
		else:
			left_rect = left_rect.merge(r)
	for r in right_items:
		if not right_has:
			right_rect = r
			right_has = true
		else:
			right_rect = right_rect.merge(r)
	for key in side_button_positions.keys():
		var sr := Rect2(side_button_positions[key], side_button_size)
		if not right_has:
			right_rect = sr
			right_has = true
		else:
			right_rect = right_rect.merge(sr)
	var fallback_h: float = maxf(0.0, viewport_size.y - top_h - (viewport_size.y - feedback_y))
	if not left_has:
		left_rect = Rect2(SIDE_MARGIN, top_h, 0.0, fallback_h)
	if not right_has:
		right_rect = Rect2(viewport_size.x - SIDE_MARGIN, top_h, 0.0, fallback_h)
	return {
		"top_status_rect": Rect2(0.0, 0.0, viewport_size.x, top_h),
		"battlefield_region_rect": board_display_rect(viewport_size, is_mobile),
		"left_rail_rect": left_rect,
		"right_rail_rect": right_rect,
		"player_command_rect": hud_positions.get("player_command_rect", Rect2()),
		"feedback_content_rect": hud_positions.get("bottom_hud_rect", Rect2()),
		"bottom_feedback_rect": Rect2(0.0, feedback_y, viewport_size.x, feedback_h),
	}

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
		60, 72:
			return 9.0
		_:
			return 13.0

static func get_chamber_base_size() -> Vector2:
	return Vector2(115.0, 286.0)

static func calculate_layout(grid_size: int, viewport_size: Vector2, is_mobile: bool = false, faction_count: int = 4, map_id: String = MapRules.DEFAULT_MAP) -> Dictionary:
	var cell_size: float = get_cell_size(grid_size)
	var profile := LayoutProfiles.get_profile(grid_size)
	var map_pixel_size: float = float(grid_size) * cell_size
	var bf_x: float = (viewport_size.x - map_pixel_size) * 0.5
	var bf_y: float = profile.get("map_y", 96.0)
	var bf_rect := Rect2(Vector2(bf_x, bf_y), Vector2(map_pixel_size, map_pixel_size))
	var count: int = clampi(faction_count, 2, 8)
	var shape_id: String = MapRules.shape_id(map_id)
	var classic_layout: bool = count == 4 and shape_id == ""

	var chamber_base_size := get_chamber_base_size()
	var chamber_scale: float = profile.get("chamber_scale", 0.80)
	var chamber_gap: float = profile.get("chamber_gap", 10.0)
	if not classic_layout and count > 4:
		# 6/8-player layouts: three/four chambers per side must fit 720 px high.
		# 8-player uses a smaller scale (four rows start below the top HUD panel
		# in board coordinates so chambers never overlap it or leave the screen).
		chamber_scale = minf(chamber_scale, 0.47 if count > 6 else 0.58)
		chamber_gap = minf(chamber_gap, 4.0)
	var chamber_size := chamber_base_size * chamber_scale
	var turret_positions: Dictionary
	var chamber_positions: Dictionary
	if classic_layout:
		turret_positions = _calculate_turret_positions(bf_rect)
		chamber_positions = _calculate_chamber_positions(bf_rect, turret_positions, chamber_size, chamber_gap)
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
	else:
		turret_positions = _calculate_polygon_turret_positions(bf_rect, shape_id, count)
		chamber_positions = _calculate_dynamic_chamber_positions(bf_rect, chamber_size, chamber_gap, viewport_size, count)

	var button_size: Vector2 = profile.get("button_size", Vector2(88.0, 46.0))
	if is_mobile:
		button_size += Vector2(16.0, 10.0)
	var button_gap: float = profile.get("button_gap", 11.0) + (4.0 if is_mobile else 0.0)
	var add_ball_button_positions := _calculate_add_ball_positions(chamber_positions, chamber_size, button_size, button_gap, viewport_size)

	var content_rect := _calculate_content_rect(bf_rect, chamber_positions, chamber_size, add_ball_button_positions, button_size)
	var top_panel_w: float = float(profile.get("top_panel_w", 710.0))
	if count > 6:
		top_panel_w = maxf(top_panel_w, 780.0)
	if is_mobile:
		top_panel_w = minf(top_panel_w, 660.0)
	var side_choice := choose_side_buttons(viewport_size, content_rect, is_mobile, top_panel_w)
	var side_button_size: Vector2 = side_choice["size"]
	var side_button_positions: Dictionary = side_choice["positions"]

	var hud_positions := _calculate_hud_positions(viewport_size, profile, is_mobile, side_button_positions, side_button_size, chamber_positions, chamber_size, add_ball_button_positions, button_size)
	var regions := calculate_regions(
		viewport_size, is_mobile, hud_positions, chamber_positions, chamber_size,
		add_ball_button_positions, button_size, side_button_positions, side_button_size
	)
	var roulette_stage_rect := _calculate_roulette(grid_size, viewport_size, is_mobile, bf_rect)
	var start_menu_layout := _calculate_start_menu_layout(viewport_size, is_mobile)

	return {
		"viewport_size": viewport_size,
		"grid_size": grid_size,
		"is_mobile": is_mobile,
		"faction_count": count,
		"shape_id": shape_id,
		"map_id": map_id,
		"cell_size": cell_size,
		"safe_margin": SAFE_MARGIN,
		"battlefield_rect": bf_rect,
		"turret_positions": turret_positions,
		"chamber_positions": chamber_positions,
		"chamber_size": chamber_size,
		# Authoritative rendered chamber scale/gap for GameSceneBuilder; without
		# these the builder reused the larger classic profile scale and chamber
		# panels overlapped/off-screen on 6/8-player layouts.
		"chamber_scale": chamber_scale,
		"chamber_gap": chamber_gap,
		"add_ball_positions": add_ball_button_positions,
		"add_ball_button_positions": add_ball_button_positions,
		"add_ball_button_size": button_size,
		"side_button_positions": side_button_positions,
		"side_button_size": side_button_size,
		"hud_positions": hud_positions,
		"regions": regions,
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

# M1: continuous edge-midpoint turret anchors for regular polygon maps.
static func _calculate_polygon_turret_positions(bf_rect: Rect2, shape_id: String, faction_count: int) -> Dictionary:
	var result: Dictionary = {}
	if shape_id != "":
		var map_px: float = bf_rect.size.x
		var points: Array = MapDefinition.edge_midpoints_local(shape_id, map_px, 0.08)
		for faction in range(faction_count):
			if faction < points.size():
				result[faction] = bf_rect.position + (points[faction] as Vector2)
		return result
	# Generic non-classic fallback: spread anchors around the board border.
	for faction in range(faction_count):
		var angle: float = float(faction) * TAU / float(maxi(1, faction_count))
		result[faction] = bf_rect.position + bf_rect.size * 0.5 + Vector2(cos(angle), sin(angle)) * (bf_rect.size.x * 0.42)
	return result


static func _calculate_dynamic_chamber_positions(bf_rect: Rect2, chamber_size: Vector2, chamber_gap: float, viewport_size: Vector2, faction_count: int) -> Dictionary:
	var result: Dictionary = {}
	var left_x: float = clampf(bf_rect.position.x - chamber_size.x - chamber_gap, SIDE_MARGIN, viewport_size.x - chamber_size.x - SIDE_MARGIN)
	var right_x: float = clampf(bf_rect.position.x + bf_rect.size.x + chamber_gap, SIDE_MARGIN, viewport_size.x - chamber_size.x - SIDE_MARGIN)
	var left_count: int = int(ceil(float(faction_count) * 0.5))
	var right_count: int = faction_count - left_count
	# M1-2 layout contract: polygon-map chamber columns start below the top HUD
	# panel and keep total board content height <= 562 px so the board transform
	# (which centers content in the 100..658 board reserve band at 720p) never
	# pushes chambers under the top bar or past the bottom edge. 8-player rows
	# use a tight 4 px gap; 6-player rows keep a visible 22 px gap.
	var top: float = 108.0
	var spacing: float = 4.0 if faction_count > 6 else 22.0
	var bottom_limit: float = viewport_size.y - 8.0
	for faction in range(faction_count):
		var is_left: bool = faction % 2 == 0
		var row: int = faction / 2
		var max_y: float = maxf(top, bottom_limit - chamber_size.y)
		var y: float = clampf(top + float(row) * (chamber_size.y + spacing), top, max_y)
		result[faction] = Vector2(left_x if is_left else right_x, y)
	return result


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
		if int(faction_id) % 2 == 0:
			x_pos = chamber_pos.x - button_size.x - button_gap
		else:
			x_pos = chamber_pos.x + chamber_size.x + button_gap
		x_pos = clampf(x_pos, SAFE_MARGIN, viewport_size.x - button_size.x - SAFE_MARGIN)
		y_pos = clampf(y_pos, 64.0, viewport_size.y - button_size.y - 12.0)
		result[faction_id] = Vector2(x_pos, y_pos)
	return result

static func _calculate_content_rect(bf_rect: Rect2, chamber_positions: Dictionary, chamber_size: Vector2, add_ball_positions: Dictionary, button_size: Vector2) -> Rect2:
	var lo: Vector2 = bf_rect.position
	var hi: Vector2 = bf_rect.end
	for pos in chamber_positions.values():
		lo = Vector2(minf(lo.x, pos.x), minf(lo.y, pos.y))
		hi = Vector2(maxf(hi.x, pos.x + chamber_size.x), maxf(hi.y, pos.y + chamber_size.y))
	for pos in add_ball_positions.values():
		lo = Vector2(minf(lo.x, pos.x), minf(lo.y, pos.y))
		hi = Vector2(maxf(hi.x, pos.x + button_size.x), maxf(hi.y, pos.y + button_size.y))
	return Rect2(lo, hi - lo)


static func _calculate_side_buttons(side_x: float, side_button_size: Vector2, top: float = 92.0) -> Dictionary:
	# V07-0: start below the desktop top status band (y 0..88) so the action
	# rail never intrudes on the top HUD.
	return {
		"settings": Vector2(side_x, top),
		"pause": Vector2(side_x, top + side_button_size.y + SIDE_GAP),
		"exit": Vector2(side_x, top + (side_button_size.y + SIDE_GAP) * 2.0),
	}


# Pick a right-rail vertical action stack when it fits beside the transformed
# board content; otherwise tuck a compact horizontal row into the right end of
# the top status band (narrow 16:10 / 4:3 logical viewports). Never overlaps the
# board, chambers, add-ball buttons or top status panel.
static func choose_side_buttons(viewport_size: Vector2, content_rect: Rect2, is_mobile: bool, top_panel_w: float = 710.0) -> Dictionary:
	if is_mobile:
		var mobile_size := Vector2(114.0, 46.0)
		var mobile_x: float = viewport_size.x - mobile_size.x - SIDE_MARGIN
		return {"size": mobile_size, "positions": _calculate_side_buttons(mobile_x, mobile_size, 84.0)}
	# V07-1: action buttons always live in the right end of the top status band
	# so the right rail stays free for the non-overlapping command panel.
	var vertical_size := Vector2(SIDE_BUTTON_WIDTH, SIDE_BUTTON_HEIGHT)
	var panel_right: float = (viewport_size.x + top_panel_w) * 0.5
	var area_left: float = panel_right + 8.0
	var area_right: float = viewport_size.x - SIDE_MARGIN
	var gap: float = 4.0
	var row_h: float = 30.0
	var avail_w: float = maxf(3.0 * 46.0 + gap * 2.0, area_right - area_left)
	var btn_w: float = clampf(floorf((avail_w - gap * 2.0) / 3.0), 46.0, 84.0)
	var total_w: float = btn_w * 3.0 + gap * 2.0
	var start_x: float = clampf(area_right - total_w, maxf(SIDE_MARGIN, area_left - 4.0), maxf(SIDE_MARGIN, area_right - total_w))
	var row_y: float = DESKTOP_TOP_PANEL_Y + (DESKTOP_TOP_PANEL_H - row_h) * 0.5
	return {
		"size": Vector2(btn_w, row_h),
		"positions": {
			"settings": Vector2(start_x, row_y),
			"pause": Vector2(start_x + btn_w + gap, row_y),
			"exit": Vector2(start_x + (btn_w + gap) * 2.0, row_y),
		},
	}

static func _calculate_hud_positions(
	viewport_size: Vector2,
	profile: Dictionary,
	is_mobile: bool,
	side_button_positions: Dictionary,
	side_button_size: Vector2,
	chamber_positions: Dictionary,
	chamber_size: Vector2,
	add_ball_button_positions: Dictionary,
	add_ball_button_size: Vector2
) -> Dictionary:
	var top_panel_w: float = float(profile.get("top_panel_w", 710.0))
	var top_panel_h: float = float(profile.get("top_panel_h", 90.0))
	if chamber_positions.size() > 6:
		# Eight compact faction cards need a little more horizontal room.
		top_panel_w = maxf(top_panel_w, 780.0)
	var top_panel_y: float = 8.0
	if is_mobile:
		top_panel_w = minf(top_panel_w, 660.0)
		top_panel_h = 98.0
	else:
		# V07-0 compact desktop status band: remove decorative padding, keep the
		# same card anatomy and readable font sizes.
		top_panel_y = DESKTOP_TOP_PANEL_Y
		top_panel_h = minf(top_panel_h, DESKTOP_TOP_PANEL_H)

	var top_panel_rect := Rect2(Vector2((viewport_size.x - top_panel_w) * 0.5, top_panel_y), Vector2(top_panel_w, top_panel_h))

	# V03.2C: the persistent title, brand badge and palette name are gone from the
	# battle screen, so the same panel height now carries one 22 px info row plus
	# noticeably taller faction cards. The panel height and the board position are
	# untouched - only the split inside the panel moved.
	#
	# header  6..28   (22)   leader | timer | stage + mode
	# gap     28..30  (2)
	# cards   30..80  (50)   bar_bg, 1 px vertical inset for both text rows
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
	var bar_inner_rect := Rect2(bar_bg_rect.position + Vector2(3.0, 1.0), bar_bg_rect.size - Vector2(6.0, 2.0))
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
	# V07-0 compact bottom feedback band (40 px): two tight rows on the left,
	# with a dedicated right-hand slice reserved for the V07-1 player command
	# area. The old band wasted 48 px and overlapped the enlarged board.
	var event_row_y: float = viewport_size.y - 40.0
	var dev_row_y: float = viewport_size.y - 20.0
	var command_w: float = clampf(round(viewport_size.x * 0.16), 140.0, 260.0)
	var command_x: float = viewport_size.x - SAFE_MARGIN - command_w
	if row_margin + row_inner > command_x - 6.0:
		row_inner = maxf(120.0, command_x - 6.0 - row_margin)
	# Row heights match the labels' theme minimum heights (20 + 18 = 38 px) so
	# the two compact feedback rows never clamp into each other.
	var event_label_rect := Rect2(Vector2(row_margin, event_row_y), Vector2(row_inner, 20.0))
	var fps_bg_rect := Rect2(Vector2(row_margin, dev_row_y), Vector2(row_inner, 18.0))
	var fps_label_rect := Rect2(Vector2(row_margin + 6.0, dev_row_y), Vector2(row_inner - 12.0, 18.0))
	var player_command_rect := Rect2(Vector2(command_x, viewport_size.y - 40.0), Vector2(command_w, 38.0))

	var bottom_hud_rect := Rect2(
		Vector2(minf(fps_bg_rect.position.x, event_label_rect.position.x), minf(event_label_rect.position.y, fps_bg_rect.position.y)),
		Vector2(
			maxf(fps_bg_rect.position.x + fps_bg_rect.size.x, event_label_rect.position.x + event_label_rect.size.x) - minf(fps_bg_rect.position.x, event_label_rect.position.x),
			maxf(fps_bg_rect.position.y + fps_bg_rect.size.y, event_label_rect.position.y + event_label_rect.size.y) - minf(event_label_rect.position.y, fps_bg_rect.position.y)
		)
	)

	# Tall enough for the three volume rows, fps/vsync, and the V07-0 display
	# mode row. The panel hangs below the exit button, bounded by view height.
	var settings_panel_size: Vector2 = SETTINGS_PANEL_SIZE_MOBILE if is_mobile else SETTINGS_PANEL_SIZE_DESKTOP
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

	var event_log_rect: Rect2 = _calculate_event_log_rect(
		viewport_size,
		chamber_positions,
		chamber_size,
		add_ball_button_positions,
		add_ball_button_size,
		bottom_hud_rect
	)
	var event_log_toggle_rect: Rect2 = _calculate_event_log_toggle_rect(event_log_rect)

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
		"player_command_rect": player_command_rect,
		"settings_panel_rect": settings_panel_rect,
		"event_log_rect": event_log_rect,
		"event_log_toggle_rect": event_log_toggle_rect,
	}

static func _calculate_event_log_rect(
	viewport_size: Vector2,
	chamber_positions: Dictionary,
	chamber_size: Vector2,
	add_ball_button_positions: Dictionary,
	add_ball_button_size: Vector2,
	bottom_hud_rect: Rect2
) -> Rect2:
	# V03.2C 收口：日志面板放进右侧机架、两块 +球 按钮之间，不再贴视口右缘。
	# 战场矩形、炮台/控制仓坐标都不动；只改 HUD 的落点。
	var red_pos: Vector2 = chamber_positions.get(GameConfig.Faction.RED, Vector2.ZERO)
	var x: float = red_pos.x + chamber_size.x + EVENT_LOG_SIDE_GAP
	var top_button: Vector2 = add_ball_button_positions.get(GameConfig.Faction.RED, Vector2.ZERO)
	var bottom_button: Vector2 = add_ball_button_positions.get(GameConfig.Faction.YELLOW, Vector2.ZERO)
	var y: float = top_button.y + add_ball_button_size.y + EVENT_LOG_TOP_GAP
	var bottom_limit: float = bottom_button.y - EVENT_LOG_SIDE_GAP
	var available_w: float = viewport_size.x - x - SIDE_MARGIN
	var available_h: float = minf(bottom_limit, bottom_hud_rect.position.y - 8.0) - y
	var width: float = minf(EVENT_LOG_WIDTH, maxf(0.0, available_w))
	var height: float = minf(EVENT_LOG_MAX_HEIGHT, maxf(0.0, available_h))
	if width <= 0.0 or height <= 0.0:
		return Rect2(Vector2.ZERO, Vector2.ZERO)
	return Rect2(Vector2(x, y), Vector2(width, height))


static func _calculate_event_log_toggle_rect(event_log_rect: Rect2) -> Rect2:
	# Button 的最小尺寸由主题字体/内边距决定（实测 24×31），布局和运行时都按它来。
	var button_size := Vector2(24.0, 31.0)
	return Rect2(
		Vector2(event_log_rect.position.x, event_log_rect.position.y - button_size.y - 4.0),
		button_size
	)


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
