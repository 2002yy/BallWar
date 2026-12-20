extends RefCounted
class_name GameConfig

const GRID_SIZE: int = 40
const CELL_SIZE: int = 13

const BULLET_SPEED: float = 108.0
const BULLET_RADIUS: float = 5.0
const BULLET_MAX_LIFETIME: float = 60.0

const TURRET_RADIUS: float = 18.0
const TURRET_MAX_HEALTH: int = 30
const TURRET_HIT_RADIUS: float = 24.0
const TURRET_HIT_CHECK_INTERVAL: float = 0.055
const BULLET_DAMAGE: int = 1

const BASE_MAX_PENDING_COUNT: int = 2048
const WILD_MAX_PENDING_COUNT: int = 2187
const MAX_CONTROL_BALLS_PER_CHAMBER: int = 8
const MAX_ACTIVE_BULLETS: int = 6000
const BURST_FIRE_INTERVAL: float = 0.040
const BURST_MAX_SHOTS_PER_FRAME: int = 3

# F2-A: production and firing are decoupled. A successful submission hands the
# fire to the turret queue and puts the chamber on a short cooldown instead of
# freezing it until the whole burst has left the barrel. The cooldown is an
# experiment parameter; 1.5 s keeps the round-by-round rhythm without the
# one-minute freeze at 2048 pending.
const CHAMBER_SUBMIT_COOLDOWN_DEFAULT: float = 2.0
const CHAMBER_SUBMIT_COOLDOWN_MIN: float = 0.5
const CHAMBER_SUBMIT_COOLDOWN_MAX: float = 5.0
# Faction-wide inventory ceiling. Same number as the pending cap: decoupling
# changes when the fire leaves the chamber, not how much a faction may hold.
const FACTION_FIRE_INVENTORY_CAP: int = BASE_MAX_PENDING_COUNT

