extends Node2D
class_name ControlChamber

const ChamberBallPhysicsScript = preload("res://scripts/ChamberBallPhysics.gd")
const ChamberDrawModelScript = preload("res://scripts/ChamberDrawModel.gd")
const ChamberRendererScript = preload("res://scripts/ChamberRenderer.gd")
const ChamberSaveAdapterScript = preload("res://scripts/ChamberSaveAdapter.gd")
const ArtStyleScript = preload("res://scripts/render/ArtStyle.gd")

signal release_requested(faction_id, bullet_count, chamber)
signal ball_count_changed(faction_id, count)
# Presentation events. Same rule as Turret.damaged: emitted after the state
# change, carrying no handle the simulation could read back.
signal ball_landed(faction_id, ball_count)
signal gate_multiplier_applied(faction_id, multiplier, pending)
# Probe/diagnostic event: exactly one gate result per landed ball. The reserve
# model emits "reserve"; a full reserve falls back as "multiplier_fallback".
signal peg_contact(faction: int, point: Vector2)
signal gate_hit(faction_id, gate_kind, pending_before, award, ball_id)

const CONTROL_BALL_RADIUS: float = 5.4
const PEG_RADIUS: float = 7.0
const PEG_SPACING_X: float = 36.0
const PEG_SPACING_Y: float = 34.0

const FOUR_ROW_EMBED_RATIO: float = 0.5
const CHAMBER_HEIGHT: float = 286.0
const GATE_HEIGHT: float = 36.0
const GATE_DIVIDER_WIDTH: float = 5.0
const GATE_DIVIDER_RISE: float = 16.0
const TOP_Y: float = 44.0

const GATE_RAMP_SECONDS: float = 300.0
const GATE_START_RELEASE_RATIO: float = 0.72
const GATE_END_RELEASE_RATIO: float = 0.30
const GATE_MIN_RATIO: float = 0.28

const STUCK_MOVE_EPS: float = 0.35
const STUCK_SPEED_EPS: float = 18.0
const STUCK_TIME_LIMIT: float = 0.80
const WALL_STUCK_MARGIN: float = 5.0
const WALL_STUCK_Y_EPS: float = 0.55
const CONTROL_BALL_MAX_STAY_TIME: float = 14.0
const MAX_RESTORE_CONTROL_BALLS: int = 8

var faction_id: int = GameConfig.Faction.BLUE
var pending_count: int = 1
var locked_remaining: int = 0
# F2-A: after a successful submission the chamber waits this long before the
# next round may leave. It never freezes for the length of the burst any more.
var submit_cd_left: float = 0.0
var chamber_state: ChamberState = ChamberState.new()
# G4-B reserve mode. The toggle and the release transaction are owned by Main;
# the chamber only exposes the gate geometry and calls the callback.
var reserve_enabled: bool = false
var reserve_release: Callable
# G4-B4: 0 = legacy pending diversion (third gate), 1 = left gate replaces the
# multiplier with a fixed reserve reward.
var reserve_income_mode: int = int(ReserveEconomy.IncomeModel.PENDING_DIVERT)
var reserve_reward: Callable
# G4-C: independent materials mode. Main keeps it mutually exclusive with the
# reserve model; the chamber only executes the left-gate branch it is given.
var construction_materials_enabled: bool = false
var construction_reward: Callable

func _sync_shadow_fields() -> void:
	pending_count = chamber_state.pending_count
	is_locked = chamber_state.is_locked
	locked_remaining = chamber_state.locked_remaining
	jammed_time_left = chamber_state.jammed_time_left
	queued_round_modifiers = chamber_state.queued_round_modifiers

func _sync_state_from_shadow() -> void:
	chamber_state.pending_count = pending_count
	chamber_state.is_locked = is_locked
	chamber_state.locked_remaining = locked_remaining
	chamber_state.jammed_time_left = jammed_time_left

var chamber_size: Vector2 = Vector2(
	PEG_RADIUS + PEG_SPACING_X * 3.0,
	CHAMBER_HEIGHT
)

var balls: Array = []
var release_ball = null
var linked_turret = null
var gravity: float = 420.0
var pegs: Array = []
var peg_collision_radii: Array = []
var peg_radius: float = PEG_RADIUS
var random_source := RandomNumberGenerator.new()
var stuck_states: Dictionary = {}
var ball_stay_times: Dictionary = {}
var _t21_trace_steps: int = 0
var jammed_time_left: float = 0.0
var queued_round_modifiers: Array = []
var event_receipts: Array = []
var event_receipt_sink: Callable

var court_font: Font
var _last_paint: Dictionary
var _restyle_paused := false
var name_label
var commander_name := ""
# V03.3：76px 待发数字退役，改由渲染层在铭牌右侧画固定格计数器。
# 这里只保留"该显示什么"这件事本身（仍是权威文案），不再持有 Label 节点。
var pending_display: String = "0"
var pending_value: int = 0
var ball_label
var is_damaged: bool = false
var is_locked: bool = false
var damage_anim_t: float = 0.0
var gate_height: float = GATE_HEIGHT
var game_elapsed_time: float = 0.0
var mode_badge: Label = null
# Presentation-only: true when this chamber belongs to the local player. Used
# only to draw a quiet highlight; never read by simulation/save code.
var own_highlight: bool = false
var status_anim_t: float = 0.0
var visual_redraw_timer: float = 0.0

