extends Node2D

# A single board-local canvas. No timers, tweens or nodes per event. Everything
# below dies with the board, including the connections to the persistent bus.
const Art = preload("res://scripts/render/ArtStyle.gd")
const Royal = preload("res://scripts/RoyalCourt.gd")
const INK := Color("#192936")
const HOT := Color("#fff4bf")
const GOLD := Color("#ffb248")
const MAX_TRANSIENTS := 112
const PEG_LIFE := 0.14
const PLAYER_PEG_LIFE := 0.21
var main
var board
var clock := 0.0
var effects: Array[Dictionary] = []
const TurretArt = preload("res://scripts/render/TurretRenderer.gd")
var stages := {}
var smoke: Dictionary = {}
var flashes: Dictionary = {}
var truce_edges := PackedVector2Array()
var _partners := []
var _border_time := 0.0
var _dirty_edges := true
var _had_ink := false
var _offer_cells: Array = []
var _last_shot := {}
var _last_hit := {}
var _falloff := _make_falloff()
var particles := 0
var high_water := 0


func setup(host, bus) -> void:
	main = host
	board = get_parent()
	z_index = 21
	process_mode = Node.PROCESS_MODE_PAUSABLE
	bus.shot.connect(_shot)
	bus.siege.connect(_siege)
	bus.captured.connect(_capture)
	bus.structure.connect(_structure)
	bus.blast.connect(_blast)
	bus.proposal.connect(_proposal)
	bus.eliminated.connect(_eliminate)
	bus.finished.connect(_finish)
	bus.peg.connect(_peg)
	bus.gate.connect(_gate)
	bus.multiplier_applied.connect(_multiplier)
	bus.released.connect(_release)
	var rt = main.runtime
	var entities = rt.combat_turrets if not rt.combat_turrets.is_empty() else rt.turrets
	for gun in entities.values():
		if is_instance_valid(gun):
			_damage_state(gun)
			if main.match_tick <= 1 and not gun.is_destroyed and gun.faction_id >= 0:
				_add(&"start", to_local(gun.global_position), gun.faction_id, 0.85)
	_sync_borders()


func _add(kind: StringName, p: Vector2, f: int, life: float, data = null, priority := 2) -> void:
	# Reserve slots for tactical and decisive events even under eight-way fire.
	var limit: int = [40, 88, MAX_TRANSIENTS][priority]
	if effects.size() >= limit:
		if priority < 2:
			return
		effects.pop_front()
	effects.append({"kind": kind, "p": p, "f": f, "life": life, "age": 0.0, "data": data})
	high_water = maxi(high_water, effects.size())


func _shot(gun, origin: Vector2, heading: Vector2, weight: int, wave: int) -> void:
	var salvo := wave >= 0
	var id: int = gun.get_instance_id() * 2 + int(salvo)
	if clock < _last_shot.get(id, -1.0):
		return
	_last_shot[id] = clock + (0.075 if salvo else 0.11)
	if salvo:
		gun.salvo_kick = 1.0
		gun.queue_redraw()
	var f: int = gun.faction_id
	var p := to_local(origin)
	var dir := (to_local(origin + heading) - p).normalized()
	var flare := salvo
	if not salvo and board is Battlefield and board.court_art_enabled() and not Art.low_effect():
		var order: Dictionary = main.runtime.diplomacy.orders.get(f, {})
		flare = order.get("gun") == gun.get_instance_id() and order.get("focus", false)
	_add(&"shot", p, f, 0.32 if flare else 0.23, [dir, weight, flare], 1)
	if salvo:
		_flash_card(f, GOLD, 0.32)
		var p0 := to_local(gun.global_position)
		_add(&"sweep", p0, f, 0.24, [dir, wave], 1)


func _capture(cell: Vector2i, f: int) -> void:
	_dirty_edges = true
	if effects.size() < (12 if Art.low_effect() else 40):
		_add(&"tile", (Vector2(cell) + Vector2.ONE * 0.5) * board.cell_size, f, 0.26, cell, 0)


func _damage_state(gun) -> void:
	stages[gun] = TurretArt.damage_stage(float(gun.health) / maxi(1, gun.max_health))
	if not gun.is_destroyed and gun.health > 0 and gun.health * 3 <= gun.max_health:
		smoke[gun] = to_local(gun.global_position)
	else:
		smoke.erase(gun)


func _structure(kind: StringName, gun) -> void:
	var previous: int = stages.get(gun, 0)
	_damage_state(gun)
	if not Art.low_effect():
		if kind == &"hit" and gun.health > 0:
			for index in range(previous, stages[gun]):
				var angle: float = gun.rotation + (3.85 if index == 0 else 1.82)
				_add(&"armor", to_local(gun.global_position), gun.faction_id, 0.74, [angle, false])
		elif kind == &"destroy":
			_add(&"armor", to_local(gun.global_position), gun.faction_id, 1.08, [gun.rotation, true])
	var f: int = gun.faction_id
	if kind == &"hit":
		if gun.health <= 0 or clock < _last_hit.get(gun, -1.0):
			return
		_last_hit[gun] = clock + 0.09
		_add(kind, to_local(gun.global_position), f, 0.28, null, 1)
		return
	_add(kind, to_local(gun.global_position), f, 1.35 if kind == &"destroy" else 0.82, gun)
	if kind != &"destroy":
		_flash_card(f, HOT, 0.72)