# F2-E Fire Flood prototype. Every number is an experiment candidate, not a
# frozen value: the first prototype only needs to show whether dumping part of
# the inventory as a wide fan has defensive value.
const FIRE_FLOOD_RATIO_PERCENT: int = 30
const FIRE_FLOOD_MAX_SHOTS: int = 512
const FIRE_FLOOD_WAVES: int = 4
const FIRE_FLOOD_WAVE_INTERVAL: float = 0.55
# F3: the flood per-tick budget is measured in LOGICAL fire points, so
# aggregation never multiplies the burst rate. A separate physical-entity cap
# protects the pool regardless of weight. Unspent logical budget carries to
# the next tick while a heavy shell is being assembled.
const FIRE_FLOOD_LOGIC_PER_TICK: int = 2
const FIRE_FLOOD_MAX_ENTITIES_PER_TICK: int = 2
const FIRE_FLOOD_EMIT_BUDGET_MAX: int = 8
# Legacy name kept as an alias: W=1 had 2 logical points (= 2 entities) per tick.
const FIRE_FLOOD_SHOTS_PER_TICK: int = FIRE_FLOOD_LOGIC_PER_TICK
const FIRE_FLOOD_HALF_ANGLE_RAD: float = 0.8726646  # 50 degrees each side
const FIRE_FLOOD_COOLDOWN: float = 20.0
# Finite effective range: fraction of the map side. A flood shot expires after
# travelling this far instead of bouncing around the map for the full lifetime.
const FIRE_FLOOD_RANGE_RATIO: float = 0.6
# AI prototype trigger: dump the inventory once it is this full and the skill is
# off cooldown. Deterministic, no RNG.
const FIRE_FLOOD_AI_TRIGGER_RATIO: float = 0.5
# UI-only lightweight hint: releasing at or below this planned amount still
# incurs the full cooldown. Does not impose any minimum cast gate.
const FIRE_FLOOD_LOW_HINT_AMOUNT: int = 16
# Candidate toggle: whether flood shots may damage turrets at all. Kept on for
# the first prototype; the range limit is the defence-shaped constraint.
const FIRE_FLOOD_TURRET_DAMAGE: bool = true
# F2-C0 reserve target: stockpile keeps at least this much inventory; turrets
# fire only on inventory above the target (and above any running flood reserve).
# 0 = continuous fire. Candidates are experiment values, not frozen.
const FIRE_RESERVE_TARGET_DEFAULT: int = 512
const FIRE_RESERVE_TARGET_OPTIONS: Array[int] = [0, 256, 512, 1024]
# F2-C1 per-entity turret upgrade. Internal level 0/1/2 = displayed Lv.1/2/3.
# Base cadence is about 30 shots/s; Lv.2 = 45/s (+50% rate -> interval x2/3),
# Lv.3 = 60/s (+100% rate -> interval x0.5). Costs in construction materials:
# Lv.1->2 = 30, Lv.2->3 = 60 (cheaper than a 50-material auxiliary on purpose:
# gradual investment vs a new firing direction + survival). Candidates only.
const TURRET_UPGRADE_MAX_LEVEL: int = 2
const TURRET_UPGRADE_COSTS: Array[int] = [0, 30, 60]
const TURRET_UPGRADE_INTERVAL_FACTORS: Array[float] = [1.0, 0.6666667, 0.5]
# F3 fire aggregation: one physical shell carries W logical fire points, where W
# is a fixed per-match experiment setting (1/2/4). The tier is never driven by
# FPS. Turret upgrade raises logical fire/s; aggregation only reduces the number
# of physical entities for the same logical fire throughput.
const FIRE_AGGREGATION_WEIGHTS: Array[int] = [1, 2, 4]
const FIRE_AGGREGATION_WEIGHT_DEFAULT: int = 1
const FIRE_AGGREGATION_WEIGHT_MAX: int = 4
# D1 diplomacy. All values are first-version experimental candidates, not frozen.
const DIPLOMACY_PROTECTION_TICKS: int = 900       # 15 s: receiver may not betray first
const DIPLOMACY_PROPOSAL_EXPIRY_TICKS: int = 600  # 10 s: pending human proposal expiry
const DIPLOMACY_BETRAYAL_BLOCK_TICKS: int = 1200  # 20 s: betrayer cannot re-propose to victim
const DIPLOMACY_FORCED_DISSOLVE_BLOCK_TICKS: int = 600  # 10 s after endgame forced dissolution
const DIPLOMACY_LAND_BASE_RATIO: float = 0.02     # base share of proposer territory offered
const DIPLOMACY_LAND_RATIO_SCALE_MIN: float = 0.5
const DIPLOMACY_LAND_RATIO_SCALE_MAX: float = 2.5
const DIPLOMACY_AI_ACCEPT_THRESHOLD: float = 0.35
const DIPLOMACY_AI_MIN_PROPOSAL_TICK: int = 1800  # 30 s before AI may actively propose
const DIPLOMACY_AI_BETRAY_MIN_TICKS: int = 1800   # 30 s alliance before AI considers betrayal
const DIPLOMACY_AI_PROPOSAL_FAIL_COOLDOWN_TICKS: int = 600  # 10 s AI pause after a failed/expired proposal
const DIPLOMACY_AI_BALANCE_THRESHOLD_RATIO: float = 1.3     # third-party leader >= 1.3x own land prompts balancing
const DIPLOMACY_AI_THIRD_PARTY_WEIGHT: float = 0.35         # score weight of a dominant third party (candidate)
const FACTION_ID_MAX: int = 7                     # M1 prep: up to 8 factions, no 4 hardcode in D1 data
# D2 active local gravity. All values are first-version experimental candidates.
const LOCAL_GRAVITY_RADIUS_CELLS: float = 6.0       # lens radius in map cells
const LOCAL_GRAVITY_CORE_CELLS: float = 1.0         # dead-zone core radius in cells
const LOCAL_GRAVITY_TURN_RATE: float = 2.4          # rad/s max steering inside full strength
const LOCAL_GRAVITY_FALLOFF_RATIO: float = 0.25     # outer ring falloff share
const LOCAL_GRAVITY_MODEL: String = "radial_inbound_v2"
const LOCAL_GRAVITY_DURATION_TICKS: int = 300       # 5 s active lifetime (inclusive)
const LOCAL_GRAVITY_COOLDOWN_TICKS: int = 1200      # 20 s cooldown after field end_tick
const LOCAL_GRAVITY_RESERVE_COST: int = 60          # reserve spent per cast
const LOCAL_GRAVITY_MAX_RADIUS_RATIO: float = 0.30  # geometric cap vs map size
const LOCAL_GRAVITY_AI_MIN_AFFECTED_FIRE: int = 4   # AI needs this much own logical fire in an area
# A physical shell may carry any integer weight from 1 to 4. The gear only
# picks full-shell weights 1/2/4; tail shells may be 1/2/3/4 (gear and shell
# weight are deliberately different concepts).
const FIRE_BULLET_WEIGHTS: Array[int] = [1, 2, 3, 4]