const NORMAL_REDRAW_INTERVAL: float = 0.25
const LOCKED_REDRAW_INTERVAL: float = 0.080
const DAMAGED_REDRAW_INTERVAL: float = 0.080

func setup(new_faction_id: int, new_position: Vector2) -> void:
	faction_id = new_faction_id
	global_position = new_position

func set_linked_turret(turret) -> void:
	linked_turret = turret

func _ready() -> void:
	_create_pegs()
	_create_labels()
	_add_initial_control_ball_silent()
	_update_label()
	_force_visual_redraw()

func _process(delta: float) -> void:
	status_anim_t += delta

	if is_damaged:
		damage_anim_t += delta

	if ball_label != null:
		if is_damaged:
			ball_label.modulate = Color(1.0, 0.66, 0.66, 0.95)
		elif jammed_time_left > 0.0:
			var jam_a: float = 0.80 + 0.20 * sin(status_anim_t * 8.0)
			ball_label.modulate = Color(1.0, 0.72, 0.40, jam_a)
		elif is_locked:
			var a: float = 0.78 + 0.22 * sin(status_anim_t * 6.0)
			ball_label.modulate = Color(1.0, 0.86, 0.52, a)
		else:
			ball_label.modulate = Color(0.953, 0.937, 0.906, 0.98)

	_update_visual_redraw(delta)

func _force_visual_redraw() -> void:
	visual_redraw_timer = 0.0
	queue_redraw()

func _update_visual_redraw(delta: float) -> void:
	visual_redraw_timer -= delta
	if visual_redraw_timer > 0.0:
		return

	if is_damaged:
		visual_redraw_timer = DAMAGED_REDRAW_INTERVAL
	elif jammed_time_left > 0.0 or is_locked:
		visual_redraw_timer = LOCKED_REDRAW_INTERVAL
	else:
		visual_redraw_timer = NORMAL_REDRAW_INTERVAL
	queue_redraw()

func _create_pegs() -> void:
	pegs.clear()
	peg_collision_radii.clear()

	var row_counts: Array = [3, 4, 3, 4, 3, 4]
	var side_center_x: float = PEG_RADIUS * FOUR_ROW_EMBED_RATIO
	var centered_three_start_x: float = (chamber_size.x - PEG_SPACING_X * 2.0) * 0.5

	for row_index in range(row_counts.size()):
		var count: int = row_counts[row_index]
		var y: float = TOP_Y + float(row_index) * PEG_SPACING_Y
		var start_x: float = side_center_x if count == 4 else centered_three_start_x

		for i in range(count):
			var peg_position: Vector2 = Vector2(start_x + float(i) * PEG_SPACING_X, y)
			pegs.append(peg_position)
			peg_collision_radii.append(_effective_peg_radius(peg_position))

func add_control_ball() -> bool:
	return _add_control_ball_internal(true)


# G4-B3: a paid purchase may happen during a locked chamber. The new ball is a
# real control ball frozen by the existing lock (physics skips while locked) and
# starts moving when the current burst unlocks; it never joins the dispatched
# volley. Jam still blocks the purchase.
func add_control_ball_for_purchase() -> bool:
	if is_jammed():
		return false
	return _add_control_ball_internal(true, true)

func _add_initial_control_ball_silent() -> void:
	_add_control_ball_internal(false)


# M1-4 T0: apply a map-defined starting control-ball count as pure initial
# state. Missing balls use the silent initial path (no purchase/gate signals,
# no production stats); extra balls are removed from the end so a reduced
# fixture keeps the original first ball unchanged.
func set_initial_control_ball_count(count: int) -> bool:
	if count < 0 or count > GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER or is_damaged:
		return false
	var changed: bool = false
	while balls.size() > count:
		var ball = balls.pop_back()
		if ball != null and is_instance_valid(ball):
			var ball_id: int = ball.get_instance_id()
			stuck_states.erase(ball_id)
			ball_stay_times.erase(ball_id)
			if release_ball == ball:
				release_ball = null
			ball.queue_free()
		changed = true
	while balls.size() < count:
		if not _add_control_ball_internal(false):
			return false
		changed = true
	if changed:
		_update_label()
		_force_visual_redraw()
	return true

func _add_control_ball_internal(should_emit_ball_count_signal: bool, allow_locked: bool = false) -> bool:
	if is_damaged or (is_locked and not allow_locked):
		return false
	if balls.size() >= GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
		return false

	var ball = ControlBall.new()
	ball.radius = CONTROL_BALL_RADIUS
	add_child(ball)
	balls.append(ball)
	_relaunch_control_ball(ball)
	if should_emit_ball_count_signal:
		ball_count_changed.emit(faction_id, balls.size())
		# The silent path is the one ball the match starts with; it must stay
		# silent, otherwise every match opens with a drop sound before the
		# player has done anything.
		ball_landed.emit(faction_id, balls.size())
		_update_label()
	return true

func get_ball_count() -> int:
	return balls.size()

func apply_pending_bonus(amount: int) -> void:
	if is_damaged:
		return
	_sync_state_from_shadow()
	chamber_state.apply_pending_bonus(amount, GameConfig.get_max_pending_count())
	pending_count = chamber_state.pending_count
	_update_label()
	_force_visual_redraw()

