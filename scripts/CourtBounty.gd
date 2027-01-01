extends "res://scripts/CourtTrial.gd"

# A trial with a private checkpoint. Only actual damage to a primary gun pays.
const PATH := "user://court_bounty_%d.json"
const DEADLINE := 60 * SECOND
const ESCAPE := 4 * SECOND
const QUOTA := 32
const ALARM := 15
const CAP := 20
const MARKS := [1, 0, 3]
const FIRST := 5 * SECOND
var haul := [0, 0, 0, 0, 0, 0, 0]
var damage := 0
var leaving := -1
var saved := true


func deploy(_rt) -> void:
	pass # No preclaimed gates.


func total() -> int:
	var sum := 0
	for value in haul:
		sum += value
	return sum


func hit(attacker: int, victim: int, loss: int) -> void:
	if not reason.is_empty() or loss <= 0:
		return
	if victim == ME:
		damage += loss
	elif attacker == ME and leaving < 0 and victim >= 0 and victim < 7:
		haul[victim] = mini(CAP, haul[victim] + loss * (2 if victim == 0 else 1))


func can_leave() -> bool:
	return leaving < 0 and total() >= QUOTA and damage < ALARM and elapsed + ESCAPE <= DEADLINE and reason.is_empty()


func withdraw() -> void:
	if can_leave():
		leaving = elapsed


func step(main, ended: bool) -> bool:
	var rt = main.runtime
	var tick: int = main.match_tick
	if tick <= elapsed:
		return not reason.is_empty()
	if advance(tick, 0, ended, not rt.turrets[ME].is_destroyed):
		return true
	if tick >= FIRST and (tick - FIRST) % Court.RESET == 0:
		for f in 7:
			if not rt.turrets[f].is_destroyed:
				rt.fire_system.add(f, 32)
	return false


func advance(tick: int, _controlled: int, ended: bool, alive: bool) -> bool:
	if not reason.is_empty() or tick <= elapsed:
		return not reason.is_empty()
	elapsed = tick
	if not alive or damage >= ALARM:
		reason = "主炮失守" if not alive else "主炮累计受伤达到 15，行动暴露"
	elif ended:
		reason = "王城战提前结束，未能撤离"
	elif leaving >= 0 and tick == leaving + ESCAPE:
		won = true
		reason = "满载而归" if total() >= 50 else ("高手脱身" if total() >= 40 else "安全脱身")
	elif tick >= DEADLINE:
		reason = "时间耗尽，未能撤离" if total() >= QUOTA else "赏金不足 32，行动超时"
	return not reason.is_empty()


func clock_text() -> String:
	return "%d秒  %d金" % [ceili(float(DEADLINE - elapsed) / SECOND), total()]


func advice() -> Array:
	if leaving >= 0:
		return ["撤离中 · 已封箱", "还需 %.1f 秒" % (float(leaving + ESCAPE - elapsed) / SECOND)]
	if elapsed > DEADLINE - ESCAPE:
		return ["撤离窗口已关闭", "下次预留 4 秒"]
	if can_leave():
		return ["点左下方撤离", "或再袭一方冲高分" if total() < 50 else "已达最高评价"]
	return ["换目标 · 每方上限20" if CAP in haul else "点敌炮集火", "王城赏金翻倍"]


func hint() -> String:
	if leaving >= 0:
		return "正在撤离  ·  受伤满 15 仍会失败"
	var next := FIRST if elapsed < FIRST else elapsed + Court.RESET - (elapsed - FIRST) % Court.RESET
	var supply := "%d秒后补给" % ceili(float(next - elapsed) / SECOND) if next < DEADLINE else "末轮"
	return "%s  ·  受伤 %d/15" % [supply, damage]


func details() -> String:
	return "用时 %.1f 秒     赏金 %d     主炮受伤 %d / 15     撤离评级 32 / 40 / 50 金" % [float(elapsed) / SECOND, total(), damage]


func snapshot() -> Dictionary:
	return {"version":1, "haul":haul.duplicate(), "damage":damage, "leaving":leaving, "elapsed":elapsed}


func restore(data: Dictionary) -> bool:
	var block = data.get("bounty")
	var formal = data.get("formal_state")
	if data.get("is_game_over", false) or not block is Dictionary or block.get("version") != 1 or not formal is Dictionary:
		return false
	var cfg = formal.get("initial_config")
	if not cfg is Dictionary or cfg.get("scenario") != Court.MODE or cfg.get("seed") != 731 \
			or cfg.get("map_id") != MapRules.ROYAL_COURT or cfg.get("play_mode") != "command" \
			or cfg.get("human_faction") != ME or cfg.get("training") != config(1).training:
		return false
	var values = block.get("haul")
	if not values is Array or values.size() != 7 or values[ME] != 0:
		return false
	for value in values + [block.get("damage"), block.get("leaving"), block.get("elapsed")]:
		if not (value is int or value is float) or value != int(value):
			return false
	for value in values:
		if value < 0 or value > CAP:
			return false
	if block.elapsed != data.get("match_tick") or block.elapsed < 0 or block.elapsed >= DEADLINE \
			or block.damage < 0 or block.damage >= ALARM or block.leaving < -1:
		return false
	elapsed = int(block.elapsed)
	damage = int(block.damage)
	haul = values.map(func(v): return int(v))
	leaving = int(block.leaving)
	return leaving == -1 or (leaving <= elapsed and elapsed < leaving + ESCAPE and leaving + ESCAPE <= DEADLINE and total() >= QUOTA)


static func checkpoint() -> Dictionary:
	var read := SaveFlowController.load_saved_data_result(1, 1, 1, PATH, "", false)
	if read.get("integrity_status") != SaveGameCodec.INTEGRITY_STATUS_VALID or not read.get("data", {}).has("bounty"):
		return {}
	return SaveFlowController.prepare_continue_payload(1, 1, 1, PATH, "", false)


static func retire() -> bool:
	if not FileAccess.file_exists(PATH % 1) and not FileAccess.file_exists(SaveFlowController.get_backup_path(PATH % 1)):
		return true
	return SaveFlowController._write_json_atomically(PATH % 1, {"closed":true}).ok