static func get_turret_upgrade_cost(current_level: int) -> int:
	if current_level < 0 or current_level >= TURRET_UPGRADE_MAX_LEVEL:
		return 0
	return TURRET_UPGRADE_COSTS[current_level + 1]


static func get_turret_upgrade_interval_factor(level: int) -> float:
	return TURRET_UPGRADE_INTERVAL_FACTORS[clampi(level, 0, TURRET_UPGRADE_MAX_LEVEL)]

const GAME_MODE_BASIC: String = "基础模式"
const GAME_MODE_OCCUPATION: String = "占领模式"
const GAME_MODE_TIMED: String = "限时模式"
const GAME_MODE_WILD: String = "狂野模式"
const OCCUPATION_TARGET_PERCENT: int = 75
const TIMED_MODE_MIN_MINUTES: int = 5
const TIMED_MODE_MAX_MINUTES: int = 15
const DEFAULT_TIMED_MODE_MINUTES: int = 5

const QUALITY_LOW: String = "低"
const QUALITY_MEDIUM: String = "中"
const QUALITY_HIGH: String = "高"

enum Faction { BLUE, RED, GREEN, YELLOW }

static var _game_mode_name: String = GAME_MODE_BASIC
static var _timed_mode_minutes: int = DEFAULT_TIMED_MODE_MINUTES
static var _chamber_submit_cooldown: float = CHAMBER_SUBMIT_COOLDOWN_DEFAULT
static var _lab_time_limit_seconds: float = -1.0
static var _quality_name: String = QUALITY_MEDIUM
static var _palette_name: String = "经典"
# V07-2 default palette: medium-saturation miniature tabletop colours. The
# 8-faction hues stay distinct (red/orange/pink and blue/cyan/violet included)
# without glowing at full saturation across large territory areas.
static var _palette_colors: Array = [
	Color("#628FC5"), # blue
	Color("#C96E65"), # red
	Color("#63A47A"), # green
	Color("#D3B55D"), # yellow
]
static var _palette_names: Array = ["蓝方", "红方", "绿方", "黄方"]
static var _palette_nicknames: Array = ["小蓝", "小红", "小绿", "小黄"]

static func get_turret_max_health(grid_size: int) -> int:
	match grid_size:
		10:
			return 30
		20:
			return 60
		30:
			return 90
		40:
			return 120
		50:
			return 150
		60, 72:
			return 180
		_:
			return 30

static func get_game_mode_names() -> Array:
	return [GAME_MODE_BASIC, GAME_MODE_OCCUPATION, GAME_MODE_TIMED, GAME_MODE_WILD]

static func set_game_mode_by_name(name: String) -> void:
	var normalized: String = _normalize_game_mode_name(name)
	if normalized in get_game_mode_names():
		_game_mode_name = normalized
	else:
		_game_mode_name = GAME_MODE_BASIC

static func get_game_mode_name() -> String:
	return _game_mode_name

