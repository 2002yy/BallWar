extends RefCounted

# Visual style table. Presentation only: nothing here may feed back into
# damage, movement, collision, multipliers, win conditions or economy.
#
# V07-2 default direction: MINIATURE_MODERN - a clean, lightly dimensional
# tabletop war-sandbox look (Mini Motorways clarity + Thronefall miniature
# pieces + Ballionaire pinball feedback). The older MECHANIC / PINBALL paths
# are kept only as an internal A/B comparison via BALLWAR_ART_STYLE=mechanic
# or BALLWAR_ART_STYLE=pinball; they are not a second shipping product.
#
# Selection is resolved from, in order:
#   1. BALLWAR_ART_STYLE environment variable (capture rig / QA)
#   2. the value passed to set_style() by the settings UI
#   3. MINIATURE_MODERN for every slot

const MINIATURE_MODERN: String = "miniature"
const MINIATURE: String = MINIATURE_MODERN
const MECHANIC: String = "mechanic"
const PINBALL: String = "pinball"
const LEGACY: String = "legacy"

static var _low_effect: bool = false
static var player_low_effect := false

const SLOT_TURRET: String = "turret"
const SLOT_BULLET: String = "bullet"
const SLOT_CHAMBER: String = "chamber"

const _SLOT_DEFAULTS := {
	"turret": MINIATURE_MODERN,
	"bullet": MINIATURE_MODERN,
	"chamber": MINIATURE_MODERN,
}

static var _forced: String = ""


# --- V07-2 shared miniature colour system -----------------------------------
# Large surfaces are calm deep slate-blue; faction accents stay distinct but
# territory is mixed down so bullets / turrets / chamber accents pop out.
const BG_TOP := Color("#1F2A36")
const BG_BOTTOM := Color("#161E27")
const TABLE_MAT := Color("#222D3A")
const TABLE_EDGE := Color("#334354")
const BOARD_BASE := Color("#283542")
const BOARD_WELL := Color("#1A232E")
const BOARD_EDGE := Color("#42556A")
const TEXT_INK := Color("#F2EFE7")
const TEXT_MUTED := Color("#A8B5C3")
const WARM_ACCENT := Color("#E2BC7C")
const PANEL_DARK := Color("#1B2531")
const PANEL_MID := Color("#263443")
const IVORY := Color("#E4DED2")
const SLATE_DARK := Color("#202934")
const SLATE_MID := Color("#3A4757")
const SLATE_LIGHT := Color("#7D8E9F")
const NEUTRAL_TERRITORY := Color("#8E989F")
const NEUTRAL_WALL := Color("#5E6B79")
const WARM_WALL := Color("#B78257")


static func _env_forced() -> String:
	var env: String = OS.get_environment("BALLWAR_ART_STYLE").strip_edges()
	if env == MECHANIC or env == LEGACY:
		return MECHANIC
	if env == PINBALL or env == "candy":
		return PINBALL
	if env == MINIATURE_MODERN:
		return MINIATURE_MODERN
	return ""


static func forced_style() -> String:
	return _forced if _forced != "" else _env_forced()


static func set_style(style: String) -> void:
	_forced = style


static func slot_style(slot: String) -> String:
	var forced: String = forced_style()
	if forced != "":
		return forced
	return String(_SLOT_DEFAULTS.get(slot, MINIATURE_MODERN))


static func miniature_enabled() -> bool:
	var forced: String = forced_style()
	return forced == "" or forced == MINIATURE_MODERN


static func legacy_style_enabled() -> bool:
	var forced: String = forced_style()
	return forced == MECHANIC or forced == PINBALL


static func show_battlefield_emblems() -> bool:
	# Large translucent faction emblems sit on top of territory and units and are
	# the single biggest hierarchy problem on the battle screen; off by default.
	return false


const _LOW_EFFECT_ENV: String = "BALLWAR_LOW_EFFECT"


static func low_effect() -> bool:
	if _low_effect or player_low_effect:
		return true
	var env: String = OS.get_environment(_LOW_EFFECT_ENV).strip_edges().to_lower()
	return env == "1" or env == "true" or env == "on"


static func set_low_effect(value: bool) -> void:
	_low_effect = value


# Shared metal/glass ramp kept for the legacy A/B path and neutral accents.
static func metal_dark() -> Color:
	return Color(0.09, 0.11, 0.15)


static func metal_mid() -> Color:
	return Color(0.19, 0.22, 0.28)


static func metal_light() -> Color:
	return Color(0.42, 0.47, 0.55)


# Territory: same ownership colour, dialled down in saturation and value so a
# full-screen field of land does not glare and bullets stay readable on top.
# Each faction keeps its hue identity (blue/red/green/yellow/violet/cyan/
# orange/pink) while sitting on one shared warm-slate filter.
static func territory_color(base: Color) -> Color:
	var muted: Color = base.lerp(Color("#7D8792"), 0.24)
	muted = muted.darkened(0.08)
	muted.a = 1.0
	return muted


# Chamber cabinet: the coloured casing uses a pastel mix of the faction colour
# over warm ivory so it reads as a painted miniature device, not a neon panel.
static func cabinet_color(base: Color) -> Color:
	return base.lerp(IVORY, 0.46).darkened(0.04)


# Turret / bullet accents: slightly brighter and cleaner than the territory.
static func accent_color(base: Color) -> Color:
	return base.lightened(0.10)


static func bullet_color(base: Color) -> Color:
	return base.lerp(base.lightened(0.22), 0.35).lerp(Color.WHITE, 0.04)


# A cheap energy bloom: one low-alpha fill plus two thin stroke rings.
# Filled stacked circles are avoided on purpose - they cost fill rate and
# stack up fast with 4 turrets, 4 chambers and hundreds of bullets on screen.
static func energy_ring(c: CanvasItem, center: Vector2, radius: float, color: Color, strength: float) -> void:
	if strength <= 0.01:
		return
	if low_effect():
		c.draw_arc(center, radius, 0.0, TAU, 24, Color(color, 0.55), 1.2, true)
		return
	c.draw_circle(center, radius * 0.55, Color(color, 0.10 * strength))
	c.draw_arc(center, radius * 0.72, 0.0, TAU, 28, Color(color, 0.30 * strength), 1.0, true)
	c.draw_arc(center, radius, 0.0, TAU, 32, Color(color, 0.45 * strength), 1.4, true)


static func outlined_polygon(c: CanvasItem, points: PackedVector2Array, fill: Color, edge: Color, edge_width: float) -> void:
	c.draw_colored_polygon(points, fill)
	var closed: PackedVector2Array = points.duplicate()
	closed.append(points[0])
	c.draw_polyline(closed, edge, edge_width, true)
