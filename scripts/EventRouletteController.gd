extends Node
class_name EventRouletteController

signal event_round_started(payload)
signal event_round_finished(payload)
signal banner_requested(title_text, sub_text, accent, auto_hide)
signal chamber_ui_refresh_requested(faction_id)

const EFFECT_REROLL: String = "reroll"
const EFFECT_BONUS_10: String = "bonus_10"
const EFFECT_X2: String = "x2"
const EFFECT_X3: String = "x3"
const EFFECT_ADD_BALL: String = "add_ball"
const EFFECT_JAM: String = "jam"

const JAM_DURATION: float = 5.0
const JAM_REFUND_RATIO: float = 0.25
const OCCUPATION_SPEEDUP_PERCENT: int = 65
const MAX_REROLL_COUNT: int = 2
const MAX_EVENT_HISTORY: int = 24
const EVENT_LABEL_UPDATE_INTERVAL: float = 0.20

static func effect_description(effect_name: String) -> String:
	match effect_name:
		EFFECT_BONUS_10:
			return "待发射球数 +10"
		EFFECT_X2:
			return "待发射球数 ×2（翻倍）"
		EFFECT_X3:
			return "待发射球数 ×3（三倍）"
		EFFECT_ADD_BALL:
			return "控制仓增加 1 个控制球"
		EFFECT_JAM:
			return "控制仓短路 5 秒，无法发射"
		EFFECT_REROLL:
			return "重新抽取事件效果"
		_:
			return effect_name

static func mode_description(mode_name: String) -> String:
	match mode_name:
		GameConfig.GAME_MODE_BASIC:
			return "基础模式：消灭所有对手炮台即获胜"
		GameConfig.GAME_MODE_OCCUPATION:
			return "占领模式：控制 75% 以上领土即获胜"
		GameConfig.GAME_MODE_TIMED:
			return "限时模式：倒计时结束后领地最多方获胜"
		GameConfig.GAME_MODE_WILD:
			return "狂野模式：全局 ×3 倍率，事件更频繁"
		_:
			return ""

static func generate_log_text(payload: Dictionary, game_time_seconds: float) -> String:
	var total_seconds: int = int(maxf(0.0, game_time_seconds))
	var minutes: int = int(total_seconds / 60.0)
	var seconds: int = total_seconds % 60
	var time_prefix: String = "%02d:%02d" % [minutes, seconds]
	var result_text: String = str(payload.get("result_text", ""))
	return "[%s] %s" % [time_prefix, result_text]

# 完整胜负条件文案。V03.2C 之后不再写入事件日志（模式已常驻顶部信息行），
# 保留给"需要一句话说明本局规则"的只读场景。
static func mode_header_text() -> String:
	var mode_name: String = GameConfig.get_game_mode_name()
	match mode_name:
		GameConfig.GAME_MODE_BASIC:
			return "模式：基础（消灭对手）"
		GameConfig.GAME_MODE_OCCUPATION:
			return "模式：占领（75% 获胜）"
		GameConfig.GAME_MODE_TIMED:
			return "模式：限时（倒计时结算）"
		GameConfig.GAME_MODE_WILD:
			return "模式：狂野（×3 倍率）"
		_:
			return "模式：%s" % mode_name

var main_ref = null
var battlefield = null
var chambers: Dictionary = {}
var turrets: Dictionary = {}
var event_label = null
var view_ref = null

var event_roulette_enabled: bool = true
var next_event_time_left: float = 0.0
var current_event_interval: float = 0.0
var last_event_faction: int = -1
var last_event_effect: String = ""
var reroll_count: int = 0
var is_presenting_event: bool = false
var event_history: Array[Dictionary] = []
var event_log_visible: bool = true
var event_label_update_timer: float = 0.0
var event_label_dirty: bool = true

var random_source := RandomNumberGenerator.new()
var _pending_payload: Dictionary = {}
var _presentation_time_left: float = 0.0

func setup(new_main_ref, new_battlefield, new_chambers: Dictionary, new_turrets: Dictionary, new_event_label, new_view_ref) -> void:
	main_ref = new_main_ref
	battlefield = new_battlefield
	chambers = new_chambers
	turrets = new_turrets
	event_label = new_event_label
	view_ref = new_view_ref
	# 显式 PAUSABLE 会覆盖 game_layer 的 DISABLED 继承，恢复屏障期间仍会推进一格。
	# 继承父节点：正常时随 game_layer 暂停，恢复时随 game_layer 冻结。
	process_mode = Node.PROCESS_MODE_INHERIT


	reset_for_new_game()

