extends SceneTree

# V03.2 验收：阵营卡的五个状态必须能被区分，且比例条不撒谎。
#
# 直接调用 RuntimeHudController.update_top_bar 喂人造数据，再读回节点，
# 不依赖对局走到某个真实局面（那既慢又不可复现）。
#
# 覆盖：
#   A 100%          —— 单一阵营独占，读数 100%，填充等于轨道全长
#   B <1%           —— 真实 0.25%，读数 <1%，填充不足 1px 且不显示
#   C 0% + 存活      —— 读数 0%，轨道全空，状态"炮台存活"，卡片不压暗
#   D 0% + 淘汰      —— 读数 0%，状态"已淘汰"，卡片压暗，读数变灰
#   E 虚假最小宽度已删除 —— 分配 4 个阵营 1% 时，填充宽度必须严格等于轨道 1%，
#                        不得出现旧代码的 50px 下限或 4px 最小填充
#   F 轨道本身看得见   —— V03.2C 回归：把 Track 压到比卡片底还暗（0.022 对
#                        0.035），对比度掉到 1.04:1，空轨道在实机上等于不存在。
#                        本项要求轨道比卡片底更亮，且对比度 >= 1.18:1。
#   G 卡片解剖         —— 轨道高 8-10px、宽 = 卡宽-16、三段（名次行/轨道/炮台
#                        状态）互不重叠，且带间距。
#
# 设置 CARDS_OUT=<目录> 时同时导出五态整帧 PNG，供人工目视复核。
# 退出码 0 全过。

const MAIN_SCENE = preload("res://scenes/Main.tscn")

var _main: Node = null
var _segs: Dictionary = {}
var _vals: Dictionary = {}
var _names: Dictionary = {}
var _states: Dictionary = {}
var _fails: Array[String] = []
var _passes: int = 0
var _shot_dir: String = ""
var _factions: Array = [GameConfig.Faction.BLUE, GameConfig.Faction.RED,
	GameConfig.Faction.GREEN, GameConfig.Faction.YELLOW]


func _initialize() -> void:
	_shot_dir = OS.get_environment("CARDS_OUT")
	if not _shot_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(_shot_dir)
	call_deferred("_run")


func _ok(name: String, detail: String) -> void:
	_passes += 1
	print("[CardState] PASS  %-30s %s" % [name, detail])


func _fail(name: String, detail: String) -> void:
	_fails.append("%s | %s" % [name, detail])
	print("[CardState] FAIL  %-30s %s" % [name, detail])


func _run() -> void:
	_main = MAIN_SCENE.instantiate()
	_main.name = "CardStateProbe"
	get_root().add_child(_main)
	for i in 8:
		await process_frame
	_main.selected_grid_size = 40
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_HIGH
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 1
	_main.selected_save_slot = 5
	_main._start_game(40, true, false)
	for i in 6:
		await process_frame

	_segs = _main._ui_runtime_ref("top_bar_segments", {})
	_vals = _main._ui_runtime_ref("top_bar_labels", {})
	_names = _main._ui_runtime_ref("top_bar_name_labels", {})
	_states = _main._ui_runtime_ref("top_bar_state_labels", {})
	if _segs.size() != 4 or _states.size() != 4:
		print("[CardState] ERROR: refs missing segs=%d states=%d" % [_segs.size(), _states.size()])
		quit(2)
		return

	for fid in _factions:
		var seg: Panel = _segs[fid]
		var track: ColorRect = seg.get_node_or_null("Track")
		if track == null:
			print("[CardState] ERROR: fa%d has no Track" % fid)
			quit(2)
			return

	_check_100()
	await _dump("01_100pct")
	_check_sub_one_percent()
	await _dump("02_sub_one")
	_check_zero_alive()
	await _dump("03_zero_alive")
	_check_zero_eliminated()
	await _dump("04_zero_eliminated")
	_check_no_fake_minimum()
	await _dump("05_one_percent_each")
	_check_track_visible()
	_check_card_anatomy()

	print("[CardState] summary: %d passed, %d failed" % [_passes, _fails.size()])
	if _fails.is_empty():
		print("RESULT: PASS faction cards distinguish 100% / <1% / 0%-alive / eliminated")
		quit(0)
	else:
		for f in _fails:
			print("  - %s" % f)
		print("RESULT: FAIL faction card states")
		quit(1)


func _apply(counts: Dictionary, destroyed: Dictionary) -> void:
	RuntimeHudController.update_top_bar(
		counts, _segs, _vals, _names, _states, destroyed, false)


func _fill_of(fid: int) -> ColorRect:
	return _segs[fid].get_node("Fill") as ColorRect


func _track_w(fid: int) -> float:
	return (_segs[fid].get_node("Track") as ColorRect).size.x


func _text(fid: int) -> String:
	return str((_vals[fid] as Label).text)


func _state(fid: int) -> String:
	return str((_states[fid] as Label).text)