func _siege(kind: StringName, side: int, wall: int) -> void:
	if Art.low_effect() or board != main.runtime.battlefield:
		return
	if kind == &"volley":
		var rt = main.runtime
		if not rt.contest is Royal or not rt.contest.diplomacy.pact.has("partner"):
			return
		for f in [rt.human_faction, rt.contest.diplomacy.pact.partner]:
			var gun = rt.turrets[f]
			_add(&"recoil", to_local(gun.global_position), f, 0.34)
	elif kind == &"keep":
		var keep = main.runtime.turret_roster.entity(1)
		if is_instance_valid(keep):
			_add(kind, to_local(keep.global_position), side, 0.54)
	elif wall > 0 and board.fortress != null:
		var rect: Rect2 = board.fortress.wall_rect(wall)
		_add(kind, rect.get_center(), side, 0.78 if kind == &"breach" else 0.25, rect)


func _blast(cell: Vector2i, radius: int, f: int) -> void:
	_dirty_edges = true
	_add(&"blast", (Vector2(cell) + Vector2.ONE * 0.5) * board.cell_size, f, 0.88, radius * board.cell_size)
	_flash_card(f, GOLD, 0.9)


func _proposal(a: int, b: int) -> void:
	for f in [a, b]:
		_flash_card(f, Color("#96ede1"), 1.2)
	var panel = main._player_command_panel
	if is_instance_valid(panel) and main.runtime.human_faction in [a, b]:
		_flash(panel._tab_buttons.get("diplomacy"), Color("#96ede1"), 1.2)


func _eliminate(f: int) -> void:
	_flash_card(f, Color("#ff855d"), 1.4)


func _finish(f: int) -> void:
	var court = main.runtime.contest
	if court is Royal:
		var keep = main.runtime.turret_roster.entity(1)
		var result: Dictionary = court.decide(keep.is_destroyed, main.runtime.turret_roster.live_factions())
		if result.ended:
			for side in result.winners:
				_flash_card(side, HOT, 2.2)
				var tower = main.runtime.turrets.get(side)
				if is_instance_valid(tower) and not tower.is_destroyed and not Art.low_effect():
					_add(&"victory", to_local(tower.global_position), side, 2.0)
			if keep.is_destroyed and not Art.low_effect():
				_fall(to_local(keep.global_position), result.winners)
			return
	if f >= 0:
		_flash_card(f, HOT, 2.2)
		var gun = main.runtime.turrets.get(f)
		if is_instance_valid(gun) and not gun.is_destroyed:
			_add(&"victory", to_local(gun.global_position), f, 2.0)


func _fall(center: Vector2, winners: Array) -> void:
	# Snapshot a radial wave on the keep's land. Actual owners and scores stand.
	var tiles := PackedVector2Array()
	var cell := float(board.cell_size)
	for x in range(0, board.grid_size, 2):
		for y in range(0, board.grid_size, 2):
			if board.owner_at(Vector2i(x, y)) == 0:
				tiles.append((Vector2(x, y) + Vector2.ONE * 0.5) * cell)
	_add(&"fall", center, 0, 1.55, tiles)
	_add(&"joint_win", center, winners[0], 1.12, winners)


func rout(source, cells: Array) -> void:
	_dirty_edges = true
	var points := PackedVector2Array()
	for cell in cells:
		points.append((Vector2(cell) + Vector2.ONE * 0.5) * board.cell_size)
	_add(&"rout", to_local(source.global_position), source.faction_id, 1.12, points)


func breakthrough(cell: Vector2i, side: int, gained: Array) -> void:
	var center: Vector2 = (Vector2(cell) + Vector2.ONE * 0.5) * board.cell_size
	_add(&"spread", center, side, 0.75, gained, 1)


func _draw_spread(p: Vector2, gained: Array, t: float, col: Color, local: bool) -> void:
	var size := float(board.cell_size)
	for cell in gained:
		var end := (Vector2(cell) + Vector2.ONE * 0.5) * size
		var u := clampf((t - 0.09 * end.distance_to(p) / size) * 1.3, 0.0, 1.0)
		var point := p.lerp(end, 1.0 - pow(1.0 - u, 4.0))
		draw_rect(Rect2(point - Vector2.ONE * size * 0.5, Vector2.ONE * size), Color(col.lerp(HOT, 1.0 - u), 0.85 * (1.0 - u)))
	draw_arc(p, size * (1.0 + sqrt(t) * (2.0 if gained.size() > 4 else 1.0)), 0, TAU, 24, Color(HOT, 1.0 - t), 1.6, true)
	if local:
		var xf := get_global_transform_with_canvas()
		var pos := xf * p - Vector2(15, 20 + 22 * t)
		var label := "+%d格" % (gained.size() + 1)
		var alpha := minf(1.0, 4.0 * (1.0 - t))
		draw_set_transform_matrix(xf.affine_inverse())
		draw_string_outline(ThemeDB.fallback_font, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, 5, Color(INK, alpha))
		draw_string(ThemeDB.fallback_font, pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color(HOT, alpha))
		draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_fall(p: Vector2, tiles: PackedVector2Array, t: float, rout_color := Color.TRANSPARENT) -> void:
	var cell := float(board.cell_size)
	var routed := rout_color.a > 0.0
	var front: float = board.map_pixel_size() * (1.2 if routed else 0.75) * t
	for point in tiles:
		var distance := point.distance_to(p)
		var u := (front - distance) / (cell * 9.0)
		if routed and u < 0.0:
			draw_rect(Rect2(point - Vector2.ONE * cell * 0.5, Vector2.ONE * cell), Color(rout_color, 0.56))
		if u <= 0.0 or u >= 1.0:
			continue
		var size := cell * (1.0 - u)
		var pos := point + p.direction_to(point) * u * cell * 1.2
		draw_rect(Rect2(pos - Vector2.ONE * size * 0.5, Vector2.ONE * size), Color("#ffebbc", 0.9 * (1.0 - u)))
	if not routed and t < 0.62:
		var u := t / 0.62
		_scatter_armor(p, u, PI / 8, true, Color("#97acc3"))
		_plume(p, u, 1.0 - u, 1.8)
		if u < 0.24:
			draw_circle(p, 44 * (1.0 - u * 3.5), Color(HOT, 0.92 - 3.8 * u))