func apply_pending_multiplier(multiplier: int) -> void:
	if is_damaged:
		return
	_sync_state_from_shadow()
	chamber_state.apply_pending_multiplier(multiplier, GameConfig.get_max_pending_count())
	pending_count = chamber_state.pending_count
	_update_label()
	_force_visual_redraw()

func add_control_ball_from_event() -> void:
	grant_event_ball("")


# G5-E1: return what actually happened so a global phase event can separate
# "triggered" from "delivered". Locked chambers queue through the existing
# round-modifier path; full chambers keep the historical pending +10 fallback.
# A source tag is mandatory for the global event path so the old local-roulette
# add_ball queue item keeps its historical (dropped) semantics.
func grant_event_ball(source: String = "") -> Dictionary:
	if is_damaged:
		if source != "":
			_emit_event_receipt(source, "blocked", 0)
		return {"status": "blocked"}
	if is_locked:
		queue_next_round_modifier({"type": "add_ball", "source": source})
		return {"status": "queued"}
	if balls.size() >= GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
		var before: int = int(pending_count)
		apply_pending_bonus(10)
		var actual: int = int(pending_count) - before
		if source != "":
			_emit_event_receipt(source, "pending", actual)
		return {"status": "pending", "amount": actual}
	add_control_ball()
	if source != "":
		_emit_event_receipt(source, "added", 1)
	return {"status": "added", "amount": 1}


func _emit_event_receipt(source: String, status: String, amount: int) -> void:
	var receipt: Dictionary = {"source": source, "status": status, "amount": int(amount)}
	if event_receipt_sink.is_valid():
		event_receipt_sink.call(faction_id, receipt)
	else:
		event_receipts.append(receipt)


func consume_event_receipts() -> Array:
	var out: Array = event_receipts.duplicate(true)
	event_receipts.clear()
	return out

func apply_jammed(duration: float) -> void:
	if is_damaged:
		return
	chamber_state.apply_jam(duration)
	jammed_time_left = chamber_state.jammed_time_left
	_update_label()
	_force_visual_redraw()

func get_jammed_time_left() -> float:
	return jammed_time_left

func is_jammed() -> bool:
	return jammed_time_left > 0.0

func get_pending_count() -> int:
	return pending_count

func get_queued_modifier_count() -> int:
	return chamber_state.queued_round_modifiers.size()

func set_jammed_time_left(value: float) -> void:
	jammed_time_left = maxf(0.0, value)
	_update_label()
	_force_visual_redraw()

func queue_next_round_modifier(modifier: Dictionary) -> void:
	chamber_state.queue_next_round_modifier(modifier)
	queued_round_modifiers = chamber_state.queued_round_modifiers
	_update_label()

func get_queued_round_modifiers() -> Array:
	return chamber_state.queued_round_modifiers.duplicate(true)

func collect_state() -> Dictionary:
	return ChamberSaveAdapterScript.collect_state(self)

func set_queued_round_modifiers(modifiers: Array) -> void:
	chamber_state.queued_round_modifiers.clear()
	for modifier in modifiers:
		if modifier is Dictionary:
			chamber_state.queued_round_modifiers.append((modifier as Dictionary).duplicate(true))
	queued_round_modifiers = chamber_state.queued_round_modifiers
	_update_label()

func cancel_current_burst_with_refund(ratio: float) -> void:
	if is_damaged:
		return
	_sync_state_from_shadow()

	var remaining: int = 0
	if linked_turret != null and is_instance_valid(linked_turret) and linked_turret.has_method("cancel_burst"):
		remaining = int(linked_turret.cancel_burst())

	if not chamber_state.is_locked and remaining <= 0:
		return

	chamber_state.unlock(maxi(1, floori(float(remaining) * ratio)))
	pending_count = chamber_state.pending_count
	is_locked = false
	locked_remaining = 0
	if release_ball != null and is_instance_valid(release_ball):
		_relaunch_control_ball(release_ball)
	release_ball = null
	_update_label()
	_force_visual_redraw()

func _apply_queued_round_modifiers() -> void:
	var had_modifiers: bool = not chamber_state.queued_round_modifiers.is_empty()
	if not had_modifiers:
		return
	# G5-E1: queued add-ball rewards are node mutations, not pure ChamberState
	# math. Consume them first, then let ChamberState apply pending/multiplier.
	var remaining: Array = []
	for modifier in chamber_state.queued_round_modifiers:
		if modifier is Dictionary and str((modifier as Dictionary).get("type", "")) == "add_ball" \
			and str((modifier as Dictionary).get("source", "")) == "industrialization":
			grant_event_ball("industrialization")
		else:
			remaining.append(modifier)
	chamber_state.queued_round_modifiers = remaining
	if not remaining.is_empty():
		chamber_state.apply_queued_modifiers(GameConfig.get_max_pending_count())
	pending_count = chamber_state.pending_count
	queued_round_modifiers = chamber_state.queued_round_modifiers
	if had_modifiers:
		_update_label()

# Six/eight-player rails scale the entire cabinet down. Keep the slots
# fixed in chamber space so the text never moves a peg or a gate.
func _compact_type() -> bool:
	# The court dock magnifies a cabinet with the same short status labels.
	return (scale.x <= 0.60 or court_font != null) and ArtStyleScript.miniature_enabled()