static func get_occupation_target_percent() -> int:
	return OCCUPATION_TARGET_PERCENT

static func set_time_limit_minutes(minutes: int) -> void:
	_timed_mode_minutes = clampi(minutes, TIMED_MODE_MIN_MINUTES, TIMED_MODE_MAX_MINUTES)

static func get_time_limit_minutes() -> int:
	return clampi(_timed_mode_minutes, TIMED_MODE_MIN_MINUTES, TIMED_MODE_MAX_MINUTES)

# Debug labs may run shorter than the production menu minimum. This override is
# match-local, never written to preferences/saves, and cleared on match cleanup.
static func set_lab_time_limit_seconds(seconds: float) -> void:
	_lab_time_limit_seconds = seconds if seconds > 0.0 else -1.0

static func clear_lab_time_limit() -> void:
	_lab_time_limit_seconds = -1.0

static func get_time_limit_seconds() -> float:
	if _lab_time_limit_seconds > 0.0:
		return _lab_time_limit_seconds
	return float(get_time_limit_minutes() * 60)

static func get_gate_multiplier() -> int:
	if _game_mode_name == GAME_MODE_WILD:
		return 3
	return 2

static func get_max_pending_count() -> int:
	if _game_mode_name == GAME_MODE_WILD:
		return WILD_MAX_PENDING_COUNT
	return BASE_MAX_PENDING_COUNT


# F2-A: the inventory ceiling follows the pending ceiling so a mode that allows
# more pending is not silently capped by the decoupling layer.
static func get_faction_fire_inventory_cap() -> int:
	return maxi(FACTION_FIRE_INVENTORY_CAP, get_max_pending_count())


static func get_chamber_submit_cooldown() -> float:
	return _chamber_submit_cooldown


static func set_chamber_submit_cooldown(value: float) -> float:
	_chamber_submit_cooldown = clampf(value, CHAMBER_SUBMIT_COOLDOWN_MIN, CHAMBER_SUBMIT_COOLDOWN_MAX)
	return _chamber_submit_cooldown

static func get_quality_names() -> Array:
	return [QUALITY_LOW, QUALITY_MEDIUM, QUALITY_HIGH]

static func set_quality_by_name(name: String) -> void:
	var normalized: String = _normalize_quality_name(name)
	if normalized in get_quality_names():
		_quality_name = normalized
	else:
		_quality_name = QUALITY_MEDIUM

static func get_quality_name() -> String:
	return _quality_name

static func get_max_active_bullets() -> int:
	return get_max_active_bullets_for_quality(_quality_name)


# 读档时必须按存档自己的画质算容量，不能按菜单当前画质截断合法存档。
static func get_max_active_bullets_for_quality(quality_name: String) -> int:
	match _normalize_quality_name(quality_name):
		QUALITY_LOW:
			return 1800
		QUALITY_HIGH:
			return MAX_ACTIVE_BULLETS
		_:
			return 2800

static func get_restore_bullet_limit() -> int:
	# 合法存档里的炮弹数不可能超过当前容量，所以恢复上限必须等于容量；
	# 之前低/中画质上限小于容量，会把合法存档静默截断。
	return get_max_active_bullets()

static func get_restore_per_frame() -> int:
	match _quality_name:
		QUALITY_LOW:
			return 80
		QUALITY_HIGH:
			return 180
		_:
			return 120

static func get_mid_pressure_threshold() -> int:
	match _quality_name:
		QUALITY_LOW:
			return 300
		QUALITY_HIGH:
			return 700
		_:
			return 480

static func get_high_pressure_threshold() -> int:
	match _quality_name:
		QUALITY_LOW:
			return 700
		QUALITY_HIGH:
			return 1400
		_:
			return 900

static func get_force_simple_threshold() -> int:
	match _quality_name:
		QUALITY_LOW:
			return 950
		QUALITY_HIGH:
			return 2400
		_:
			return 1400