func _flash_card(f: int, tint: Color, duration: float) -> void:
	var card = main._ui_runtime_ref("top_bar_segments", {}).get(f)
	if is_instance_valid(card):
		_flash(card.get_node_or_null("CardBg"), tint, duration)


func _flash(control, tint: Color, duration: float) -> void:
	if not is_instance_valid(control):
		return
	var cb := _draw_flash.bind(control)
	if not control.draw.is_connected(cb):
		control.draw.connect(cb)
	flashes[control] = [tint, duration, duration]
	control.queue_redraw()


func _draw_flash(control) -> void:
	if not flashes.has(control):
		return
	var info: Array = flashes[control]
	var alpha: float = info[1] / info[2]
	var rect := Rect2(Vector2.ONE, control.size - Vector2.ONE * 2)
	control.draw_rect(rect, Color(info[0], alpha * 0.16))
	control.draw_rect(rect, Color(info[0], alpha), false, 2.0)
	control.draw_line(rect.position, rect.position + Vector2.RIGHT * rect.size.x * alpha, info[0], 2.0)


func _peg(f: int, point: Vector2) -> void:
	if not Art.low_effect():
		var local := _local_cabinet(f)
		_add(&"peg", point, f, PLAYER_PEG_LIFE if local else PEG_LIFE, null, 1 if local else 0)


func _local_cabinet(f: int) -> bool:
	return f == main.runtime.human_faction and main.runtime.current_layout.has("court_cabinets")


func _gate(f: int, kind: String, pending: int, award: int, _ball: int) -> void:
	var ch = main.runtime.chambers.get(f)
	if not is_instance_valid(ch):
		return
	var snapshot: Dictionary = ch._build_draw_snapshot()
	var slot := "left_rect"
	var tint := GOLD
	match kind:
		"launch":
			slot = "right_rect"
			tint = Color("#ff8750")
		"reserve", "reserve_legacy":
			if kind == "reserve_legacy":
				slot = "reserve_rect"
			tint = Color("#72ffce")
		"materials":
			tint = Color("#a5cdff")
	var rect: Rect2 = snapshot[slot]
	_add(&"gate", rect.get_center(), f, 0.48, [rect, tint, award if award > 0 else pending], 1)


func _multiplier(f: int, _factor: int, pending: int) -> void:
	_add(&"pending", Vector2.ZERO, f, 0.55, pending, 1)


func _release(f: int, count: int) -> void:
	if count > 0:
		_add(&"supply", Vector2.ZERO, f, 0.46, count, 1)


# Frontiers are already maintained incrementally by Battlefield. Read just
# their two adjacent owners, never a full-grid clone or a predicted treaty.
func _sync_borders() -> void:
	var dip = main.runtime.diplomacy
	if dip == null:
		return
	var pairs := []
	for f in main.runtime.faction_count:
		for b in range(f + 1, dip.faction_count):
			if dip.are_allies(f, b):
				pairs.append(Vector2i(f, b))
	if pairs != _partners:
		if not truce_edges.is_empty():
			_add(&"dissolve", Vector2.ZERO, -1, 0.35, truce_edges)
		_partners = pairs
		_dirty_edges = true
	if not _dirty_edges:
		return
	_dirty_edges = false
	truce_edges = PackedVector2Array()
	if pairs.is_empty():
		return
	for axis in [Vector2i.RIGHT, Vector2i.DOWN]:
		var keys: Dictionary = board._frontier_h if axis.x else board._frontier_v
		var normal := Vector2i(axis.y, axis.x)
		for key in keys:
			var other: Vector2i = key - normal
			var a: int = board._cell_border_state(key.x, key.y)
			var b: int = board._cell_border_state(other.x, other.y)
			if dip.are_allies(a, b):
				var p := Vector2(key) * float(board.cell_size)
				truce_edges.append(p + Vector2(axis) * board.cell_size * 0.18)
				truce_edges.append(p + Vector2(axis) * board.cell_size * 0.82)


func _process(delta: float) -> void:
	if main.is_simulation_frozen():
		return
	clock += delta
	_border_time -= delta
	if _border_time <= 0.0:
		_border_time = 0.1
		_sync_borders()
	for control in flashes.keys():
		if not is_instance_valid(control):
			flashes.erase(control)
			continue
		flashes[control][1] -= delta
		if flashes[control][1] <= 0.0:
			flashes.erase(control)
		control.queue_redraw()
	for i in range(effects.size() - 1, -1, -1):
		var e := effects[i]
		e.age += delta
		if e.age >= e.life:
			effects.remove_at(i)
	for gun in smoke.keys():
		if not is_instance_valid(gun) or gun.is_destroyed or gun.health * 3 > gun.max_health:
			smoke.erase(gun)
	var panel = main._player_command_panel
	_offer_cells = panel.visible_offer_cells() if is_instance_valid(panel) else []
	var active := not _offer_cells.is_empty() or not effects.is_empty() or not smoke.is_empty() or not truce_edges.is_empty() or _campaign_goal() >= 0
	if active or _had_ink:
		queue_redraw()
	_had_ink = active


func _campaign_goal() -> int:
	var f := int(main.runtime.human_faction)
	var d: DiplomacyState = main.runtime.diplomacy
	return d.goal(f) if d != null and f >= 0 and f < d.faction_count else -1


func aid_transfer(donor: int, receiver: int) -> void:
	var a = main.runtime.turrets.get(donor)
	var b = main.runtime.turrets.get(receiver)
	if is_instance_valid(a) and is_instance_valid(b) and not a.is_destroyed and not b.is_destroyed:
		_add(&"relief", to_local(a.global_position), donor, 0.9, to_local(b.global_position))


func joint_win(source, members: Array) -> void:
	_add(&"joint_win", to_local(source.global_position), members[0], 0.94, members)


