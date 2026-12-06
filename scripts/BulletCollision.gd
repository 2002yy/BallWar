extends RefCounted
class_name BulletCollision

# G3-A: continuous-time collision for two moving circles.
#
# start_a/start_b are positions at the start of the tick; delta_a/delta_b are
# the submitted displacements for this tick. The model is linear in normalized
# time t in [0, 1]:
#
#   A(t) = start_a + delta_a * t
#   B(t) = start_b + delta_b * t
#
# Contact happens when |A(t) - B(t)| <= radius_sum. This is the relative-motion
# quadratic; it rejects trajectories that cross in space but reach the crossing
# at different times.
#
# The current Bullet boundary rule clamps the position and flips direction
# without spending the remaining movement. delta_a/delta_b must therefore be
# the final submitted displacement, not a speculative reflected continuation.

const EPSILON: float = 0.0000000001
# Sorting key precision. 1e-6 of a tick at 60 Hz is ~17 ns; far below the
# simulation resolution but enough to keep the comparator a total order.
const KEY_SCALE: float = 1000000.0


static func first_contact_time(start_a: Vector2, delta_a: Vector2, start_b: Vector2, delta_b: Vector2, radius_sum: float) -> float:
	if radius_sum < 0.0:
		return -1.0
	var relative_start: Vector2 = start_a - start_b
	var relative_velocity: Vector2 = delta_a - delta_b
	var c: float = relative_start.length_squared() - radius_sum * radius_sum
	if c <= 0.0:
		# Already overlapping at t = 0. The contract treats this as a contact.
		return 0.0
	var a: float = relative_velocity.length_squared()
	if a <= EPSILON:
		return -1.0
	var b: float = 2.0 * relative_start.dot(relative_velocity)
	var discriminant: float = b * b - 4.0 * a * c
	if discriminant < 0.0:
		return -1.0
	var sqrt_disc: float = sqrt(discriminant)
	var denominator: float = 2.0 * a
	var t_enter: float = (-b - sqrt_disc) / denominator
	if t_enter >= 0.0 and t_enter <= 1.0:
		return t_enter
	var t_exit: float = (-b + sqrt_disc) / denominator
	if t_exit >= 0.0 and t_exit <= 1.0:
		return t_exit
	return -1.0


static func contact_key(contact_time: float) -> int:
	# Quantizing for ordering avoids a float comparator whose 1e-12 differences
	# are not a meaningful contract and can break transitivity.
	return int(round(contact_time * KEY_SCALE))