func reset_for_new_game() -> void:
	event_roulette_enabled = true
	is_presenting_event = false
	_pending_payload.clear()
	_presentation_time_left = 0.0
	next_event_time_left = _compute_initial_delay()
	current_event_interval = _compute_current_interval()
	last_event_faction = -1
	last_event_effect = ""
	reroll_count = 0
	is_presenting_event = false
	_pending_payload.clear()
	event_history.clear()
	# V03.2C: 模式不再写进事件日志。模式已经常驻顶部信息行，日志里再放一条
	# 同样的"模式：…（消灭对手）"会变成浮在战场右上角的第二份重复信息。
	# 老存档里仍可能带 is_mode_header 条目，下面的读取/裁切逻辑保留兼容。
	_force_event_label_refresh()

func _physics_process(_delta: float) -> void:
	var delta: float = MatchClock.STEP_SECONDS
	if not event_roulette_enabled:
		_update_event_label_if_dirty()
		return
	if main_ref == null or battlefield == null or main_ref.is_game_over:
		_update_event_label_if_dirty()
		return
	if is_presenting_event:
		var recipient: int = _pending_payload.get("faction_id", -1)
		# Hide an invalid award immediately, but preserve the original event cadence.
		if recipient >= 0 and not _pending_payload.get("cancelled", false) and not _eligible(recipient):
			_cancel_award(_pending_payload)
			if is_instance_valid(view_ref) and view_ref.has_method("cancel_event"):
				view_ref.cancel_event()
		_presentation_time_left -= delta
		if _presentation_time_left <= 0.0:
			var payload: Dictionary = _pending_payload.duplicate()
			_apply_resolved_event(payload)
			_finish_event_round(payload)
		_update_event_label_if_dirty()
		return

	next_event_time_left = maxf(0.0, next_event_time_left - delta)
	if next_event_time_left <= 0.0:
		_start_event_round()
	_update_event_label_on_interval(delta)

func export_save_state() -> Dictionary:
	var history_export: Array = []
	for entry in event_history:
		if not entry.get("is_mode_header", false):
			history_export.append({
				"log_text": str(entry.get("log_text", "")),
				"game_time": float(entry.get("game_time", 0.0)),
			})
	return {
		"event_roulette_enabled": event_roulette_enabled,
		"next_event_time_left": next_event_time_left,
		"current_event_interval": current_event_interval,
		"last_event_faction": last_event_faction,
		"last_event_effect": last_event_effect,
		"reroll_count": reroll_count,
		"event_history": history_export,
		# 已抽出、尚未应用的事件是模拟状态：只存决定结果的字段。
		"is_presenting_event": is_presenting_event,
		"presentation_time_left": _presentation_time_left,
		"pending_event": _pending_simulation_state(),
	}


func _pending_simulation_state() -> Dictionary:
	if _pending_payload.is_empty():
		return {}
	var sequence: Array = []
	for effect_name in _pending_payload.get("effect_sequence", []):
		sequence.append(str(effect_name))
	return {
		"faction_id": int(_pending_payload.get("faction_id", -1)),
		"final_effect": str(_pending_payload.get("final_effect", "")),
		"effect_sequence": sequence,
	}


# 从模拟字段重建完整展示 payload；存档不依赖 Color 等美术实现。
func cancel_pending_event() -> void:
	# A match can end while the roulette is still presenting. Clear both the
	# presentation flag and the pending payload so the end-state save is valid.
	is_presenting_event = false
	_pending_payload.clear()
	_presentation_time_left = 0.0


func _rebuild_pending_payload(saved: Dictionary) -> Dictionary:
	var faction_id: int = int(saved.get("faction_id", -1))
	var final_effect: String = str(saved.get("final_effect", ""))
	if faction_id < 0 or final_effect == "":
		return {}
	var sequence: Array = []
	for effect_name in saved.get("effect_sequence", []):
		sequence.append(str(effect_name))
	return {
		"faction_id": faction_id,
		"faction_name": _faction_display_name(faction_id),
		"faction_items": _faction_item_names(faction_id),
		"faction_color": GameConfig.faction_color(faction_id),
		"effect_sequence": sequence,
		"effect_items": ["重转", "本次 +10", "本次 x2", "本次 x3", "加 1 球", "控制仓短路"],
		"final_effect": final_effect,
		"final_effect_index": _effect_item_index(final_effect),
		"final_effect_name": _effect_display_name(final_effect),
		"result_text": _result_display_text(faction_id, final_effect),
		"grid_size": main_ref.selected_grid_size if main_ref != null else 40,
	}