func _draw_campaign(goal: int) -> void:
	var rt = main.runtime
	var gun = rt.turrets.get(goal)
	if not is_instance_valid(gun) or gun.is_destroyed:
		return
	var p := to_local(gun.global_position)
	var d: DiplomacyState = rt.diplomacy
	var f := int(rt.human_faction)
	for member in d.group(f):
		var row: Dictionary = d.joint[member]
		if row.until <= main.match_tick:
			continue
		var hit_gun = rt.combat_turrets.get(row.breached)
		if not is_instance_valid(hit_gun) or hit_gun.is_destroyed:
			continue
		var center := to_local(hit_gun.global_position)
		var left: float = float(row.until - main.match_tick) / DiplomacyState.Joint.BREACH_TICKS
		draw_arc(center, 31.0, -PI / 2, TAU * left - PI / 2, 48, INK, 5, true)
		draw_arc(center, 31.0, -PI / 2, TAU * left - PI / 2, 48, GOLD, 3, true)
	var firing: bool = d.orders.has(f) and not d.orders[f].get("sector", false)
	var radius := 25.0 + (sin(clock * 7.0) * 2.0 if firing else 0.0)
	for i in 4:
		var a := i * PI / 2.0
		draw_arc(p, radius, a - 0.38, a + 0.38, 8, INK, 4.0, true)
		draw_arc(p, radius, a - 0.38, a + 0.38, 8, HOT if firing else GOLD, 2.0, true)
	if firing:
		for side in d.group(f):
			var source = rt.turrets.get(side)
			if not is_instance_valid(source):
				continue
			var start := to_local(source.global_position)
			var offset := start.direction_to(p) * radius
			if d.orders.get(side, {}).get("siege_start", -1) >= 0:
				var ray := start.direction_to(p)
				var tip := (start + offset).lerp(p - offset, fposmod(clock * 1.5, 1.0))
				draw_dashed_line(start + offset, p - offset, Color(GOLD, 0.78), 1.6, 8.0)
				for signum in [-1, 1]:
					var tail := tip - ray.rotated(signum * 0.58) * 10.0
					draw_line(tail, tip, INK, 4.0, true)
					draw_line(tail, tip, HOT, 2.1, true)
			else:
				draw_dashed_line(start + offset, p - offset, Color(HOT, 0.58), 1.3, 6.0)


func _draw() -> void:
	particles = 0
	if not _offer_cells.is_empty():
		var size := float(board.cell_size)
		for cell in _offer_cells:
			var p := Vector2(cell) * size
			draw_rect(Rect2(p, Vector2.ONE * size), Color(INK, 0.78))
			draw_line(p + Vector2(0, size), p + Vector2(size, 0), GOLD, 2.5)
			draw_rect(Rect2(p, Vector2.ONE * size), HOT, false, 0.85)
	var goal := _campaign_goal()
	if goal >= 0:
		_draw_campaign(goal)
	if not truce_edges.is_empty():
		draw_multiline(truce_edges, Color(0.08, 0.25, 0.28, 0.8), 4.5)
		draw_multiline(truce_edges, Color(0.72, 1.0, 0.88, 0.85 + sin(clock * 3.0) * 0.12), 2.5)
	for point in smoke.values():
		_plume(point + Vector2(-7, -5), clock * 0.87, 1.0, 0.75)
	for e in effects:
		var t: float = e.age / e.life
		var p: Vector2 = e.p
		var col := Art.bullet_color(GameConfig.faction_color(e.f)) if e.f >= 0 else HOT
		match e.kind:
			&"fall":
				_draw_fall(p, e.data, t)
			&"rout":
				_draw_fall(p, e.data, t, col)
			&"spread":
				_draw_spread(p, e.data, t, col, e.f == main.runtime.human_faction)
			&"recoil":
				draw_arc(p, 22 + 32 * sqrt(t), 0, TAU, 32, Color(col.lightened(0.32), 1.0 - t), 5.0 - 4.0 * t, true)
			&"stone":
				_impact(p, t, 28.0, &"hit", col)
			&"breach":
				_break_wall(e.data, t, col)
			&"keep":
				# Hold the impact frame for 60 ms. The match clock never pauses.
				var u := clampf((e.age - 0.06) / 0.48, 0.0, 1.0)
				if board.court_art_enabled() and not Art.low_effect():
					_crown_burst(p, u, col)
				else:
					draw_arc(p, 28 + 44 * sqrt(u), 0, TAU, 40, Color(HOT, 1.0 - u), 6.0 - 5.0 * u, true)
				for i in 8:
					var d := Vector2.from_angle(i * PI / 4 + 0.2)
					var tip := p + d * (45 + 40 * sqrt(u))
					draw_line(tip, tip + d * 21 * (1.0 - u), Color(col.lightened(0.45), 1.0 - u), 4, true)
			&"relief":
				var dst: Vector2 = e.data
				draw_dashed_line(p, dst, Color(GOLD, 0.55 * (1 - t)), 2.0, 7.0)
				for i in 3:
					var u := clampf(1.4 * t - 0.19 * i, 0.0, 1.0)
					var pos := p.lerp(dst, u)
					draw_circle(pos, 6.0, INK)
					draw_circle(pos, 4.5, GOLD)
					draw_line(pos - Vector2(3, 0), pos + Vector2(3, 0), INK, 2.0)
					draw_line(pos - Vector2(0, 3), pos + Vector2(0, 3), INK, 2.0)
			&"joint_win":
				var radius := 20.0 + 76.0 * (1.0 - pow(1.0 - t, 3))
				for i in 12:
					var a := TAU * i / 12.0 + t * 0.4
					var tint := GameConfig.faction_color(e.data[i % e.data.size()]).lightened(0.3)
					draw_arc(p, radius, a, a + 0.4, 7, Color(tint, 1.0 - t), 6.0, true)
					var v := Vector2.from_angle(a)
					var pos := p + v * radius * (1.1 + 0.18 * sin(7.0 * i))
					draw_line(pos, pos + v * 16, Color(HOT, 1.0 - t), 3.0, true)
			&"tile":
				if board.owner_at(e.data) == e.f:
					var s := float(board.cell_size) * (0.35 + 0.65 * sqrt(t))
					var box := Rect2(p - Vector2.ONE * s * 0.5, Vector2.ONE * s)
					draw_rect(box, Color(col, 0.6 * (1.0 - t)))
					draw_line(box.position, box.position + Vector2.RIGHT * s, Color(HOT, 1.0 - t), 1.6)
			&"sweep":
				var axis: Vector2 = e.data[0]
				var r := 27.0 + t * 27
				var side := axis.orthogonal() * (6 + 8 * t)
				var tip := p + axis * r
				var v := PackedVector2Array([tip - side, tip + axis * 6, tip + side])
				draw_polyline(v, Color(INK, 0.58 * (1 - t)), 4.5)
				draw_polyline(v, Color(HOT, 1 - t), 2.4)
				for i in 4:
					var a := axis.angle() + PI - 0.74 + i * 0.40
					draw_arc(p, 23, a, a + 0.30, 6, Color(GOLD if i <= e.data[1] else INK, 1 - t), 3.0)
			&"armor":
				_scatter_armor(p, t, e.data[0], e.data[1], col)
			&"shot":
				_muzzle(p, e.data[0], e.data[1], e.data[2], t, col)
			&"hit", &"destroy", &"blast":
				var r: float = e.data if e.kind == &"blast" else (66.0 if e.kind == &"destroy" else 31.0)
				_impact(p, t, r, e.kind, col)
			&"peg", &"gate", &"pending", &"supply":
				_chamber(e, t, col)
			&"dissolve":
				draw_multiline(e.data, Color(0.72, 1.0, 0.88, 0.68 * (1.0 - t)), 2.0)
			_:
				_assembly(e, t, col)