func _check_100() -> void:
	var alive: Dictionary = {}
	for fid in _factions:
		alive[fid] = false
	_apply({GameConfig.Faction.BLUE: 900, GameConfig.Faction.RED: 0,
		GameConfig.Faction.GREEN: 0, GameConfig.Faction.YELLOW: 0}, alive)
	var blue: int = GameConfig.Faction.BLUE
	var ok: bool = _text(blue) == "100%" and _fill_of(blue).visible \
		and is_equal_approx(_fill_of(blue).size.x, _track_w(blue))
	if ok:
		_ok("100 percent", "text=%s fill=%.1f/%.1f" % [_text(blue), _fill_of(blue).size.x, _track_w(blue)])
	else:
		_fail("100 percent", "text=%s fill=%.1f/%.1f visible=%s" % [
			_text(blue), _fill_of(blue).size.x, _track_w(blue), _fill_of(blue).visible])


func _check_sub_one_percent() -> void:
	# 1 cell out of 401 = 0.249%: must read "<1%" and must not be inflated.
	var alive: Dictionary = {}
	for fid in _factions:
		alive[fid] = false
	_apply({GameConfig.Faction.BLUE: 400, GameConfig.Faction.RED: 1,
		GameConfig.Faction.GREEN: 0, GameConfig.Faction.YELLOW: 0}, alive)
	var red: int = GameConfig.Faction.RED
	var track: float = _track_w(red)
	var expect: float = track * (1.0 / 401.0)
	var got: float = _fill_of(red).size.x
	if _text(red) == "<1%" and got <= expect + 0.01 and not _fill_of(red).visible:
		_ok("sub one percent", "text=%s fill=%.3f (expected %.3f) hidden" % [_text(red), got, expect])
	else:
		_fail("sub one percent", "text=%s fill=%.3f expected %.3f visible=%s" % [
			_text(red), got, expect, _fill_of(red).visible])


func _check_zero_alive() -> void:
	var alive: Dictionary = {}
	for fid in _factions:
		alive[fid] = false
	_apply({GameConfig.Faction.BLUE: 400, GameConfig.Faction.RED: 400,
		GameConfig.Faction.GREEN: 200, GameConfig.Faction.YELLOW: 0}, alive)
	var yellow: int = GameConfig.Faction.YELLOW
	var seg: Panel = _segs[yellow]
	if _text(yellow) == "0%" and _fill_of(yellow).size.x == 0.0 \
			and not _fill_of(yellow).visible and _state(yellow) == "炮台存活" \
			and seg.modulate.is_equal_approx(Color(1, 1, 1, 1)):
		_ok("zero but alive", "text=0%% fill=0 state=%s not dimmed" % _state(yellow))
	else:
		_fail("zero but alive", "text=%s fill=%.2f state=%s modulate=%s" % [
			_text(yellow), _fill_of(yellow).size.x, _state(yellow), str(seg.modulate)])


func _check_zero_eliminated() -> void:
	var dead: Dictionary = {}
	for fid in _factions:
		dead[fid] = fid == GameConfig.Faction.YELLOW
	_apply({GameConfig.Faction.BLUE: 400, GameConfig.Faction.RED: 400,
		GameConfig.Faction.GREEN: 200, GameConfig.Faction.YELLOW: 0}, dead)
	var yellow: int = GameConfig.Faction.YELLOW
	var seg: Panel = _segs[yellow]
	var dimmed: bool = seg.modulate.r < 0.95
	if _text(yellow) == "0%" and _state(yellow) == "已淘汰" and dimmed:
		_ok("zero eliminated", "text=0%% state=%s dim=%.2f" % [_state(yellow), seg.modulate.r])
	else:
		_fail("zero eliminated", "text=%s state=%s modulate=%s" % [
			_text(yellow), _state(yellow), str(seg.modulate)])


func _check_no_fake_minimum() -> void:
	# The old code forced segment.width >= 50 and fill.width >= 4. Give every
	# faction exactly 1% of a large pool and require the fill to be 1% of track.
	var alive: Dictionary = {}
	for fid in _factions:
		alive[fid] = false
	_apply({GameConfig.Faction.BLUE: 1, GameConfig.Faction.RED: 1,
		GameConfig.Faction.GREEN: 1, GameConfig.Faction.YELLOW: 97}, alive)
	var red: int = GameConfig.Faction.RED
	var track: float = _track_w(red)
	var expect: float = track * 0.01
	var got: float = _fill_of(red).size.x
	var card_w: float = (_segs[red] as Panel).size.x
	var card_ok: bool = absf(card_w - (_segs[GameConfig.Faction.YELLOW] as Panel).size.x) < 0.01
	if is_equal_approx(got, expect) and card_ok and _text(red) == "1%":
		_ok("no fake minimum", "fill=%.3f == 1%% of %.1f; all cards %.1f wide" % [got, track, card_w])
	else:
		_fail("no fake minimum", "fill=%.3f expected %.3f; card_w=%.1f text=%s" % [
			got, expect, card_w, _text(red)])