static func get_normal_trail_points() -> int:
	match _quality_name:
		QUALITY_LOW:
			return 4
		QUALITY_HIGH:
			return 12
		_:
			return 7

static func get_mid_trail_points() -> int:
	match _quality_name:
		QUALITY_LOW:
			return 2
		QUALITY_HIGH:
			return 6
		_:
			return 4

static func get_high_trail_points() -> int:
	match _quality_name:
		QUALITY_LOW:
			return 0
		QUALITY_HIGH:
			return 2
		_:
			return 1

static func get_trail_mid_segments_threshold() -> int:
	return 500

static func get_trail_high_segments_threshold() -> int:
	return 800

static func get_trail_extreme_segments_threshold() -> int:
	return 1000

static func get_trail_mid_fps_threshold() -> int:
	return 45

static func get_trail_high_fps_threshold() -> int:
	return 30

static func get_trail_extreme_fps_threshold() -> int:
	return 20

static func get_trail_mid_redraws_threshold() -> int:
	return 30

static func get_trail_high_redraws_threshold() -> int:
	return 45

static func get_trail_extreme_redraws_threshold() -> int:
	return 55

static func get_trail_redraw_interval_mid() -> float:
	return 1.0 / 30.0

static func get_trail_redraw_interval_high() -> float:
	return 1.0 / 18.0

static func get_trail_redraw_interval_extreme() -> float:
	return 0.10

static func get_grid_line_alpha() -> float:
	match _quality_name:
		QUALITY_LOW:
			return 0.035
		QUALITY_HIGH:
			return 0.10
		_:
			return 0.065

static func get_emblem_alpha_mul() -> float:
	match _quality_name:
		QUALITY_LOW:
			return 0.35
		QUALITY_HIGH:
			return 1.0
		_:
			return 0.65

static func get_palette_names() -> Array:
	return ["经典", "霓虹", "糖果", "暗夜", "薄荷"]

static func is_test_mode() -> bool:
	return OS.get_cmdline_args().has("--ballwar-test")

static func get_safe_screen_size() -> Vector2i:
	if DisplayServer.get_name().to_lower() == "headless":
		return Vector2i(1280, 720)

	var count: int = DisplayServer.get_screen_count()
	if count <= 0:
		return Vector2i(1280, 720)

	return DisplayServer.screen_get_size()

static func roll_palette(random_source: RandomNumberGenerator) -> String:
	var names := get_palette_names()
	return str(names[random_source.randi() % names.size()])

static func set_random_palette(random_source: RandomNumberGenerator = null) -> void:
	if random_source == null:
		random_source = RandomNumberGenerator.new()
	set_palette_by_name(roll_palette(random_source))

static func set_palette_by_name(name: String) -> void:
	var palette := palette_data(name)
	_palette_name = palette.name
	_palette_colors = palette.colors
	_palette_names = palette.names
	_palette_nicknames = palette.nicknames

# A setup preview must not change the active palette or consume match RNG.
static func palette_data(name: String) -> Dictionary:
	var normalized := _normalize_palette_name(name)
	var colors: Array
	var names: Array
	var nicknames: Array
	match normalized:
		"霓虹":
			colors = [
				Color(0.00, 0.93, 1.00),
				Color(1.00, 0.18, 0.62),
				Color(0.52, 1.00, 0.18),
				Color(1.00, 0.84, 0.10),
			]
			names = ["冰方", "玫方", "荧方", "金方"]
			nicknames = ["小冰", "小玫", "小荧", "小金"]
		"糖果":
			colors = [
				Color(0.33, 0.73, 1.00),
				Color(1.00, 0.46, 0.52),
				Color(0.36, 0.88, 0.56),
				Color(1.00, 0.77, 0.38),
			]
			names = ["莓方", "桃方", "糖方", "蜜方"]
			nicknames = ["小莓", "小桃", "小糖", "小蜜"]
		"暗夜":
			colors = [
				Color(0.26, 0.43, 0.95),
				Color(0.85, 0.25, 0.28),
				Color(0.22, 0.66, 0.34),
				Color(0.82, 0.64, 0.18),
			]
			names = ["靛方", "赤方", "森方", "铜方"]
			nicknames = ["小靛", "小赤", "小森", "小铜"]
		"薄荷":
			colors = [
				Color(0.23, 0.73, 0.95),
				Color(0.93, 0.39, 0.56),
				Color(0.38, 0.89, 0.73),
				Color(0.96, 0.83, 0.41),
			]
			names = ["海方", "莓方", "荷方", "杏方"]
			nicknames = ["小海", "小莓", "小荷", "小杏"]
		_:
			normalized = "经典"
			colors = [
				Color("#628FC5"),
				Color("#C96E65"),
				Color("#63A47A"),
				Color("#D3B55D"),
			]
			names = ["蓝方", "红方", "绿方", "黄方"]
			nicknames = ["小蓝", "小红", "小绿", "小黄"]
	return {"name": normalized, "colors": colors, "names": names, "nicknames": nicknames}

