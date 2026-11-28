extends RefCounted
class_name BulletCollisionResolver

# Adapted from the C1 prototype on #34. Resolve all contacts in the snapshot
# before recycling anything, so each projectile uses the same tick's state.
const INTERCEPTOR_SEEK_RADIUS: float = 40.0
var removed_projectiles: int = 0
var intercepted_projectiles: int = 0
var _interceptor_touching: Dictionary = {}

var _bucket_size: float
var _buckets: Dictionary = {}
var _largest_radius: float

func _init(bucket_size: float) -> void:
	_bucket_size = bucket_size

func guide_interceptors(bullets: Array) -> void:
	var seekers: Array[Bullet] = []
	for candidate in bullets:
		if is_instance_valid(candidate) and candidate.is_active and candidate.type_id == WeaponRuleset.BulletType.INTERCEPTOR:
			seekers.append(candidate)
	if seekers.is_empty():
		return

	_buckets.clear()
	for index in range(bullets.size()):
		var candidate = bullets[index]
		if is_instance_valid(candidate) and candidate.is_active:
			_index_bullet(index, candidate.global_position)

	for seeker in seekers:
		var target := _nearest_opponent(seeker, bullets)
		if target != null and not target.global_position.is_equal_approx(seeker.global_position):
			seeker.direction = seeker.global_position.direction_to(target.global_position)

func _nearest_opponent(seeker: Bullet, bullets: Array) -> Bullet:
	var center := seeker.global_position
	var radius := Vector2.ONE * INTERCEPTOR_SEEK_RADIUS
	var first := _bucket_of(center - radius)
	var last := _bucket_of(center + radius)
	var best_sq := INTERCEPTOR_SEEK_RADIUS * INTERCEPTOR_SEEK_RADIUS
	var best: Bullet
	var field := seeker.battlefield as Battlefield
	for x in range(first.x, last.x + 1):
		for y in range(first.y, last.y + 1):
			var bucket = _buckets.get(Vector2i(x, y))
			if bucket == null:
				continue
			for index in bucket:
				var other: Bullet = bullets[index]
				if other.faction_id == seeker.faction_id:
					continue
				if not _interceptor_touching.is_empty() and _uses_contact_energy(other) and _interceptor_touching.has(_contact_key(seeker, other)):
					continue
				var distance := center.distance_squared_to(other.global_position)
				if distance < best_sq or (distance == best_sq and (best == null or other.spawn_sequence < best.spawn_sequence)):
					if field != null and field.wall_between(center, other.global_position):
						continue
					best_sq = distance
					best = other
	return best

func resolve(bullets: Array, pool: BulletPool) -> void:
	var max_travel := 0.0
	_largest_radius = 0.0
	_buckets.clear()
	for i in range(bullets.size()):
		var bullet: Bullet = bullets[i]
		_index_bullet(i, bullet.global_position)
		max_travel = maxf(max_travel, bullet.prev_position.distance_to(bullet.global_position))
		_largest_radius = maxf(_largest_radius, bullet.physical_radius)

	var hits := {}
	var priority_contacts: Array[Vector3] = []
	for i in range(bullets.size()):
		var a: Bullet = bullets[i]
		var uses_energy := _uses_contact_energy(a)
		var finish := a.global_position
		var reach := Vector2.ONE * (a.physical_radius + _largest_radius + max_travel)
		var first := _bucket_of(a.prev_position.min(finish) - reach)
		var last := _bucket_of(a.prev_position.max(finish) + reach)
		for x in range(first.x, last.x + 1):
			for y in range(first.y, last.y + 1):
				var bucket = _buckets.get(Vector2i(x, y))
				if bucket == null:
					continue
				for j in bucket:
					if j <= i:
						continue
					var b: Bullet = bullets[j]
					if a.faction_id == b.faction_id:
						continue
					if uses_energy or _uses_contact_energy(b):
						var entry := _contact_fraction(a, b)
						if is_finite(entry) and not _wall_blocks_contact(a, b, entry):
							priority_contacts.append(Vector3(entry, i, j))
						continue
					if _collides(a, b) and not _wall_blocks_contact(a, b):
						if a.collision_mass <= b.collision_mass:
							hits[i] = a
						if b.collision_mass <= a.collision_mass:
							hits[j] = b

	if priority_contacts.is_empty():
		_interceptor_touching.clear()
	else:
		_settle_priority_contacts(priority_contacts, bullets, hits)
	for bullet in hits.values():
		pool.recycle_bullet(bullet)
	removed_projectiles += hits.size()