func _crown_burst(p: Vector2, t: float, col: Color) -> void:
	# Broken arcs leave the gun visible and the aiming direction readable.
	var fade := 1.0 - t
	var radius := 24.0 + 41.0 * (1.0 - fade * fade)
	for i in 8:
		var a := TAU * i / 8.0
		var dir := Vector2.from_angle(a)
		var tip := p + dir * (radius + (21.0 if i % 2 == 0 else 9.0) * fade)
		draw_arc(p, radius, a + 0.12, a + 0.67, 8, Color(col.lightened(0.5), fade), 1 + fade * 4, true)
		draw_line(tip - dir * 16.0 * fade, tip, Color(GOLD, fade), 4.0, true)
		draw_line(tip - dir * 11.0 * fade, tip, Color(HOT, fade), 2.0, true)


func _break_wall(rect: Rect2, t: float, col: Color) -> void:
	var p := rect.get_center()
	var span := Vector2.RIGHT * rect.size.x if rect.size.x > rect.size.y else Vector2.DOWN * rect.size.y
	var u := clampf((t - 0.08) / 0.92, 0.0, 1.0)
	var court: bool = board.court_art_enabled() and not Art.low_effect()
	if court and t < 0.5:
		# A short, asymmetric fan of hot dust perpendicular to the wall.
		# Leave the gap clear once the first fragments have separated.
		var flash := 1.0 - t * 2.0
		for i in 8:
			var normal := span.orthogonal().normalized() * (1 if i < 4 else -1)
			var dir := normal.rotated((i % 4 - 1.5) * 0.46)
			var origin := p + span * ((i % 4 - 1.5) * 0.17)
			var dist := (34.0 + 13.0 * sin(i * 3.7)) * (1.0 - flash * flash)
			var tip := origin + dir * dist
			draw_circle(tip, 5.0 + dist * 0.19, Color("#ff9d44", flash * 0.43), true, -1, true)
			draw_line(tip, tip + dir * 14.0 * flash, Color(HOT, flash), 3.4, true)
	if t < 0.25:
		draw_rect(rect.grow(2.0), Color(HOT, 1.0 - 4.0 * t))
	# The fragments start on the actual wall, with a short second bounce.
	var fade := minf(1.0, (1.0 - u) * 3.5)
	var up := _screen_up()
	for i in 10:
		var start := p + span * ((i % 5 - 2) * 0.19)
		var dir := span.orthogonal().normalized().rotated(sin(i * 4.1) * 0.95)
		var ground := start + dir * (1 if i < 5 else -1) * (34 + 18 * sin(i * 2.1)) * u * (2 - u)
		var lift := sin(PI * u / 0.72) * (20 + 7 * (i % 3)) if u < 0.72 else sin(PI * (u - 0.72) / 0.28) * 4
		var pos := ground + up * lift
		var axis := dir.rotated((5 if i % 2 else -6) * u) * (4 + i % 3)
		draw_circle(ground, 5, Color(INK, 0.36 * fade))
		draw_line(pos - axis, pos + axis, Color(INK, fade), 9, true)
		draw_line(pos - axis, pos + axis, Color("#cf9169" if i % 3 else "#8494a0", fade), 6, true)
		draw_line(pos, pos + axis, Color(HOT, fade), 3, true)
	if not court:
		draw_arc(p, 15 + 53 * sqrt(u), 0, TAU, 32, Color(col.lightened(0.5), fade * (1 - u)), 3.0, true)