var _other_seat := false


func set_court_font(face: Font, other_seat := false) -> void:
	_other_seat = other_seat
	_restyle_paused = get_tree().paused and not _last_paint.is_empty()
	court_font = face
	for label in [name_label, ball_label]:
		if face != null:
			label.add_theme_font_override("font", face)
			label.add_theme_constant_override("outline_size", 0 if label == name_label else 2)
		else:
			label.remove_theme_font_override("font")
			label.add_theme_constant_override("outline_size", 4 if label == ball_label and _compact_type() else 2)
	queue_redraw()


func _create_labels() -> void:
	# 名字左对齐，把铭牌右半让给计数器。字号与配色不变。
	name_label = Label.new()
	name_label.position = Vector2(12, 7)
	name_label.size = Vector2(36, 20)
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT as HorizontalAlignment
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER as VerticalAlignment
	name_label.add_theme_font_size_override("font_size", 14)
	name_label.add_theme_color_override("font_color", GameConfig.faction_color(faction_id).lightened(0.62))
	name_label.add_theme_color_override("font_outline_color", Color(0.04, 0.06, 0.08, 0.92))
	name_label.add_theme_constant_override("outline_size", 2)
	add_child(name_label)

	ball_label = Label.new()
	ball_label.position = Vector2(0, chamber_size.y - gate_height - 24.0)
	ball_label.size = Vector2(chamber_size.x, 22)
	ball_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER as HorizontalAlignment
	ball_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER as VerticalAlignment
	# V07-2: ball count / cooldown is secondary information; keep it compact.
	ball_label.add_theme_font_size_override("font_size", 13)
	ball_label.add_theme_color_override("font_color", Color(0.953, 0.937, 0.906))
	ball_label.add_theme_color_override("font_outline_color", Color(0.04, 0.06, 0.08, 0.92))
	ball_label.add_theme_constant_override("outline_size", 2)
	add_child(ball_label)

	# V07-1: compact own-faction development badge (direction + income for the
	# player). Enemy/spectate chambers keep the uniform chamber structure.
	mode_badge = Label.new()
	# Glyph metrics sit slightly lower than the rect center; offset the label
	# upward so the text lands inside the dark direction pill below the header.
	mode_badge.position = Vector2(12, 22)
	mode_badge.size = Vector2(chamber_size.x - 24.0, 11)
	mode_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mode_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mode_badge.add_theme_font_size_override("font_size", 9)
	mode_badge.add_theme_color_override("font_color", Color(0.92, 0.88, 0.78, 0.96))
	mode_badge.add_theme_color_override("font_outline_color", Color(0.04, 0.06, 0.08, 0.88))
	mode_badge.add_theme_constant_override("outline_size", 2)
	mode_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mode_badge.visible = false
	add_child(mode_badge)
	if _compact_type():
		name_label.position = Vector2(10, 1)
		name_label.size = Vector2(42, 30)
		name_label.add_theme_font_size_override("font_size", 20)
		ball_label.position.y = chamber_size.y - gate_height - 37
		ball_label.size.y = 30
		ball_label.add_theme_font_size_override("font_size", 20)
		ball_label.add_theme_constant_override("outline_size", 4)

	_update_label()


func set_development_badge(text: String, highlight_own: bool = false) -> void:
	if self.own_highlight != highlight_own:
		self.own_highlight = highlight_own
		_force_visual_redraw()
	if mode_badge == null or not is_instance_valid(mode_badge):
		return
	mode_badge.visible = text != "" and not _compact_type()
	mode_badge.text = text
	mode_badge.add_theme_color_override("font_color",
		GameConfig.faction_color(faction_id).lightened(0.65) if highlight_own else Color(0.78, 0.86, 0.94, 0.92))

func _relaunch_control_ball(ball) -> void:
	if ball == null:
		return
	ball.radius = CONTROL_BALL_RADIUS
	var start_x: float = random_source.randf_range(18.0, chamber_size.x - 18.0)
	ball.setup(faction_id, Vector2(start_x, 18.0), Vector2(random_source.randf_range(-54.0, 54.0), random_source.randf_range(24.0, 82.0)))
	_reset_stuck_state(ball)
	_reset_ball_stay_time(ball)

func _is_side_embedded_peg(peg: Vector2) -> bool:
	return peg.x <= PEG_RADIUS * 0.75 or peg.x >= chamber_size.x - PEG_RADIUS * 0.75

func _effective_peg_radius(peg: Vector2) -> float:
	if _is_side_embedded_peg(peg):
		return peg_radius * 0.50
	return peg_radius

func _reset_stuck_state(ball) -> void:
	if ball == null:
		return
	var id: int = ball.get_instance_id()
	stuck_states[id] = {
		"pos": ball.position,
		"y": ball.position.y,
		"time": 0.0
	}
	if not ball_stay_times.has(id):
		ball_stay_times[id] = 0.0

func get_ball_stay_time(ball) -> float:
	if ball == null:
		return 0.0
	return float(ball_stay_times.get(ball.get_instance_id(), 0.0))

func set_ball_stay_time(ball, value: float) -> void:
	if ball == null:
		return
	ball_stay_times[ball.get_instance_id()] = clampf(value, 0.0, CONTROL_BALL_MAX_STAY_TIME)

