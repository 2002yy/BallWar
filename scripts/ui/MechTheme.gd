extends RefCounted

# V07-2 global UI theme: calm deep-slate surfaces, rounded corners, warm ivory
# type and one warm sand accent. Replaces the old mechanical console look while
# keeping every existing theme variation name so the menu/panel node structure
# and business logic stay untouched.
#
# Pure presentation. Nothing here feeds back into damage, movement, collision,
# multipliers, win conditions or economy.

# ---------------------------------------------------------------- palette
const BG_DEEP := Color("#141C25")
const PLATE := Color("#1B2632")
const PLATE_HI := Color("#253443")
const PLATE_LO := Color("#16202A")
const EDGE := Color("#34465A")
const EDGE_HI := Color("#4D6278")
const EDGE_LO := Color("#22303E")

const GOLD := Color("#D9B374")
const GOLD_HI := Color("#EFD39D")
const GOLD_LO := Color("#A8854C")
const GOLD_TEXT := Color("#1B1409")

const BLUE := Color("#2C4559")
const BLUE_HI := Color("#3A586F")
const BLUE_LO := Color("#203241")

const CYAN := Color("#9EC2CF")
const TEXT := Color("#F1EEE7")
const TEXT_DIM := Color("#AFBCC9")
const TEXT_FAINT := Color("#7E8E9E")
const AMBER := Color("#E9C183")

# Faction swatches for menu hints (real identity still comes from GameConfig).
const FACTION_RED := Color("#C96E65")
const FACTION_YELLOW := Color("#D3B55D")
const FACTION_GREEN := Color("#63A47A")
const FACTION_BLUE := Color("#628FC5")

const RADIUS := 10


static func _flat(bg: Color, border: Color, border_width: int, radius: int = RADIUS) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = true
	return sb


static func _padded(bg: Color, border: Color, border_width: int, pad_h: float, pad_v: float, radius: int = RADIUS) -> StyleBoxFlat:
	var sb := _flat(bg, border, border_width, radius)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb


static func _focus_ring(color: Color) -> StyleBoxFlat:
	var sb := _flat(Color(0, 0, 0, 0), color, 1, RADIUS)
	sb.content_margin_left = 0.0
	sb.content_margin_right = 0.0
	sb.content_margin_top = 0.0
	sb.content_margin_bottom = 0.0
	return sb