func import_save_state(data: Dictionary) -> void:
	event_roulette_enabled = bool(data.get("event_roulette_enabled", true))
	# 合法倒计时可能小于 0.1 秒，不能钳位改变它；只有缺失或非法才回退到初始值。
	next_event_time_left = maxf(0.0, float(data.get("next_event_time_left", _compute_initial_delay())))
	current_event_interval = maxf(0.0, float(data.get("current_event_interval", _compute_current_interval())))
	last_event_faction = int(data.get("last_event_faction", -1))
	last_event_effect = str(data.get("last_event_effect", ""))
	# 重转上限会再多重转一次才短路，因此实际可达 MAX_REROLL_COUNT + 1。
	reroll_count = clampi(int(data.get("reroll_count", 0)), 0, MAX_REROLL_COUNT + 1)
	is_presenting_event = false
	_pending_payload.clear()
	_presentation_time_left = 0.0
	var pending: Dictionary = data.get("pending_event", {}) if data.get("pending_event", {}) is Dictionary else {}
	if bool(data.get("is_presenting_event", false)) and not pending.is_empty():
		var rebuilt: Dictionary = _rebuild_pending_payload(pending)
		if not rebuilt.is_empty():
			_pending_payload = rebuilt
			is_presenting_event = true
			_presentation_time_left = maxf(0.0, float(data.get("presentation_time_left", 0.0)))
			if not _eligible(rebuilt.faction_id):
				_cancel_award(rebuilt)
			elif view_ref != null and is_instance_valid(view_ref):
				# 续局时从“已经播了多久”继续，而不是把整段动画重播一遍；
				# 否则剩余 0.2 秒的事件会留下好几秒的遮罩，动画也会和生效时间脱节。
				var full_duration: float = EventRouletteView.duration_for_effect_count(rebuilt["effect_sequence"].size())
				var resume_at: float = clampf(full_duration - _presentation_time_left, 0.0, full_duration)
				view_ref.play_event(rebuilt, resume_at)
	event_history.clear()
	# V03.2C: 模式不再写进事件日志。模式已经常驻顶部信息行，日志里再放一条
	# 同样的"模式：…（消灭对手）"会变成浮在战场右上角的第二份重复信息。
	# 老存档里仍可能带 is_mode_header 条目，下面的读取/裁切逻辑保留兼容。
	var saved_history: Array = data.get("event_history", [])
	if saved_history is Array:
		for entry in saved_history:
			if entry is Dictionary and not entry.get("is_mode_header", false):
				if event_history.size() < MAX_EVENT_HISTORY:
					event_history.append({
						"log_text": str(entry.get("log_text", "")),
						"game_time": float(entry.get("game_time", 0.0)),
					})
	_force_event_label_refresh()

func _start_event_round() -> void:
	var resolved: Dictionary = _resolve_event_result()
	if resolved.is_empty():
		_schedule_next_event()
		return

	_pending_payload = resolved
	is_presenting_event = true
	_presentation_time_left = EventRouletteView.duration_for_effect_count(resolved["effect_sequence"].size())
	_force_event_label_refresh()
	# 先形成完整的待应用状态（含剩余时间），再发信号，回调里读到的就是一致快照。
	event_round_started.emit(resolved)
	if view_ref != null and is_instance_valid(view_ref):
		view_ref.play_event(resolved)

func _resolve_event_result() -> Dictionary:
	var effect_sequence: Array = []
	var final_effect: String = _roll_effect_sequence(effect_sequence)
	if final_effect == "":
		return {}

	var faction_id: int = _choose_faction_for_effect(final_effect)
	if faction_id == -1:
		return {}

	return {
		"faction_id": faction_id,
		"faction_name": _faction_display_name(faction_id),
		"faction_items": _faction_item_names(faction_id),
		"faction_color": GameConfig.faction_color(faction_id),
		"effect_sequence": effect_sequence,
		"effect_items": ["重转", "本次 +10", "本次 x2", "本次 x3", "加 1 球", "控制仓短路"],
		"final_effect": final_effect,
		"final_effect_index": _effect_item_index(final_effect),
		"final_effect_name": _effect_display_name(final_effect),
		"result_text": _result_display_text(faction_id, final_effect),
		"grid_size": main_ref.selected_grid_size if main_ref != null else 40,
	}

