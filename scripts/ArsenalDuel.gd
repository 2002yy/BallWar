extends Node2D

# A self-contained duel. The battlefield, inventory, impacts, projectile pool and
# turret cadence are the same ones used by the game. No career or save hooks.
const TICKS := 300
const ROUNDS := 4
const HP := 64
const SUPPLY := 16
const BOXES := [Rect2i(13,6,4,4), Rect2i(13,20,4,4)]
const TARGET := ["北门", "南门", "敌炮"]
const AMMO := ["直射", "集束", "越地"]
const ITEM := ["保留", "抢装", "空投", "护盾", "超载"]
const STEP := MatchClock.STEP_SECONDS

class DuelGun extends Turret:
	var protected_until := -1
	var block := 0
	var absorbed := 0
	var charge := false

	func receive_projectile_hit(attacker: int, damage: int, tick: int) -> bool:
		if block > 0 and tick >= 0:
			if protected_until < 0:
				protected_until = tick + 36
			if tick < protected_until:
				var cost := mini(block,damage)
				block -= cost
				absorbed += cost
				damage -= cost
		return damage == 0 or super.receive_projectile_hit(attacker,damage,tick)

var field := Battlefield.new()
var pool := BulletPool.new()
var stock := FireSystem.new()
var reserve := ReserveEconomy.new(731)
var guns := {}
var left := [[1,2,3,4],[1,2,3,4]]
var scores := [0,0]
var last := [0,0]
var control := [0,0]
var orders := []
var history := []
var armed := {}
var effects := [{"split":0,"pierce":0},{"split":0,"pierce":0}]
var running := false
var round_no := 1
var tick := 0
var pending := [0,0]
signal settled


func _ready() -> void:
	field.configure(30)
	add_child(field)
	var grid := []
	for x in 30:
		var column := []
		for y in 30:
			var p := Vector2i(x,y)
			var gate: bool = BOXES[0].has_point(p) or BOXES[1].has_point(p)
			column.append(field.neutral_owner_id() if gate else int(x >= 15))
		grid.append(column)
	field.set_owner_grid(grid,true)
	field.enable_field_terrain()
	stock.aggregation_weight = 4
	pool.fire_system = stock
	pool.match_random = MatchRandom.new(731)
	add_child(pool)
	pool.set_physics_process(false)
	for f in 2:
		var gun := DuelGun.new()
		guns[f] = gun
		gun.sweep_random.seed = 731 + f
		gun.aim_at_center = true
		gun.setup(f,Vector2(56 + 368*f,240),field,pool)
		gun.max_health = HP
		gun.health = HP
		gun.shot.connect(_fired)
		add_child(gun)
		gun.get_node("HealthOverlay").hide()
		gun.set_physics_process(false)
		reserve.set_initial_balance(f,10)
	for f in 2:
		guns[f].set_all_turrets(guns)


func finished() -> bool:
	return history.size() == ROUNDS


func valid(f: int, a: Array) -> bool:
	if running or finished() or a.size() != 3:
		return false
	for value in a:
		if not value is int:
			return false
	return a[0] in [0,1,2] and a[1] in [0,1,2] and (a[1] != 2 or a[0] == 2) \
		and (a[2] == 0 or a[2] in left[f]) and (a[2] != 2 or reserve.balance(f) >= 10)


func start(a: Array, b: Array) -> bool:
	if not valid(0,a) or not valid(1,b):
		return false
	orders = [a.duplicate(),b.duplicate()]
	tick = 0
	running = true
	for f in 2:
		var item: int = orders[f][2]
		var gun = guns[f]
		gun.block = 6 if item == 3 else 0
		gun.protected_until = -1
		gun.absorbed = 0
		pending[f] = SUPPLY
		left[f].erase(item)
		if item == 2 and reserve.spend(f,10):
			pending[f] += 2
	return true