static func get_palette_name() -> String:
	return _palette_name

# M1 prep: extra factions 4..7 for 6/8-player maps. Classic four stay on the
# active palette; extras use fixed distinguishable colors/names independent of
# palette selection.
const EXTRA_FACTION_COLORS: Array = [
	Color("#A184C6"), # violet
	Color("#62B3B7"), # cyan
	Color("#D28D55"), # orange
	Color("#C583A9"), # pink
]
const EXTRA_FACTION_NAMES: Array = ["\u7d2b\u65b9", "\u9752\u65b9", "\u6a59\u65b9", "\u7c89\u65b9"]
const EXTRA_FACTION_NICKNAMES: Array = ["\u5c0f\u7d2b", "\u5c0f\u9752", "\u5c0f\u6a59", "\u5c0f\u7c89"]

static func faction_color(id: int) -> Color:
	if id >= 0 and id < _palette_colors.size():
		return _palette_colors[id]
	if id >= 4 and id < 8:
		return EXTRA_FACTION_COLORS[id - 4]
	return Color.WHITE

static func faction_name(id: int) -> String:
	if id >= 0 and id < _palette_names.size():
		return _palette_names[id]
	if id >= 4 and id < 8:
		return str(EXTRA_FACTION_NAMES[id - 4])
	return "\u672a\u77e5"

static func faction_nickname(id: int) -> String:
	if id >= 0 and id < _palette_nicknames.size():
		return _palette_nicknames[id]
	if id >= 4 and id < 8:
		return str(EXTRA_FACTION_NICKNAMES[id - 4])
	return "\u5c0f\u5341"

static func _normalize_game_mode_name(name: String) -> String:
	match name:
		GAME_MODE_BASIC, "basic":
			return GAME_MODE_BASIC
		GAME_MODE_OCCUPATION, "occupation":
			return GAME_MODE_OCCUPATION
		GAME_MODE_TIMED, "timed":
			return GAME_MODE_TIMED
		GAME_MODE_WILD, "wild":
			return GAME_MODE_WILD
		_:
			return name

static func _normalize_quality_name(name: String) -> String:
	match name:
		QUALITY_LOW, "low":
			return QUALITY_LOW
		QUALITY_MEDIUM, "medium":
			return QUALITY_MEDIUM
		QUALITY_HIGH, "high":
			return QUALITY_HIGH
		_:
			return name

static func reset_runtime_defaults() -> void:
	_game_mode_name = GAME_MODE_BASIC
	_timed_mode_minutes = DEFAULT_TIMED_MODE_MINUTES
	_lab_time_limit_seconds = -1.0
	_quality_name = QUALITY_MEDIUM
	set_palette_by_name("经典")

static func _normalize_palette_name(name: String) -> String:
	match name:
		"默认随机":
			return "经典"
		"经典", "霓虹", "糖果", "暗夜", "薄荷":
			return name
		_:
			return "经典"