func _roll_effect_sequence(out_sequence: Array) -> String:
	reroll_count = 0
	out_sequence.clear()

	while true:
		var effect_name: String = _random_effect()
		out_sequence.append(effect_name)
		if effect_name != EFFECT_REROLL:
			return effect_name

		reroll_count += 1
		if reroll_count > MAX_REROLL_COUNT:
			out_sequence.append(EFFECT_BONUS_10)
			return EFFECT_BONUS_10

	return EFFECT_BONUS_10

func _eligible(fid: int) -> bool:
	var chamber = chambers.get(fid)
	var turret = turrets.get(fid)
	return is_instance_valid(chamber) and not chamber.is_damaged and (turrets.is_empty() or (is_instance_valid(turret) and not turret.is_destroyed))


func _cancel_award(payload: Dictionary) -> void:
	payload.result_text = GameConfig.faction_name(payload.faction_id) + "已出局，本轮事件取消"
	payload["cancelled"] = true


func _apply_resolved_event(payload: Dictionary) -> void:
	var faction_id: int = int(payload.get("faction_id", -1))
	var final_effect: String = str(payload.get("final_effect", ""))
	if faction_id == -1 or final_effect == "" or payload.get("cancelled", false):
		return
	if not _eligible(faction_id):
		_cancel_award(payload)
		return

	var chamber = chambers.get(faction_id, null)
	if chamber == null or not is_instance_valid(chamber):
		return

	match final_effect:
		EFFECT_BONUS_10:
			_apply_positive_modifier(chamber, {"type": EFFECT_BONUS_10, "amount": 10})
		EFFECT_X2:
			_apply_positive_modifier(chamber, {"type": EFFECT_X2, "multiplier": 2})
		EFFECT_X3:
			_apply_positive_modifier(chamber, {"type": EFFECT_X3, "multiplier": 3})
		EFFECT_ADD_BALL:
			_apply_positive_modifier(chamber, {"type": EFFECT_ADD_BALL})
		EFFECT_JAM:
			chamber.cancel_current_burst_with_refund(JAM_REFUND_RATIO)
			chamber.apply_jammed(JAM_DURATION)

	last_event_faction = faction_id
	last_event_effect = final_effect

	var banner_title: String = "控制仓短路" if final_effect == EFFECT_JAM else "事件转盘"
	banner_requested.emit(
		banner_title,
		_result_display_text(faction_id, final_effect),
		GameConfig.faction_color(faction_id).lightened(0.28),
		true
	)
	for candidate_id in chambers.keys():
		chamber_ui_refresh_requested.emit(int(candidate_id))

func _apply_positive_modifier(chamber, modifier: Dictionary) -> void:
	if chamber == null:
		return
	if chamber.is_locked:
		chamber.queue_next_round_modifier(modifier)
		return

	var modifier_type: String = str(modifier.get("type", ""))
	if modifier_type == EFFECT_BONUS_10:
		chamber.apply_pending_bonus(int(modifier.get("amount", 10)))
	elif modifier_type == EFFECT_X2 or modifier_type == EFFECT_X3:
		chamber.apply_pending_multiplier(int(modifier.get("multiplier", 1)))
	elif modifier_type == EFFECT_ADD_BALL:
		chamber.add_control_ball_from_event()

func _finish_event_round(payload: Dictionary) -> void:
	is_presenting_event = false
	_pending_payload.clear()
	# 非展示状态必须有规范值，不能让上一轮的负计时器残留进哈希。
	_presentation_time_left = 0.0
	var game_time: float = _elapsed_time()
	var log_text: String = generate_log_text(payload, game_time)
	event_history.append({
		"log_text": log_text,
		"game_time": game_time,
		"faction_id": int(payload.get("faction_id", -1)),
		"final_effect": str(payload.get("final_effect", "")),
	})
	# The mode header no longer occupies a history slot. Match the codec's
	# 24-entry limit so saving a long match cannot discard its newest event.
	while event_history.size() > MAX_EVENT_HISTORY:
		event_history.pop_front()
	_schedule_next_event()
	event_round_finished.emit(payload)
	_force_event_label_refresh()

func _schedule_next_event() -> void:
	current_event_interval = _compute_current_interval()
	next_event_time_left = current_event_interval