static func _top_rule(bg: Color, line: Color, width: int, pad_h: float, pad_v: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = line
	sb.border_width_top = width
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	sb.anti_aliasing = true
	return sb


static func _register_button_variant(theme: Theme, type_name: String,
		normal: StyleBoxFlat, hover: StyleBoxFlat, pressed: StyleBoxFlat,
		disabled: StyleBoxFlat, focus: Color,
		font_color: Color, font_hover: Color, font_pressed: Color, font_disabled: Color,
		font_size: int) -> void:
	theme.set_type_variation(type_name, "Button")
	theme.set_stylebox("normal", type_name, normal)
	theme.set_stylebox("hover", type_name, hover)
	theme.set_stylebox("pressed", type_name, pressed)
	theme.set_stylebox("disabled", type_name, disabled)
	theme.set_stylebox("focus", type_name, _focus_ring(focus))
	theme.set_color("font_color", type_name, font_color)
	theme.set_color("font_hover_color", type_name, font_hover)
	theme.set_color("font_pressed_color", type_name, font_pressed)
	theme.set_color("font_focus_color", type_name, font_hover)
	theme.set_color("font_disabled_color", type_name, font_disabled)
	theme.set_font_size("font_size", type_name, font_size)


static func _register_icon_colors(theme: Theme, type_name: String,
		normal: Color, hover: Color, pressed: Color, disabled: Color, max_width: int) -> void:
	theme.set_color("icon_normal_color", type_name, normal)
	theme.set_color("icon_hover_color", type_name, hover)
	theme.set_color("icon_pressed_color", type_name, pressed)
	theme.set_color("icon_focus_color", type_name, hover)
	theme.set_color("icon_disabled_color", type_name, disabled)
	theme.set_constant("icon_max_width", type_name, max_width)
	theme.set_constant("h_separation", type_name, 12)


static func _register_label_variant(theme: Theme, type_name: String, color: Color, font_size: int,
		outline_size: int = 0, outline_color: Color = Color(0, 0, 0, 0)) -> void:
	theme.set_type_variation(type_name, "Label")
	theme.set_color("font_color", type_name, color)
	theme.set_font_size("font_size", type_name, font_size)
	theme.set_constant("outline_size", type_name, outline_size)
	if outline_size > 0:
		theme.set_color("font_outline_color", type_name, outline_color)


const MENU_SHEET = preload("res://assets/ui/menu_insignia.png")


static func nav_icon(index: int) -> AtlasTexture:
	var icon := AtlasTexture.new()
	icon.atlas = MENU_SHEET
	icon.region = Rect2(416 + (index % 3) * 192, 32 + (index / 3) * 176, 160, 160)
	icon.filter_clip = true
	return icon


static func _plaque(row: int, tint := Color.WHITE) -> StyleBoxTexture:
	var box := StyleBoxTexture.new()
	box.texture = MENU_SHEET
	box.region_rect = Rect2(8, 400 + row * 152, 1008, 144)
	box.modulate_color = tint
	box.content_margin_right = 26
	box.content_margin_top = 8
	box.content_margin_bottom = 8
	return box


static func _navigation(theme: Theme, kind: StringName, lead: bool) -> void:
	theme.set_type_variation(kind, "Button")
	var normal := _plaque(3 if lead else 0)
	var hover := _plaque(3, Color(1.14, 1.13, 1.12)) if lead else _plaque(1)
	var pressed := _plaque(3, Color("#d8cab6")) if lead else _plaque(2)
	theme.set_stylebox("normal", kind, normal)
	theme.set_stylebox("hover", kind, hover)
	theme.set_stylebox("pressed", kind, pressed)
	theme.set_stylebox("hover_pressed", kind, pressed)
	theme.set_stylebox("focus", kind, _focus_ring(GOLD_HI))
	theme.set_color("font_color", kind, GOLD_TEXT if lead else TEXT)
	theme.set_color("font_hover_color", kind, GOLD_TEXT if lead else Color.WHITE)
	theme.set_color("font_focus_color", kind, GOLD_TEXT if lead else GOLD_HI)
	theme.set_color("font_pressed_color", kind, GOLD_TEXT if lead else GOLD_HI)
	theme.set_color("font_hover_pressed_color", kind, GOLD_TEXT if lead else GOLD_HI)
	var ink := Color("#382611")
	_register_icon_colors(theme, kind, ink if lead else Color("#d7c49f"),
		ink if lead else GOLD_HI, ink if lead else GOLD_HI, TEXT_FAINT, 26)


# The divider in the artwork sits at 14 percent of the actual column width.
static func fit_navigation(theme: Theme, width: float) -> void:
	var divider := roundi(width * 0.14)
	var icon_w := clampi(roundi(width * 0.078), 21, 27)
	var pad := roundi((divider - icon_w) * 0.5)
	for kind in [&"NavButton", &"DeployButton"]:
		theme.set_font_size("font_size", kind, 16 if width < 290 else 18)
		theme.set_constant("icon_max_width", kind, icon_w)
		theme.set_constant("h_separation", kind, divider + 15 - icon_w - pad)
		for state in [&"normal", &"hover", &"pressed"]:
			theme.get_stylebox(state, kind).content_margin_left = pad


static func build() -> Theme:
	var theme := Theme.new()

	# ------------------------------------------------------------ base controls
	theme.set_color("font_color", "Label", TEXT)
	theme.set_font_size("font_size", "Label", 15)
	theme.set_stylebox("panel", "Panel", StyleBoxEmpty.new())
	theme.set_stylebox("panel", "PanelContainer", _padded(PLATE, EDGE, 1, 12.0, 10.0, 12))

	# Primary action: warm sand accent with dark ink text.
	var primary_normal := _padded(GOLD_LO, GOLD_HI, 1, 18.0, 12.0, 11)
	primary_normal.shadow_color = Color(0.0, 0.0, 0.0, 0.22)
	primary_normal.shadow_size = 4
	primary_normal.shadow_offset = Vector2(0.0, 2.0)
	var primary_hover := _padded(GOLD, GOLD_HI, 2, 18.0, 12.0, 11)
	var primary_pressed := _padded(GOLD_HI, Color("#FFF2D2"), 2, 18.0, 12.0, 11)
	var primary_disabled := _padded(Color("#2B2A26"), Color("#403C34"), 1, 18.0, 12.0, 11)
	_register_button_variant(theme, "PrimaryButton",
		primary_normal, primary_hover, primary_pressed, primary_disabled,
		GOLD_HI,
		GOLD_TEXT, GOLD_TEXT, Color("#0E0A04"), Color("#7C7465"),
		18)
	_register_icon_colors(theme, "PrimaryButton", GOLD_TEXT, GOLD_TEXT, Color("#0E0A04"), Color("#7C7465"), 20)

	_navigation(theme, &"NavButton", false)
	_navigation(theme, &"DeployButton", true)

	# Secondary action: calm slate.
	_register_button_variant(theme, "SecondaryButton",
		_padded(PLATE_HI, EDGE, 1, 16.0, 10.0, 11),
		_padded(BLUE_HI, EDGE_HI, 1, 16.0, 10.0, 11),
		_padded(BLUE, GOLD, 1, 16.0, 10.0, 11),
		_padded(PLATE_LO, EDGE_LO, 1, 16.0, 10.0, 11),
		CYAN,
		TEXT, TEXT, GOLD_HI, TEXT_FAINT,
		16)

	_register_button_variant(theme, "GhostButton",
		_padded(Color(0, 0, 0, 0), EDGE, 1, 12.0, 8.0, 9),
		_padded(PLATE_HI, EDGE_HI, 1, 12.0, 8.0, 9),
		_padded(BLUE, GOLD, 1, 12.0, 8.0, 9),
		_padded(Color(0, 0, 0, 0), EDGE_LO, 1, 12.0, 8.0, 9),
		CYAN,
		TEXT_DIM, TEXT, GOLD_HI, TEXT_FAINT,
		14)

	_register_button_variant(theme, "SlotButton",
		_padded(PLATE_HI, EDGE, 1, 10.0, 9.0, 10),
		_padded(BLUE_HI, EDGE_HI, 1, 10.0, 9.0, 10),
		_padded(BLUE, GOLD, 2, 10.0, 9.0, 10),
		_padded(PLATE_LO, EDGE_LO, 1, 10.0, 9.0, 10),
		CYAN,
		TEXT, TEXT, GOLD_HI, TEXT_FAINT,
		14)

	# Mode cards: larger rounded cards, accent edge selected.
	_register_button_variant(theme, "ModeCard",
		_padded(PLATE_HI, EDGE, 1, 16.0, 14.0, 12),
		_padded(BLUE_HI, EDGE_HI, 1, 16.0, 14.0, 12),
		_padded(BLUE, GOLD, 2, 16.0, 14.0, 12),
		_padded(PLATE_LO, EDGE_LO, 1, 16.0, 14.0, 12),
		GOLD_HI,
		TEXT, TEXT, GOLD_HI, TEXT_FAINT,
		19)

	theme.set_type_variation("PagePanel", "PanelContainer")
	var page := _padded(Color("#192530"), Color("#314456"), 1, 22.0, 18.0, 14)
	page.shadow_color = Color(0.0, 0.0, 0.0, 0.20)
	page.shadow_size = 5
	page.shadow_offset = Vector2(0.0, 2.0)
	theme.set_stylebox("panel", "PagePanel", page)

	theme.set_type_variation("CardPanel", "PanelContainer")
	theme.set_stylebox("panel", "CardPanel", _padded(Color("#223140"), Color("#36495C"), 1, 9.0, 8.0, 10))

	theme.set_type_variation("MottoPanel", "PanelContainer")
	theme.set_stylebox("panel", "MottoPanel", _padded(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0, 4))
	theme.set_type_variation("BriefPanel", "PanelContainer")
	theme.set_stylebox("panel", "BriefPanel", _top_rule(Color("#131f2b"), Color("#536071"), 1, 6, 9))
	theme.set_type_variation("BriefFirst", "PanelContainer")
	theme.set_stylebox("panel", "BriefFirst", _padded(Color.TRANSPARENT, EDGE, 0, 2, 2))
	theme.set_type_variation("BriefField", "PanelContainer")
	var field := _padded(Color.TRANSPARENT, EDGE, 0, 2, 2, 0)
	field.border_width_left = 1
	theme.set_stylebox("panel", "BriefField", field)

	theme.set_type_variation("FooterPanel", "PanelContainer")
	var footer := _top_rule(Color("#121A22"), Color("#2E4052"), 1, 8.0, 3.0)
	footer.set_corner_radius_all(9)
	theme.set_stylebox("panel", "FooterPanel", footer)

	theme.set_type_variation("ChipPanel", "PanelContainer")
	theme.set_stylebox("panel", "ChipPanel", _padded(Color(0.07, 0.11, 0.15, 0.86), Color(GOLD, 0.35), 1, 10.0, 7.0, 10))

	# ------------------------------------------------------------ OptionButton
	theme.set_stylebox("normal", "OptionButton", _padded(PLATE_HI, EDGE, 1, 12.0, 6.0, 9))
	theme.set_stylebox("hover", "OptionButton", _padded(BLUE_HI, EDGE_HI, 1, 12.0, 6.0, 9))
	theme.set_stylebox("pressed", "OptionButton", _padded(BLUE, GOLD, 1, 12.0, 6.0, 9))
	theme.set_stylebox("disabled", "OptionButton", _padded(PLATE_LO, EDGE_LO, 1, 12.0, 6.0, 9))
	theme.set_stylebox("focus", "OptionButton", _focus_ring(GOLD_HI))
	theme.set_color("font_color", "OptionButton", TEXT)
	theme.set_color("font_hover_color", "OptionButton", TEXT)
	theme.set_color("font_pressed_color", "OptionButton", GOLD_HI)
	theme.set_color("font_disabled_color", "OptionButton", TEXT_FAINT)
	theme.set_font_size("font_size", "OptionButton", 15)

	# ------------------------------------------------------------ LineEdit
	theme.set_stylebox("normal", "LineEdit", _padded(PLATE_LO, EDGE, 1, 8.0, 5.0, 8))
	theme.set_stylebox("focus", "LineEdit", _padded(PLATE_LO, GOLD, 1, 8.0, 5.0, 8))
	theme.set_color("font_color", "LineEdit", TEXT)
	theme.set_color("caret_color", "LineEdit", GOLD_HI)
	theme.set_color("selection_color", "LineEdit", BLUE_HI)
	theme.set_font_size("font_size", "LineEdit", 15)

	# ------------------------------------------------------------ Label variants
	_register_label_variant(theme, "TitleLabel", Color("#F8E8C4"), 44, 6, Color("#080B0E"))
	_register_label_variant(theme, "SubtitleLabel", TEXT_DIM, 17)
	_register_label_variant(theme, "HintLabel", Color("#a8bacb"), 14)
	_register_label_variant(theme, "StatusLabel", AMBER, 14, 2, Color("#0C1014"))
	_register_label_variant(theme, "PageTitleLabel", TEXT, 24, 3, Color("#080B0E"))
	_register_label_variant(theme, "SectionLabel", GOLD_HI, 15)
	_register_label_variant(theme, "ValueLabel", TEXT, 15)
	_register_label_variant(theme, "StageCaptionLabel", TEXT_DIM, 13)
	_register_label_variant(theme, "ModeTipLabel", TEXT_DIM, 13)

	_register_label_variant(theme, "LogoWordLabel", Color("#ffebbc"), 40)
	_register_label_variant(theme, "LogoLatinLabel", GOLD, 15)
	for kind in ["LogoWordLabel", "PageTitleLabel", "PageHeadLabel"]:
		theme.set_font("font", kind, preload("res://assets/ui/fonts/Headline.tres"))
	for kind in ["LogoLatinLabel", "HelpHeadLabel", "SectionLabel", "DeployButton", "PrimaryButton"]:
		theme.set_font("font", kind, preload("res://assets/ui/fonts/Strong.tres"))
	theme.set_constant("line_spacing", "HelpBodyLabel", 5)
	_register_label_variant(theme, "LogoKickerLabel", Color("#bdd7e5"), 13, 2, Color("#06090C"))

	_register_label_variant(theme, "TaglineLabel", Color("#c6d3df"), 15)
	_register_label_variant(theme, "SummaryCaptionLabel", TEXT_DIM, 14)
	_register_label_variant(theme, "SummaryValueLabel", TEXT, 16)

	_register_label_variant(theme, "PageHeadLabel", Color("#F2EFE7"), 22, 3, Color("#080B0E"))
	_register_label_variant(theme, "FieldCaptionLabel", TEXT_DIM, 14)
	_register_label_variant(theme, "HelpHeadLabel", GOLD_HI, 15)
	_register_label_variant(theme, "HelpBodyLabel", TEXT_DIM, 14)

	_register_label_variant(theme, "ChipTitleLabel", GOLD_HI, 14)
	_register_label_variant(theme, "ChipDescLabel", Color("#DDE6ED"), 13)
	_register_label_variant(theme, "ChipTagLabel", Color("#A9D5EB"), 13)

	_register_label_variant(theme, "FooterLabel", Color("#BDCEDD"), 14)
	_register_label_variant(theme, "FooterStrongLabel", Color("#D2E0EB"), 14)

	return theme
