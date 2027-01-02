extends RefCounted
class_name RuntimeHudController

static var performance_visible: bool = true

static func set_performance_visible(value: bool) -> void:
	performance_visible = value

static func format_time_text(seconds: float) -> String:
	var total_seconds: int = maxi(0, floori(seconds + 0.000001))
	var mm: int = floori(float(total_seconds) / 60.0)
	var ss: int = total_seconds % 60
	return "%02d:%02d" % [mm, ss]

# 顶部信息行用的模式短名。事件日志里的 mode_header_text() 带完整胜负条件，
# 那一行是给玩家查规则用的；信息行只有一个短语的位置，所以单独给一份。
static func mode_short_name() -> String:
	var mode_name: String = GameConfig.get_game_mode_name()
	if mode_name == GameConfig.GAME_MODE_OCCUPATION:
		return "占领模式"
	if mode_name == GameConfig.GAME_MODE_TIMED:
		return "限时模式"
	if mode_name == GameConfig.GAME_MODE_WILD:
		return "狂野模式"
	return "基础模式"


static func current_stage_name(game_elapsed_time: float) -> String:
	var mode_name: String = GameConfig.get_game_mode_name()
	if mode_name == GameConfig.GAME_MODE_OCCUPATION:
		return "占领目标 %d%%" % GameConfig.get_occupation_target_percent()
	if mode_name == GameConfig.GAME_MODE_TIMED:
		var remain: float = maxf(0.0, GameConfig.get_time_limit_seconds() - game_elapsed_time)
		return "限时 %s" % format_time_text(remain)
	if mode_name == GameConfig.GAME_MODE_WILD:
		return "狂野 x3 / 上限 %d" % GameConfig.get_max_pending_count()

	if game_elapsed_time < 120.0:
		return "前期扩张"
	if game_elapsed_time < 300.0:
		return "中期翻倍加速"
	return "终局狂暴"

static func get_active_bullet_count(bullet_container) -> int:
	if bullet_container == null or not is_instance_valid(bullet_container):
		return 0
	if bullet_container.has_method("get_active_count"):
		return int(bullet_container.get_active_count())
	return bullet_container.get_child_count()

static func get_burst_queue_count(turrets: Dictionary) -> int:
	var total: int = 0
	for turret in turrets.values():
		if turret != null and is_instance_valid(turret):
			total += int(turret.get("burst_remaining"))
	return total

static func get_pressure_label(active_count: int, burst_queue: int) -> String:
	var fps: int = floori(Engine.get_frames_per_second())
	if active_count >= GameConfig.get_force_simple_threshold():
		return "极高"
	if active_count >= GameConfig.get_high_pressure_threshold():
		return "高"
	if active_count >= GameConfig.get_mid_pressure_threshold():
		return "中"
	if burst_queue >= 1024:
		return "队列高"
	if burst_queue >= 256:
		return "队列中"
	if fps > 0 and fps < 24:
		return "帧低"
	return "低"

static func get_perf_debug_text(bullet_container, battlefield, selected_grid_size: int, turrets: Dictionary = {}) -> String:
	if not performance_visible:
		return ""
	var active_count: int = get_active_bullet_count(bullet_container)
	var max_active: int = GameConfig.get_max_active_bullets()
	var burst_queue: int = get_burst_queue_count(turrets)
	var grid_value: int = battlefield.grid_size if battlefield != null and is_instance_valid(battlefield) else selected_grid_size
	var redraw_text: String = "--/s"
	var spawn_per_second: int = 0
	var capture_per_second: int = 0
	var trail_segments: int = 0
	var draw_calls: int = -1
	var visible_canvas_items_estimate: int = -1
	var trail_pressure_level: String = "none"
	var trail_degrade_reason: String = "none"

	if battlefield != null and is_instance_valid(battlefield):
		if battlefield.has_method("get_debug_metrics"):
			var battlefield_metrics: Dictionary = battlefield.get_debug_metrics()
			capture_per_second = int(battlefield_metrics.get("cell_changes_per_second", 0))
			redraw_text = "%d/s" % int(battlefield_metrics.get("redraw_calls_per_second", 0))

	if bullet_container != null and is_instance_valid(bullet_container) and bullet_container.has_method("get_debug_metrics"):
		var bullet_metrics: Dictionary = bullet_container.get_debug_metrics()
		spawn_per_second = int(bullet_metrics.get("spawned_bullets_per_second", 0))
		trail_segments = int(bullet_metrics.get("trail_segments_estimate", 0))
		draw_calls = int(bullet_metrics.get("draw_calls", -1))
		visible_canvas_items_estimate = int(bullet_metrics.get("visible_canvas_items_estimate", -1))
		trail_pressure_level = str(bullet_metrics.get("trail_pressure_level", "none"))
		trail_degrade_reason = str(bullet_metrics.get("trail_degrade_reason", "none"))

	return "FPS %d | 子弹 %d/%d | 队列 %d | 生成 %d/s | 占领 %d/s | 轨迹 %d | 绘制 %d | 画布 %d | 地图 %dx%d | 战场 %s | 压力 %s/%s" % [
		floori(Engine.get_frames_per_second()),
		active_count,
		max_active,
		burst_queue,
		spawn_per_second,
		capture_per_second,
		trail_segments,
		draw_calls,
		visible_canvas_items_estimate,
		grid_value,
		grid_value,
		redraw_text,
		trail_pressure_level,
		trail_degrade_reason,
	]