func _compute_initial_delay() -> float:
	var mode_name: String = GameConfig.get_game_mode_name()
	if mode_name == GameConfig.GAME_MODE_BASIC:
		return 60.0
	if mode_name == GameConfig.GAME_MODE_OCCUPATION:
		return 30.0
	if mode_name == GameConfig.GAME_MODE_TIMED:
		return 30.0
	if mode_name == GameConfig.GAME_MODE_WILD:
		return 20.0
	return 45.0

func _compute_current_interval() -> float:
	var mode_name: String = GameConfig.get_game_mode_name()
	if mode_name == GameConfig.GAME_MODE_BASIC:
		return 60.0
	if mode_name == GameConfig.GAME_MODE_OCCUPATION:
		return 30.0 if _current_leader_percent() >= OCCUPATION_SPEEDUP_PERCENT else 40.0
	if mode_name == GameConfig.GAME_MODE_TIMED:
		var remain: float = maxf(0.0, GameConfig.get_time_limit_seconds() - _elapsed_time())
		if remain <= 60.0:
			return 20.0
		if remain <= 120.0:
			return 30.0
		return 45.0
	if mode_name == GameConfig.GAME_MODE_WILD:
		return random_source.randf_range(20.0, 30.0)
	return 45.0

func _faction_count() -> int:
	if main_ref != null and is_instance_valid(main_ref):
		var rt = main_ref.get("runtime")
		if rt != null:
			return clampi(int(rt.faction_count), 2, 8)
	return 4


func _choose_faction_for_effect(effect_name: String) -> int:
	var candidate_factions: Array = []
	for faction_id in range(_faction_count()):
		var chamber = chambers.get(faction_id, null)
		var turret = turrets.get(faction_id, null)
		if chamber == null or turret == null:
			continue
		if not is_instance_valid(chamber) or not is_instance_valid(turret):
			continue
		if chamber.is_damaged or turret.is_destroyed:
			continue
		candidate_factions.append(faction_id)

	if candidate_factions.is_empty():
		return -1

	var ranks: Dictionary = _rank_factions(candidate_factions)
	var total_weight: float = 0.0
	var weights: Array = []
	for faction_id in candidate_factions:
		var rank: int = int(ranks.get(faction_id, 2))
		var weight: float = _weight_for_effect_rank(effect_name, rank)
		weights.append(weight)
		total_weight += weight

	if total_weight <= 0.0:
		return int(candidate_factions[0])

	var roll: float = random_source.randf() * total_weight
	for i in range(candidate_factions.size()):
		roll -= float(weights[i])
		if roll <= 0.0:
			return int(candidate_factions[i])
	return int(candidate_factions[candidate_factions.size() - 1])

func _rank_factions(candidate_factions: Array) -> Dictionary:
	var scored: Array = []
	for faction_id in candidate_factions:
		scored.append({
			"faction_id": int(faction_id),
			"score": int(main_ref.current_score_counts.get(faction_id, 0)),
		})

	scored.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.get("score", 0)) == int(b.get("score", 0)):
			return int(a.get("faction_id", 0)) < int(b.get("faction_id", 0))
		return int(a.get("score", 0)) > int(b.get("score", 0))
	)

	var result: Dictionary = {}
	for i in range(scored.size()):
		result[int(scored[i].get("faction_id", 0))] = i + 1
	return result

func _weight_for_effect_rank(effect_name: String, rank: int) -> float:
	var positive_weights: Dictionary = {1: 0.8, 2: 1.0, 3: 1.15, 4: 1.3}
	var negative_weights: Dictionary = {1: 1.3, 2: 1.15, 3: 1.0, 4: 0.8}
	if effect_name == EFFECT_JAM:
		return float(negative_weights.get(rank, 1.0))
	if effect_name == EFFECT_REROLL:
		return 1.0
	return float(positive_weights.get(rank, 1.0))

func _effect_display_name(effect_name: String) -> String:
	match effect_name:
		EFFECT_REROLL:
			return "重转"
		EFFECT_BONUS_10:
			return "本次 +10"
		EFFECT_X2:
			return "本次 x2"
		EFFECT_X3:
			return "本次 x3"
		EFFECT_ADD_BALL:
			return "加 1 球"
		EFFECT_JAM:
			return "控制仓短路"
		_:
			return effect_name

func _effect_hud_short_text(effect_name: String) -> String:
	match effect_name:
		EFFECT_BONUS_10:
			return "+10"
		EFFECT_X2:
			return "x2"
		EFFECT_X3:
			return "x3"
		EFFECT_ADD_BALL:
			return "+1球"
		EFFECT_JAM:
			return "短路"
		EFFECT_REROLL:
			return "重转"
		_:
			return effect_name

