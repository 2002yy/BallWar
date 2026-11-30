extends SceneTree

const Stream = MatchRandom.Stream

class FixtureTurret extends Node:
	var faction_id: int
	var is_destroyed: bool = false
	func _init(faction: int) -> void:
		faction_id = faction

var _checks: int = 0
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _check(value: bool, label: String) -> void:
	_checks += 1
	if not value:
		_failures += 1
		printerr("[TurretIdentityTest] FAIL: " + label)


func _run() -> void:
	_test_random()
	_test_roster()
	_test_real_combat_entities()
	print("[TurretIdentityTest] %s (%d checks, %d failures)" % ["PASS" if _failures == 0 else "FAIL", _checks, _failures])
	quit(0 if _failures == 0 else 1)


func _test_random() -> void:
	_check([Stream.CHAMBER, Stream.TURRET, Stream.PROJECTILE, Stream.EVENT, Stream.PALETTE, Stream.EXTRA_TURRET] == [0, 1, 2, 3, 4, 5], "old stream identifiers unchanged")
	var a := MatchRandom.new(12345, [1, 2, 3, 0])
	var b := MatchRandom.new(12345, [1, 2, 3, 0])
	var extra := a.get_extra_turret_stream(1)
	var other := a.get_extra_turret_stream(2)
	var mapped := MatchRandom.new(12345, [3, 2, 1, 0])
	var same := mapped.get_extra_turret_stream(1)
	_check(extra != other and extra != a.get_stream(Stream.TURRET, 1), "extra entity streams distinct from each other and old turret streams")
	_check(extra.state == same.state and a.get_stream(Stream.EXTRA_TURRET, 1) == extra, "entity identity bypasses faction mapping")
	_check(a.get_extra_turret_stream(0) == null and a.get_extra_turret_stream(-1) == null and a.get_extra_turret_stream(MatchRandom.MAX_ENTITY_ID + 1) == null, "reject invalid entity ids")
	_check(a.get_stream_raw(Stream.EXTRA_TURRET, 4294967297) == null, "raw lookup cannot alias id one")
	for i in range(19):
		extra.randi()
		other.randi()
		a.get_stream(Stream.PALETTE).randi()
	for channel in [Stream.CHAMBER, Stream.TURRET, Stream.PROJECTILE, Stream.EVENT]:
		var rng := a.get_stream(channel, 0)
		var legacy := RandomNumberGenerator.new()
		var stream_id: int = 0 if channel == Stream.EVENT else 1
		legacy.seed = ("%d:%d:%d" % [12345, channel, stream_id]).sha256_buffer().decode_s64(0)
		var value: int = rng.randi()
		_check(value == legacy.randi() and value == b.get_stream(channel, 0).randi(), "legacy derivation unchanged and isolated")
	var saved: Array = a.serialize_states()
	var restored := MatchRandom.new(12345, [1, 2, 3, 0])
	var held := restored.get_extra_turret_stream(1)
	var palette := restored.get_stream(Stream.PALETTE)
	palette.randi()
	var palette_state: int = palette.state
	_check(restored.restore_states(saved), "extra streams restore")
	_check(restored.serialize_states() == saved, "state round trip includes extra streams")
	_check(restored.get_extra_turret_stream(1) == held, "restore preserves RNG reference")
	_check(palette.state == palette_state, "palette untouched")
	_check(held.randi() == extra.randi(), "restored extra continues exact sequence")
	_check(restored.get_extra_turret_stream(2).randi() == other.randi(), "second restored extra continues exact sequence")
	var before: Array = restored.serialize_states()
	for bad in [
		[[Stream.EXTRA_TURRET, 0, "1"]],
		[[Stream.EXTRA_TURRET, 1.5, "1"]],
		[[Stream.EXTRA_TURRET, 4294967297, "1"]],
		[[Stream.EXTRA_TURRET, {}, "1"]],
		[[Stream.EXTRA_TURRET, 1, "9223372036854775808"]],
		[[Stream.EXTRA_TURRET, 1, "bad"]],
		[[Stream.EXTRA_TURRET, 1, "1"], [Stream.EXTRA_TURRET, 1, "2"]],
		[[Stream.PALETTE, 0, "1"]],
		[[99, 0, "1"]]
	]:
		_check(not restored.restore_states(bad), "malformed or forbidden stream rejected")
		_check(restored.serialize_states() == before and palette.state == palette_state, "failed restore leaves all streams untouched")
	# Raw legacy JSON stores channel and entity id as numeric values, state as text.
	var json_roundtrip = JSON.parse_string(JSON.stringify(saved))
	_check(restored.restore_states(json_roundtrip), "JSON numeric identifiers restore")
	_check(restored.serialize_states() == saved, "JSON state round trip preserves signed 64-bit RNG state")
	var old := MatchRandom.new(12345)
	old.get_stream(Stream.TURRET, 0).randi()
	var old_saved: Array = old.serialize_states()
	_check(restored.restore_states(old_saved), "old save without extra channel accepted")
	_check(restored.get_extra_turret_stream(1) == held, "pre-existing extra reference survives old save restore")