func _scatter_armor(p: Vector2, t: float, angle: float, wreck: bool, tint: Color) -> void:
	# Ballistic arc and a small bounce over the ground shadow, in board space.
	var alpha := minf(1.0, (1.0 - t) * 4.0)
	var up := _screen_up()
	for i in (9 if wreck else 3):
		var a := angle + (TAU * i / 9 + sin(i*4.1)*0.24 if wreck else (i - 1) * 0.44)
		var landing := 0.58 + 0.055 * (i % 5)
		var airborne := t < landing
		var u := t / landing if airborne else (t-landing)/(1.0-landing)
		var lift := (22.0 + 4.0*(i%4) if airborne else 4.0) * u * (1.0-u) * 4.0
		var travel := (56.0 if wreck else 39.0) + 18.0 * sin(i * 4.0)
		var offset := u*(1.6-u*0.6) if airborne else 1.0+0.14*u*(2.0-u)
		var ground := p + Vector2.from_angle(a) * (12.0 + travel * offset)
		var center := ground + up * lift
		var spin := (5.0 if i % 2 else -7.0) * (t if airborne else landing+0.09*u)
		var half := 9.0 if wreck and i == 0 else 3.0 + (i % 4)
		var axis := Vector2.from_angle(a+spin) * half
		var side := axis.orthogonal() * (0.26+0.38*absf(sin(a+spin)))
		draw_circle(ground,half*0.72,Color(INK,(0.44-lift*0.009)*alpha))
		var metal := tint.lerp(Color("#392f31"),0.72) if wreck else tint
		var ember := maxf(0.0,1.0-t*1.85)
		var edge := center - axis - side * 0.38
		var tip := center + axis - side
		draw_colored_polygon(PackedVector2Array([edge,tip,center+axis*0.47+side,center-axis*0.64+side*0.78]), Color(metal,alpha))
		draw_line(edge,tip,Color(Color("#b28f7e").lerp(HOT,ember),alpha),1.6,true)
		draw_line(center-axis*0.64+side*0.78,center+axis*0.47+side,Color(INK,alpha),1.8,true)
		if wreck:
			_glow(center,half*2.5,Color("#ff6a1d",ember))


# The event carries the actual clipped spawn point and direction. A fast
# hot core fades first, followed by the two expanding vents and powder.
func _court_muzzle(p: Vector2, dir: Vector2, weight: int, salvo: bool, t: float, col: Color) -> void:
	var k := (1.43 if salvo else 0.92) + clampf((weight - 1) * 0.07, 0.0, 0.32)
	var side := dir.orthogonal()
	var flare := maxf(0.0, 1.0 - t * (1.75 if salvo else 2.25))
	var fade := (1.0 - t) * (1.0 - t)
	if flare > 0:
		var core := p + dir * 4
		_glow(core + dir * 5, k * 29.0, Color("#ff8e2c",flare*0.75))
		draw_circle(core, k * 15.0 * flare, Color("#ffb66e", 0.28 * flare), true, -1, true)
		var tip := p + dir * (13.0 + 18.0 * flare) * k
		var wing := side * (4.0 + 4.0 * flare) * k
		var neck := core.lerp(tip, 0.34)
		draw_colored_polygon(PackedVector2Array([p - dir * 4, core + wing, neck + wing * 0.57,
			tip, neck - wing * 0.57, core - wing]), Color("#ff8735", flare))
		for signum in [-1, 1]:
			var fin := wing * float(signum)
			draw_colored_polygon(PackedVector2Array([core, core + fin * 0.8,
				neck + fin * 1.52, neck + fin * 0.23]), Color("#ffbc51", flare))
		draw_circle(core, k * 5.5, Color(HOT, flare), true, -1, true)
		draw_line(p - dir * 3, p.lerp(tip, 0.76), Color("#fff9dc", flare), 5.0 * k, true)
	if salvo:
		for i in 4:
			var jet := dir.rotated((i-1.5)*0.29)
			var tip := p + jet*k*(12.0 + (28+i%2*14)*sqrt(t))
			draw_line(tip-jet*10*fade,tip,Color(HOT,fade),1.6,true)
			particles += 1
	for signum in [-1, 1]:
		var axis: Vector2 = (dir * 0.66 + side * float(signum)).normalized()
		var q := p + axis * (6.0 + t * 19.0) * k
		var puff := (3.0 + t * 7.0) * k
		draw_circle(q, puff, Color(col.lightened(0.72), 0.52 * fade), true, -1, true)
		if salvo:
			var rim := q - dir * puff * 0.78
			draw_circle(rim, puff * 0.77, Color("#ffe6bc", 0.45 * fade), true, -1, true)
			draw_arc(q, puff, axis.angle() - 1.5, axis.angle() + 1.5, 9, Color(HOT, fade), 1.45, true)
		draw_line(q, q + axis * 7.0 * k, Color(HOT, fade), 1.8, true)
		particles += 1


func _muzzle(p: Vector2, dir: Vector2, weight: int, salvo: bool, t: float, col: Color) -> void:
	if board is Battlefield and board.court_art_enabled() and not Art.low_effect():
		_court_muzzle(p, dir, weight, salvo, t, col)
		return
	var k := (1.6 if salvo else 0.86) + (weight - 1) * 0.17
	var side := dir.orthogonal()
	var flash := maxf(0.0, 1.0 - t * 2.25)
	if flash > 0.0:
		var tip := p + dir * (11.0 + 16.0 * flash) * k
		var w := (3.0 + flash * 4.0) * k
		draw_colored_polygon(PackedVector2Array([p - dir * 6, p + side * w, tip, p - side * w]), Color(GOLD, 0.72 * flash))
		draw_line(p - dir * 4, tip.lerp(p, 0.23), Color(HOT, flash), 4.5 * k)
		if salvo:
			for signum in [-1, 1]:
				draw_line(p, p + (dir + side * float(signum)) * w, Color(HOT, flash), 2.3)
	if Art.low_effect():
		return
	for i in (3 if salvo else 1):
		var q := p + dir * (6 + 15 * t) + side * (i - 1 if salvo else 0) * (3 + t * 11)
		draw_circle(q + Vector2.UP * t * 6, k * (3 + 6 * t), Color(col.lightened(0.62), 0.26 * (1 - t)))
		particles += 1