func _result_display_text(faction_id: int, effect_name: String) -> String:
	var faction_name: String = _faction_display_name(faction_id)
	if effect_name == EFFECT_JAM:
		return "%s：控制仓短路 5 秒！" % faction_name
	return "%s：%s！" % [faction_name, _effect_display_name(effect_name)]

func _effect_item_index(effect_name: String) -> int:
	match effect_name:
		EFFECT_REROLL:
			return 0
		EFFECT_BONUS_10:
			return 1
		EFFECT_X2:
			return 2
		EFFECT_X3:
			return 3
		EFFECT_ADD_BALL:
			return 4
		EFFECT_JAM:
			return 5
		_:
			return 1

func _faction_display_name(faction_id: int) -> String:
	return GameConfig.faction_name(faction_id)

func _faction_item_names(target: int) -> Array:
	var names: Array = []
	for fid in range(_faction_count()):
		if fid == target or _eligible(fid):
			names.append(GameConfig.faction_name(fid))
	return names

func _random_effect() -> String:
	var effects: Array = [
		EFFECT_REROLL,
		EFFECT_BONUS_10,
		EFFECT_X2,
		EFFECT_X3,
		EFFECT_ADD_BALL,
		EFFECT_JAM,
	]
	return str(effects[random_source.randi() % effects.size()])

func _elapsed_time() -> float:
	if main_ref == null:
		return 0.0
	return maxf(0.0, float(main_ref.game_elapsed_time))

func _current_leader_percent() -> int:
	var total: int = 0
	var best_count: int = 0
	for faction_id in range(_faction_count()):
		var count: int = int(main_ref.current_score_counts.get(faction_id, 0))
		total += count
		best_count = maxi(best_count, count)
	if total <= 0:
		return 0
	return int(round(float(best_count) * 100.0 / float(total)))

func _update_event_label() -> void:
	if event_label == null or not is_instance_valid(event_label):
		return
	event_label_dirty = false
	# V07-1: formal command/spectate bottom line shows concise war events from
	# the read-only war review ledger instead of the roulette countdown.
	if main_ref != null and is_instance_valid(main_ref) and main_ref.has_method("_bottom_event_text_for_ui"):
		var war_text: String = str(main_ref._bottom_event_text_for_ui())
		if war_text != "":
			event_label.text = war_text
			return
	event_label.text = _build_event_status_text()


func _update_event_label_on_interval(delta: float) -> void:
	event_label_update_timer -= delta
	if event_label_update_timer > 0.0:
		return
	event_label_update_timer = EVENT_LABEL_UPDATE_INTERVAL
	_update_event_label()


func _update_event_label_if_dirty() -> void:
	if not event_label_dirty:
		return
	_force_event_label_refresh()


func _force_event_label_refresh() -> void:
	event_label_dirty = true
	event_label_update_timer = EVENT_LABEL_UPDATE_INTERVAL
	_update_event_label()


func _build_event_status_text() -> String:
	var next_text: String = "--:--" if is_presenting_event else RuntimeHudController.format_time_text(next_event_time_left)

	if is_presenting_event:
		return "事件：转盘中｜下次事件 %s" % next_text

	if last_event_faction != -1 and last_event_effect != "":
		return "事件：%s｜下次事件 %s" % [_build_last_event_status_text(), next_text]

	return "事件：待命｜下次事件 %s" % next_text


func _build_last_event_status_text() -> String:
	var faction_name: String = _faction_display_name(last_event_faction)
	var effect_text: String = _effect_hud_short_text(last_event_effect)
	match last_event_effect:
		EFFECT_JAM, EFFECT_REROLL:
			return "%s触发 %s" % [faction_name, effect_text]
		_:
			return "%s获得 %s" % [faction_name, effect_text]

func get_event_log_text(max_entries: int = 8) -> String:
	if not event_log_visible:
		return ""
	var lines: PackedStringArray = []
	var start_idx: int = maxi(0, event_history.size() - max_entries)
	for i in range(start_idx, event_history.size()):
		var entry: Dictionary = event_history[i]
		var line: String = str(entry.get("log_text", ""))
		if entry.get("is_mode_header", false):
			line = "[color=#cccccc][i]%s[/i][/color]" % line
		lines.append(line)
	return "\n".join(lines)