static func territory_ratio(count: int, total_cells: int, faction_total: int = 0) -> float:
	# Neutral territory is not a fifth faction: the denominator must stay the
	# full map area, not the sum of the four faction counts.
	var denominator: int = total_cells if total_cells > 0 else faction_total
	if denominator <= 0:
		return 0.0
	return clampf(float(count) / float(denominator), 0.0, 1.0)


static func _faction_label(faction_names: Dictionary, faction_id: int) -> String:
	if faction_names.has(faction_id) and str(faction_names[faction_id]) != "":
		return str(faction_names[faction_id])
	if faction_names.has(str(faction_id)) and str(faction_names[str(faction_id)]) != "":
		return str(faction_names[str(faction_id)])
	return GameConfig.faction_name(faction_id)


static func update_meta(timer_label, stage_label, leader_label, current_score_counts: Dictionary, game_elapsed_time: float, total_cells: int = 0, faction_count: int = 4, faction_names: Dictionary = {}, representatives: Dictionary = {}) -> void:
	if timer_label != null and is_instance_valid(timer_label):
		timer_label.text = format_time_text(game_elapsed_time)
	if stage_label != null and is_instance_valid(stage_label):
		stage_label.text = current_stage_name(game_elapsed_time)
	if leader_label != null and is_instance_valid(leader_label):
		var total: int = total_cells if total_cells > 0 else 0
		var best_count: int = -1
		for faction_id in range(faction_count):
			var c: int = int(current_score_counts.get(faction_id, 0))
			if total_cells <= 0:
				total += c
			if not representatives.has(faction_id) or not representatives[faction_id].is_destroyed:
				best_count = maxi(best_count, c)

		var leaders: Array = []
		for faction_id in range(faction_count):
			if representatives.has(faction_id) and representatives[faction_id].is_destroyed:
				continue
			if int(current_score_counts.get(faction_id, 0)) == best_count:
				leaders.append(faction_id)

		var percent: int = 0
		if total > 0:
			percent = int(round(territory_ratio(best_count, total_cells, total) * 100.0))

		if leaders.is_empty():
			leader_label.text = ""
		elif leaders.size() == 1:
			var leader_id: int = int(leaders[0])
			leader_label.text = "领先：%s %d%%" % [_faction_label(faction_names, leader_id), percent]
			leader_label.add_theme_color_override("font_color", GameConfig.faction_color(leader_id).lightened(0.42))
		else:
			leader_label.text = "并列：%d%%" % percent
			leader_label.add_theme_color_override("font_color", Color(0.92, 0.88, 0.72))

