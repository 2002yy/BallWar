extends Control

# A local observer. Only watch public actions and our own correspondence.
# The first snapshot (including a continued match) has no new events.
const Courier = preload("res://scripts/ui/CourtCourier.gd")
const Envoys = preload("res://scripts/CourtDiplomacy.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const SECOND := MatchClock.TICKS_PER_SECOND
var bird := Courier.new()
var line := Label.new()
var _me := -1
var _prior := -1
var _stamp := -1
var _proof := 0
var _warned := 0
var _ends := -1
var _priority := 0
var _next := -1
var _compact := ""
var _stacked := ""
var _hint: Label
var _event: Label


func bind(hud) -> void:
	name = "CourtCompanion"
	mouse_filter = MOUSE_FILTER_IGNORE
	hide()
	add_child(bird)
	add_child(line)
	line.mouse_filter = MOUSE_FILTER_IGNORE
	UI.apply_label(line, 15)
	line.add_theme_font_override("font", preload("res://assets/ui/fonts/Strong.tres"))
	_me = hud.main.runtime.human_faction
	hud.c.diplomacy.pact_broken.connect(_broken)


func _say(tick: int, mood: int, text: String, priority: int) -> void:
	if tick < _ends and priority < _priority:
		return
	if tick < _next and priority < 2:
		return
	_priority = priority
	_ends = tick + 4 * SECOND
	_next = tick + 10 * SECOND
	bird.pose(mood)
	# The narrow notice lane reads as two phrases, the bottom bar as one line.
	_compact = text
	var pause := text.find("，")
	if pause < 0:
		pause = text.find("！")
	_stacked = text.insert(pause + 1, "\n") if pause >= 0 and pause < text.length() - 1 else text
	line.text = _compact
	var color := Color("#a1f1de")
	if mood == Courier.Mood.ANGRY or mood == Courier.Mood.SWEAT:
		color = Color("#ffb499")
	elif mood == Courier.Mood.SCOUT:
		color = Color("#ffda8e")
	line.add_theme_color_override("font_color", color)


func _broken(breaker: int, partner: int, tick: int) -> void:
	if breaker == _me:
		_say(tick, Courier.Mood.SWEAT, "咱撕了约，%s可记着呢！" % GameConfig.faction_name(partner), 3)
	elif breaker == partner:
		_say(tick, Courier.Mood.ANGRY, "%s撕了约！炮口冲咱来了！" % GameConfig.faction_name(partner), 3)


func observe(env, owners: Array, tick: int) -> void:
	var pact: Dictionary = env.pact
	var live: bool = pact.get("status") == Envoys.AGREED and env.remaining(tick) > 0
	var stamp := int(pact.at) if live else -1
	var fresh := stamp != _stamp
	if fresh:
		_warned = 0
	if live:
		var partner: int = pact.partner
		var ally := GameConfig.faction_name(partner)
		var contradiction: bool = env.speaking(partner, tick) and env.words[partner].proof == -1
		var warning_level := 2 if contradiction else int(owners.count(partner) >= 2)
		if _prior >= 0 and (fresh or _proof != 3) and pact.proof == 3:
			_say(tick, Courier.Mood.CHEER, "咱和%s都打中了！漂亮！" % ally, 2)
		elif warning_level > _warned:
			_warned = warning_level
			if _prior >= 0:
				var warning := "%s说好护驾，却轰了王城！" if contradiction else "%s占了两门，盯紧点！"
				_say(tick, Courier.Mood.SCOUT, warning % ally, 2)
		elif fresh and _prior >= 0:
			_say(tick, Courier.Mood.SALUTE, "%s回信啦！一起打%s！" % [ally, GameConfig.faction_name(pact.foe)], 1)
	_stamp = stamp
	_proof = int(pact.get("proof", 0))
	_prior = tick


func clear_display() -> void:
	if is_instance_valid(_hint):
		_hint.self_modulate.a = 1
		_event.offset_left = 0
		_event.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_hint = null
	hide()


func update(hud, hidden: bool, delta: float) -> void:
	var main = hud.main
	var tick: int = main.match_tick
	observe(hud.c.diplomacy, hud.c.owners, tick)
	var panel = hud.get_parent()
	if hidden or tick >= _ends or panel.settlement.visible or not panel._command_live():
		clear_display()
		return
	if panel._quick_bar.is_visible_in_tree():
		var single_line: bool = panel._court_dock.visible
		var hint: Label = panel._court_dock._message if single_line else panel._field_hint
		var strip: Control = hint.get_parent()
		var spoken := line.get_theme_font("font").get_string_size(_compact, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		if strip.size.x < (spoken + 50 if single_line else 310) or strip.size.y < 32:
			clear_display()
			return
		_hint = hint
		_event = panel._quick_event_label
		_hint.self_modulate.a = 0
		# The court has one shared message slot. The classic two-line
		# layout keeps the event below the courier.
		line.text = _compact
		var width := spoken + 50
		if not single_line:
			width = minf(strip.size.x, maxf(width, _event.get_theme_font("font").get_string_size(
				_event.text, HORIZONTAL_ALIGNMENT_LEFT, -1, _event.get_theme_font_size("font_size")).x + 50))
			_event.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			_event.offset_left = roundf((strip.size.x - width) * 0.5) + 44
		size = Vector2(width, strip.size.y)
		global_position = strip.global_position + Vector2(roundf((strip.size.x - width) * 0.5), 0)
		bird.size = Vector2(40, 40)
		bird.position = Vector2(0, -2)
		line.autowrap_mode = TextServer.AUTOWRAP_OFF
		line.position = Vector2(44, (size.y - 20) * 0.5 if single_line else -2)
		line.size = Vector2(width - 42, 20)
	else:
		if _hint != null:
			clear_display()
		# Wide layouts leave a notice lane between cabinets and the console.
		# Stay below JointBanner and above the bottom resource strip.
		var lane: Rect2 = main._court_notice_rect()
		if lane.size.y < 490 or lane.end.x > panel._command_panel.position.x:
			clear_display()
			return
		position = (lane.position + Vector2(4, lane.size.y - 175)).round()
		size = Vector2(lane.size.x - 8, 137)
		bird.size = Vector2(64, 64)
		bird.position = Vector2((size.x - 64) * 0.5, 0)
		line.text = _stacked
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.position = Vector2(0, 70)
		line.size = Vector2(size.x, 56)
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if _hint != null else HORIZONTAL_ALIGNMENT_CENTER
	bird.pivot_offset = bird.size * 0.5
	bird.pose(bird.mood, delta, main.battle_fx_enabled and not hud.ArtStyle.low_effect())
	show()