func _screen_up() -> Vector2:
	return get_global_transform_with_canvas().affine_inverse().basis_xform(Vector2.UP).normalized()


func _plume(p: Vector2, phase: float, opacity: float, size: float) -> void:
	var up := _screen_up()
	for i in (2 if Art.low_effect() else 6):
		var t := fposmod(phase + i * 0.167, 1.0)
		var q := p + (up*38*t - up.orthogonal()*(10*t + 3*sin(t*6+i))) * size
		var r := (4 + 10 * t) * size
		draw_circle(q, r, Color(INK, opacity * (1 - t) * 0.49))
		draw_arc(q, r, 3.4, 5.2, 8, Color(HOT, opacity * (1 - t) * 0.23), 1.3)
		particles += 1


# One radial falloff per battlefield, reused by sparks, barrel flashes and smoke.
func _make_falloff() -> GradientTexture2D:
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0,0.21,0.57,1.0])
	ramp.colors = PackedColorArray([Color.WHITE,Color(1,1,1,0.85),Color(1,1,1,0.29),Color(1,1,1,0)])
	var tex := GradientTexture2D.new()
	tex.width = 96
	tex.height = 96
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5,0.5)
	tex.fill_to = Vector2(1.0,0.5)
	tex.gradient = ramp
	return tex


func _glow(p: Vector2, r: float, tint: Color) -> void:
	if r > 0.2 and tint.a > 0.01:
		draw_texture_rect(_falloff, Rect2(p-Vector2.ONE*r,Vector2.ONE*2.0*r),false,tint)


func _detonation(p: Vector2, t: float, radius: float, blast: bool, low: bool) -> void:
	var r := minf(radius,86.0)
	var up := _screen_up()
	var heat := maxf(0,1.0-t*2.05)
	var front := 1.0-pow(1.0-minf(t*3.1,1.0),3)
	var seed_angle := p.dot(Vector2(0.083,0.047))
	if not low:
		# Delayed lobes drift in screen-up, independent of the player's seat.
		for i in (4 if blast else 7):
			var phase := clampf((t-0.012*(i%4))*1.06,0,1)
			var d := Vector2.from_angle(seed_angle+i*2.4)
			var spread := (0.19+0.14*sin(i*2.1))*front
			var q := p+r*(d*spread + up*phase*(0.38+0.09*i))
			var size := r*(0.08+0.27*sqrt(phase))*(1.0+0.23*sin(i*3.77))
			var opacity := minf(1.0,phase*10.0)*(1.0-phase)*(0.59 if blast else 0.94)
			_glow(q,size*1.74,Color("#241b22",opacity))
			_glow(q+up*size*0.45,size,Color("#afa19c",opacity*0.42))
			particles += 1
	if heat > 0.0:
		_glow(p,r*(0.7+front*0.58),Color("#ff6115",heat*0.95))
		for i in (3 if low else 8):
			var d := Vector2.from_angle(seed_angle+i*2.4)
			var h := maxf(0.0,1-t*(2.54+0.49*sin(i*8.1)))
			var q := p+d*r*front*(0.29+0.12*sin(i*6.91))+up*r*t*0.52
			var size := r*(0.16+0.28*front)*h
			_glow(q,size*1.57,Color("#fc4210",h))
			_glow(q,size,Color("#ffb62e",minf(1,h*2)))
			particles += 1
		_glow(p+up*r*t*0.3,r*heat*0.61,Color("#fff8bd",minf(1,heat*2)))
	if low:
		return
	# Analytic ballistic paths. No RNG calls, particle nodes or per-frame history.
	for i in (8 if blast else 14):
		var u := t*(1.3+0.12*(i%6))
		if u >= 1.0:
			continue
		var dir := Vector2.from_angle(seed_angle+i*2.4)
		var velocity := r*(dir*(0.48+0.55*absf(sin(i*7.13)))+up*0.66)
		var tip := p+velocity*u*(2.0-u)-up*r*u*u*0.94
		var tangent := velocity*(2.0-2.0*u)-up*r*u*1.88
		var fade := 1.0-u
		var back := tip-tangent*0.13*fade
		draw_line(back,tip,Color("#b5320b",fade*0.72),3.0,true)
		draw_line(back.lerp(tip,0.38),tip,Color("#ffd067",fade),1.45,true)
		_glow(tip,5.0,Color("#ffad26",fade))
		particles += 1


func _impact(p: Vector2, t: float, radius: float, kind: StringName, col: Color) -> void:
	var big := kind != &"hit"
	var blast := kind == &"blast"
	var age := minf(1.0, t * 2.2)
	var reach := radius * (1.0 - (1.0 - age) * (1.0 - age))
	var alpha := 1.0 - t
	var low := Art.low_effect()
	if big:
		var shock := maxf(0,1.0-t*2.4)
		if shock > 0:
			draw_arc(p,reach,0,TAU,48,Color(HOT,0.72*shock),1.0+shock*4.0,true)
		if blast:
			draw_circle(p,reach,Color(col,0.24*alpha))
			draw_arc(p,radius,0,TAU,48,Color(col,0.75*alpha),2.0,true)
		_detonation(p,t,radius,blast,low)
	else:
		_glow(p,24*alpha,Color("#ff9d35",alpha*0.8))
	if t < 0.24:
		draw_circle(p, (0.24 - t) * radius * 1.9, Color(HOT, 0.88 - t * 3.4))
	if not big and board is Battlefield and board.court_art_enabled() and not Art.low_effect():
		var ripple := 18.0 + reach * 0.52
		for i in 3:
			var start := i * TAU / 3.0 + t
			draw_arc(p, ripple, start, start + 1.4, 14, Color("#ffdfbd", alpha * alpha), 1.0 + alpha * 2.0, true)
	var up := _screen_up() if big else Vector2.UP
	var n := 4 if low else (10 if big else 7)
	for i in n:
		var d := Vector2.from_angle(i * 2.4 + p.x)
		var dist := reach * (0.58 + 0.41 * sin(i * 4.68 + 0.5)) + (0.0 if big else t * 14.0)
		var q := p + d * dist
		if big and i % 3 == 0:
			_glow(q, (5 + t * 19), Color("#ecd5ae", 0.46 * alpha))
		elif big and i % 3 == 1:
			var lift := sin(PI * t) * (10 + i)
			var chip := q + up * lift
			var axis := d.rotated(t * 8) * (2.0 + alpha * 4.0)
			draw_circle(q, 3, Color(INK, 0.28 * alpha))
			draw_line(chip - axis, chip + axis, Color(INK, alpha), 4.5)
			draw_line(chip - axis, chip, Color(col, alpha), 2)
		else:
			draw_line(q, q + d * (3 + alpha * 10), Color(GOLD, alpha), 2.8)
			draw_line(q, q + d * 5, Color(HOT, alpha), 1.6)
		particles += 1