func _test_roster() -> void:
	var roster := TurretRoster.new()
	var first := FixtureTurret.new(0)
	var second := FixtureTurret.new(0)
	var neutral := FixtureTurret.new(-1)
	var enemy := FixtureTurret.new(1)
	var future := FixtureTurret.new(2)
	_check(roster.register(first) == 1 and roster.register(second) == 2 and roster.register(neutral) == 3 and roster.register(enemy) == 4, "stable monotonically allocated identities")
	_check(roster.register(first) == 1 and roster.next_id() == 5, "duplicate node registration idempotent")
	_check(roster.live_ids(0) == [1, 2], "two living turrets in one faction")
	_check(roster.live_factions() == [0, 1], "two living same-faction entities count as one faction; neutral excluded")
	_check(not WinConditionEvaluator.evaluate(GameConfig.GAME_MODE_BASIC, {0: first, 1: enemy}, {}, 100, false, roster).ended, "two living factions continue the match")
	_check(roster.next_live_turret(0, 1) == second and roster.next_live_turret(0, 2) == first, "stable round robin")
	first.is_destroyed = true
	_check(roster.next_live_turret(0, 1) == second and roster.entity(1) == first, "destroyed entity skipped without reassigning identity")
	_check(roster.can_claim_neutral(3, 0), "surviving faction may claim neutral")
	_check(not roster.can_claim_neutral(3, 3) and not roster.can_claim_neutral(3, -1), "eliminated or neutral faction cannot claim")
	# Ownership remains on the entity; a future capture transaction changes it.
	neutral.faction_id = 0
	_check(roster.id_of(neutral) == 3 and roster.live_ids(-1).is_empty() and roster.live_ids(0) == [2, 3], "capture identity survives and membership follows authoritative owner")
	_check(not roster.can_claim_neutral(3, 1), "already owned turret not neutral")
	_check(roster.next_live_turret(0, 3) == second, "round robin wraps after capture")
	second.is_destroyed = true
	_check(roster.live_ids(0) == [3], "one survivor prevents elimination")
	_check(not WinConditionEvaluator.evaluate(GameConfig.GAME_MODE_BASIC, {0: first, 1: enemy}, {}, 100, false, roster).ended, "destroyed primary with surviving auxiliary does not end the match")
	neutral.is_destroyed = true
	_check(roster.live_ids(0).is_empty() and roster.next_live_turret(0) == null, "last survivor destroyed")
	var result: Dictionary = WinConditionEvaluator.evaluate(GameConfig.GAME_MODE_WILD, {0: first, 1: enemy}, {}, 100, false, roster)
	_check(result.ended and result.winner == 1 and not result.draw, "last living faction wins")
	enemy.is_destroyed = true
	_check(WinConditionEvaluator.evaluate(GameConfig.GAME_MODE_BASIC, {}, {}, 100, false, roster).draw, "zero living factions draw")
	enemy.is_destroyed = false
	_check(not roster.restore_bindings([{"id": 1, "turret": first}, {"id": 1, "turret": enemy}], 5), "duplicate restore id rejected")
	_check(not roster.restore_bindings([{"id": 1, "turret": first}, {"id": 2, "turret": first}], 5), "duplicate restore node rejected")
	_check(not roster.restore_bindings([{"id": 5, "turret": enemy}], 5), "next id must exceed all saved identities")
	_check(roster.entity(4) == enemy and roster.next_id() == 5, "bad restore is atomic")
	_check(roster.restore_bindings([{"id": 4, "turret": enemy}, {"id": 1, "turret": first}], 10), "valid unordered restore binding")
	_check(roster.id_of(enemy) == 4 and roster.next_id() == 10, "restored identities and next id preserved")
	_check(roster.register(future) == 10, "new turret does not reuse missing IDs")
	future.free()
	_check(roster.entity(10) == null and roster.live_ids(2).is_empty(), "freed node is not live")
	var edge := TurretRoster.new()
	_check(edge.restore_bindings([], TurretRoster.MAX_ENTITY_ID), "restore last allowable ID")
	_check(edge.register(enemy) == TurretRoster.MAX_ENTITY_ID and edge.register(first) == 0, "exhausted id space refuses aliasing")
	first.free()
	second.free()
	neutral.free()
	enemy.free()