func _reset_ball_stay_time(ball) -> void:
	if ball == null:
		return
	ball_stay_times[ball.get_instance_id()] = 0.0

func _clear_control_balls() -> void:
	for ball in balls:
		if ball != null and is_instance_valid(ball):
			ball.queue_free()
	balls.clear()
	stuck_states.clear()
	ball_stay_times.clear()
	release_ball = null

func restore_from_state(state: Dictionary) -> void:
	_clear_control_balls()
	is_damaged = false
	damage_anim_t = 0.0

	var restored_state: Dictionary = ChamberSaveAdapterScript.restore_state(state, {
		"chamber_size": chamber_size,
		"default_ball_radius": CONTROL_BALL_RADIUS,
		"max_restore_control_balls": MAX_RESTORE_CONTROL_BALLS,
		"max_control_balls": GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER,
		"max_pending_count": GameConfig.get_max_pending_count(),
	})

	chamber_state.reset(1)
	chamber_state.pending_count = int(restored_state.get("chamber_pending_count", 1))
	chamber_state.locked_remaining = int(restored_state.get(
		"chamber_state_locked_remaining",
		restored_state.get("chamber_locked_remaining", 0)
	))
	chamber_state.jammed_time_left = float(restored_state.get("chamber_jammed_time_left", 0.0))
	submit_cd_left = clampf(
		float(restored_state.get("chamber_submit_cd_left", 0.0)),
		0.0,
		GameConfig.CHAMBER_SUBMIT_COOLDOWN_MAX
	)
	chamber_state.queued_round_modifiers.clear()
	for modifier in restored_state.get("queued_round_modifiers", []):
		if modifier is Dictionary:
			chamber_state.queued_round_modifiers.append((modifier as Dictionary).duplicate(true))

	if bool(restored_state.get("chamber_is_damaged", false)):
		set_damaged()
		return

	_sync_shadow_fields()

	var saved_balls = restored_state.get("control_balls", [])
	if saved_balls is Array and saved_balls.size() > 0:
		for i in range(saved_balls.size()):
			var ball_state = saved_balls[i]
			if not (ball_state is Dictionary):
				continue
			var ball = ControlBall.new()
			ball.radius = float(ball_state.get("radius", CONTROL_BALL_RADIUS))
			var pos: Vector2 = ball_state.get("position", Vector2(chamber_size.x * 0.5, 18.0))
			var vel: Vector2 = ball_state.get("velocity", Vector2.ZERO)
			ball.setup(faction_id, pos, vel)
			add_child(ball)
			balls.append(ball)
			_reset_stuck_state(ball)
			var restored_stuck = ball_state.get("stuck_state", {})
			if restored_stuck is Dictionary and not (restored_stuck as Dictionary).is_empty():
				stuck_states[ball.get_instance_id()] = {
					"pos": restored_stuck.get("pos", Vector2.ZERO),
					"time": float(restored_stuck.get("time", 0.0)),
					"y": float(restored_stuck.get("y", 0.0)),
				}
			set_ball_stay_time(ball, float(ball_state.get("stay_time", 0.0)))
	else:
		var ball_count: int = int(restored_state.get("chamber_ball_count", 0))
		for i in range(ball_count):
			add_control_ball()

	var release_index: int = int(restored_state.get("chamber_release_ball_index", -1))
	if release_index >= 0 and release_index < balls.size():
		release_ball = balls[release_index]

	chamber_state.is_locked = bool(restored_state.get("chamber_is_locked", false))
	_sync_shadow_fields()
	# 影子值可能高于 chamber_state（连续局里 update_locked_remaining 只更新影子），
	# 恢复后保持这个差值，别让下一次 set_locked 把显示值改回旧状态。
	locked_remaining = int(restored_state.get("chamber_locked_remaining", locked_remaining))
	ball_count_changed.emit(faction_id, balls.size())
	_update_label()
	_force_visual_redraw()