func _assembly(e: Dictionary, t: float, col: Color) -> void:
	var p: Vector2 = e.p
	var k: StringName = e.kind
	var fade := sin(t * PI)
	if k == &"claim":
		draw_circle(p, 18 * (1 - t), Color("#bac4ca", 1 - t))
		draw_arc(p, 18.5, -PI / 2, TAU * t - PI / 2, 32, col, 4.0)
	if k == &"build":
		draw_rect(Rect2(p - Vector2.ONE * 20, Vector2.ONE * 40), Color(INK, 0.82 * (1 - t)))
		draw_rect(Rect2(p - Vector2.ONE * 20, Vector2.ONE * 40), Color(HOT, fade), false, 1.6)
	var victory := k == &"victory"
	var n := 10 if victory else 4
	for i in n:
		var dir := Vector2.from_angle(TAU * i / n + PI * 0.25 + (t * 0.7 if victory else 0.0))
		var r := 19.0 + pow(1 - t, 3) * 25
		if victory:
			r = 26.0 + t * 30
		var q := p + dir * r
		var side := dir.orthogonal() * 6
		var v := PackedVector2Array([q + side, q - dir * 4, q - side])
		draw_polyline(v, Color(INK, fade), 5.0)
		draw_polyline(v, Color(HOT if victory or k == &"upgrade" else col, fade), 2.5)
		if k == &"upgrade" or k == &"build":
			draw_line(q, p + dir * r * (1 - t), Color(HOT, fade), 2.0)
	draw_circle(p, 7 * fade, Color(HOT, fade * 0.76))


func _chamber(e: Dictionary, t: float, col: Color) -> void:
	var ch = main.runtime.chambers.get(e.f)
	if not is_instance_valid(ch):
		return
	# F7 can switch styles mid-flash, even on a paused simulation tick.
	if e.kind == &"peg" and not _local_cabinet(e.f):
		t = e.age / PEG_LIFE
		if t >= 1.0:
			return
	var tr: Transform2D = get_global_transform_with_canvas().affine_inverse() * ch.get_global_transform_with_canvas()
	draw_set_transform_matrix(tr)
	var size: Vector2 = ch.chamber_size
	var p: Vector2 = e.p
	var fade := 1.0 - t
	match e.kind:
		&"peg":
			if _local_cabinet(e.f):
				draw_circle(p, 6.0 * fade, Color("#ebfff9", fade * 0.92), true, -1, true)
				draw_arc(p, 5 + 9 * t, 0, TAU, 24, Color("#a8ffed", fade), 2.1, true)
			else:
				draw_arc(p, 5.0 + 6.0 * t, 0.1, 5.9, 14, Color(HOT, fade), 1.8)
		&"gate":
			var rect: Rect2 = e.data[0]
			var tint: Color = e.data[1]
			draw_rect(rect, Color(tint, fade * 0.29))
			draw_rect(rect, Color(HOT, fade), false, 2.0)
			var n := mini(5, maxi(1, int(e.data[2])))
			for i in n:
				var q := Vector2(p.x + (i - (n - 1) * 0.5) * 4, rect.position.y - 3 - t * 15)
				draw_line(q, q + Vector2.UP * 5, Color(tint, fade), 2.2)
				particles += 1
		&"pending", &"supply":
			var supply: bool = e.kind == &"supply"
			var tint := col if supply else GOLD
			var y := lerpf(size.y - ch.gate_height, 10.0, sqrt(t))
			if _local_cabinet(e.f) and not Art.low_effect():
				# A multiplier fills the counter. Accepted fire travels down
				# to the inventory readout, including during a hold-fire order.
				tint = Color("#ffac70") if supply else Color("#8afce3")
				if supply:
					y = lerpf(size.y - ch.gate_height, size.y, t)
				var amount := clampf(log(1.0 + int(e.data)) / log(32.0), 0.0, 1.0)
				for edge in [4.0, size.x - 4.0]:
					draw_circle(Vector2(edge, y), 5 + 4 * amount, Color(tint, 0.32 * fade), true, -1, true)
					draw_circle(Vector2(edge, y), 2 + amount, Color(1, 1, 1, fade), true, -1, true)
			for x in [4.0, size.x - 4.0]:
				draw_line(Vector2(x, y), Vector2(x, minf(y + 24, size.y)), Color(tint, 0.9 * fade), 3.5)
			var n := mini(12, int(e.data))
			for i in n:
				draw_rect(Rect2(10 + i * 5, 19, 3, 4), Color(tint, fade))
	draw_set_transform_matrix(Transform2D.IDENTITY)
