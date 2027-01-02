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
const HIT_QUIET := 54
const HIT_LIMIT := 120
var last_damage := {}
var impacts := {}
var treaty := []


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


# Each treaty row already accounts for armor breaks and clamps overkill.
# Seed loaded rows without replaying old damage. Coalesce by actual gun.
func _sample_hits(d: DiplomacyState, me: int, tick: int) -> void:
	var key := [d.goal(me), d.alliance_started_tick[d.host(me)]]
	if key != treaty:
		last_damage.clear()
		impacts.clear()
		treaty = key
	for id in impacts.keys():
		if tick - impacts[id].last >= HIT_QUIET or tick - impacts[id].start >= HIT_LIMIT:
			impacts.erase(id)
	if d.goal(me) < 0:
		return
	var members := d.group(me)
	for f in members:
		var row: Dictionary = d.joint[f]
		var delta := int(row.damage) - int(last_damage.get(f, row.damage))
		last_damage[f] = row.damage
		if delta <= 0 or row.gun < 0:
			continue
		if not impacts.has(row.gun):
			impacts[row.gun] = {"start": tick, "amount": 0, "actors": {}, "breach": false}
		var hit: Dictionary = impacts[row.gun]
		hit.last = tick
		hit.amount += delta
		hit.actors[f] = true
		for partner in members:
			var peer: Dictionary = d.joint[partner]
			if peer.breached == row.gun and peer.until > tick:
				hit.breach = true


func _draw_hits(main, tick: int) -> void:
	for id in impacts:
		var gun = main.runtime.combat_turrets.get(id)
		if not is_instance_valid(gun) or gun.is_destroyed:
			continue
		var hit: Dictionary = impacts[id]
		var pos: Vector2 = gun.get_global_transform_with_canvas().origin
		var age := minf((tick - int(hit.start)) / float(HIT_QUIET), 1.0)
		var lift := 10.0 * age if main.battle_fx_enabled else 0.0
		pos.y += (58.0 + lift) if pos.y < size.y * 0.5 else (-47.0 - lift)
		var tint := GOLD if hit.breach else PAPER
		var verb := "合击" if hit.actors.size() > 1 else "命中"
		if hit.breach:
			verb = "合击破防" if hit.actors.size() > 1 else "破防"
		var width := 132 if verb.length() > 2 else 96
		var box := Rect2(pos - Vector2(width / 2.0, 14), Vector2(width, 28))
		draw_rect(box, Color("#0d1a28ed"))
		draw_rect(box, tint, false, 1.0)
		draw_string(ThemeDB.fallback_font, pos + Vector2(-width / 2.0, 6), "%s −%d" % [verb, hit.amount],
			HORIZONTAL_ALIGNMENT_CENTER, width, 17, tint)


func _on_joint_changed() -> void:
	if is_instance_valid(panel._main) and panel._command_live():
		var main = panel._main
		if main.runtime.diplomacy != null:
			_sample_hits(main.runtime.diplomacy, panel._ff(), main.match_tick)
	queue_redraw()


func reserves_notice(d: DiplomacyState, me: int, tick: int) -> bool:
	return d.goal(me) >= 0 or (tick < expires and not receipt.is_empty())


func _draw() -> void:
	if panel == null or not is_instance_valid(panel._main) or not panel._command_live():
		return
	var main = panel._main
	var d: DiplomacyState = main.runtime.diplomacy
	var me: int = panel._ff()
	var tick: int = main.match_tick
	if d == null or main.is_game_over:
		return
	if not d.joint_changed.is_connected(_on_joint_changed):
		d.joint_changed.connect(_on_joint_changed)
	var goal := d.goal(me)
	_sample_hits(d, me, tick)
	if goal >= 0:
		_draw_hits(main, tick)
	var done := goal < 0 and tick < expires and not receipt.is_empty()
	if not reserves_notice(d, me, tick):
		return
	var members: Array = receipt.members if done else d.group(me)
	var left := 272.0
	for rect in main._chamber_screen_rects():
		left = minf(left, rect.position.x)
	var w := clampf(floorf(left - 18.0), 120, 246)
	var notice: Rect2 = main._court_notice_rect()
	if notice.has_area():
		w = notice.size.x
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
		status = "保护期 %d 秒" % lock if lock > 0 else "保护期已过"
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
	if notice.has_area():
		if panel._compact and panel._expanded:
			return
		draw_set_transform(Vector2(notice.position.x - 9, 0))
	elif left < 133:
		var fit := clampf((left - 4.0) / 129.0, 0.1, 1.0)
		draw_set_transform(Vector2(0, 93 * (1.0 - fit)), 0, Vector2.ONE * fit)
	var h := 109 + members.size() * 23
	var box := Rect2(9, y - 22, w, h)
	var surface := StyleBoxFlat.new()
	surface.set_corner_radius_all(14)
	surface.bg_color = Color("#142332f9")
	surface.set_border_width_all(1)
	surface.border_color = Color("#415366")
	draw_style_box(surface, box)
	var cap := StyleBoxFlat.new()
	cap.corner_radius_top_left = 13
	cap.corner_radius_top_right = 13
	cap.bg_color = Color("#22364a")
	cap.border_width_top = 2
	cap.border_color = accent
	draw_style_box(cap, Rect2(box.position, Vector2(w, 37)))
	draw_texture_rect(CREST, Rect2(x - 4, y - 14, 32, 32), false)
	_line(x + 31, y + 5, title, PAPER, 14 if slim else 17)
	if not slim and not done:
		_line(w - 42, y + 5, "%02ds" % ceili(d.remaining(me, tick) / 60.0), QUIET)
	_line(x, y + 32, status, accent)
	var show_ammo := not done and w >= 218
	if show_ammo:
		_line(w - 94, y + 32, "可用", QUIET, 14)
	if not slim:
		_line(w - 41, y + 32, "伤害", QUIET, 14)
	for i in members.size():
		var f: int = members[i]
		var row: Dictionary = receipt.rows[i] if done else d.joint[f]
		var baseline := y + 57 + i * 23
		draw_rect(Rect2(x, baseline - 10, 5, 11), GameConfig.faction_color(f).lightened(0.25))
		_line(x + 11, baseline, "我方" if me == f else panel._faction_name(f), PAPER, 14)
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
			info = ("锁定 %.1f 秒" if slim else "距攻城锁定 %.1f 秒") % (ticks_to_lock / 60.0)
			progress = 1.0 - float(ticks_to_lock) / (Campaign.SAVE_FIRE + Campaign.ALIGN)
			tint = GOLD
		elif d.orders.get(me, {}).get("siege_start", -1) >= 0:
			info = "攻城锁定" if slim else "攻城锁定 · 穿境不占地"
		if breach_ticks > 0:
			progress = float(breach_ticks) / DiplomacyState.Joint.BREACH_TICKS
			info = "交叉破防 +25%" if slim else "交叉破防 +25%%   ·   %.1f 秒" % (breach_ticks / 60.0)
			tint = GOLD
		if main.is_faction_stockpiling(me) and d.orders.get(me, {}).get("siege_start", -1) >= 0:
			info = "攻城可开火" if slim else "已锁定 · 可恢复开火"
			tint = GOLD
	_line(x, bottom, info, tint, 13 if slim else 15)
	draw_rect(Rect2(x, bottom + 6, w - 22, 3), Color("#364555"))
	draw_rect(Rect2(x, bottom + 6, (w - 22) * progress, 3), tint)