static func update_top_bar(
	counts: Dictionary,
	top_bar_segments: Dictionary,
	top_bar_labels: Dictionary,
	top_bar_name_labels: Dictionary,
	top_bar_state_labels: Dictionary,
	turret_states: Dictionary,
	is_mobile_layout: bool,
	show_lab_route: bool = false,
	total_cells: int = 0,
	faction_names: Dictionary = {},
	status_texts: Dictionary = {},
	highlight_faction: int = -1,
	observed_faction: int = -1
) -> void:
	# O2 double-layer faction card. Layer 1: identity + territory share.
	# Layer 2: a real proportional bar + turret state.
	#
	# Deliberate removals from the old implementation:
	#   - maxf(50.0, ...) on the segment width. That was the fake minimum: a
	#     faction holding 2% was painted 50 px wide, so the bar lied.
	#   - the YELLOW "absorb the remainder" branch. Cards are equal width now,
	#     there is no remainder to absorb.
	#   - maxf(4.0, ...) on the fill. A 0% faction must show an empty track,
	#     not a 4 px colour sliver.
	if top_bar_segments.is_empty():
		return

	var factions: Array = top_bar_segments.keys()
	if factions.is_empty():
		factions = [GameConfig.Faction.BLUE, GameConfig.Faction.RED,
			GameConfig.Faction.GREEN, GameConfig.Faction.YELLOW]
	factions.sort()
	var total: int = total_cells if total_cells > 0 else 0
	if total_cells <= 0:
		for faction_id in factions:
			total += int(counts.get(faction_id, 0))
	if total <= 0:
		total = 1

	for faction_id in factions:
		var segment: Panel = top_bar_segments.get(faction_id, null) as Panel
		if segment == null:
			continue
		var ratio: float = territory_ratio(int(counts.get(faction_id, 0)), total_cells, total)
		var pct: float = ratio * 100.0
		var eliminated: bool = bool(turret_states.get(faction_id, false))

		# --- layer 2 geometry: fill is the true share of the track -----------
		var track: ColorRect = segment.get_node_or_null("Track") as ColorRect
		var fill: ColorRect = segment.get_node_or_null("Fill") as ColorRect
		var track_w: float = track.size.x if track != null else maxf(0.0, segment.size.x - 16.0)
		var track_h: float = track.size.y if track != null else 6.0
		var fill_w: float = track_w * ratio
		if ratio <= 0.0:
			fill_w = 0.0
		if fill != null:
			fill.position = track.position if track != null else Vector2(8.0, 16.0)
			fill.size = Vector2(fill_w, track_h)
			fill.color = GameConfig.faction_color(faction_id)
			# Sub-pixel shares must not be rounded up into a visible sliver;
			# the "<1%" readout below is what carries that information.
			fill.visible = fill_w >= 0.5
		var gloss: ColorRect = segment.get_node_or_null("Gloss") as ColorRect
		if gloss != null:
			gloss.position = fill.position if fill != null else Vector2(8.0, 16.0)
			gloss.size = Vector2(fill_w, 2.0)
			gloss.visible = fill_w >= 3.0

		# --- layer 1 text -----------------------------------------------------
		var value_label: Label = top_bar_labels.get(faction_id, null) as Label
		if value_label != null:
			value_label.text = format_share(pct)
			value_label.add_theme_color_override("font_color",
				Color(0.52, 0.56, 0.61) if eliminated else Color(0.973, 0.953, 0.918))

		var name_label: Label = top_bar_name_labels.get(faction_id, null) as Label
		if name_label != null:
			name_label.text = _faction_label(faction_names, faction_id)
			name_label.add_theme_color_override("font_color",
				Color(0.67, 0.71, 0.77) if eliminated
				else GameConfig.faction_color(faction_id).lightened(0.38))

		var state_label: Label = top_bar_state_labels.get(faction_id, null) as Label
		if state_label != null:
			if eliminated:
				state_label.text = str(status_texts.get(faction_id, "已淘汰"))
				state_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.67))
			else:
				if status_texts.has(faction_id):
					state_label.text = str(status_texts[faction_id])
					if faction_id == highlight_faction:
						state_label.add_theme_color_override("font_color", Color(0.95, 0.80, 0.56))
					elif faction_id == observed_faction:
						state_label.add_theme_color_override("font_color", Color(0.95, 0.80, 0.56))
					elif state_label.text in ["合围目标", "围攻我方"]:
						state_label.add_theme_color_override("font_color", Color("#ffb19a"))
					elif state_label.text in ["盟友", "援军"]:
						state_label.add_theme_color_override("font_color", Color("#97f1d3"))
					elif state_label.text.ends_with("待复") or state_label.text.ends_with("已提"):
						state_label.add_theme_color_override("font_color", Color(0.94, 0.77, 0.50))
					else:
						state_label.add_theme_color_override("font_color", Color("#c4cfd9"))
				else:
					if not show_lab_route:
						state_label.text = "炮台存活"
					state_label.add_theme_color_override("font_color", Color(0.68, 0.74, 0.81))

		# Highlight own / observed cards in formal player views without changing
		# any control permission or state.
		var card_bg: ColorRect = segment.get_node_or_null("CardBg") as ColorRect
		if card_bg != null:
			if eliminated:
				card_bg.color = Color(0.10, 0.12, 0.15, 0.88)
			elif faction_id == highlight_faction:
				card_bg.color = Color(0.17, 0.27, 0.36, 0.96)
			elif faction_id == observed_faction:
				card_bg.color = Color(0.30, 0.255, 0.17, 0.94)
			else:
				card_bg.color = Color(0.137, 0.188, 0.243, 0.94)
		# An eliminated faction's card is dimmed as a whole, so "0% but alive"
		# and "0% and eliminated" never read the same at a glance.
		segment.modulate = Color(0.84, 0.84, 0.86, 1.0) if eliminated else Color(1, 1, 1, 1)


# Territory share as displayed. Never rounds a real 0.4% up to "1%" and never
# rounds a real 0.0% into anything with a bar: 0 and "some" are different.
static func format_share(pct: float) -> String:
	if pct >= 99.5:
		return "100%"
	if pct >= 1.0:
		return "%d%%" % int(round(pct))
	if pct > 0.0:
		return "<1%"
	return "0%"