func _physics_process(_delta: float) -> void:
	var delta: float = MatchClock.STEP_SECONDS
	if submit_cd_left > 0.0:
		submit_cd_left = maxf(0.0, submit_cd_left - delta)
		if submit_cd_left <= 0.0:
			# Queued round rewards (event x2/x3, industrialization balls) settle
			# at the end of the submission cooldown, exactly where the old
			# unlock point used to be.
			_apply_queued_round_modifiers()
			_update_label()
			_force_visual_redraw()
	if chamber_state.tick(delta):
		jammed_time_left = chamber_state.jammed_time_left
		if not chamber_state.is_jammed():
			_update_label()
			_force_visual_redraw()

	if is_damaged or is_locked:
		return

	var x2_width: float = _current_x2_width()
	var physics_input: Dictionary = {
		"gravity": gravity,
		"pegs": pegs,
		"peg_collision_radii": peg_collision_radii,
		"chamber_size": chamber_size,
		"gate_x": x2_width,
		"reserve_gate_x": _reserve_gate_x() if reserve_enabled and reserve_income_mode == int(ReserveEconomy.IncomeModel.PENDING_DIVERT) else -1.0,
		"gate_divider_width": GATE_DIVIDER_WIDTH,
		"gate_height": gate_height,
		"gate_divider_rise": GATE_DIVIDER_RISE,
		"jammed": jammed_time_left > 0.0,
		"stuck_move_eps": STUCK_MOVE_EPS,
		"stuck_speed_eps": STUCK_SPEED_EPS,
		"stuck_time_limit": STUCK_TIME_LIMIT,
		"wall_stuck_margin": WALL_STUCK_MARGIN,
		"wall_stuck_y_eps": WALL_STUCK_Y_EPS,
		"control_ball_max_stay_time": CONTROL_BALL_MAX_STAY_TIME,
	}

	for ball in balls:
		if ball == null:
			continue
		var ball_id: int = ball.get_instance_id()
		var step_result: Dictionary = ChamberBallPhysicsScript.step_ball(
			ball,
			delta,
			physics_input,
			stuck_states.get(ball_id, {}),
			float(ball_stay_times.get(ball_id, 0.0)),
			random_source
		)
		var contact: int = step_result.peg_contact
		if contact >= 0:
			peg_contact.emit(faction_id, pegs[contact])
		var ball_state_update: Dictionary = step_result.get("ball_state_update", {})
		ball.position = ball_state_update.get("position", ball.position)
		ball.velocity = ball_state_update.get("velocity", ball.velocity)
		stuck_states[ball_id] = ball_state_update.get("stuck_state", stuck_states.get(ball_id, {}))
		ball_stay_times[ball_id] = float(ball_state_update.get("stay_time", ball_stay_times.get(ball_id, 0.0)))
		if OS.get_environment("BALLWAR_T21_TRACE") == "1" and _t21_trace_steps < 3:
			print("[T21P4] faction=%d ball=%d step=%d bits=%s value=%s" % [
				faction_id,
				ball_id,
				_t21_trace_steps,
				SaveGameCodec.float_to_text(float(ball_stay_times[ball_id])),
				String.num(float(ball_stay_times[ball_id]), 17),
			])
			if ball_id == balls[balls.size() - 1].get_instance_id():
				_t21_trace_steps += 1

		if bool(step_result.get("relaunch_request", false)):
			_relaunch_control_ball(ball)
			continue

		var gate_result: String = str(step_result.get("gate_result", ChamberBallPhysicsScript.GATE_RESULT_NONE))
		match gate_result:
			ChamberBallPhysicsScript.GATE_RESULT_LEFT:
				_on_left_gate(ball)
			ChamberBallPhysicsScript.GATE_RESULT_RIGHT:
				_on_right_gate(ball)
				break
			ChamberBallPhysicsScript.GATE_RESULT_RESERVE:
				_on_reserve_gate(ball)
				break
			_:
				pass

func _on_left_gate(ball) -> void:
	var ball_id: int = ball.get_instance_id() if ball != null else 0
	if construction_materials_enabled:
		var material_award: int = 0
		if construction_reward.is_valid():
			material_award = int(construction_reward.call())
		if material_award > 0:
			gate_hit.emit(faction_id, "materials", pending_count, material_award, ball_id)
			_relaunch_control_ball(ball)
			return
		gate_hit.emit(faction_id, "multiplier_fallback", pending_count, 0, ball_id)
	elif reserve_enabled and reserve_income_mode == int(ReserveEconomy.IncomeModel.MULTIPLIER):
		var award: int = 0
		if reserve_reward.is_valid():
			award = int(reserve_reward.call())
		if award > 0:
			# The fixed reward replaces this hit's multiplier; pending is untouched.
			gate_hit.emit(faction_id, "reserve", pending_count, award, ball_id)
			_relaunch_control_ball(ball)
			return
		# Full or blocked: do not swallow the multiplier opportunity.
		gate_hit.emit(faction_id, "multiplier_fallback", pending_count, 0, ball_id)
	else:
		gate_hit.emit(faction_id, "multiplier", pending_count, 0, ball_id)
	var gate_multiplier: int = GameConfig.get_gate_multiplier()
	chamber_state.apply_pending_multiplier(gate_multiplier, GameConfig.get_max_pending_count())
	pending_count = chamber_state.pending_count
	_update_label()
	gate_multiplier_applied.emit(faction_id, gate_multiplier, pending_count)
	_relaunch_control_ball(ball)

func _on_right_gate(ball) -> void:
	if is_locked or jammed_time_left > 0.0 or is_submit_blocked():
		# F2-A: the chamber is not frozen during a burst any more, so a ball that
		# reaches the gate while the submission is cooling down must keep rolling
		# instead of parking in the gate line.
		_relaunch_control_ball(ball)
		return

	gate_hit.emit(faction_id, "launch", pending_count, 0, ball.get_instance_id())
	release_ball = ball
	_update_label()
	_force_visual_redraw()
	release_requested.emit(faction_id, pending_count, self)


func is_submit_blocked() -> bool:
	return submit_cd_left > 0.0


func get_submit_cd_left() -> float:
	return submit_cd_left


# F2-A: Main accepted `accepted` shots into the turret queue. The pending count
# loses exactly what left the chamber (partial acceptance keeps the remainder),
# the ball is relaunched, and the chamber goes on a short cooldown instead of
# staying locked until the burst has been fired.
func commit_submission(accepted: int) -> bool:
	if accepted <= 0:
		return false
	var remaining: int = maxi(0, pending_count - accepted)
	chamber_state.pending_count = maxi(1, remaining)
	pending_count = chamber_state.pending_count
	chamber_state.is_locked = false
	chamber_state.locked_remaining = 0
	is_locked = false
	locked_remaining = 0
	if release_ball != null and is_instance_valid(release_ball):
		_relaunch_control_ball(release_ball)
	release_ball = null
	submit_cd_left = GameConfig.get_chamber_submit_cooldown()
	_update_label()
	_force_visual_redraw()
	return true