func _test_real_combat_entities() -> void:
	# Real turret/bullet/pool nodes, manually stepped at a fixed simulation
	# boundary. No production mode, save file, or random experiment launcher.
	var world := Node2D.new()
	world.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(world)
	var field := Battlefield.new()
	field.configure(20)
	world.add_child(field)
	var pool := BulletPool.new()
	pool.match_random = MatchRandom.new(20001)
	world.add_child(pool)

	var primary := Turret.new()
	primary.setup(0, Vector2(60, 60), field, pool)
	world.add_child(primary)
	var auxiliary := Turret.new()
	auxiliary.setup(0, Vector2(100, 100), field, pool)
	world.add_child(auxiliary)
	var enemy := Turret.new()
	enemy.setup(1, Vector2(300, 100), field, pool)
	world.add_child(enemy)
	# Stable entity keys deliberately differ from factions: key 1 is blue,
	# key 2 is red, key 5 is another blue. Classic order stays 1,2,5.
	var targets: Dictionary = {1: primary, 2: enemy}
	for turret in [primary, auxiliary, enemy]:
		turret.set_all_turrets(targets)
	pool.set_tracked_turrets(targets)
	primary.fire_burst(10)
	enemy.fire_burst(7)
	_check(pool.get_tracked_queue_total() == 17, "real initial firing queues tracked")
	# Existing progress cache can legitimately lag actual burst_remaining.
	primary.burst_remaining = 8
	targets[5] = auxiliary
	_check(pool.track_turret(5, auxiliary), "new entity joins real pool")
	_check(pool.get_tracked_queue_total() == 17, "adding entity does not reset throttled caches")
	_check(not pool.track_turret(6, auxiliary) and not pool.track_turret(5, enemy), "duplicate ID or node cannot register")
	auxiliary.fire_burst(4)
	_check(pool.get_tracked_queue_total() == 21, "same-faction queues add rather than overwrite")
	_check(primary.cancel_burst() == 8 and pool.get_tracked_queue_total() == 11, "cancel only clears primary queue")
	auxiliary._physics_process(MatchClock.STEP_SECONDS)
	_check(pool.get_active_count() == 1 and auxiliary.burst_remaining == 3, "auxiliary creates real ordinary projectile")
	var bullet: Bullet = pool.step_order[0] if not pool.step_order.is_empty() else null
	if bullet != null:
		_check(bullet.faction_id == 0 and bullet.spawn_serial == 1, "auxiliary uses faction allegiance and normal spawn order")
		bullet.global_position = primary.global_position
		var friendly_health: int = primary.health
		_check(not bullet._try_hit_enemy_turret() and primary.health == friendly_health, "entity ID one is not enemy faction one")
		bullet.global_position = auxiliary.global_position
		var auxiliary_health: int = auxiliary.health
		_check(not bullet._try_hit_enemy_turret() and auxiliary.health == auxiliary_health, "another same-faction entity is not hit")
		bullet.global_position = enemy.global_position
		var enemy_health: int = enemy.health
		_check(bullet._try_hit_enemy_turret() and enemy.health == enemy_health - GameConfig.BULLET_DAMAGE, "real enemy entity takes ordinary damage")
	# Red projectile existed before auxiliary joined; the live target map
	# reference exposes later registrations without copying every bullet.
	targets.erase(5)
	var incoming: Bullet = pool.spawn_bullet(1, auxiliary.global_position, Vector2.RIGHT, field, targets)
	targets[5] = auxiliary
	var hp: int = auxiliary.health
	_check(incoming._try_hit_enemy_turret() and auxiliary.health == hp - GameConfig.BULLET_DAMAGE, "in-flight target map sees new entity")
	auxiliary.take_damage(auxiliary.health)
	_check(auxiliary.is_destroyed and pool.get_tracked_queue_total() == 7, "destroyed auxiliary clears only its own cached queue")
	_check(not incoming._try_hit_enemy_turret(), "destroyed entity no longer a target")

	# Rebinding is the restore boundary, not the auxiliary-creation path.
	pool.set_tracked_turrets({2: enemy})
	primary.burst_progress.emit(0, 99)
	auxiliary.burst_progress.emit(0, 99)
	_check(pool.get_tracked_queue_total() == 7, "old progress connections disconnected on rebind")
	enemy.cancel_burst()
	_check(pool.get_tracked_queue_total() == 0, "new binding still receives progress exactly once")
	world.free()