# Keep the simultaneous ordinary rules. Contacts involving energy resolve by time
# of impact, then by the two indices in the fixed-step snapshot.
func _settle_priority_contacts(contacts: Array[Vector3], bullets: Array, hits: Dictionary) -> void:
	contacts.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		if a.x != b.x:
			return a.x < b.x
		if a.y != b.y:
			return a.y < b.y
		return a.z < b.z
	)
	var still_touching := {}
	for contact in contacts:
		var i := int(contact.y)
		var j := int(contact.z)
		if hits.has(i) or hits.has(j):
			continue
		var a: Bullet = bullets[i]
		var b: Bullet = bullets[j]
		if a.type_id == WeaponRuleset.BulletType.INTERCEPTOR:
			_settle_interception(a, b, i, j, hits, still_touching)
		elif b.type_id == WeaponRuleset.BulletType.INTERCEPTOR:
			_settle_interception(b, a, j, i, hits, still_touching)
		elif a.collision_mass == b.collision_mass:
			hits[i] = a
			hits[j] = b
		elif a.collision_mass > b.collision_mass:
			hits[j] = b
			if a.spend_capture_budget():
				hits[i] = a
		else:
			hits[i] = a
			if b.spend_capture_budget():
				hits[j] = b

	_interceptor_touching = still_touching

func _settle_interception(seeker: Bullet, other: Bullet, seeker_index: int, other_index: int, hits: Dictionary, still_touching: Dictionary) -> void:
	var pair := _contact_key(seeker, other)
	var radius_sum := seeker.physical_radius + other.physical_radius
	# Only a fresh contact spends energy. Persistent overlap lasts across ticks.
	if seeker.global_position.distance_squared_to(other.global_position) <= radius_sum * radius_sum:
		still_touching[pair] = true
	if _interceptor_touching.has(pair):
		return

	var seeker_exhausted := seeker.spend_interception_energy()
	if seeker_exhausted:
		hits[seeker_index] = seeker
	match other.type_id:
		WeaponRuleset.BulletType.HEAVY:
			if other.spend_capture_budget():
				hits[other_index] = other
				intercepted_projectiles += 1
		WeaponRuleset.BulletType.INTERCEPTOR:
			if seeker_exhausted:
				intercepted_projectiles += 1
			if other.spend_interception_energy():
				hits[other_index] = other
				intercepted_projectiles += 1
		_:
			hits[other_index] = other
			intercepted_projectiles += 1

func _contact_key(a: Bullet, b: Bullet) -> Vector2i:
	return Vector2i(mini(a.spawn_sequence, b.spawn_sequence), maxi(a.spawn_sequence, b.spawn_sequence))

func _uses_contact_energy(bullet: Bullet) -> bool:
	return bullet.type_id == WeaponRuleset.BulletType.HEAVY or bullet.type_id == WeaponRuleset.BulletType.INTERCEPTOR

func _index_bullet(index: int, position: Vector2) -> void:
	var key := _bucket_of(position)
	if not _buckets.has(key):
		_buckets[key] = []
	_buckets[key].append(index)

func _wall_blocks_contact(a: Bullet, b: Bullet, entry: float = INF) -> bool:
	var field := a.battlefield as Battlefield
	if field == null or field.fortress == null:
		return false
	if not is_finite(entry):
		entry = _contact_fraction(a, b)
	var fraction := entry if is_finite(entry) else 1.0
	return field.wall_between(a.prev_position.lerp(a.global_position, fraction), b.prev_position.lerp(b.global_position, fraction))

func _contact_fraction(a: Bullet, b: Bullet) -> float:
	var start := a.prev_position - b.prev_position
	var finish := a.global_position - b.global_position
	var movement := finish - start
	var radius := a.physical_radius + b.physical_radius
	var gap := start.length_squared() - radius * radius
	if gap <= 0.0:
		return 0.0
	var length_sq := movement.length_squared()
	var dot := start.dot(movement)
	var discriminant := dot * dot - length_sq * gap
	if length_sq <= 0.0 or dot >= 0.0 or discriminant < 0.0:
		return INF
	var entry := (-dot - sqrt(discriminant)) / length_sq
	return entry if entry <= 1.0 else INF

func _collides(a: Bullet, b: Bullet) -> bool:
	var start := a.prev_position - b.prev_position
	var finish := a.global_position - b.global_position
	var movement := finish - start
	var length_sq := movement.length_squared()
	var closest := start
	if length_sq > 0.0:
		closest += movement * clampf(-start.dot(movement) / length_sq, 0.0, 1.0)
	var radius_sum := a.physical_radius + b.physical_radius
	return closest.length_squared() <= radius_sum * radius_sum

func _bucket_of(position: Vector2) -> Vector2i:
	return Vector2i(floori(position.x / _bucket_size), floori(position.y / _bucket_size))