# Reserve gate: the transaction is synchronous and owned by Main. The ball stays
# in the chamber if a volley was accepted (release_ball) and is relaunched when
# the burst ends; otherwise it is relaunched immediately. No partial commit.
func _on_reserve_gate(ball) -> void:
	if not reserve_enabled or is_locked or is_damaged or jammed_time_left > 0.0 or not reserve_release.is_valid():
		_relaunch_control_ball(ball)
		return
	var result = reserve_release.call(pending_count)
	if not (result is Dictionary) or not bool((result as Dictionary).get("ok", false)):
		_relaunch_control_ball(ball)
		return
	var diverted: int = int((result as Dictionary).get("diverted", 0))
	gate_hit.emit(faction_id, "reserve_legacy", pending_count, diverted, ball.get_instance_id())
	if int((result as Dictionary).get("queued", 0)) > 0:
		release_ball = ball
		_update_label()
		_force_visual_redraw()
	else:
		_relaunch_control_ball(ball)

func start_locked(count: int) -> void:
	locked_remaining = maxi(0, count)
	is_locked = true
	_update_label()
	_force_visual_redraw()

func update_locked_remaining(remaining: int) -> void:
	locked_remaining = maxi(0, remaining)
	_update_label()

func set_locked(locked: bool) -> void:
	if is_damaged:
		return

	if locked:
		chamber_state.is_locked = true
	else:
		chamber_state.unlock(1)
		_sync_shadow_fields()
		_apply_queued_round_modifiers()

	is_locked = chamber_state.is_locked
	pending_count = chamber_state.pending_count
	locked_remaining = chamber_state.locked_remaining

	if not is_locked:
		if release_ball != null and is_instance_valid(release_ball):
			_relaunch_control_ball(release_ball)
		release_ball = null

	_update_label()
	_force_visual_redraw()

func set_damaged() -> void:
	if is_damaged:
		return
	# G5-E1: a chamber destroyed while an event reward is still queued must
	# settle that reward in the same transaction. Waiting for the next Main
	# tick would leave a save with status=queued and no matching queue item.
	var cancelled_event_sources: Array = []
	for modifier in chamber_state.queued_round_modifiers:
		if modifier is Dictionary:
			var source: String = str((modifier as Dictionary).get("source", ""))
			if source != "":
				cancelled_event_sources.append(source)
	is_damaged = true
	chamber_state.reset(0)
	submit_cd_left = 0.0
	_sync_shadow_fields()
	for source in cancelled_event_sources:
		_emit_event_receipt(source, "cancelled", 0)
	release_ball = null
	for ball in balls:
		if ball != null:
			ball.queue_free()
	balls.clear()
	stuck_states.clear()
	ball_stay_times.clear()
	ball_count_changed.emit(faction_id, 0)
	_update_label()
	_force_visual_redraw()

func _update_label() -> void:
	if name_label == null:
		return

	name_label.text = commander_name.left(2) if not commander_name.is_empty() else GameConfig.faction_nickname(faction_id)
	name_label.add_theme_color_override("font_color", GameConfig.faction_color(faction_id).lightened(0.62))

	if is_damaged:
		pending_display = "X"
		pending_value = 0
		ball_label.text = "\u4ed3\u5ba4\u635f\u574f"
		return

	if jammed_time_left > 0.0:
		pending_display = str(pending_count)
		pending_value = pending_count
		ball_label.text = "\u5361\u963b %ds" % ceili(jammed_time_left)
		return

	# F2-A: the chamber no longer shows a firing countdown. The number left on the
	# plate is the fire waiting in the chamber; the queue draining in the turret is
	# shown by the faction inventory readout instead.
	if submit_cd_left > 0.0:
		pending_display = str(pending_count)
		pending_value = pending_count
		ball_label.text = ("冷却 %.1f" if _compact_type() else "提交冷却 %.1fs") % submit_cd_left
		return

	if is_locked:
		# 发射期间显示的是"本轮实际剩余火力"，分母仍是同一个待发上限，
		# 这样比例线的长度才有可比性，不会中途换标尺。
		pending_display = str(locked_remaining)
		pending_value = locked_remaining
		ball_label.text = "\u9501\u5b9a\u4e2d"
	else:
		pending_display = str(pending_count)
		pending_value = pending_count
		ball_label.text = ("待命 %d球" if _compact_type() else "待命 · %d球") % balls.size()

func set_game_elapsed_time(value: float) -> void:
	game_elapsed_time = maxf(0.0, value)

func _current_progress() -> float:
	return clampf(game_elapsed_time / GATE_RAMP_SECONDS, 0.0, 1.0)

func _current_release_ratio() -> float:
	var progress: float = _current_progress()
	var eased: float = progress * progress * (3.0 - 2.0 * progress)
	return lerpf(GATE_START_RELEASE_RATIO, GATE_END_RELEASE_RATIO, eased)

