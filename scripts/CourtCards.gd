extends RefCounted

# Stable save IDs. Adjacent pairs share a school and its two atlas tiles.
const LAST_CELL := 0
const BATTERY := 1
const STONE := 2
const AMBUSH := 3
const TOLL := 4
const CARAVAN := 5
const CROSSING := 6
const COMEBACK := 7
const RELAY := 8
const CONVOY := 9
const COUNTER := 10
const BOND := 11
const LURE := 12
const TRIAL: Array[int] = [COUNTER, BOND, LURE]
const HOLD := 3 * MatchClock.TICKS_PER_SECOND
const RETAKE := 20 * MatchClock.TICKS_PER_SECOND
const LOYALTY := 45 * MatchClock.TICKS_PER_SECOND
const CARDS := [
	["破门楔", "你在同一门楼占到 4 格", "再夺 1 格", "优先补中立格，避开盟友"],
	["破阵炮", "向敌方炮塔发出集火令", "火力 +3", "集火首炮打响后补弹"],
	["城下急修", "主炮耐久降至 70% 或以下", "修复 15% 耐久", "按最大耐久计算，战毁无效"],
	["伏兵", "敌方集火你的主炮", "火力 +4", "趁对手暴露意图时还击"],
	["关税", "你控制任一门楼", "储备 +10", "抢下五格，尽早积累军资"],
	["运粮队", "开战满 24 秒", "储备 +6", "无需争门，安稳发育"],
	["暗渡", "集火你还没占到格的门楼", "抢下第 1 格", "首炮打响后生效，避开盟友"],
	["逆风征召", "敌方控门且你未控门", "火力 +4", "抢回门楼或转攻对方主炮"],
	["接力旗", "与另一方结盟", "双方火力各 +2", "双方都有空位时同时补弹"],
	["互保粮道", "你成功驰援盟友", "火力 +5", "盟友收到补给，你获得援军"],
	["回马枪", "守门 3 秒后失守", "反攻最多夺 2 格", "20 秒内向原门打出集火首炮"],
	["同舟", "结盟满 45 秒且有合作", "双方火力各 +3", "你驰援过，或双方都打伤合围目标"],
	["借刀", "点敌炮，公开讨伐", "更易引来一方助攻", "32 秒内集火打中别家会失信"],
]
const HINTS := ["同一门占四格", "集火敌炮", "耐久降至七成", "主炮被集火", "控制一座门楼",
	"开战满 24 秒", "集火零占格门楼", "无门且敌控门", "与他方结盟", "驰援盟友",
	"守门满 3 秒", "先与他方结盟", "点敌炮讨伐"]


static func cooperating(d, me: int, ally: int) -> bool:
	return d.supplied[me] or (d.goal(me) >= 0 and d.goal(me) == d.goal(ally) \
		and d.joint[me].damage > 0 and d.joint[ally].damage > 0)


# Positive entries mark uninterrupted control, negative entries a retake
# window. Offset by one so tick zero is distinct from an idle gate.
static func _retake(c, rt, me: int, tick: int) -> bool:
	for gate in 3:
		var mark: int = c.windows[gate]
		if c.owners[gate] == me:
			if mark <= 0:
				c.windows[gate] = tick + 1
			continue
		if mark > 0:
			c.windows[gate] = -tick - 1 if tick + 1 - mark >= HOLD else 0
			continue
		if mark == 0:
			continue
		var loss := -mark - 1
		var shot: int = c.times[me]
		if c.targets[me] == c.FIRST_GATE + gate and shot > loss and shot <= loss + RETAKE and tick - shot in [0, 1]:
			for i in 2:
				c.gained += int(_claim(rt, gate, me))
			if c.gained > 0:
				c.windows.fill(0)
				c.measure(rt.battlefield, rt.turret_roster.live_factions())
				return true
		if tick > loss + RETAKE:
			c.windows[gate] = 0
	return false


static func deal(match_seed: int) -> Array[int]:
	var rng := RandomNumberGenerator.new()
	rng.seed = match_seed ^ 0x43415244
	var schools := [0, 1, 2, 3, 4]
	var hand: Array[int] = []
	for i in 3:
		var school: int = schools.pop_at(rng.randi_range(0, schools.size() - 1))
		hand.append(school * 2 + rng.randi_range(0, 1))
	return hand


static func _claim(rt, gate: int, me: int) -> bool:
	var rect: Rect2i = MapRules.COURT_GATES[gate]
	var field = rt.battlefield
	var enemy := Vector2i(-1, -1)
	for x in range(rect.position.x, rect.end.x):
		for y in range(rect.position.y, rect.end.y):
			var cell := Vector2i(x, y)
			if field.is_neutral_cell(cell):
				return field.claim_cell(cell, me) == 1
			var owner: int = field.owner_at(cell)
			if owner != me and owner >= 0 and not rt.diplomacy.are_allies(me, owner):
				enemy = cell
	return enemy.x >= 0 and field.claim_cell(enemy, me) == 1


static func _fire(rt, me: int, amount: int, ally := -1) -> bool:
	var fs = rt.fire_system
	for f in [me, ally]:
		if f >= 0 and fs.inventory[f] + amount > fs.inventory_cap():
			return false
	fs.add(me, amount)
	if ally >= 0:
		fs.add(ally, amount)
	return true


# Only public board state and committed orders can activate a card. A full
# inventory or a gate covered by allies leaves the card available.
static func activate(card: int, c, rt, tick: int) -> bool:
	var me: int = rt.human_faction
	var gun = rt.turrets[me]
	if gun.is_destroyed:
		return false
	var d = rt.diplomacy
	var target: int = c.targets[me]
	match card:
		LAST_CELL, CROSSING:
			for gate in 3:
				if card == CROSSING and (target != c.FIRST_GATE + gate or tick - c.times[me] >= c.gate_duration()):
					continue
				if c.progress[gate][me] == (4 if card == LAST_CELL else 0) and _claim(rt, gate, me):
					c.measure(rt.battlefield, rt.turret_roster.live_factions())
					return true
		BATTERY:
			if target >= 0 and target < c.FIRST_GATE and tick - c.times[me] < c.DURATION and not d.are_allies(me, target):
				return _fire(rt, me, 3)
		STONE:
			if gun.health * 10 <= gun.max_health * 7:
				gun.health += ceili(gun.max_health * 0.15)
				gun.queue_redraw()
				return true
		AMBUSH:
			for f in 7:
				if c.targets[f] == me and tick - c.times[f] < c.DURATION and not rt.turrets[f].is_destroyed and not d.are_allies(me, f):
					return _fire(rt, me, 4)
		TOLL:
			return me in c.owners and rt.development.reserve.commit_divert(me, 10)
		CARAVAN:
			return tick >= 24 * MatchClock.TICKS_PER_SECOND and rt.development.reserve.commit_divert(me, 6)
		COMEBACK:
			if me not in c.owners:
				for owner in c.owners:
					if owner >= 0 and not d.are_allies(me, owner):
						return _fire(rt, me, 4)
		RELAY:
			var ally: int = d.ally_of(me)
			return ally >= 0 and not rt.turrets[ally].is_destroyed and _fire(rt, me, 2, ally)
		CONVOY:
			return d.supplied[me] and _fire(rt, me, 5)
		COUNTER:
			return _retake(c, rt, me, tick)
		BOND:
			var partner: int = d.ally_of(me)
			return partner >= 0 and not rt.turrets[partner].is_destroyed \
				and tick - d.alliance_started_tick[me] >= LOYALTY and cooperating(d, me, partner) \
				and _fire(rt, me, 3, partner)
	return false
