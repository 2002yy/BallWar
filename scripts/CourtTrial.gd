extends RefCounted

const SECOND := MatchClock.TICKS_PER_SECOND
const LIMIT := 90 * SECOND
const GOAL := 20 * SECOND
const ME := 2
const Court = preload("res://scripts/RoyalCourt.gd")
const Series = preload("res://scripts/CourtExpedition.gd")
var series
var held := 0
var best := 0
var lost := -1
var elapsed := 0
var won := false
var reason := ""
var gates := 0


func _init(expedition = null) -> void:
	series = expedition


func config(slot: int) -> Dictionary:
	var players := []
	for side in 7:
		players.append(FactionAIState.Controller.HUMAN if side == ME else FactionAIState.Controller.AI)
	var map := MapRules.ROYAL_COURT
	var seed_id: int = 731 if series == null else Series.SEEDS[series.record.length()]
	var cfg := FormalMatchConfig.make("command",ME,players,Court.personalities(seed_id,7),seed_id,
		MapRules.default_grid_size(map),"elimination",15,ME,FactionAIState.PROFILE_VERSION,slot,false,map)
	cfg.scenario = Court.MODE
	cfg.opening_volley = true
	cfg.training = {"points":[0,0,1,1,0],"style":1}
	return cfg


func deploy(rt) -> void:
	# A contested opening. One gate secured, one a single square away.
	var garrison := 6
	if series != null:
		if series.supply == Series.Supply.FORTIFY:
			garrison = 9
		elif series.supply == Series.Supply.STORES:
			rt.development.reserve.set_initial_balance(ME,rt.development.reserve_balance(ME)+12)
	for i in 2:
		var box: Rect2i = MapRules.COURT_GATES[i]
		for k in (garrison if i==0 else 4):
			rt.battlefield.claim_cell(box.position+Vector2i(k%3,k/3),ME)
	rt.contest.measure(rt.battlefield,rt.turret_roster.live_factions())
	gates = rt.contest.owners.count(ME)


func step(main, ended: bool) -> bool:
	var rt = main.runtime
	return advance(main.match_tick, rt.contest.owners.count(ME), ended, main._diplomacy_faction_alive(ME))


func advance(tick: int, controlled: int, ended: bool, alive: bool) -> bool:
	if not reason.is_empty() or tick <= elapsed:
		return not reason.is_empty()
	gates = controlled
	if controlled < 2 or tick != elapsed+1:
		if held > 0:
			lost = tick
		held = 0
	if controlled >= 2:
		held += 1
		best = maxi(best,held)
	elapsed = tick
	if held >= GOAL:
		won = true
		reason = "连续控制两座门楼 20 秒"
	elif not alive:
		reason = "我方出局，未完成坚守"
	elif ended:
		reason = "王城战提前结束，未完成坚守"
	elif elapsed >= LIMIT:
		reason = "时间耗尽，未完成坚守"
	return not reason.is_empty()


func clock_text() -> String:
	return "%d秒  %d/20" % [ceili(float(LIMIT-elapsed)/SECOND),held/SECOND]


func details() -> String:
	var last := ("尚未同时控两门" if best == 0 else "未失守") if lost < 0 else "最近失守  %.2f 秒" % (float(lost)/SECOND)
	return "用时  %.2f 秒     最长连续  %.2f 秒     %s" % [float(elapsed)/SECOND,float(best)/SECOND,last]
