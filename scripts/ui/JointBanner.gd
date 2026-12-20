extends Control

const Campaign = preload("res://scripts/AllianceCampaign.gd")
const CREST := preload("res://assets/ui/joint_guard.png")
const GOLD := Color("#ffda8b")
const MINT := Color("#85f5de")
const PAPER := Color("#edf3fc")
const QUIET := Color("#b0bfce")
const ORANGE := Color("#ff977b")
var panel
var receipt := {}
var expires := -1


func setup(parent) -> void:
	panel = parent
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)


func victory(result: Dictionary) -> void:
	receipt = result.duplicate(true)
	expires = panel._main.match_tick + 300
	queue_redraw()


func _line(x: float, y: float, value: String, tint: Color, px := 14) -> void:
	draw_string(ThemeDB.fallback_font, Vector2(x, y), value, HORIZONTAL_ALIGNMENT_LEFT, -1, px, tint)


func _draw() -> void:
	if panel == null or not is_instance_valid(panel._main) or not panel._command_live():
		return
	var main = panel._main
	var d: DiplomacyState = main.runtime.diplomacy
	var me: int = panel._ff()
	var tick: int = main.match_tick
	if d == null or main.is_game_over:
		return
	if not d.joint_changed.is_connected(queue_redraw):
		d.joint_changed.connect(queue_redraw)
	var goal := d.goal(me)
	var done := goal < 0 and tick < expires and not receipt.is_empty()
	if goal < 0 and not done:
		return
	var members: Array = receipt.members if done else d.group(me)
	var left := 272.0
	for rect in main._chamber_screen_rects():
		left = minf(left, rect.position.x)
	var w := clampf(floorf(left - 18.0), 120, 246)
	var slim := w < 200
	var x := 20.0
	var y := 115.0
	var accent := GOLD
	var title := ""
	var status := ""
	var breach_ticks := 0
	if done:
		title = "联军大捷" if receipt.joint_kill else "合围结束"
		status = "%s出局" % panel._faction_name(receipt.objective)
	else:
		title = "合围%s" % panel._faction_name(goal)
		var lock := ceili(d.protection_remaining(me, tick) / 60.0)
		status = "保护期 %d 秒" % lock if lock > 0 else "双方可背盟"
		if d.support[me] >= 0:
			status = "援军履约中"
		for f in members:
			if d.joint[f].risk >= 0:
				accent = ORANGE
				status = "%s动摇" % panel._faction_name(f)
			var hit_gun = main.runtime.combat_turrets.get(d.joint[f].breached)
			if is_instance_valid(hit_gun) and not hit_gun.is_destroyed:
				breach_ticks = maxi(breach_ticks, d.joint[f].until - tick)
			var gun = main.runtime.turrets.get(f)
			if not is_instance_valid(gun) or gun.is_destroyed:
				continue
			var p: Vector2 = gun.get_global_transform_with_canvas().origin
			p += Vector2(21 if p.x < size.x * 0.5 else -45, -39 if me == f else -28)
			draw_texture_rect(CREST, Rect2(p, Vector2(24, 24)), false)
	if left < 133:
		var fit := clampf((left - 4.0) / 129.0, 0.1, 1.0)
		draw_set_transform(Vector2(0, 93 * (1.0 - fit)), 0, Vector2.ONE * fit)
	var h := 109 + members.size() * 23
	var box := Rect2(9, y - 22, w, h)
	draw_rect(box.grow(2), Color("#07121be8"))
	draw_rect(box, Color("#142332f9"))
	draw_rect(box, Color("#415366"), false, 1.0)
	draw_line(box.position, box.position + Vector2(w, 0), accent, 2)
	draw_texture_rect(CREST, Rect2(x - 4, y - 14, 32, 32), false)
	_line(x + 31, y + 5, title, PAPER, 14 if slim else 17)
	if not slim and not done:
		_line(w - 42, y + 5, "%02ds" % ceili(d.remaining(me, tick) / 60.0), QUIET)
	_line(x, y + 32, status, accent)
	var show_ammo := not done and w >= 218
	if show_ammo:
		_line(w - 94, y + 32, "可用", QUIET, 12)
	if not slim:
		_line(w - 41, y + 32, "伤害", QUIET, 12)
	for i in members.size():
		var f: int = members[i]
		var row: Dictionary = receipt.rows[i] if done else d.joint[f]
		var baseline := y + 57 + i * 23
		draw_rect(Rect2(x, baseline - 10, 5, 11), GameConfig.faction_color(f).lightened(0.25))
		_line(x + 11, baseline, "我方" if me == f else panel._faction_name(f), PAPER, 13)
		var aid: bool = row.aid if done else d.supplied[f]
		if aid:
			_line(x + 46, baseline, "+8" if slim else "增援 +8", MINT, 12)
		if show_ammo:
			var ammo: int = main.runtime.fire_system.available(f)
			_line(w - 92, baseline, str(ammo) if ammo < 1000 else "999+", MINT if ammo else QUIET, 13)
		_line(w - 27 if slim else w - 39, baseline, str(row.damage), PAPER, 12 if slim else 14)
	var bottom := box.end.y - 16
	var progress := 1.0
	var info := ""
	var tint := MINT
	if done:
		info = "交叉破防 %d 次" % receipt.breaks
	else:
		var phase := (tick - d.alliance_started_tick[d.host(me)]) % DiplomacyState.SALVO_PERIOD
		if phase < DiplomacyState.SALVO_TICKS:
			info = "联合瞄准"
			progress = 1.0 - float(phase) / DiplomacyState.SALVO_TICKS
		else:
			var left_ticks := DiplomacyState.SALVO_PERIOD - phase
			progress = 1.0 - float(left_ticks) / (DiplomacyState.SALVO_PERIOD - DiplomacyState.SALVO_TICKS)
			info = "齐射 %.1f 秒" % (left_ticks / 60.0) if d.remaining(me, tick) > left_ticks else "合围即将结束"
			tint = QUIET
		if d.holding.has(me):
			var ticks_to_lock := posmod(Campaign.ALIGN - phase, DiplomacyState.SALVO_PERIOD)
			info = "蓄火 %.1f 秒" % (ticks_to_lock / 60.0)
			progress = 1.0 - float(ticks_to_lock) / (Campaign.SAVE_FIRE + Campaign.ALIGN)
			tint = GOLD
		elif d.orders.get(me, {}).get("siege_start", -1) >= 0:
			info = "攻城锁定" if slim else "攻城锁定 · 穿境不占地"
		if breach_ticks > 0:
			progress = float(breach_ticks) / DiplomacyState.Joint.BREACH_TICKS
			info = "交叉破防 +25%" if slim else "交叉破防 +25%%   ·   %.1f 秒" % (breach_ticks / 60.0)
			tint = GOLD
	_line(x, bottom, info, tint, 13)
	draw_rect(Rect2(x, bottom + 6, w - 22, 3), Color("#364555"))
	draw_rect(Rect2(x, bottom + 6, (w - 22) * progress, 3), tint)