func _current_x2_width() -> float:
	if is_locked or is_damaged or jammed_time_left > 0.0:
		return chamber_size.x * 0.5
	var release_ratio: float = clampf(_current_release_ratio(), GATE_MIN_RATIO, 1.0 - GATE_MIN_RATIO)
	var x2_ratio: float = 1.0 - release_ratio
	return chamber_size.x * x2_ratio


# Single geometry source: physics and the draw model both use this x. The fire
# plate spans [x2_width + 2, chamber_size.x - 10]; the reserve gate splits it in
# half, so the multiplier gate keeps its width.
func _reserve_gate_x() -> float:
	# G4-B4 MULTIPLIER mode reuses the left gate; no third divider exists.
	if reserve_income_mode != int(ReserveEconomy.IncomeModel.PENDING_DIVERT):
		return -1.0
	var x2_width: float = _current_x2_width()
	var left_edge: float = x2_width + 2.0
	var right_edge: float = chamber_size.x - 10.0
	if right_edge - left_edge < 16.0:
		return -1.0
	return (left_edge + right_edge) * 0.5


func set_reserve_enabled(value: bool) -> void:
	if reserve_enabled == value:
		return
	reserve_enabled = value
	_update_label()
	_force_visual_redraw()


func set_construction_materials_enabled(value: bool) -> void:
	if construction_materials_enabled == value:
		return
	construction_materials_enabled = value
	_update_label()
	_force_visual_redraw()


# G4-D: reserve_enabled and construction_materials_enabled are derived views of
# the faction's single DevelopmentMode. Set them together so no intermediate
# frame can show two economies at once, and never let them diverge from Main's
# authoritative mode.
func set_development_mode_flags(reserve_on: bool, construction_on: bool) -> void:
	var changed: bool = false
	if reserve_enabled != reserve_on:
		reserve_enabled = reserve_on
		changed = true
	if construction_materials_enabled != construction_on:
		construction_materials_enabled = construction_on
		changed = true
	if changed:
		_update_label()
		_force_visual_redraw()


func can_add_control_ball() -> bool:
	return not is_damaged and not is_locked and balls.size() < GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER


# Paid reserve purchase eligibility: locked is allowed (the ball freezes with
# the chamber), jam/damage/full are not. Classic free add-ball keeps the older
# can_add_control_ball() rule above.
func can_buy_control_ball() -> bool:
	return not is_damaged and not is_jammed() and balls.size() < GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER


# A release path may fail after the chamber was already marked locked (for
# example the turret already has a burst). Roll the lock shadow back without
# touching pending: no fire was accepted, so no fire may be consumed.
func abort_release_lock() -> void:
	chamber_state.is_locked = false
	chamber_state.locked_remaining = 0
	is_locked = false
	locked_remaining = 0
	if release_ball != null and is_instance_valid(release_ball):
		_relaunch_control_ball(release_ball)
	release_ball = null
	_update_label()
	_force_visual_redraw()


# The previous round's fire is settled: the next round restarts from the base
# one, exactly like the normal unlock path. This is not a leftover queue.
func settle_reserve_fire(next_pending: int = 1) -> void:
	chamber_state.pending_count = maxi(1, next_pending)
	pending_count = chamber_state.pending_count
	_update_label()
	_force_visual_redraw()


func _build_draw_snapshot() -> Dictionary:
	return ChamberDrawModelScript.build_snapshot({
		"faction_color": GameConfig.faction_color(faction_id),
		"chamber_size": chamber_size,
		"gate_height": gate_height,
		"peg_radius": peg_radius,
		# 逐钉半径：贴墙的 4 排钉只有一半埋在壁里（_effective_peg_radius），
		# 碰撞用这个值，渲染也必须用这个值，否则画出来的钉会探出舱体。
		"peg_radii": peg_collision_radii,
		"pegs": pegs,
		"is_damaged": is_damaged,
		"is_locked": is_locked,
		"reserve_enabled": reserve_enabled,
		"reserve_income_mode": reserve_income_mode,
		"construction_materials_enabled": construction_materials_enabled,
		"reserve_gate_x": _reserve_gate_x() if reserve_enabled else -1.0,
		"jammed_time_left": jammed_time_left,
		"status_anim_t": status_anim_t,
		"game_elapsed_time": game_elapsed_time,
		"gate_multiplier": GameConfig.get_gate_multiplier(),
		"scale_x": scale.x,
		"gate_ramp_seconds": GATE_RAMP_SECONDS,
		"gate_start_release_ratio": GATE_START_RELEASE_RATIO,
		"gate_end_release_ratio": GATE_END_RELEASE_RATIO,
		"gate_min_ratio": GATE_MIN_RATIO,
		"counter_text": pending_display,
		"display_value": pending_value,
		"display_max": GameConfig.get_max_pending_count(),
		"low_effect": ArtStyleScript.low_effect(),
		"own_highlight": own_highlight,
		"badge_visible": mode_badge != null and is_instance_valid(mode_badge) and mode_badge.visible and mode_badge.text != "",
	})

func _draw() -> void:
	# A paused F7 comparison must reuse the same gate ramp and blink phase.
	if not _restyle_paused:
		_last_paint = _build_draw_snapshot()
	_restyle_paused = false
	if court_font != null:
		_last_paint["court_font"] = court_font
		_last_paint["other_seat"] = _other_seat
	else:
		_last_paint.erase("court_font")
	ChamberRendererScript.draw(self, _last_paint)