func _physics_process(_delta: float) -> void:
	if not running:
		return
	tick += 1
	# Alternate initiative at equal timestamps so one seat does not always
	# overwrite the other when both hit the same cell.
	for i in 2:
		var f := (i+round_no)%2
		# Advance two pulses without flushing a partial shell.
		if tick == 10 and orders[f][2] == 1:
			pending[f] -= stock.add(f,2)
		if tick == 13:
			pending[f] -= stock.add(f,pending[f])
		var gun = guns[f]
		var order: Array = orders[f]
		var point: Vector2 = guns[1-f].global_position
		if order[0] < 2:
			var line: int = gun.logical_fire_fired_total / 4 % 4
			point = field.to_global(Vector2(240, (BOXES[order[0]].position.y + line + 0.5)*16))
		gun.rotation = gun.global_position.angle_to_point(point)
		var rate := 1.0
		if order[2] == 4:
			rate = 1.5 if tick <= 30 else (0.5 if tick <= 70 else 1.0)
		gun._tick_inventory_fire(STEP * rate)
	pool.step_controlled(STEP)
	_split()
	if tick == TICKS:
		_settle()


func _fired(gun, _at, _dir, weight, _wave) -> void:
	var f: int = gun.faction_id
	var b = pool.active_bullets.back()
	if orders[f][1] == 1 and weight >= 3:
		armed[b.spawn_serial] = b
	elif orders[f][1] == 2 and weight == 4:
		# Two actual inventory debits per penetrating projectile.
		gun.charge = not gun.charge
		if gun.charge:
			pool.recycle_bullet(b)
		else:
			b.duel_piercing = true
			effects[f].pierce += 1


func _split() -> void:
	for serial in armed.keys():
		var b = armed[serial]
		if not b.is_active or b.spawn_serial != serial:
			armed.erase(serial)
		elif b.remaining_fire < b.fire_weight:
			armed.erase(serial)
			var count: int = b.remaining_fire
			if count < 2 or pool.active_headroom() < count - 1:
				continue
			var f: int = b.faction_id
			var origin: Vector2 = b.global_position
			var heading: Vector2 = b.direction
			var cell: Vector2i = b.last_cell
			var age: float = b.age
			pool.recycle_bullet(b)
			for i in count:
				var angle := lerpf(-15,15,float(i)/(count-1))
				var child = pool.spawn_bullet(f,origin,heading.rotated(deg_to_rad(angle)),field,guns,1)
				child.last_cell = cell
				child.age = age
				effects[f].split += 1


func cells(gate: int) -> Array:
	var result := [0,0]
	for x in 4:
		for y in 4:
			var f := field.owner_at(BOXES[gate].position + Vector2i(x,y))
			if f in [0,1]:
				result[f] += 1
	return result


func _settle() -> void:
	running = false
	for b in pool.active_bullets.duplicate():
		pool.recycle_bullet(b)
	armed.clear()
	for gate in 2:
		var c := cells(gate)
		for f in 2:
			if c[f] > c[1-f]:
				control[f] += 8
	for f in 2:
		var total: int = control[f] + HP - guns[1-f].health
		last[f] = total - scores[f]
		scores[f] = total
	history.append({"orders":orders,"score":scores.duplicate(),"north":cells(0),"south":cells(1),
		"hp":[guns[0].health,guns[1].health],"blocked":[guns[0].absorbed,guns[1].absorbed]})
	if not finished():
		round_no += 1
	settled.emit()


func rival() -> Array:
	# Offline opponent can see settled rounds only.
	var f := 1
	var gate := (round_no + f) % 2
	for g in 2:
		var c := cells(g)
		if c[f] <= c[1-f]:
			gate = g
			break
	if round_no == 2 or (round_no == 4 and scores[f] >= scores[1-f]):
		return [2,2 if round_no == 2 else 0,3 if 3 in left[f] else 2]
	return [gate,1 if round_no == 1 else 0,[0,4,3,1,2][round_no]]