# --- V03.2C guards -----------------------------------------------------------
# 这两项是因为一次真实回归而加的：把 Track 从 0.085 压到 0.022（比卡片底还暗），
# 上面五个状态断言全部照旧通过，但实机上空轨道对比度只有 1.04:1，等于不存在。
# 状态对不代表看得见。

func _dump(tag: String) -> void:
	if _shot_dir.is_empty():
		print("[CardState] shot dir not set, skipping %s" % tag)
		return
	await RenderingServer.frame_post_draw
	var tex: ViewportTexture = get_root().get_texture()
	if tex == null:
		print("[CardState] no viewport texture for %s" % tag)
		return
	var img: Image = tex.get_image()
	if img == null:
		print("[CardState] no image for %s" % tag)
		return
	var path: String = "%s/%s.png" % [_shot_dir, tag]
	var err: int = img.save_png(path)
	print("[CardState] shot %s -> %s (err=%d)" % [tag, path, err])


func _linearize(channel: float) -> float:
	if channel <= 0.03928:
		return channel / 12.92
	return pow((channel + 0.055) / 1.055, 2.4)


func _luminance(c: Color) -> float:
	return 0.2126 * _linearize(c.r) + 0.7152 * _linearize(c.g) + 0.0722 * _linearize(c.b)


func _contrast(a: Color, b: Color) -> float:
	var la: float = _luminance(a)
	var lb: float = _luminance(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _over(fg: Color, bg: Color) -> Color:
	return Color(
		fg.r * fg.a + bg.r * (1.0 - fg.a),
		fg.g * fg.a + bg.g * (1.0 - fg.a),
		fg.b * fg.a + bg.b * (1.0 - fg.a))


func _check_track_visible() -> void:
	# 轨道是"槽"，卡片是"面"。槽必须比面亮，否则玩家看到的是面。
	# 底色链路：BarInner -> CardBg(alpha) -> Track(alpha)，忽略 BarInner 自身
	# 0.84 的 alpha（它下面只有顶栏面板，不影响槽/面之间的相对关系）。
	var fid: int = GameConfig.Faction.BLUE
	var seg: Panel = _segs[fid]
	var track: ColorRect = seg.get_node("Track") as ColorRect
	var card: ColorRect = seg.get_node("CardBg") as ColorRect
	var inner: ColorRect = seg.get_parent() as ColorRect
	var base: Color = inner.color if inner != null else Color(0.03, 0.05, 0.09)
	var card_px: Color = _over(Color(card.color, 1.0), base)
	var track_px: Color = _over(track.color, card_px)
	var ratio: float = _contrast(card_px, track_px)
	var lighter: bool = _luminance(track_px) > _luminance(card_px)
	if lighter and ratio >= 1.18:
		_ok("track visible", "track %s vs card %s = %.2f:1" % [
			track_px.to_html(false), card_px.to_html(false), ratio])
	else:
		_fail("track visible", "track %s vs card %s = %.2f:1 lighter=%s (need lighter and >=1.18:1)" % [
			track_px.to_html(false), card_px.to_html(false), ratio, lighter])


func _check_card_anatomy() -> void:
	# 名次行 / 轨道 / 炮台状态三段不得重叠，轨道高 8-10px，宽 = 卡宽-16。
	# 不用 Label.size 判间距：Label 的 size 会被字体最小尺寸撑大，量出来的是
	# 引擎的下限而不是我们的排版意图。这里直接判我们控制的两个事实——轨道
	# 落在卡片中段、上下都留出空档。
	var fid: int = GameConfig.Faction.BLUE
	var seg: Panel = _segs[fid]
	var track: ColorRect = seg.get_node("Track") as ColorRect
	var card_w: float = seg.size.x
	var card_h: float = seg.size.y
	var want_w: float = card_w - 16.0
	var track_top: float = track.position.y
	var track_bottom: float = track.position.y + track.size.y
	var ok_size: bool = absf(track.size.x - want_w) < 0.05 \
		and track.size.y >= 8.0 and track.size.y <= 10.0
	# 上方至少留出一个名字行的高度（>=16），下方至少留出炮台状态行（>=14）。
	var ok_gaps: bool = track_top >= 16.0 and track_bottom <= card_h - 14.0
	if ok_size and ok_gaps:
		_ok("card anatomy", "card %.1fx%.1f track %.1fx%.1f at y %.1f-%.1f" % [
			card_w, card_h, track.size.x, track.size.y, track_top, track_bottom])
	else:
		_fail("card anatomy", "track %.1fx%.1f at y %.1f-%.1f (card %.1fx%.1f, want w %.1f h 8-10, top>=16, bottom<=%.1f)" % [
			track.size.x, track.size.y, track_top, track_bottom, card_w, card_h,
			want_w, card_h - 14.0])
