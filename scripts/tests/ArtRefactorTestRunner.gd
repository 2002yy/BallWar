extends SceneTree

# V07-2 art refactor checks: palette identity/differentiation, cached territory
# texture + incremental true-frontier cache, miniature renderer contracts and
# simulation-state isolation. Real-window visuals are covered by
# tools/capture/v072_art_capture.gd and the evidence screenshots.

const MainScript = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const ArtStyleScript = preload("res://scripts/render/ArtStyle.gd")
const SEED: int = 32505
const SLOT: int = 5

var _t: TestAssert
var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_t = TestAssert.new()
	print("[ArtRefactorTest] V07-2 miniature palette, cached frontier, renderers")
	_test_palette()
	_test_court_shell()
	_test_style_switch()
	await _test_battlefield_cache_and_frontiers()
	await _test_runtime_art_contracts()
	await _dispose_main()
	_t.report("ArtRefactorTest")
	quit(0 if _t.failures.is_empty() else 1)


func _dispose_node(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()


func _dispose_main() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	if _main.audio_manager != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
		_main.audio_manager.set_enabled(false)
	await create_timer(0.03).timeout
	_dispose_node(_main)
	_main = null


func _spread(c: Color) -> float:
	var hi: float = maxf(c.r, maxf(c.g, c.b))
	var lo: float = minf(c.r, minf(c.g, c.b))
	return hi - lo


func _dist(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()


func _test_court_shell() -> void:
	const Renderer = preload("res://scripts/render/BulletRenderer.gd")
	var tint := GameConfig.faction_color(0)
	var shell := Renderer._court_shell(tint)
	_t.that(shell == Renderer._court_shell(tint), "identical court shots reuse the same texture")
	_t.that(shell != Renderer._court_shell(GameConfig.faction_color(1)), "factions retain independent tints")
	var ramp := shell.gradient
	_t.that(ramp.sample(0.0).get_luminance() > ramp.sample(0.78).get_luminance(), "bright shot inside dark rim")
	_t.eq(ramp.sample(1.0).a, 0.0, "no square edge on court shot")


func _test_palette() -> void:
	GameConfig.set_palette_by_name("经典")
	var classic: Array = [
		["#628FC5", Color("#628FC5")], ["#C96E65", Color("#C96E65")],
		["#63A47A", Color("#63A47A")], ["#D3B55D", Color("#D3B55D")],
	]
	for i in range(4):
		_t.that(_dist(GameConfig.faction_color(i), classic[i][1]) < 0.01,
			"classic faction %d uses candidate colour %s" % [i, classic[i][0]])
	var extra: Array = [
		["#A184C6", Color("#A184C6")], ["#62B3B7", Color("#62B3B7")],
		["#D28D55", Color("#D28D55")], ["#C583A9", Color("#C583A9")],
	]
	for i in range(4):
		_t.that(_dist(GameConfig.faction_color(4 + i), extra[i][1]) < 0.01,
			"extra faction %d uses candidate colour %s" % [4 + i, extra[i][0]])

	# All 8 base colours must be distinguishable as a set, and all 8 territory
	# variants must stay distinct after the shared muted filter.
	var base_colors: Array = []
	var terr_colors: Array = []
	for f in range(8):
		base_colors.append(GameConfig.faction_color(f))
		terr_colors.append(ArtStyleScript.territory_color(GameConfig.faction_color(f)))
	var base_min: float = 9.0
	var terr_min: float = 9.0
	for a in range(8):
		for b in range(a + 1, 8):
			base_min = minf(base_min, _dist(base_colors[a], base_colors[b]))
			terr_min = minf(terr_min, _dist(terr_colors[a], terr_colors[b]))
	_t.gt(base_min, 0.11, "eight base faction colours remain well separated")
	_t.gt(terr_min, 0.07, "eight territory variants remain distinguishable")
	_t.that(terr_colors[1] != terr_colors[2] and terr_colors[2] != terr_colors[3],
		"red / orange / pink territory variants are pairwise different")

	# Territory is calmer than the identity colour; accents/bullets stay vivid.
	for f in range(8):
		var base: Color = base_colors[f]
		var terr: Color = terr_colors[f]
		_t.that(_spread(terr) < _spread(base) + 0.0001,
			"faction %d territory reduces channel spread vs identity colour" % f)
		_t.that(_dist(ArtStyleScript.bullet_color(base), Color(0, 0, 0)) > 0.55,
			"faction %d bullet accent stays bright" % f)
		_t.that(terr != ArtStyleScript.NEUTRAL_TERRITORY, "faction %d territory differs from neutral" % f)
	_t.that(_dist(ArtStyleScript.NEUTRAL_TERRITORY, ArtStyleScript.BOARD_BASE) > 0.18,
		"neutral territory clearly differs from excluded/board base")

	# Other palettes remain selectable and valid.
	for palette_name in ["霓虹", "糖果", "暗夜", "薄荷"]:
		GameConfig.set_palette_by_name(palette_name)
		_t.eq(GameConfig.get_palette_name(), palette_name, "palette %s remains selectable" % palette_name)
		_t.that(_dist(GameConfig.faction_color(0), GameConfig.faction_color(1)) > 0.05,
			"palette %s still provides distinct faction colours" % palette_name)
	GameConfig.set_palette_by_name("经典")
	_t.eq(GameConfig.get_palette_name(), "经典", "classic palette restored")


func _test_style_switch() -> void:
	ArtStyleScript.set_style("")
	_t.eq(ArtStyleScript.slot_style(ArtStyleScript.SLOT_TURRET), ArtStyleScript.MINIATURE_MODERN,
		"default turret style is miniature")
	_t.eq(ArtStyleScript.slot_style(ArtStyleScript.SLOT_BULLET), ArtStyleScript.MINIATURE_MODERN,
		"default bullet style is miniature")
	_t.eq(ArtStyleScript.slot_style(ArtStyleScript.SLOT_CHAMBER), ArtStyleScript.MINIATURE_MODERN,
		"default chamber style is miniature")
	_t.that(ArtStyleScript.miniature_enabled(), "miniature visuals enabled by default")
	ArtStyleScript.set_style(ArtStyleScript.MECHANIC)
	_t.that(ArtStyleScript.legacy_style_enabled(), "internal A/B legacy style still selectable")
	_t.that(not ArtStyleScript.miniature_enabled(), "legacy style disables miniature branch")
	ArtStyleScript.set_style("")
	_t.that(ArtStyleScript.miniature_enabled(), "default style restored after A/B switch")


func _brute_frontier_edges(field, horizontal: bool) -> Dictionary:
	var out: Dictionary = {}
	var g: int = field.grid_size
	if horizontal:
		for x in range(g):
			for y in range(g + 1):
				var a: int = field._cell_border_state(x, y - 1)
				var b: int = field._cell_border_state(x, y)
				if a != b and not (a == field.CELL_EXCLUDED and b == field.CELL_EXCLUDED):
					out[Vector2i(x, y)] = a >= 0 and b >= 0
	else:
		for y in range(g):
			for x in range(g + 1):
				var a2: int = field._cell_border_state(x - 1, y)
				var b2: int = field._cell_border_state(x, y)
				if a2 != b2 and not (a2 == field.CELL_EXCLUDED and b2 == field.CELL_EXCLUDED):
					out[Vector2i(x, y)] = a2 >= 0 and b2 >= 0
	return out


func _frontier_matches(field) -> bool:
	var bh: Dictionary = _brute_frontier_edges(field, true)
	var bv: Dictionary = _brute_frontier_edges(field, false)
	if field._frontier_h.size() != bh.size() or field._frontier_v.size() != bv.size():
		return false
	for key in bh.keys():
		if field._frontier_h.get(key) != bh[key]:
			return false
	for key in bv.keys():
		if field._frontier_v.get(key) != bv[key]:
			return false
	return true


func _test_battlefield_cache_and_frontiers() -> void:
	GameConfig.set_palette_by_name("经典")
	# Classic 40x40: cell-grid cache preserved; frontier table matches brute force
	# and updates incrementally on ownership changes.
	var field = Battlefield.new()
	field.name = "ArtTestClassicField"
	field.configure(40, "", 4, MapRules.CLASSIC_PLAINS)
	root.add_child(field)
	await process_frame
	_t.neq(field.cell_texture, null, "classic cached territory texture exists")
	_t.eq(field.cell_image.get_width(), 40, "classic cached texture keeps grid width (no smoothing)")
	_t.eq(field.cell_image.get_height(), 40, "classic cached texture keeps grid height")
	var cell_count_before: Dictionary = field.owner_counts.duplicate()
	var p_blue: Color = field.cell_image.get_pixel(0, 0)
	var p_red: Color = field.cell_image.get_pixel(30, 0)
	var p_green: Color = field.cell_image.get_pixel(0, 30)
	var p_yellow: Color = field.cell_image.get_pixel(30, 30)
	_t.that(_dist(p_blue, p_red) > 0.07 and _dist(p_green, p_yellow) > 0.07,
		"cached territory cells retain per-faction colours")
	_t.that(_frontier_matches(field), "initial true-frontier cache matches brute force")
	_t.that(field._frontier_h.size() + field._frontier_v.size() > 0, "frontier cache populated")
	_t.eq(field.owner_counts, cell_count_before, "cache/frontier build does not change ownership counts")

	# Change ownership through the real transfer seam: one cell crosses frontier.
	var moved: int = field.transfer_cells([Vector2i(19, 0)], 0, 1)
	_t.eq(moved, 1, "transfer seam moves one border cell")
	_t.that(_frontier_matches(field), "incremental frontier cache matches after transfer")
	# apply_bullet changes a single cell too.
	var res: String = field.apply_bullet(Vector2i(20, 0), 0)
	_t.neq(res, "SAME_CELL", "bullet capture changes border cell")
	_t.that(_frontier_matches(field), "incremental frontier cache matches after bullet capture")
	_t.that(field.cell_image.get_pixel(19, 0) != field.cell_image.get_pixel(18, 0),
		"single changed cell is reflected in the cached texture")
	# Changing style to low effect does not alter ownership or cached texture counts.
	ArtStyleScript.set_low_effect(true)
	_t.that(_frontier_matches(field), "low-effect toggle leaves frontier/ownership intact")
	ArtStyleScript.set_low_effect(false)
	_dispose_node(field)

	# Polygon octagon_8: excluded cells remain transparent; effective cells own
	# exactly one cached pixel; neutral sentinel still produces a frontier.
	var poly = Battlefield.new()
	poly.name = "ArtTestOctagonField"
	poly.configure(60, "octagon_8", 8, MapRules.OCTAGON_8)
	root.add_child(poly)
	await process_frame
	_t.eq(poly.cell_image.get_width(), 60, "octagon cached texture is 60x60")
	var excluded_alpha_ok: bool = true
	var excluded_seen: int = 0
	var effective_seen: int = 0
	for x in range(60):
		for y in range(60):
			var px: Color = poly.cell_image.get_pixel(x, y)
			if poly.is_effective_cell(Vector2i(x, y)):
				effective_seen += 1
				if px.a < 0.99:
					excluded_alpha_ok = false
			else:
				excluded_seen += 1
				if px.a > 0.01:
					excluded_alpha_ok = false
	_t.that(excluded_seen > 0 and effective_seen > 0, "octagon mask has both effective and excluded cells")
	_t.that(excluded_alpha_ok, "excluded cells stay transparent in cached territory texture")
	_t.that(_frontier_matches(poly), "octagon polygon frontier cache matches brute force")
	_t.that(poly._frontier_h.size() + poly._frontier_v.size() > 0, "polygon outer frontier exists")
	_dispose_node(poly)

	# The court shader compares neighbouring texels before shading the rim.
	var court = Battlefield.new()
	court.court_study = true
	court.configure(72, MapRules.shape_id(MapRules.ROYAL_COURT), 7, MapRules.ROYAL_COURT)
	root.add_child(court)
	await process_frame
	var colors := {}
	var uniform_pixels := true
	for x in court.grid_size:
		for y in court.grid_size:
			var px: Color = court.cell_image.get_pixel(x, y)
			if not court.is_effective_cell(Vector2i(x, y)):
				uniform_pixels = uniform_pixels and px.a == 0.0
				continue
			var owner_id: int = court.owners[x][y]
			uniform_pixels = uniform_pixels and px == colors.get(owner_id, px)
			colors[owner_id] = px
	_t.that(colors.size() >= 7 and uniform_pixels, "court bevel has no false interior grid")
	_t.that(_frontier_matches(court), "court edges match ownership")
	_dispose_node(court)

	# Strategic crossroads: neutral area gets neutral territory colour and its
	# own frontier against factions.
	var cross = Battlefield.new()
	cross.name = "ArtTestCrossroadsField"
	cross.configure(40, "", 4, MapRules.STRATEGIC_CROSSROADS)
	root.add_child(cross)
	await process_frame
	_t.that(cross.neutral_count == 64, "crossroads keeps 8x8 neutral region")
	var neutral_px: Color = cross.cell_image.get_pixel(20, 20)
	_t.that(_dist(neutral_px, ArtStyleScript.NEUTRAL_TERRITORY) < 0.08,
		"neutral cells use distinct neutral territory colour")
	_t.that(_frontier_matches(cross), "crossroads neutral/faction frontier matches brute force")
	_dispose_node(cross)


func _config(map_id: String, mode: String, human: int = 0) -> Dictionary:
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for f in range(fc):
		var kind: int = int(FactionAIState.Controller.AI)
		if mode == "command" and f == human:
			kind = int(FactionAIState.Controller.HUMAN)
		controllers.append(kind)
		personalities.append(f % 4)
	return FormalMatchConfigScript.make(
		mode, human if mode == "command" else -1, controllers, personalities, SEED,
		MapRules.default_grid_size(map_id), "elimination", 15, 0,
		int(FactionAIState.PROFILE_VERSION), SLOT, true, map_id, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_CLASSIC, FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, 1
	)


func _boot(map_id: String, mode: String, human: int = 0) -> bool:
	await _dispose_main()
	paused = false
	_main = MainScript.new()
	_main.name = "V072ArtTestMain"
	root.add_child(_main)
	for _i in range(8):
		await process_frame
	if _main.audio_manager != null:
		_main.audio_manager.set_enabled(false)
	_main.selected_grid_size = MapRules.default_grid_size(map_id)
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = SEED
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var ok: bool = _main.start_formal_match(_config(map_id, mode, human))
	for _i in range(4):
		await process_frame
	return ok


func _test_runtime_art_contracts() -> void:
	_t.that(await _boot(MapRules.CLASSIC_PLAINS, "command", 0), "classic command match boots for art contract check")
	paused = true
	await process_frame
	_t.eq(_main.runtime.battlefield.grid_size, 40, "grid size unchanged")
	_t.eq(MapRules.default_grid_size(MapRules.CLASSIC_PLAINS), 40, "map default grid unchanged")
	_t.eq(_main.runtime.faction_count, 4, "classic faction count unchanged")
	var chassis = _main.board_chassis
	_t.that(chassis != null and is_instance_valid(chassis), "board chassis present")
	if chassis != null:
		chassis.queue_redraw()
		await process_frame
		var before: Dictionary = chassis.instrumentation()
		for _i in range(4):
			await process_frame
		var after: Dictionary = chassis.instrumentation()
		_t.eq(int(after["redraw_count"]), int(before["redraw_count"]), "chassis is static: no per-frame redraw")
		_t.that(int(before["setup_count"]) >= 1, "chassis setup ran once for layout")
	# Player chamber has own highlight; AI chambers do not.
	var p0 = _main.runtime.chambers.get(0)
	var p1 = _main.runtime.chambers.get(1)
	_t.that(p0 != null and bool(p0.own_highlight), "human chamber carries own highlight")
	_t.that(p1 != null and not bool(p1.own_highlight), "AI chamber has no own highlight")
	var snap0: Dictionary = p0._build_draw_snapshot()
	_t.that(bool(snap0.get("own_highlight", false)), "chamber snapshot carries own_highlight")
	_t.that(snap0.has("pegs") and snap0.has("gate_frame") and snap0.has("x2_width"),
		"chamber snapshot keeps physics-synced gate/peg geometry")
	# Turret snapshots expose level + auxiliary flag without changing radius.
	var t0 = _main.runtime.turrets.get(0)
	_t.that(t0 != null and is_instance_valid(t0), "primary turret present")
	_t.that(t0.is_auxiliary == false, "primary turret is not auxiliary")
	_t.eq(int(GameConfig.TURRET_RADIUS), 18, "turret collision radius unchanged")
	# Renderers run miniature branch; legacy helpers remain for A/B.
	var turret_renderer = preload("res://scripts/render/TurretRenderer.gd").new()
	var chamber_renderer = preload("res://scripts/ChamberRenderer.gd").new()
	_t.that(turret_renderer.has_method("_draw_miniature"), "miniature turret renderer present")
	_t.that(chamber_renderer.has_method("_draw_miniature"), "miniature chamber renderer present")
	_t.that(chamber_renderer.has_method("draw_legacy"), "legacy chamber A/B path retained")
	# Frontier cache populated in the live match and consistent.
	_t.that(_frontier_matches(_main.runtime.battlefield), "live match frontier cache consistent")
	# Palette change does not touch simulation owners/tick.
	var owners_sig: String = JSON.stringify(_main.runtime.battlefield.owners)
	var tick_before: int = int(_main.match_tick)
	GameConfig.set_palette_by_name("霓虹")
	await process_frame
	GameConfig.set_palette_by_name("经典")
	await process_frame
	_t.eq(JSON.stringify(_main.runtime.battlefield.owners), owners_sig, "palette switch does not mutate territory ownership")
	_t.eq(int(_main.match_tick), tick_before, "art/style checks do not advance simulation tick")

	# Walls map: miniature fortress renderer branch present; wall data intact.
	_t.that(await _boot(MapRules.STRATEGIC_CROSSROADS, "spectate"), "crossroads spectate boots for wall renderer check")
	var terrain = _main.runtime.battlefield.fortress
	_t.that(terrain != null and terrain.wall_count() == 8, "crossroads 8 walls intact")
	var fr = _main.runtime.battlefield.fortress_renderer
	_t.that(fr != null and fr.has_method("_draw_wall_miniature"), "fortress renderer uses miniature wall branch")
	var types_ok: bool = true
	for i in range(1, 9):
		if terrain.is_wall_breakable(i) != (i in [2, 4, 6, 8]):
			types_ok = false
	_t.that(types_ok, "permanent/breakable wall type contracts unchanged")
	_t.that(_frontier_matches(_main.runtime.battlefield), "crossroads live frontier cache consistent")
	paused = false
	await process_frame
