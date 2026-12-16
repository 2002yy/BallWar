extends RefCounted
class_name DiplomacyAI

# D1 deterministic diplomacy scoring. Pure functions: no RNG, no engine time,
# no world mutation. All weights are first-version experimental candidates.

# Evaluate a received alliance proposal from the target's point of view.
# Factors (direction follows the pre-research):
#  - common threat / target weakness raises willingness
#  - land compensation relative to target territory raises willingness
#  - a stronger proposer is scarier (domination penalty)
#  - prior betrayals by the proposer lower trust
#  - defender/economy personalities are slightly more willing than assault
#  - a dominant third party makes balancing attractive even without direct
#    pressure (lightweight coalition/military-balance signal, not a planner)
static func evaluate_proposal(
	proposer_cells: int,
	target_cells: int,
	target_health_ratio: float,
	target_territory_delta: int,
	target_territory_delta_ok: bool,
	land_count: int,
	proposer_betrayals: int,
	target_personality: int = -1,
	third_party_dominant_cells: int = 0
) -> Dictionary:
	if proposer_cells <= 0 or target_cells <= 0 or land_count <= 0:
		return {"accept": false, "score": -1.0, "reason": "invalid"}
	var land_gain: float = clampf(float(land_count) / maxf(1.0, float(target_cells) * 0.03), 0.0, 1.5)
	var pressure: float = 0.0
	if target_territory_delta_ok:
		pressure = clampf(float(-target_territory_delta) / 80.0, 0.0, 1.0)
	var weakness: float = clampf(1.0 - target_health_ratio, 0.0, 1.0)
	var threat: float = clampf(0.5 * pressure + 0.5 * weakness, 0.0, 1.0)
	var power_ratio: float = float(proposer_cells) / float(maxi(1, target_cells))
	var domination_penalty: float = clampf((power_ratio - 1.0) * 0.35, 0.0, 0.8)
	var trust_penalty: float = 0.25 * float(clampi(proposer_betrayals, 0, 4))
	var personality_bias: float = 0.0
	if target_personality == int(FactionAIState.Personality.DEFENSE) \
		or target_personality == int(FactionAIState.Personality.ECONOMY):
		personality_bias = 0.08
	elif target_personality == int(FactionAIState.Personality.ASSAULT):
		personality_bias = -0.06
	# Third-party threat: only counts when a third faction is clearly ahead of
	# both parties, so ordinary 4-way games do not turn every proposal friendly.
	var benchmark: int = maxi(proposer_cells, target_cells)
	var third_ratio: float = float(third_party_dominant_cells) / float(maxi(1, benchmark))
	var third_party_threat: float = clampf((third_ratio - 1.2) * 0.6, 0.0, 1.0)
	var score: float = -0.35 + 0.55 * land_gain + 0.75 * threat + 0.25 \
		- 0.45 * domination_penalty - trust_penalty + personality_bias \
		+ GameConfig.DIPLOMACY_AI_THIRD_PARTY_WEIGHT * third_party_threat
	var accept: bool = score >= GameConfig.DIPLOMACY_AI_ACCEPT_THRESHOLD
	var reason: String = "threat=%.2f land=%.2f dom=%.2f trust=%.2f third=%.2f score=%.2f" % [
		threat, land_gain, domination_penalty, trust_penalty, third_party_threat, score,
	]
	return {"accept": accept, "score": score, "reason": reason}
