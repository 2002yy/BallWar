extends Node2D

const FieldOrders = preload("res://scripts/FieldOrders.gd")
const MobilePlay = preload("res://scripts/ui/MobilePlay.gd")
const AllianceCampaign = preload("res://scripts/AllianceCampaign.gd")

# Main orchestration boundary:
# Allowed here:
# - create runtime systems
# - connect signals
# - switch top-level game/menu/pause states
# - delegate to coordinators/controllers/views
# Do not add here:
# - concrete physics behavior
# - concrete draw behavior
# - deep save-field repair
# - specific event effect implementation

const VIEW_W: float = 1120.0
const VIEW_H: float = 720.0

# The layout system below already takes a viewport size everywhere; it was
# simply always handed the 1120x720 design canvas. With stretch mode
# canvas_items + aspect expand the real logical canvas is wider than 1120 on
# any 16:9 window (1280x720 at 1920x1080), so the board stayed centred in a
# 1120 strip and the extra width rendered as empty background.
var _view_size: Vector2 = Vector2(VIEW_W, VIEW_H)


func _resolve_view_size() -> Vector2:
	var real_size: Vector2 = get_viewport_rect().size
	# Never go below the design canvas: the profiles are hand-tuned in absolute
	# pixels and smaller canvases would make panels overlap.
	return Vector2(maxf(VIEW_W, real_size.x), maxf(VIEW_H, real_size.y))


# The board is laid out in a viewport-independent design space and then placed by
# a single uniform transform. Simulation coordinates, cell size, bullet speed and
# collision radii are untouched: only the display transform changes, so a bigger
# screen shows the same match, bigger.
const BOARD_SPACE: Vector2 = Vector2(VIEW_W, VIEW_H)

# G2-B2 lab matches may run shorter than the production menu minimum. This is
# match-local and cleared on cleanup; it never changes the saved preference.
const LAB_TIME_LIMIT_SECONDS: float = 60.0

# G2-C minimal fortress: diagonal pairs keep each faction facing one permanent
# and one breakable wall. Wall IDs are fixed by FortressTerrain's layout.
const FORTRESS_BREAKABLE_WALL_IDS: Array[int] = [2, 3]

const BoardChassisScript = preload("res://scripts/render/BoardChassis.gd")
const FortressLayoutsScript = preload("res://scripts/FortressLayouts.gd")
const ArtStyleScript = preload("res://scripts/render/ArtStyle.gd")
const CommandSkin = preload("res://scripts/ui/CommandSkin.gd")
const AudioManagerScript = preload("res://scripts/AudioManager.gd")
const PresentationEventsScript = preload("res://scripts/presentation/PresentationEvents.gd")

const PlayerView = preload("res://scripts/render/PlayerView.gd")
var player_view: PlayerView
var chamber_layer: CanvasLayer
var board_root: CanvasLayer = null
var board_chassis: Node2D = null
var audio_manager = null
# Single fan-out point from simulation to presentation. Audio subscribes today;
# effects and HUD feedback will subscribe to the same object rather than digging
# into Turret/ControlChamber state.
var presentation_events = null
var battle_fx = null
var battle_fx_enabled := OS.get_environment("BALLWAR_NO_BATTLE_FX") != "1"


func _bind_battle_fx() -> void:
	if not battle_fx_enabled or _headless_fast or _restore_barrier_active or runtime.battlefield == null:
		return
	battle_fx = preload("res://scripts/render/BattleEffects.gd").new()
	runtime.battlefield.add_child(battle_fx)
	battle_fx.setup(self, presentation_events)
	runtime.battlefield.captured.connect(presentation_events.captured.emit)
	for chamber in runtime.chambers.values():
		chamber.peg_contact.connect(presentation_events.peg.emit)
		chamber.gate_hit.connect(presentation_events.gate.emit)
	var entities = runtime.combat_turrets if not runtime.combat_turrets.is_empty() else runtime.turrets
	for turret in entities.values():
		_bind_visual_turret(turret)


# Audio and effects share successful spawns even when drawing is disabled.
func _bind_shot(signal_ref: Signal) -> void:
	if not _headless_fast and not signal_ref.is_connected(presentation_events.shot.emit):
		signal_ref.connect(presentation_events.shot.emit)


func _bind_visual_turret(turret) -> void:
	if battle_fx == null or turret == null or turret.presentation_bound:
		return
	turret.presentation_bound = true
	turret.damaged.connect(_visual_damage.bind(turret))
	turret.destroyed.connect(_visual_destroy.bind(turret))


func _visual_damage(_fid, _amount, turret) -> void:
	presentation_events.structure.emit(&"hit", turret)


func _visual_destroy(_fid, turret) -> void:
	presentation_events.structure.emit(&"destroy", turret)

var _board_layout: Dictionary = {}


func _board_avail_rect(view: Vector2) -> Rect2:
	# V07-0: one shared region contract (top status band, central battlefield
	# region, bottom feedback band) from LayoutCoordinator.
	var region: Rect2 = LayoutCoordinator.board_display_rect(view, is_mobile_layout)
	var side_rect: Rect2 = _player_side_panel_rect(view)
	var field_desk := _field_desk_active()
	if field_desk and _v071_formal_player_ui_active() and not side_rect.has_area():
		# Tall windows need a minimum lane on either side of the live chambers.
		var inset := maxf(148, region.position.x)
		region.position.x = inset
		region.size.x = view.x - 2 * inset
		if _player_side_panel_enabled():
			region.end.y = view.y - (LayoutCoordinator.COURT_BOTTOM if view.y >= 768 else 52.0)
	# V07-1: wide-screen command side panel is reserved without scaling the
	# board down; the field height still drives the fit.
	# Leave the lower arc clear of the command strip at 720p.
	if runtime.formal_mode and runtime.faction_count == 4 and PlayerView.controlled_faction(runtime) >= 0 and not field_desk:
		region.size.y -= 10.0
	if side_rect.size.x > 0.0:
		var right_limit: float = side_rect.position.x - 12.0
		var width: float = maxf(320.0, right_limit - region.position.x)
		region = Rect2(region.position, Vector2(width, region.size.y))
	if _court_dock_active():
		# At 1120 px, cap the base span so even tall windows leave room for
		# the local cabinet, its 10 px inset and the opposing rail.
		var compact := not side_rect.has_area()
		var right := view.x - 245.0 if compact else side_rect.position.x - 134.0
		var left := minf(245.0, right - 704.0) if compact else 160.0
		region.position.x = left
		region.size.x = right - left
	return region


func _field_desk_active() -> bool:
	return runtime.formal_mode and runtime.map_id != MapRules.ROYAL_COURT and not is_mobile_layout \
		and preload("res://scripts/ui/CommandSkin.gd").enabled()


func _court_dock_active() -> bool:
	return not is_mobile_layout and runtime.map_id == MapRules.ROYAL_COURT \
		and is_instance_valid(runtime.battlefield) and runtime.battlefield.court_art_enabled() \
		and runtime.formal_config.get("play_mode") == FormalMatchConfigScript.PLAY_COMMAND


func _v071_formal_player_ui_active() -> bool:
	if not runtime.formal_mode:
		return false
	var play_mode: String = str(runtime.formal_config.get("play_mode", ""))
	return play_mode == FormalMatchConfigScript.PLAY_COMMAND or play_mode == FormalMatchConfigScript.PLAY_SPECTATE


func _player_side_panel_enabled() -> bool:
	if not runtime.formal_mode:
		return false
	if str(runtime.formal_config.get("play_mode", "")) != FormalMatchConfigScript.PLAY_COMMAND:
		return false
	var human: int = int(runtime.human_faction)
	if human < 0 or human >= runtime.faction_count:
		return false
	if runtime.turret_roster != null and runtime.turret_roster.live_ids(human).is_empty():
		return false
	return true


func _player_side_panel_rect(view: Vector2) -> Rect2:
	if not _player_side_panel_enabled() or is_mobile_layout:
		return Rect2()
	# Reserve a permanent command console only when the court can still fit
	# beside it. At 16:9 use the same Details drawer at 720p and 1080p.
	# The roomier court canvas must not switch a 16:9 monitor to the side
	# console merely because the taskbar took some pixels off the height.
	var threshold := 1400.0
	if _court_canvas_base != Vector2i.ZERO:
		threshold *= minf(view.y, 768.0) / 720.0
	if view.x < (threshold if _court_dock_active() else 1240.0):
		return Rect2()
	var physical_h: int = 1080
	if DisplayServer.get_name().to_lower() != "headless":
		physical_h = DisplayServer.window_get_size().y
	if physical_h < 950:
		return Rect2()
	if _field_desk_active() and (view.x < 1500 or view.aspect() < 1.94):
		return Rect2()
	# Keep the campaign notice between the cabinets and the command panel.
	var side_w: float = clampf(view.x - 1010, 270, 294) if _court_dock_active() else 294.0
	var top: float = 92.0
	var bottom: float = view.y - 42.0
	var h: float = bottom - top
	if h < 420.0:
		return Rect2()
	return Rect2(Vector2(view.x - 10.0 - side_w, top), Vector2(side_w, h))


func _hide_chamber_action_buttons() -> bool:
	if not runtime.formal_mode:
		return false
	var play_mode: String = str(runtime.formal_config.get("play_mode", ""))
	return play_mode == FormalMatchConfigScript.PLAY_COMMAND or play_mode == FormalMatchConfigScript.PLAY_SPECTATE


# Bounding box of everything that belongs to the board: battlefield, the four
# chambers and the add-ball buttons. Derived from the real layout, so it stays
# correct for every grid size instead of assuming the 40x40 numbers.
func _board_content_rect(layout: Dictionary) -> Rect2:
	var bf: Rect2 = layout.get("battlefield_rect", Rect2())
	var chamber_size: Vector2 = layout.get("chamber_size", Vector2.ZERO)
	var button_size: Vector2 = layout.get("add_ball_button_size", Vector2.ZERO)
	var lo: Vector2 = bf.position
	var hi: Vector2 = bf.end
	for pos in layout.get("chamber_positions", {}).values():
		lo = Vector2(minf(lo.x, pos.x), minf(lo.y, pos.y))
		hi = Vector2(maxf(hi.x, pos.x + chamber_size.x), maxf(hi.y, pos.y + chamber_size.y))
	if not bool(layout.get("hide_add_ball_buttons", false)):
		for pos in layout.get("add_ball_button_positions", {}).values():
			lo = Vector2(minf(lo.x, pos.x), minf(lo.y, pos.y))
			hi = Vector2(maxf(hi.x, pos.x + button_size.x), maxf(hi.y, pos.y + button_size.y))
	return Rect2(lo, hi - lo)


func _fit_scale(avail: Rect2, content: Rect2) -> float:
	if content.size.x <= 1.0 or content.size.y <= 1.0:
		return 1.0
	return minf(avail.size.x / content.size.x, avail.size.y / content.size.y)


# V07-0: the board display transform is fitted directly into the central
# battlefield region (not normalised against a fixed 1120x720 baseline and not
# capped at "1.0 at design size"). Display-only: simulation coordinates, logical
# cell_size, bullet speeds, collision and RNG are untouched.
func _board_transform(layout: Dictionary = {}) -> Transform2D:
	var src: Dictionary = layout if not layout.is_empty() else _board_layout
	var content: Rect2 = _board_content_rect(src)
	var raw: float = _fit_scale(_board_avail_rect(_view_size), content)
	var s: float = clampf(raw, 0.35, 1.45)
	# Test-only override, used by the display-scale invariance regression.
	var forced: String = OS.get_environment("BALLWAR_BOARD_SCALE").strip_edges()
	if forced != "":
		s = clampf(float(forced), 0.5, 3.0)
	var avail: Rect2 = _board_avail_rect(_view_size)
	var origin: Vector2 = avail.position + (avail.size - content.size * s) * 0.5 - content.position * s
	return Transform2D(0.0, Vector2(s, s), 0.0, origin)


func _board_screen_rect() -> Rect2:
	var xf: Transform2D = _board_transform()
	var bf: Rect2 = _board_layout.get("battlefield_rect", Rect2())
	return Rect2(xf * bf.position, bf.size * xf.get_scale().x)


func _chamber_screen_rects() -> Array:
	if runtime.current_layout.has("court_cabinets"):
		return runtime.current_layout.court_cabinets.values()
	var xf: Transform2D = _board_transform()
	var out: Array = []
	var size: Vector2 = _board_layout.get("chamber_size", Vector2.ZERO)
	for pos in _board_layout.get("chamber_positions", {}).values():
		out.append(Rect2(xf * pos, size * xf.get_scale().x))
	return out


func _court_right_edge() -> float:
	var edge := 0.0
	for r in runtime.current_layout.court_cabinets.values():
		edge = maxf(edge, r.end.x)
	return edge


# Reserve a column for campaign notices beside the three right cabinets.
# Its left edge follows the real rail even when the wide console is open.
func _court_notice_rect() -> Rect2:
	if not runtime.current_layout.has("court_cabinets"):
		return Rect2()
	var x := _court_right_edge() + 4
	var panel := _player_side_panel_rect(_view_size)
	var end := _view_size.x if not panel.has_area() else panel.position.x
	return Rect2(x, 93, clampf(end - x - 4, 120, 196), _view_size.y - 145)


func _court_frame(base: Transform2D) -> Rect2:
	var square: Rect2 = base * _board_layout.battlefield_rect
	if not _court_dock_active() or not OS.get_environment("BALLWAR_BOARD_SCALE").is_empty():
		return square
	# Fit the flat-top hexagon between the cabinet rails. On the 72-cell
	# court the stepped outline fills just under 89% of the square's height.
	var panel := _player_side_panel_rect(_view_size)
	var compact := not panel.has_area()
	var right := _view_size.x - 234 if compact else panel.position.x - 129
	var rail: float = _board_layout.chamber_size.x * base.get_scale().x * 1.2 + 4
	var a := maxf(0, square.position.x - rail - 158)
	var b := maxf(0, right - square.end.x - rail)
	var top := LayoutCoordinator.COURT_TOP if compact else 96.0
	var bottom := _view_size.y - (LayoutCoordinator.COURT_BOTTOM if compact else 45.0)
	var height_limit := (bottom - top) / 0.89
	var target := minf(square.size.x * 1.20, height_limit)
	var extra := clampf(target - square.size.x, 0, a + b)
	var left := clampf(extra * 0.5, extra - b, a)
	var frame := square.grow_individual(left, extra * 0.5, extra - left, extra * 0.5)
	frame.position.y = (top + bottom - frame.size.y) * 0.5
	return frame


func _fit_court_cabinets(xf: Transform2D) -> void:
	if runtime.map_id != MapRules.ROYAL_COURT or not is_instance_valid(runtime.battlefield) or runtime.chambers.size() != 7:
		return
	var layout: Dictionary = runtime.current_layout
	var slots := {}
	var size: Vector2 = _board_layout.chamber_size * xf.get_scale().x
	for id in _board_layout.chamber_positions:
		slots[id] = Rect2(xf * _board_layout.chamber_positions[id], size)
	var cabinets := {}
	if _court_dock_active():
		cabinets = PlayerView.court_cabinets(slots, runtime.human_faction, _view_size)
	var docked := not cabinets.is_empty()
	# Only this layout has the six live opponents alongside the board.
	layout["court_strip"] = docked and not _player_side_panel_rect(_view_size).has_area()
	if not docked:
		layout.erase("court_cabinets")
		layout.erase("court_column")
		cabinets = slots
	else:
		var frame := _court_frame(xf)
		var square: Rect2 = xf * _board_layout.battlefield_rect
		var rail_start := INF
		for id in cabinets:
			if id != runtime.human_faction:
				var r: Rect2 = cabinets[id]
				r.position.x += frame.position.x - square.position.x if r.end.x < square.get_center().x else frame.end.x - square.end.x
				rail_start = minf(rail_start, r.position.x)
				cabinets[id] = r
		var own: Rect2 = cabinets[runtime.human_faction]
		var inset := LayoutCoordinator.COURT_SIDE
		var column_width := minf(LayoutCoordinator.COURT_COLUMN_WIDTH, floorf(rail_start) - inset - 8)
		# Follow the left rail, yielding the gap before narrowing the column.
		inset = maxf(inset, floorf(rail_start) - LayoutCoordinator.COURT_RAIL_GAP - column_width)
		own.position.x = roundf(inset + (column_width - own.size.x) * 0.5)
		var column_y := LayoutCoordinator.COURT_COLUMN_TOP
		own.position.y = column_y + 66
		cabinets[runtime.human_faction] = own
		layout["court_cabinets"] = cabinets
		var bottom := LayoutCoordinator.COURT_BOTTOM if layout.court_strip else 48.0
		layout["court_column"] = Rect2(inset, column_y, column_width, _view_size.y - column_y - bottom)
	var inverse := xf.affine_inverse()
	for id in cabinets:
		var rect: Rect2 = cabinets[id]
		var ch = runtime.chambers[id]
		layout.chamber_positions[id] = rect.position
		ch.position = inverse * rect.position if docked else _board_layout.chamber_positions[id]
		ch.scale = Vector2.ONE * (rect.size.x / size.x * chamber_scale)
		ch.queue_redraw()
	# A paused comparison must move existing peg flashes with their cabinet.
	if is_instance_valid(battle_fx):
		battle_fx.queue_redraw()


func _apply_board_transform() -> void:
	if board_root == null or not is_instance_valid(board_root):
		return
	var xf: Transform2D = _board_transform()
	if chamber_layer != null:
		chamber_layer.transform = xf
		_fit_court_cabinets(xf)
	board_root.transform = _arena_transform(xf)
	if is_instance_valid(runtime.event_view) and runtime.event_view.has_method("setup"):
		runtime.event_view.setup(_view_size, runtime.current_layout, is_mobile_layout)
	if player_view != null:
		player_view.queue_redraw()


func _display_turret_positions(base: Transform2D) -> Dictionary:
	var xf := _arena_transform(base)
	var positions := {}
	if player_view != null:
		for f in runtime.turrets:
			positions[f] = xf * runtime.turrets[f].global_position
	else:
		for f in _board_layout.get("turret_positions", {}):
			positions[f] = xf * _board_layout.turret_positions[f]
	return positions


func _arena_transform(base: Transform2D) -> Transform2D:
	if player_view == null:
		return base
	var center: Vector2 = _board_layout.battlefield_rect.get_center()
	var angle := player_view.angle
	# The court hexagon leaves room inside its square board. Enlarge only
	# the playfield, keeping the six cabinets and hit testing on their layers.
	if not _court_dock_active():
		return base * Transform2D(angle, center - center.rotated(angle))
	var frame := _court_frame(base)
	var scale_factor: float = frame.size.x / _board_layout.battlefield_rect.size.x
	return Transform2D(angle, Vector2.ONE * scale_factor, 0.0, frame.get_center() - center.rotated(angle) * scale_factor)


func _sync_player_view() -> void:
	var f := PlayerView.controlled_faction(runtime)
	if player_view == null:
		player_view = PlayerView.new()
		player_view.name = "PlayerView"
		board_root.add_child(player_view)
	var field: Battlefield = runtime.battlefield
	var angle := 0.0
	# The active representative may become an auxiliary after a defeat.
	# Keep the original primary anchor even when loading that later state.
	var primary = runtime.turret_roster.entity(f + 1) if f >= 0 else null
	if is_instance_valid(primary):
		var offset: Vector2 = primary.global_position - _board_layout.battlefield_rect.get_center()
		angle = PlayerView.camera_angle(offset, field.shape_id == "")
		if runtime.map_id == MapRules.ROYAL_COURT and f == 0:
			angle = -PI / 6.0 # Flat top, like all six outer seats.
	player_view.bind(runtime, f, angle, battle_fx_enabled)
	# Lab controllers may have changed since start, including across a save.
	if runtime.formal_config.get("play_mode") == FormalMatchConfigScript.PLAY_LAB:
		_apply_view_size(_view_size)
		for id in runtime.chambers:
			runtime.chambers[id].position = _board_layout.chamber_positions[id]
	runtime.current_layout["turret_positions"] = _display_turret_positions(_board_transform())
	field.local_player = f
	field.queue_redraw()
	if audio_manager != null:
		audio_manager.local_player = f
	_apply_board_transform()


func _confirm_player_action(f: int, actor: int, label: String) -> void:
	if player_view == null or player_view.faction != f or actor != int(FactionAIState.Controller.HUMAN):
		return
	player_view.confirm(label)
	if audio_manager != null:
		audio_manager.play("command")


const DevSpeedPanelScript = preload("res://scripts/DevSpeedPanel.gd")
const ReserveLabPanelScript = preload("res://scripts/ReserveLabPanel.gd")
const ConstructionLabPanelScript = preload("res://scripts/ConstructionLabPanel.gd")
const DevelopmentLabPanelScript = preload("res://scripts/DevelopmentLabPanel.gd")
const PlayerCommandPanelScript = preload("res://scripts/PlayerCommandPanel.gd")
const ConstructionPreviewScript = preload("res://scripts/ConstructionPreview.gd")
const IsolatedUserProfile = preload("res://scripts/IsolatedUserProfile.gd")
const LEGACY_SAVE_PATH: String = "user://ballwar_save.json"
const LEGACY_SLOT_SAVE_PATH_TEMPLATE: String = "user://ballwar_save_slot_%d.json"
const SAVE_PATH_TEMPLATE: String = "user://ballwar_save_slot_%d.save"
const SAVE_SLOT_COUNT: int = 5
const MENU_PREF_PATH: String = "user://menu_preferences.json"
const GameRuntimeContextScript = preload("res://scripts/GameRuntimeContext.gd")
const BattleTelemetryScript = preload("res://scripts/BattleTelemetry.gd")
const BattleSnapshotScript = preload("res://scripts/BattleSnapshot.gd")
const FactionAIStateScript = preload("res://scripts/FactionAIState.gd")
const FactionAIPlannerScript = preload("res://scripts/FactionAIPlanner.gd")
const BulletRestoreQueueScript = preload("res://scripts/BulletRestoreQueue.gd")
const StartMenuScene = preload("res://scenes/ui/StartMenu.tscn")
const GameHUDScene = preload("res://scenes/ui/GameHUD.tscn")
const EventRouletteScene = preload("res://scenes/ui/EventRouletteView.tscn")
const FormalPlaySetupPanelScript = preload("res://scripts/FormalPlaySetupPanel.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const GlobalPhaseEventScript = preload("res://scripts/GlobalPhaseEvent.gd")
const CentralCollapseEventScript = preload("res://scripts/CentralCollapseEvent.gd")
const GravityFieldScript = preload("res://scripts/GravityField.gd")
const GravityFieldHintScript = preload("res://scripts/GravityFieldHint.gd")
const LocalGravitySystemScript = preload("res://scripts/LocalGravitySystem.gd")
const LocalGravityRendererScript = preload("res://scripts/LocalGravityRenderer.gd")
const WarReviewRecorderScript = preload("res://scripts/WarReviewRecorder.gd")
const WarReviewSummaryScript = preload("res://scripts/WarReviewSummary.gd")
const WarReviewPageScript = preload("res://scripts/WarReviewPage.gd")

var runtime = GameRuntimeContextScript.new()
var current_score_counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
var is_mobile_layout: bool = false
var player_settings: Dictionary = {}
signal court_surface_changed(mode: int)
var menu_layer
var game_layer
var _formal_setup_panel = null
var _player_command_panel = null
var first_siege = null
const Bounty = preload("res://scripts/CourtBounty.gd")
var court_trial = null
var _window_pixel_size: Vector2i = Vector2i.ZERO
var _court_canvas_base := Vector2i.ZERO
var _background_rect: ColorRect = null
var selected_grid_size: int = 40
var selected_palette_name: String = "默认随机"
var selected_quality_name: String = GameConfig.QUALITY_MEDIUM
var selected_game_mode_name: String = GameConfig.GAME_MODE_BASIC
var selected_time_limit_minutes: int = GameConfig.DEFAULT_TIMED_MODE_MINUTES
var selected_save_slot: int = 1
var game_elapsed_time: float = 0.0
# G5-A1 authority tick: one unit per completed normal simulation step. It is
# independent of the debug speed panel, wall clock, FPS and render frames.
const Royal = preload("res://scripts/RoyalCourt.gd")
const CourtBuild = preload("res://scripts/CourtBuild.gd")
const Contest = preload("res://scripts/Contest.gd")
var match_tick: int = 0
# G5-D1: true while restoring, so imported history is not recorded twice.
var _war_review_suppress: bool = false
# G5-D2: read-only review overlay. It is a view, never a second authority.
var _war_review_page = null
var _war_review_layer = null
var _war_review_paused_before: bool = false
var _gravity_hint = null
# G5-A2: last decision round, for logs and tests. No node references.
var last_ai_round: Dictionary = {}
# G5-A3 experiment timing, in microseconds. Presentation only; never saved.
var last_ai_plan_us: int = 0
var last_ai_commit_us: int = 0
var last_site_query_us: int = 0
var last_blast_query_us: int = 0
var is_game_over: bool = false
# G4-B telemetry only; never saved and never part of the simulation hash.
var reserve_diverted_total: int = 0
var reserve_queued_total: int = 0
# G4-C construction placement state (debug lab only).
var _construction_faction: int = -1
var _construction_preview: ConstructionPreview = null
var _construction_touch_cell: Vector2i = Vector2i(-1, -1)
# D2 local gravity placement targeting (human skill mode: select then click board).
var _local_gravity_target_faction: int = -1
var _local_gravity_renderer = null

# Negative keeps the historical behavior (time-based randomization).
# A non-negative value starts each new match with the same random streams.
var match_seed: int = -1
var _continue_match_seed: int = -1
var _continue_random_states: Array = []

var menu_title_label
var menu_start_button
var menu_continue_button
var menu_status_label
var pending_menu_status_message: String = ""
var ui_time: float = 0.0
# Set by the headless verification runner (env BALLWAR_HEADLESS_FAST=1): skip
# presentation-only _process work while keeping the simulation identical.
var _headless_fast: bool = false
var chamber_scale: float = 1.0
var bullet_restore_queue = BulletRestoreQueueScript.new()
var perf_debug_update_timer: float = 0.0
var hud_meta_update_timer: float = 0.0
var win_check_timer: float = 0.0
var _restore_barrier_active: bool = false
var _restore_barrier_lift_pending: bool = false
var _restore_barrier_previous_mode: int = Node.PROCESS_MODE_PAUSABLE
# 延迟解除必须绑定发起恢复的那一局：排队中的回调不能解冻下一局。
var _restore_barrier_token: int = 0
var _restore_barrier_layer_id: int = 0
# 诊断用：本批恢复实际跨了几批、建了多少发，供长局与跨画质验收记录。
var restore_batches_completed: int = 0
var restore_bullets_created: int = 0
var dev_speed = null
const PERF_DEBUG_UPDATE_INTERVAL: float = 0.25
const HUD_META_UPDATE_INTERVAL: float = 0.25

func _battlefield_total_cells() -> int:
	if runtime.battlefield != null and is_instance_valid(runtime.battlefield) and runtime.battlefield.has_method("total_cells"):
		return int(runtime.battlefield.total_cells())
	return _runtime_grid_size() * _runtime_grid_size()


func _runtime_grid_size() -> int:
	return int(runtime.current_config.get("grid_size", selected_grid_size))

func _hud_ref(key: String, default_value = null):
	return runtime.hud_ref(key, default_value)

func _set_hud_ref(key: String, value) -> void:
	runtime.set_hud_ref(key, value)

func _ui_runtime_ref(key: String, default_value = null):
	return runtime.ui_runtime_ref(key, default_value)

func _set_ui_runtime_ref(key: String, value) -> void:
	runtime.set_ui_runtime_ref(key, value)

func _build_runtime_layout(grid_size: int) -> Dictionary:
	var layout: Dictionary = LayoutProfiles.get_profile(grid_size).duplicate(true)
	layout.merge(LayoutCoordinator.calculate_layout(grid_size, _view_size, is_mobile_layout, runtime.faction_count, runtime.map_id), true)
	if _field_desk_active():
		layout["field_edge"] = clampf(floorf((_view_size.x - 1120) * 0.26) + 14, 14, 72)
	# V07-0: board-space layout is uniform-scaled by the board display transform.
	# Everything that lives on the un-scaled UI layers (HUD, add-ball buttons,
	# event log, chassis, roulette) consumes screen-space geometry derived from
	# that same transform, so HUD collision avoidance cannot drift from the
	# actual drawn chambers/buttons when the board grows.
	if not _board_layout.is_empty():
		var xf: Transform2D = _board_transform(_board_layout)
		var scale_x: float = xf.get_scale().x
		var bf: Rect2 = _board_layout.get("battlefield_rect", Rect2())
		layout["battlefield_rect"] = Rect2(xf * bf.position, bf.size * scale_x)
		var chambers := {}
		for fid in _board_layout.get("chamber_positions", {}).keys():
			chambers[fid] = xf * Vector2(_board_layout["chamber_positions"][fid])
		layout["chamber_positions"] = chambers
		var chamber_size: Vector2 = _board_layout.get("chamber_size", Vector2.ZERO) * scale_x
		layout["chamber_size"] = chamber_size
		var moved := {}
		for fid in _board_layout.get("add_ball_button_positions", {}).keys():
			moved[fid] = xf * Vector2(_board_layout["add_ball_button_positions"][fid])
		layout["add_ball_button_positions"] = moved
		layout["add_ball_positions"] = moved
		var button_size: Vector2 = _board_layout.get("add_ball_button_size", Vector2.ZERO) * scale_x
		layout["add_ball_button_size"] = button_size
		layout["turret_positions"] = _display_turret_positions(xf)
		# Action buttons adapt to the transformed board extent: vertical right
		# rail when it fits, compact top-band row on narrow 16:10/4:3 views.
		var content_rect: Rect2 = _board_content_rect(layout)
		var top_panel_w: float = float(layout.get("top_panel_w", 710.0))
		if runtime.faction_count > 6:
			top_panel_w = maxf(top_panel_w, 780.0)
		# (Top-band action row is computed against the transformed board content;
		#  it sits in the free right margin beside the centered top panel.)
		if is_mobile_layout:
			top_panel_w = minf(top_panel_w, 660.0)
		var side_choice: Dictionary = LayoutCoordinator.choose_side_buttons(_view_size, content_rect, is_mobile_layout, top_panel_w)
		layout["side_button_size"] = side_choice["size"]
		layout["side_button_positions"] = side_choice["positions"]
		layout["hud_positions"] = LayoutCoordinator.recalculate_hud_positions(
			_view_size, layout, is_mobile_layout, chambers, chamber_size, moved, button_size
		)
		layout["regions"] = LayoutCoordinator.calculate_regions(
			_view_size, is_mobile_layout, layout["hud_positions"], chambers, chamber_size,
			moved, button_size, layout.get("side_button_positions", {}), layout.get("side_button_size", Vector2.ZERO)
		)
		if _player_side_panel_rect(_view_size).size.x > 0.0:
			layout["regions"]["battlefield_region_rect"] = _board_avail_rect(_view_size)
	return layout


func _build_board_layout(grid_size: int) -> Dictionary:
	# Deliberately the design canvas: the board must not re-flow when the window
	# changes, only scale as one piece. Same function, different space - this is
	# not a second layout system.
	var layout: Dictionary = LayoutProfiles.get_profile(grid_size).duplicate(true)
	layout.merge(LayoutCoordinator.calculate_layout(grid_size, BOARD_SPACE, is_mobile_layout, runtime.faction_count, runtime.map_id), true)
	PlayerView.orient_slots(layout, runtime)
	layout["hide_add_ball_buttons"] = _hide_chamber_action_buttons()
	if _field_desk_active():
		layout["field_desk"] = true
	return layout

func _sync_runtime_context(grid_size: int) -> void:
	_board_layout = _build_board_layout(grid_size)
	runtime.set_layout(_build_runtime_layout(grid_size))
	runtime.set_config({
		"grid_size": grid_size,
		"palette_name": selected_palette_name,
		"quality_name": selected_quality_name,
		"game_mode_name": selected_game_mode_name,
		"time_limit_minutes": selected_time_limit_minutes,
		"save_slot": selected_save_slot,
	})

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_headless_fast = OS.get_environment("BALLWAR_HEADLESS_FAST") == "1"
	if "--ballwar-dev-speed" in OS.get_cmdline_user_args():
		if not IsolatedUserProfile.is_fresh("BALLWAR_DEV_TOKEN", ".ballwar-dev-speed"):
			printerr("[DEV-SPEED] Launch using tools/start_dev_speed.ps1 with a fresh profile.")
			get_tree().quit(5)
			return
		dev_speed = DevSpeedPanelScript.new()
		add_child(dev_speed)
		dev_speed.setup(self)
		dev_speed.clock.step_completed.connect(_flush_battle_view)
	player_settings = PlayerSettingsStore.load_settings()
	_apply_effect_setting()
	DisplaySettings.apply(player_settings)
	# V07-0: real desktop launches default to maximized and honour an explicit
	# saved display mode; headless/test/probe runs are skipped inside.
	DisplaySettings.apply_window_mode(player_settings)
	_window_pixel_size = get_window().size if get_window() != null else Vector2i.ZERO
	_view_size = _resolve_view_size()
	is_mobile_layout = _detect_mobile_layout()
	if is_mobile_layout:
		get_tree().quit_on_go_back = false
		RenderingServer.set_default_clear_color(Color("#08111c"))
		MobilePlay.refit(self)
	presentation_events = PresentationEventsScript.new()
	audio_manager = AudioManagerScript.new()
	audio_manager.name = "AudioManager"
	add_child(audio_manager)
	audio_manager.bind_presentation(presentation_events)
	if get_tree().current_scene == self and OS.has_feature("pc") and DisplayServer.get_name() != "headless":
		bind_desktop_close()
	_apply_audio_settings()
	_apply_performance_setting()
	_load_menu_preferences()
	_create_background()
	_create_start_menu()
	var size_cb: Callable = Callable(self, "_on_viewport_resized")
	if not get_viewport().size_changed.is_connected(size_cb):
		get_viewport().size_changed.connect(size_cb)


# Live resize. The board itself needs nothing but a new transform: its layout is
# viewport-independent by construction, so chambers, turrets and add-ball anchors
# all keep their relative positions for free. Only the screen-space pieces have to
# be re-applied: the chassis, the HUD, and the add-ball buttons (which live on
# their own CanvasLayer and therefore do not inherit board_root's transform).
func _on_viewport_resized() -> void:
	if _court_canvas_base != Vector2i.ZERO:
		_fit_court_canvas()
	if is_mobile_layout:
		MobilePlay.refit(self)
	var new_size: Vector2 = _resolve_view_size()
	var new_pixels: Vector2i = get_window().size if get_window() != null else Vector2i.ZERO
	if new_size.is_equal_approx(_view_size) and new_pixels == _window_pixel_size:
		return
	_window_pixel_size = new_pixels
	_apply_view_size(new_size)


# Single live-layout application path for real viewport resize, maximize and
# display-mode switches. Also directly callable by headless geometry tests.
func _apply_view_size(new_size: Vector2) -> void:
	_view_size = new_size
	is_mobile_layout = _detect_mobile_layout()
	if _background_rect != null and is_instance_valid(_background_rect):
		_background_rect.size = _view_size
	# Menu / formal setup are screen-space CanvasLayers: refit in place so the
	# selected page, options and signal connections survive a live resize.
	if menu_layer != null and is_instance_valid(menu_layer) and menu_layer.has_method("refit") \
			and (game_layer == null or not is_instance_valid(game_layer)):
		var menu_layout: Dictionary = _build_runtime_layout(LayoutProfiles.sanitize_grid_size(selected_grid_size))
		menu_layer.refit(_view_size, menu_layout, _get_save_slot_summaries())
	if _formal_setup_panel != null and is_instance_valid(_formal_setup_panel):
		if _formal_setup_panel.has_method("refit"):
			_formal_setup_panel.refit(_view_size)
	if game_layer == null or not is_instance_valid(game_layer):
		return
	_sync_runtime_context(_runtime_grid_size())
	_apply_board_transform()
	_refresh_chassis()
	var hud_canvas = _hud_ref("ui_canvas")
	if hud_canvas != null and is_instance_valid(hud_canvas) and hud_canvas.has_method("setup_static"):
		hud_canvas.setup_static(self, _view_size, runtime.current_layout, is_mobile_layout)
		# _layout_top_bar_segments resets default card names; restore custom map
		# names, statuses and own/observed highlights after every layout pass.
		_on_scores_changed(current_score_counts)
	# V07-0: update add-ball buttons in place. Recreating the CanvasLayer on
	# every resize left the old nodes alive until the end of the frame (duplicate
	# visuals/flicker) and re-ran signal wiring; in-place layout keeps identity,
	# pressed connections and button status while moving/resizing hit areas.
	var buttons: Dictionary = _ui_runtime_ref("add_ball_buttons", {})
	if not buttons.is_empty():
		var new_base: Dictionary = GameHudView.update_control_button_layout(buttons, runtime.current_layout)
		_set_ui_runtime_ref("add_ball_button_base_positions", new_base)
		_apply_chamber_action_button_visibility(buttons)
		for faction_id in buttons.keys():
			_refresh_add_ball_button(int(faction_id))
	else:
		var stale = game_layer.get_node_or_null("ControlButtons")
		if stale != null and is_instance_valid(stale):
			stale.queue_free()
		_create_control_buttons()
	for panel_name in ["DevelopmentLabPanel", "FormalMatchPanel", "PlayerCommandPanel"]:
		var cmd_panel = game_layer.get_node_or_null(panel_name)
		if cmd_panel != null and is_instance_valid(cmd_panel) and cmd_panel.has_method("refit"):
			cmd_panel.refit(_view_size)
	var war_review_page = _war_review_page
	if war_review_page != null and is_instance_valid(war_review_page) and war_review_page.has_method("refit"):
		war_review_page.refit(_view_size)


func _physics_process(_delta: float) -> void:
	if first_siege != null and first_siege.waiting(self):
		return
	# Observation runs on the boundary of the tick that already completed: Main
	# is processed before its children, so at this point the world is exactly the
	# state produced by `match_tick` steps. See _observe_battle_tick().
	if battle_fx == null and game_layer != null:
		_bind_battle_fx()
	_observe_battle_tick()
	if not _restore_barrier_active and not is_game_over and not get_tree().paused:
		if runtime.phase_event != null:
			var phase_flags_before: Array = _phase_event_flags() if runtime.war_review != null else []
			runtime.phase_event.tick(match_tick)
			if runtime.war_review != null:
				var phase_flags_after: Array = _phase_event_flags()
				if not bool(phase_flags_before[0]) and bool(phase_flags_after[0]):
					_war_review_record("event_preview", -1, "industrialization", 0, {"event": "industrialization"})
				if not bool(phase_flags_before[1]) and bool(phase_flags_after[1]):
					_war_review_record("event_apply", -1, "industrialization", 0, {"event": "industrialization"})
				_war_review_industrialization_rewards(match_tick)
		if runtime.central_collapse != null:
			_tick_central_collapse(match_tick)
		if runtime.gravity_field != null:
			_tick_gravity_lens(match_tick)
	_run_ai_decision_round()
	if dev_speed != null:
		dev_speed.before_simulation_step()
	if _restore_barrier_active:
		_run_restore_barrier_frame()
		return
	if GameStateCoordinator.should_process_restore_queue(get_tree(), is_game_over, bullet_restore_queue.pending_count()):
		_restore_barrier_token += 1
		_restore_barrier_layer_id = game_layer.get_instance_id() if game_layer != null and is_instance_valid(game_layer) else 0
		_restore_barrier_active = true
		_restore_barrier_previous_mode = game_layer.process_mode if game_layer != null and is_instance_valid(game_layer) else Node.PROCESS_MODE_PAUSABLE
		_run_restore_barrier_frame()
		return

	if not GameStateCoordinator.should_advance_gameplay(get_tree(), game_layer, is_game_over):
		return
	game_elapsed_time += MatchClock.STEP_SECONDS
	match_tick += 1
	if dev_speed != null:
		dev_speed.clock.ticks += 1
	# F2: flood emission runs on the same tick as the simulation, before the
	# children (turrets/bullets) process it, so the order is deterministic.
	if runtime.fire_system != null:
		runtime.fire_system.tick(MatchClock.STEP_SECONDS, self)
	# D1 same-tick contract (deterministic order):
	#   1. AI decisions for the upcoming tick run before match_tick increments;
	#      AI diplomacy commits immediately and applies to the tick below.
	#   2. At tick start _tick_diplomacy commits expiry, protection expiry and
	#      two-survivor forced dissolution before any child physics.
	#   3. Child physics resolves turret firing and bullet hits in tree order;
	#      each hit reads the current relations. Turret destruction eliminates
	#      its faction immediately in _on_turret_destroyed (alliance/pending
	#      cleared + final-two rule enforced), so later collisions in the same
	#      tick see the cleared relation. This is the only mid-tick change.
	#   4. Manual/UI/script diplomacy calls run between physics steps and take
	#      effect for every subsequent call/tick; they never interleave into the
	#      child physics loop.
	_tick_diplomacy()
	# D2: local gravity fields expire at tick start before children step; inside
	# Bullet.step_tick the fixed gravity order is global lens first, then the
	# owner's local field (own normal/aggregated shells only), then movement.
	_tick_local_gravity()
	for chamber in runtime.chambers.values():
		if is_instance_valid(chamber):
			chamber.set_game_elapsed_time(game_elapsed_time)

	win_check_timer -= MatchClock.STEP_SECONDS
	if win_check_timer <= 0.0:
		win_check_timer = HUD_META_UPDATE_INTERVAL
		_check_winner()

func _process(delta: float) -> void:
	# Headless verification runs skip presentation-only work (HUD text, FPS
	# label, menu animations). The physics tick, AI decisions, telemetry that AI
	# reads, collision and RNG stay exactly the same as the windowed game.
	if _headless_fast:
		return
	ui_time += delta
	perf_debug_update_timer -= delta
	if perf_debug_update_timer <= 0.0:
		perf_debug_update_timer = PERF_DEBUG_UPDATE_INTERVAL
		var fps_label = _hud_ref("fps_label")
		if fps_label != null and is_instance_valid(fps_label):
			fps_label.text = RuntimeHudController.get_perf_debug_text(runtime.bullet_pool, runtime.battlefield, _runtime_grid_size(), runtime.turrets)

	hud_meta_update_timer -= delta
	if hud_meta_update_timer <= 0.0:
		hud_meta_update_timer = HUD_META_UPDATE_INTERVAL
		_update_battle_meta()

	UIAnimationController.animate_battle_titles(
		ui_time,
		_hud_ref("game_title_label"),
		_hud_ref("winner_label")
	)
	UIAnimationController.animate_add_ball_buttons(
		get_tree().paused,
		_ui_runtime_ref("add_ball_buttons", {}),
		_ui_runtime_ref("add_ball_button_base_positions", {}),
		ui_time
	)

func _notification(what: int) -> void:
	if not is_mobile_layout or not is_node_ready() or not is_inside_tree():
		return
	match what:
		NOTIFICATION_WM_GO_BACK_REQUEST:
			MobilePlay.back(self)
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT:
			MobilePlay.suspend_match(self)
		NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN:
			_on_viewport_resized.call_deferred()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and (event.canceled or event.index != 0):
		return
	if _handle_local_gravity_targeting_input(event):
		return
	if _construction_faction >= 0 and not get_tree().paused and not is_game_over:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			_cancel_construction_placement()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
			_update_construction_preview(_construction_cell_at(event.position))
			return
		if event is InputEventMouseButton and event.pressed and event.device != InputEvent.DEVICE_ID_EMULATION:
			if event.button_index == MOUSE_BUTTON_RIGHT:
				_cancel_construction_placement()
			elif event.button_index == MOUSE_BUTTON_LEFT:
				_confirm_construction_placement(_construction_cell_at(event.position))
			else:
				return
			get_viewport().set_input_as_handled()
			return
		if event is InputEventScreenTouch and event.pressed and event.device != InputEvent.DEVICE_ID_EMULATION:
			var cell := _construction_cell_at(event.position)
			if cell == _construction_touch_cell:
				_confirm_construction_placement(cell)
			else:
				_construction_touch_cell = cell
				_update_construction_preview(cell)
			get_viewport().set_input_as_handled()
			return
	if is_instance_valid(_player_command_panel) and _player_command_panel.field_orders.handle(event):
		get_viewport().set_input_as_handled()
		return
	if not event is InputEventKey:
		return
	if not OS.is_debug_build():
		return
	var key_event: InputEventKey = event
	if not key_event.pressed or key_event.echo:
		return
	if key_event.keycode == KEY_F10 and menu_layer != null and is_instance_valid(menu_layer):
		# Debug-only G4-B entry; no new menu button, so the accepted menu
		# geometry stays untouched.
		if start_reserve_lab(int(selected_grid_size)):
			get_viewport().set_input_as_handled()
	elif key_event.keycode == KEY_F11 and menu_layer != null and is_instance_valid(menu_layer):
		# Debug-only G4-C entry.
		if start_construction_lab(int(selected_grid_size)):
			get_viewport().set_input_as_handled()
	elif key_event.keycode == KEY_F12 and menu_layer != null and is_instance_valid(menu_layer):
		# Debug-only G4-D combined development entry.
		if start_development_lab(int(selected_grid_size)):
			get_viewport().set_input_as_handled()


func _detect_mobile_layout() -> bool:
	# V07-0: mobile layout is selected by actual device platform only. Low
	# resolution desktops (1280x720, 1366x768, small VM displays) must use the
	# compact desktop layout, not the touch layout.
	return OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios")

func _toggle_settings_panel() -> void:
	var settings_panel = _hud_ref("settings_panel")
	if settings_panel == null or not is_instance_valid(settings_panel):
		return
	if settings_panel.visible:
		if settings_panel.has_method("hide_panel"):
			settings_panel.hide_panel()
		else:
			settings_panel.visible = false
		return

	settings_panel.show_panel()

func _create_background() -> void:
	var background = ColorRect.new()
	background.name = "MainBackground"
	background.color = Color(0.086, 0.118, 0.153)
	background.size = _view_size
	# A full-rect Control stops GUI input by default, which also keeps board
	# clicks from reaching Main._unhandled_input (construction placement).
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	background.z_index = -100
	_background_rect = background

func _create_start_menu() -> void:
	if audio_manager != null:
		audio_manager.show_menu()
	if menu_layer != null:
		menu_layer.queue_free()

	var menu_nodes: Dictionary
	var menu_layout: Dictionary = _build_runtime_layout(LayoutProfiles.sanitize_grid_size(selected_grid_size))
	var instance: CanvasLayer = StartMenuScene.instantiate()
	add_child(instance)
	instance.setup(self, _view_size, _get_save_slot_summaries(), menu_layout)
	menu_nodes = instance.get_parts()
	var nav_list = instance.get_node_or_null("RootPanel/Columns/ActionColumn/NavList")
	if nav_list != null and nav_list.get_node_or_null("NavFormalButton") == null and instance.nav_start_button != null:
		var formal_button = instance.nav_start_button.duplicate()
		formal_button.name = "NavFormalButton"
		formal_button.unique_name_in_owner = false
		formal_button.text = "返回战场选择"
		formal_button.tooltip_text = "返回首页选择玩法和阵营"
		instance.nav_start_button.text = "经典对局"
		instance.nav_start_button.theme_type_variation = &"NavButton"
		formal_button.pressed.connect(instance.show_page.bind("main"))
		nav_list.add_child(formal_button)
		nav_list.move_child(formal_button, 0)
		instance.install_battle_entry()

	menu_layer = menu_nodes.get("menu_layer", null)
	menu_title_label = menu_nodes.get("menu_title_label", null)
	menu_start_button = menu_nodes.get("menu_start_button", null)
	menu_continue_button = menu_nodes.get("menu_continue_button", null)
	menu_status_label = menu_nodes.get("menu_status_label", null)
	if pending_menu_status_message != "":
		_show_menu_status(pending_menu_status_message)
		pending_menu_status_message = ""

func _start_game(grid_size: int, suppress_banner: bool = false, clear_save: bool = true, lab_time_limit_seconds: float = 0.0, map_config: Dictionary = {}) -> void:
	grid_size = LayoutProfiles.sanitize_grid_size(grid_size)
	selected_grid_size = grid_size
	game_elapsed_time = 0.0
	match_tick = 0
	win_check_timer = 0.0
	is_game_over = false

	if clear_save and _has_save_file(selected_save_slot):
		var save_path: String = _get_save_path(selected_save_slot)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveFlowController.get_backup_path(save_path)))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveFlowController.get_temp_path(save_path)))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(LEGACY_SLOT_SAVE_PATH_TEMPLATE % selected_save_slot))
		if selected_save_slot == 1 and FileAccess.file_exists(LEGACY_SAVE_PATH):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(LEGACY_SAVE_PATH))

	GameConfig.set_quality_by_name(selected_quality_name)
	GameConfig.set_game_mode_by_name(selected_game_mode_name)
	GameConfig.set_time_limit_minutes(selected_time_limit_minutes)

	var effective_seed: int = match_seed
	if _continue_match_seed >= 0:
		effective_seed = _continue_match_seed
	var stream_faction_count: int = MapRules.faction_count(str(map_config.get("map_id", MapRules.DEFAULT_MAP))) if not map_config.is_empty() else runtime.faction_count
	var stream_map: Array = MatchRandom.parse_faction_stream_map(
		OS.get_environment("BALLWAR_RNG_STREAM_MAP"), 0, stream_faction_count)
	var match_random := MatchRandom.new(effective_seed, stream_map)
	if selected_palette_name == "默认随机":
		GameConfig.set_random_palette(match_random.get_stream(MatchRandom.Stream.PALETTE))
	else:
		GameConfig.set_palette_by_name(selected_palette_name)

	_cleanup_menu()
	_cleanup_game_layer()
	# Cleanup resets runtime, so re-apply the chosen map identity before the
	# board layout, battlefield, turrets and chambers are built.
	if not map_config.is_empty():
		runtime.formal_config = map_config.duplicate(true)
		runtime.formal_mode = map_config.has("play_mode")
		runtime.human_faction = int(map_config.get("human_faction", -1))
		runtime.observed_faction = int(map_config.get("observed_faction", 0))
		if not _apply_map_identity(map_config):
			return
	if (_field_desk_active() or (not is_mobile_layout and runtime.map_id == MapRules.ROYAL_COURT and runtime.human_faction >= 0)) \
			and DisplayServer.get_name() != "headless":
		_court_canvas_base = get_window().content_scale_size
		_fit_court_canvas()
		_view_size = _resolve_view_size()
	# Cleanup clears any previous lab override; set the new match-local value
	# only after cleanup so it is not wiped by this same start.
	GameConfig.set_lab_time_limit_seconds(lab_time_limit_seconds)
	runtime.match_random = match_random
	get_tree().paused = false
	if audio_manager != null:
		audio_manager.start_battle()
	_sync_runtime_context(grid_size)
	# 对局配置只在开局时快照一次：窗口缩放、UI 重建都不应该重新解释地图与武器规则。
	runtime.set_match_config(MatchConfig.capture_current(grid_size, effective_seed))
	# G5-A1: a fresh observation window per match. The tick authority lives on
	# Main; telemetry only records what that tick has already produced.
	runtime.telemetry = BattleTelemetryScript.new()
	runtime.telemetry.begin_match(runtime.faction_count)
	# G5-A2: every new match starts on the historical SCRIPT controller. AI is
	# opt-in (lab/tests today, command mode later), so existing saves and play
	# keep their old behaviour.
	runtime.ai_state = FactionAIStateScript.new()
	runtime.ai_state.begin_match(FactionAIState.PROFILE_VERSION, runtime.faction_count)
	runtime.phase_event = GlobalPhaseEventScript.new()
	runtime.phase_event.setup(self)
	runtime.phase_event.reset()
	add_child(runtime.phase_event)
	match_tick = 0
	last_ai_round = {}

	game_layer = Node2D.new()
	game_layer.name = "GameLayer"
	# Main 是 ALWAYS 以便暂停菜单可点击，但游戏层必须显式设为 PAUSABLE。
	# 否则子节点继承 Main 的 ALWAYS，暂停后子弹/炮塔/控制仓仍会继续运行。
	game_layer.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(game_layer)

	# Draw order: chassis first so the whole board sits on top of it.
	board_chassis = BoardChassisScript.new()
	board_chassis.name = "BoardChassis"
	game_layer.add_child(board_chassis)

	# CanvasLayer, not Node2D: a Node2D parent's scale changes what children
	# report as global_position, and Bullet/Turret/SaveGameCodec all work in
	# global space (measured: at scale 1.45 a +3 px global step became 2.07 px of
	# local movement, i.e. the simulation ran 1.45x slower). A CanvasLayer
	# transform is applied when drawing, so global_position stays in the design
	# space and the simulation is untouched - verified with
	# tools/tests/coord_semantics_probe.gd.
	if runtime.formal_mode:
		chamber_layer = CanvasLayer.new()
		chamber_layer.name = "UprightChambers"
		chamber_layer.layer = 1
		game_layer.add_child(chamber_layer)
	board_root = CanvasLayer.new()
	board_root.name = "BoardRoot"
	board_root.layer = 1
	game_layer.add_child(board_root)
	_apply_board_transform()

	_create_battlefield(grid_size)
	_create_turrets()
	_create_control_chambers()
	_refresh_chassis()
	_create_ui()
	_create_event_roulette_system()
	_create_control_buttons()
	if dev_speed != null:
		dev_speed.begin_match()
	if not suppress_banner:
		_show_center_banner("领土战争", "开战！", Color(1.0, 0.94, 0.48), true)

func _create_battlefield(grid_size: int) -> void:
	var scene_nodes: Dictionary = GameSceneBuilder.create_battlefield(self, board_root, grid_size, _board_layout, BOARD_SPACE, runtime.map_id, runtime.faction_count)
	runtime.battlefield = scene_nodes.get("battlefield", null)
	if _field_desk_active():
		runtime.battlefield.enable_field_terrain()
	runtime.bullet_pool = scene_nodes.get("bullet_container", null)
	if is_instance_valid(runtime.bullet_pool):
		runtime.bullet_pool.match_random = runtime.match_random
		# F2: the shared fire inventory is attached by _ensure_fire_system() once
		# the match identity is final (formal matches only; classic keeps the
		# locked-chamber pipeline until the migration is explicit).
		# Count only production spawns; restored bullets keep their history but
		# must not look like new fire to the observation layer.
		if "production_shot_sink" in runtime.bullet_pool:
			runtime.bullet_pool.production_shot_sink = Callable(self, "_on_production_bullet_spawned")
	chamber_scale = float(scene_nodes.get("chamber_scale", 0.80))

func _on_release_sfx(faction_id = null, count = null, _chamber = null) -> void:
	if presentation_events != null:
		presentation_events.emit_released(int(faction_id) if faction_id != null else 0, int(count) if count != null else 0)


func _on_turret_destroyed_sfx(faction_id = null) -> void:
	if presentation_events != null:
		presentation_events.emit_destroyed(int(faction_id) if faction_id != null else 0)


func _on_turret_damaged_sfx(faction_id = null, amount = null) -> void:
	if presentation_events != null:
		presentation_events.emit_damaged(int(faction_id) if faction_id != null else 0, int(amount) if amount != null else 0)


func _on_ball_landed_sfx(faction_id = null, ball_count = null) -> void:
	if presentation_events != null:
		presentation_events.emit_ball_landed(int(faction_id) if faction_id != null else 0, int(ball_count) if ball_count != null else 0)


func _on_gate_multiplier_sfx(faction_id = null, multiplier = null, pending = null) -> void:
	if presentation_events != null:
		presentation_events.emit_multiplier_applied(
			int(faction_id) if faction_id != null else 0,
			int(multiplier) if multiplier != null else 0,
			int(pending) if pending != null else 0)


func bind_desktop_close() -> void:
	var window := get_window()
	if not window.close_requested.is_connected(quit_after_audio):
		window.close_requested.connect(quit_after_audio)
		get_tree().auto_accept_quit = false


var _quitting := false

func quit_after_audio() -> void:
	if _quitting:
		return
	_quitting = true
	var tree := get_tree()
	tree.paused = true
	await audio_manager.drain_for_exit()
	tree.quit()


func _apply_audio_settings() -> void:
	if audio_manager == null:
		return
	audio_manager.apply_volumes(
		float(player_settings.get("master_volume", 0.7)),
		float(player_settings.get("sfx_volume", 0.55)),
		float(player_settings.get("music_volume", 0.6)))


func _refresh_chassis() -> void:
	if board_chassis == null or not is_instance_valid(board_chassis):
		return
	# 布局字典是机架结构的唯一几何来源（底座/承重梁/立板/仪表塔都从它推导），
	# 不在这里做任何坐标换算；机架内部用棋盘缩放比把设计坐标映射到屏幕坐标。
	var design := _board_layout
	var well := _board_screen_rect()
	if runtime.current_layout.has("court_cabinets"):
		design = runtime.current_layout.duplicate(false)
		design["docked_faction"] = runtime.human_faction
		design["add_ball_button_positions"] = {}
		var frame := _court_frame(_board_transform())
		design["court_frame"] = frame
		well.position.x = frame.position.x + 4
		well.size.x = frame.size.x - 8
		well.position.y = LayoutCoordinator.COURT_TOP + 7 if design.court_strip else 98
		var bottom := LayoutCoordinator.COURT_BOTTOM + 7 if design.court_strip else 50.0
		well.size.y = _view_size.y - bottom - well.position.y
		design["battlefield_rect"] = well
	board_chassis.setup(
		_view_size,
		well,
		_chamber_screen_rects(),
		ArtStyleScript.low_effect(),
		design
	)


func _create_turrets() -> void:
	runtime.turrets = GameSceneBuilder.create_turrets(self, board_root, runtime.battlefield, runtime.bullet_pool, _board_layout, runtime.match_random)
	if not runtime.bind_classic_turrets():
		push_error("[Main] invalid classic turret identity bindings")
	for fid in runtime.turrets.keys():
		var t = runtime.turrets[fid]
		if t == null or not is_instance_valid(t):
			continue
		_bind_shot(t.shot)
		if t.has_signal("destroyed"):
			var cb: Callable = Callable(self, "_on_turret_destroyed_sfx")
			if not t.destroyed.is_connected(cb):
				t.destroyed.connect(cb)
		if t.has_signal("damaged"):
			var cb_damaged: Callable = Callable(self, "_on_turret_damaged_sfx")
			if not t.damaged.is_connected(cb_damaged):
				t.damaged.connect(cb_damaged)
	if runtime.bullet_pool != null and is_instance_valid(runtime.bullet_pool) and runtime.bullet_pool.has_method("set_tracked_turrets"):
		runtime.bullet_pool.set_tracked_turrets(runtime.turrets)

# Explicit development entry; ordinary menu and continue paths never call it.
# The lab now has an entity-aware save schema; classic entities remain 1-4.
func start_multi_turret_lab(grid_size: int) -> bool:
	if not OS.is_debug_build() or not grid_size in [20, 30, 40, 50, 60] or _restore_barrier_active:
		return false
	_start_game(grid_size, true, false, LAB_TIME_LIMIT_SECONDS)
	runtime.multi_turret_lab = true
	if runtime.turret_roster == null:
		return false
	for faction_id in range(runtime.faction_count):
		var primary: Turret = runtime.turrets[faction_id]
		primary.show_lab_aim = true
		primary.queue_redraw()
		var entity_id: int = runtime.turret_roster.id_of(primary)
		runtime.combat_turrets[entity_id] = primary
		_bind_multi_turret_signals(primary, false)
		primary.set_all_turrets(runtime.combat_turrets)
	# Before any battle tick, install all extra nodes. This is a lab fixture,
	# not the future material purchase or neutral capture transaction.
	var placement := ConstructionState.new(runtime.faction_count)
	for faction_id in range(runtime.faction_count):
		var cell: Vector2i = placement.auxiliary_cell(faction_id, grid_size)
		var local_pos: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5)) * float(runtime.battlefield.cell_size)
		var turret := Turret.new()
		turret.setup(faction_id, runtime.battlefield.to_global(local_pos), runtime.battlefield, runtime.bullet_pool)
		var entity_id: int = runtime.turret_roster.register(turret)
		if entity_id <= 0:
			turret.free()
			return false
		turret.show_lab_aim = true
		turret.is_auxiliary = true
		turret.name = "AuxiliaryTurret_%d" % entity_id
		turret.sweep_random = runtime.match_random.get_extra_turret_stream(entity_id)
		turret.projectile_random = runtime.match_random.get_stream(MatchRandom.Stream.PROJECTILE, faction_id)
		turret.max_health = ceili(float(turret.max_health) / 2.0)
		turret.health = turret.max_health
		runtime.combat_turrets[entity_id] = turret
		turret.set_all_turrets(runtime.combat_turrets)
		_bind_multi_turret_signals(turret, true)
		board_root.add_child(turret)
	runtime.bullet_pool.set_tracked_turrets(runtime.combat_turrets)
	_install_lab_route_switchers()
	_show_center_banner("双炮交火", "点顶部阵营卡，切换下一批火力的发射位置", Color(1.0, 0.94, 0.48), true)
	return true


# G4-A: four primaries plus two claimable neutral facilities (six entities).
# The facility is a normal turret with faction -1: full HP, no firing, no ammo.
# It reuses the entity view, volley routing and save path of the eight-turret lab.
const FACILITY_LAYOUT_IDS: Array = ["lr", "tb"]

func start_facility_lab(grid_size: int, layout: String = "lr") -> bool:
	if not OS.is_debug_build() or not grid_size in [20, 30, 40, 50, 60] or _restore_barrier_active:
		return false
	if not layout in FACILITY_LAYOUT_IDS:
		layout = "lr"
	_start_game(grid_size, true, false, LAB_TIME_LIMIT_SECONDS)
	if runtime.battlefield == null or runtime.bullet_pool == null or runtime.turret_roster == null:
		return false
	runtime.multi_turret_lab = true
	runtime.facility_lab = true
	for faction_id in range(runtime.faction_count):
		var primary: Turret = runtime.turrets[faction_id]
		primary.show_lab_aim = true
		primary.queue_redraw()
		var entity_id: int = runtime.turret_roster.id_of(primary)
		runtime.combat_turrets[entity_id] = primary
		_bind_multi_turret_signals(primary, false)
	var cell_size: float = float(runtime.battlefield.cell_size)
	for point in _facility_points(grid_size, layout):
		if not _create_facility_turret(point * cell_size):
			return false
	for turret in runtime.combat_turrets.values():
		turret.set_all_turrets(runtime.combat_turrets)
	runtime.bullet_pool.set_tracked_turrets(runtime.combat_turrets)
	_install_lab_route_switchers()
	_show_center_banner(
		"中立炮塔 · %s" % layout,
		"首发命中占领；设施加入阵营轮转，火力总量不变",
		Color(0.62, 0.70, 0.78),
		true
	)
	return true


# Facilities sit exactly on the front line, not inside a faction's quadrant and
# not on the outer rim. A cell-centre facility gives its host faction a home
# advantage (A3 measured a 3/3 first-claim bias); the border position is
# equidistant from both adjacent factions. "lr" and "tb" are 180-degree
# symmetric, so the two pairs of adjacent factions each get one facility.
func _facility_points(grid_size: int, layout: String) -> Array:
	return MapRules.facility_points_for_layout(grid_size, layout.to_lower())


func _create_facility_turret(local_position: Vector2) -> bool:
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return false
	var map_size: float = float(field.grid_size * field.cell_size)
	if local_position.x < 0.0 or local_position.y < 0.0 or local_position.x > map_size or local_position.y > map_size:
		return false
	var turret := Turret.new()
	turret.facility = true
	turret.setup(Turret.NEUTRAL_FACTION, field.to_global(local_position), field, runtime.bullet_pool)
	var entity_id: int = runtime.turret_roster.register(turret)
	if entity_id <= 0:
		turret.free()
		return false
	# Bind the deterministic sweep stream BEFORE add_child: _ready() draws
	# sweep_phase from it. A facility keeps this stream across capture.
	turret.sweep_random = runtime.match_random.get_extra_turret_stream(entity_id)
	turret.name = "FacilityTurret_%d" % entity_id
	turret.show_lab_aim = true
	turret.max_health = GameConfig.get_turret_max_health(field.grid_size)
	turret.health = turret.max_health
	runtime.combat_turrets[entity_id] = turret
	turret.set_all_turrets(runtime.combat_turrets)
	_bind_facility_claim(turret)
	_bind_multi_turret_signals(turret, true)
	board_root.add_child(turret)
	return true


# Shared by new and restored facilities. Creation and restore must produce the
# same behaviour, otherwise a restored neutral facility looks correct but can
# never be claimed (the signal has no receiver).
func _bind_facility_claim(turret: Turret) -> void:
	var claim_cb: Callable = Callable(self, "_on_neutral_claim_requested")
	if not turret.neutral_claim_requested.is_connected(claim_cb):
		turret.neutral_claim_requested.connect(claim_cb)


# Claim transaction: eligibility -> ownership -> aim/guard/stream -> one anchor
# cell -> UI. The bullet that asked for the claim is not consumed; the cell it
# settles into afterwards is still resolved by the normal bullet path.
func _on_neutral_claim_requested(turret, faction_id: int) -> void:
	if is_game_over or _restore_barrier_active:
		return
	if turret == null or not is_instance_valid(turret):
		return
	var roster: TurretRoster = runtime.turret_roster
	if roster == null:
		return
	var entity_id: int = roster.id_of(turret)
	if entity_id <= 0 or not roster.claim_neutral(entity_id, faction_id):
		return
	turret.apply_capture(faction_id, int(runtime.bullet_pool.sim_tick()))
	presentation_events.structure.emit(&"claim", turret)
	# The facility keeps its own scan stream; only the firing stream follows the
	# new owner. get_stream() does not draw, so the claim consumes no RNG.
	turret.projectile_random = runtime.match_random.get_stream(MatchRandom.Stream.PROJECTILE, faction_id)
	var field = runtime.battlefield
	var cell: Vector2i = field.world_to_cell(turret.global_position)
	if field.is_inside(cell) and int(field.owners[cell.x][cell.y]) != faction_id:
		field.apply_bullet(cell, faction_id)
	_refresh_lab_route(faction_id)
	_refresh_add_ball_button(faction_id)
	_war_review_record("facility_claim", faction_id, "entity=%d" % entity_id, entity_id, {
		"facility": true, "previous_owner": -1,
	})
	_show_center_banner(
		"%s夺取中立炮塔" % GameConfig.faction_name(faction_id),
		"设施加入本阵营轮转；本批火力不变",
		GameConfig.faction_color(faction_id),
		true
	)


# G2-C minimal fortress match. Separate layers by construction: FortressTerrain
# owns collision/HP only, Battlefield owners and owner_counts are untouched, and
# the win denominator stays grid_size * grid_size.
func start_fortress_lab(grid_size: int, layout_id: String = "B1") -> bool:
	if not OS.is_debug_build() or not grid_size in [20, 30, 40, 50, 60] or _restore_barrier_active:
		return false
	if runtime.multi_turret_lab:
		return false
	_start_game(grid_size, true, false, LAB_TIME_LIMIT_SECONDS)
	if runtime.battlefield == null or not is_instance_valid(runtime.battlefield) or runtime.bullet_pool == null:
		return false
	var specs: Array = FortressLayoutsScript.specs(layout_id, grid_size)
	var terrain
	if specs.is_empty():
		# Layout A keeps the accepted baseline geometry exactly.
		terrain = FortressTerrain.new(grid_size, runtime.battlefield.cell_size, false, FORTRESS_BREAKABLE_WALL_IDS)
	else:
		terrain = FortressTerrain.new(grid_size, runtime.battlefield.cell_size, false, [], specs)
	if not terrain.is_valid_layout():
		return false
	for turret in runtime.turrets.values():
		if turret == null or not is_instance_valid(turret):
			continue
		var local: Vector2 = runtime.battlefield.to_local(turret.global_position)
		if not terrain.has_turret_clearance(local, GameConfig.TURRET_RADIUS):
			return false
	if not runtime.battlefield.attach_fortress(terrain):
		return false
	runtime.fortress_lab = true
	_show_center_banner("要塞试玩 · %s" % layout_id, "%s；支持多实体存档" % FortressLayoutsScript.label(layout_id), Color(1.0, 0.94, 0.48), true)
	return true


# G4-B reserve economy lab. A normal classic four-turret match with the reserve
# gate, paid add-ball and lucky blast. No facility/fortress/construction, and
# the free add-ball entry is replaced by the paid one only in this mode.
func start_reserve_lab(
	grid_size: int,
	preset: int = ReserveEconomy.PricePreset.HALF_PRICE,
	income_model: int = ReserveEconomy.IncomeModel.MULTIPLIER
) -> bool:
	if not OS.is_debug_build() or not grid_size in [20, 30, 40, 50, 60] or _restore_barrier_active:
		return false
	if preset < int(ReserveEconomy.PricePreset.STANDARD) or preset > int(ReserveEconomy.PricePreset.HALF_PRICE):
		return false
	if income_model < int(ReserveEconomy.IncomeModel.PENDING_DIVERT) or income_model > int(ReserveEconomy.IncomeModel.MULTIPLIER):
		return false
	_start_game(grid_size, true, false, 0.0)
	if runtime.battlefield == null or runtime.bullet_pool == null or runtime.chambers.is_empty():
		return false
	runtime.reserve_lab = true
	runtime.reserve_gates = [false, false, false, false]
	reserve_diverted_total = 0
	reserve_queued_total = 0
	var seed_value: int = int(runtime.match_random.root_seed) if runtime.match_random != null else match_seed
	runtime.reserve_economy = ReserveEconomy.new(seed_value, preset, income_model)
	for faction_id in runtime.chambers.keys():
		var chamber = runtime.chambers[faction_id]
		if chamber == null or not is_instance_valid(chamber):
			continue
		chamber.reserve_income_mode = income_model
		chamber.reserve_release = Callable(self, "_reserve_release").bind(int(faction_id))
		chamber.reserve_reward = Callable(self, "_reserve_reward").bind(int(faction_id))
		chamber.set_reserve_enabled(false)
	_create_reserve_panel()
	_show_center_banner(
		"储备经济实验",
		"储备门默认关闭；开关后左侧门改为固定储备收益",
		Color(0.26, 0.72, 0.64),
		true
	)
	return true


# G4-C debug lab: four primaries plus up to four dynamically built auxiliaries.
# No reserve, facility or fortress system is enabled in this lab.
func start_construction_lab(grid_size: int) -> bool:
	if not OS.is_debug_build() or not grid_size in [20, 30, 40, 50, 60] or _restore_barrier_active:
		return false
	_start_game(grid_size, true, false, 0.0)
	if runtime.battlefield == null or runtime.bullet_pool == null or runtime.turret_roster == null or runtime.chambers.is_empty():
		return false
	runtime.construction_lab = true
	runtime.multi_turret_lab = true
	runtime.construction = ConstructionState.new()
	for faction_id in runtime.turrets.keys():
		var primary: Turret = runtime.turrets[faction_id]
		if primary == null or not is_instance_valid(primary):
			return false
		primary.show_lab_aim = true
		primary.queue_redraw()
		var entity_id: int = runtime.turret_roster.id_of(primary)
		if entity_id <= 0:
			return false
		runtime.combat_turrets[entity_id] = primary
		_bind_multi_turret_signals(primary, false)
		primary.set_all_turrets(runtime.combat_turrets)
	for faction_id in runtime.chambers.keys():
		var chamber: ControlChamber = runtime.chambers[faction_id]
		if chamber == null or not is_instance_valid(chamber):
			continue
		chamber.set_reserve_enabled(false)
		chamber.set_construction_materials_enabled(false)
		chamber.construction_reward = Callable(self, "_construction_materials_reward").bind(int(faction_id))
	runtime.bullet_pool.set_tracked_turrets(runtime.combat_turrets)
	_install_lab_route_switchers()
	_create_construction_panel()
	for faction_id in runtime.chambers.keys():
		_refresh_add_ball_button(int(faction_id))
	_show_center_banner("建设实验", "左侧门可积累建材；50 建材后选择己方地块建塔", Color(0.94, 0.72, 0.24), true)
	return true


func _create_construction_panel() -> void:
	if game_layer == null or not is_instance_valid(game_layer):
		return
	var existing = game_layer.get_node_or_null("ConstructionLabPanel")
	if existing != null and is_instance_valid(existing):
		existing.queue_free()
	var panel = ConstructionLabPanelScript.new()
	panel.name = "ConstructionLabPanel"
	game_layer.add_child(panel)
	panel.setup(self)


# --- G4-D combined development -------------------------------------------

func _development_active() -> bool:
	return runtime.development_lab and runtime.development != null


func _active_construction() -> ConstructionState:
	if _development_active():
		return runtime.development.construction
	if runtime.construction_lab:
		return runtime.construction
	return null


func _active_reserve_economy() -> ReserveEconomy:
	if _development_active():
		return runtime.development.reserve
	if runtime.reserve_lab:
		return runtime.reserve_economy
	return null


# G4-D debug lab: one authoritative direction per faction (production / reserve /
# construction), the frozen half-price reserve account and the frozen materials
# account. Same dynamic 4-8 entity shape as construction.
func start_development_lab(
	grid_size: int,
	add_ball_price: int = DevelopmentState.COMBINED_DEFAULT_ADD_BALL_PRICE,
	lucky_blast_price: int = DevelopmentState.COMBINED_DEFAULT_LUCKY_BLAST_PRICE
) -> bool:
	if not OS.is_debug_build() or _restore_barrier_active:
		return false
	if not _start_development_match(grid_size, add_ball_price, lucky_blast_price):
		return false
	_create_development_panel()
	_show_center_banner(
		"综合发展实验",
		"左门只产生当前方向的收益；加球/爆炸需切到储备，建塔需切到建设",
		Color(0.46, 0.78, 0.96),
		true
	)
	return true


# Shared simulation/economy initialization for the debug lab and the formal
# development modes. No debug gate and no debug panel live here.
func _start_development_match(
	grid_size: int,
	add_ball_price: int = DevelopmentState.COMBINED_DEFAULT_ADD_BALL_PRICE,
	lucky_blast_price: int = DevelopmentState.COMBINED_DEFAULT_LUCKY_BLAST_PRICE,
	map_config: Dictionary = {}
) -> bool:
	if grid_size == 72 and not MapRules.is_scenario(str(map_config.get("map_id", ""))):
		return false
	if not grid_size in [20, 30, 40, 50, 60, 72] or _restore_barrier_active:
		return false
	if not DevelopmentState.is_valid_add_ball_price(add_ball_price):
		return false
	if not DevelopmentState.is_valid_lucky_blast_price(lucky_blast_price):
		return false
	if not DevelopmentState.is_valid_price_combo(add_ball_price, lucky_blast_price):
		return false
	_start_game(grid_size, true, false, 0.0, map_config)
	if runtime.battlefield == null or runtime.bullet_pool == null or runtime.turret_roster == null or runtime.chambers.is_empty():
		return false
	runtime.development_lab = true
	runtime.multi_turret_lab = true
	var seed_value: int = int(runtime.match_random.root_seed) if runtime.match_random != null else match_seed
	runtime.development = DevelopmentState.new(seed_value, add_ball_price, lucky_blast_price, runtime.faction_count)
	runtime.development.construction.set_max_auxiliary_id(MapRules.auxiliary_max_id(runtime.map_id))
	runtime.reserve_gates = []
	for _f in range(runtime.faction_count):
		runtime.reserve_gates.append(false)
	for faction_id in runtime.turrets.keys():
		var primary: Turret = runtime.turrets[faction_id]
		if primary == null or not is_instance_valid(primary):
			return false
		primary.show_lab_aim = true
		primary.queue_redraw()
		var entity_id: int = runtime.turret_roster.id_of(primary)
		if entity_id <= 0:
			return false
		runtime.combat_turrets[entity_id] = primary
		_bind_multi_turret_signals(primary, false)
		primary.set_all_turrets(runtime.combat_turrets)
	for faction_id in runtime.chambers.keys():
		var chamber: ControlChamber = runtime.chambers[faction_id]
		if chamber == null or not is_instance_valid(chamber):
			continue
		_wire_development_chamber(chamber, int(faction_id))
		_apply_development_derived(int(faction_id))
	runtime.bullet_pool.set_tracked_turrets(runtime.combat_turrets)
	_install_lab_route_switchers()
	for faction_id in runtime.chambers.keys():
		_refresh_add_ball_button(int(faction_id))
	return true


func _wire_development_chamber(chamber: ControlChamber, faction_id: int) -> void:
	chamber.reserve_income_mode = int(ReserveEconomy.IncomeModel.MULTIPLIER)
	chamber.reserve_release = Callable(self, "_reserve_release").bind(faction_id)
	chamber.reserve_reward = Callable(self, "_reserve_reward").bind(faction_id)
	chamber.construction_reward = Callable(self, "_construction_materials_reward").bind(faction_id)


# Derive the chamber view from the one authoritative mode. Never set the two
# legacy flags from anywhere else while development mode is active.
func _apply_development_derived(faction_id: int) -> void:
	var chamber = runtime.chambers.get(faction_id)
	if chamber == null or not is_instance_valid(chamber) or not _development_active():
		return
	var current: int = runtime.development.mode(faction_id)
	chamber.set_development_mode_flags(
		current == int(DevelopmentState.Mode.RESERVE),
		current == int(DevelopmentState.Mode.CONSTRUCTION)
	)
	if chamber.has_method("set_development_badge"):
		var badge_text: String = ""
		if not runtime.formal_mode:
			badge_text = ["生产 · 火力", "储备 · 收益", "建设 · 建材"][clampi(current, 0, 2)]
		elif _v071_formal_player_ui_active() and faction_id == int(runtime.human_faction):
			badge_text = ["生产 · 供火", "储备 · 收益", "建设 · 建材"][clampi(current, 0, 2)]
		chamber.set_development_badge(badge_text, faction_id == int(runtime.human_faction))


func set_development_mode(faction_id: int, target: int, actor: int = 0) -> bool:
	# actor: 0 = SCRIPT/manual (historical path), 1 = HUMAN, 2 = AI.
	if not _development_active():
		return false
	if faction_id < 0 or faction_id >= runtime.faction_count:
		return false
	if not _actor_allowed(faction_id, actor):
		return false
	if target < int(DevelopmentState.Mode.PRODUCTION) or target > int(DevelopmentState.Mode.CONSTRUCTION):
		return false
	# Pause, restore barrier, terminal state and elimination all reject a switch.
	if is_game_over or is_simulation_frozen():
		return false
	var chamber = runtime.chambers.get(faction_id)
	if chamber == null or not is_instance_valid(chamber) or chamber.is_damaged:
		return false
	if target == int(DevelopmentState.Mode.CONSTRUCTION) and runtime.development.is_built(faction_id) \
		and not runtime.development.materials_after_build:
		return false
	var changed: bool = runtime.development.mode(faction_id) != target
	if not runtime.development.set_mode(faction_id, target):
		return false
	if changed:
		_confirm_player_action(faction_id, actor, ["生产", "储备", "建设"][target])
	if runtime.telemetry != null and target == int(DevelopmentState.Mode.CONSTRUCTION):
		# A new direction invalidates the previous site probe.
		runtime.telemetry.set_buildable(faction_id, int(BattleTelemetry.Buildable.UNKNOWN))
	if target != int(DevelopmentState.Mode.CONSTRUCTION) and _construction_faction == faction_id:
		_cancel_construction_placement()
	_apply_development_derived(faction_id)
	_refresh_add_ball_button(faction_id)
	return true


func _create_development_panel() -> void:
	if game_layer == null or not is_instance_valid(game_layer):
		return
	var existing = game_layer.get_node_or_null("DevelopmentLabPanel")
	if existing != null and is_instance_valid(existing):
		existing.queue_free()
	var panel = DevelopmentLabPanelScript.new()
	panel.name = "DevelopmentLabPanel"
	game_layer.add_child(panel)
	panel.setup(self)
	if panel.has_method("refit"):
		panel.refit(_view_size)


func _court_hit(attacker: int, victim: int, loss := 0, gun: Turret = null) -> void:
	if runtime.contest is Royal and not is_game_over and not _restore_barrier_active:
		var court = runtime.contest
		if court_trial is Bounty and gun != null and runtime.turrets.get(victim) == gun:
			court_trial.hit(attacker, victim, loss)
		var pact: Dictionary = court.diplomacy.pact
		var proof: int = pact.get("proof", 0)
		var point: Vector2 = runtime.battlefield.to_local(gun.global_position) if gun != null else Vector2.INF
		court.diplomacy.hit(court, runtime.human_faction, attacker, victim, match_tick, loss, point)
		if proof != 3 and pact.get("proof") == 3:
			court.volley.confirm_hits(pact, match_tick)


func _bind_multi_turret_signals(turret: Turret, connect_sfx: bool) -> void:
	_bind_shot(turret.shot)
	var hit_cb := _court_hit.bind(turret)
	if not turret.projectile_landed.is_connected(hit_cb):
		turret.projectile_landed.connect(hit_cb)
	var destroyed_cb: Callable = Callable(self, "_on_turret_destroyed")
	if turret.destroyed.is_connected(destroyed_cb):
		turret.destroyed.disconnect(destroyed_cb)
	var destroyed_bound: Callable = destroyed_cb.bind(turret)
	if not turret.destroyed.is_connected(destroyed_bound):
		turret.destroyed.connect(destroyed_bound)
	var progress_cb: Callable = Callable(self, "_on_turret_burst_progress")
	if turret.burst_progress.is_connected(progress_cb):
		turret.burst_progress.disconnect(progress_cb)
	var progress_bound: Callable = progress_cb.bind(turret)
	if not turret.burst_progress.is_connected(progress_bound):
		turret.burst_progress.connect(progress_bound)
	var lock_cb: Callable = Callable(self, "_on_turret_burst_lock_changed")
	if turret.burst_lock_changed.is_connected(lock_cb):
		turret.burst_lock_changed.disconnect(lock_cb)
	var lock_bound: Callable = lock_cb.bind(turret)
	if not turret.burst_lock_changed.is_connected(lock_bound):
		turret.burst_lock_changed.connect(lock_bound)
	if connect_sfx:
		if not turret.destroyed.is_connected(Callable(self, "_on_turret_destroyed_sfx")):
			turret.destroyed.connect(Callable(self, "_on_turret_destroyed_sfx"))
		if not turret.damaged.is_connected(Callable(self, "_on_turret_damaged_sfx")):
			turret.damaged.connect(Callable(self, "_on_turret_damaged_sfx"))


func _install_lab_route_switchers() -> void:
	var segments: Dictionary = _ui_runtime_ref("top_bar_segments", {})
	for faction_id in runtime.chambers:
		var card: Control = segments.get(faction_id)
		if card == null or not is_instance_valid(card):
			continue
		if card.has_node("SwitchNextTurret"):
			_refresh_lab_route(faction_id)
			continue
		var switcher := Button.new()
		switcher.name = "SwitchNextTurret"
		switcher.flat = true
		card.add_child(switcher)
		if runtime.formal_mode and runtime.formal_config.get("play_mode") == FormalMatchConfigScript.PLAY_COMMAND:
			switcher.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
			switcher.offset_top = -18
		else:
			switcher.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		switcher.tooltip_text = "切换下一批火力的发射位置；当前弹幕继续发射"
		switcher.pressed.connect(_switch_next_turret.bind(faction_id, int(FactionAIState.Controller.HUMAN)))
		_refresh_lab_route(faction_id)


func _next_lab_turret(faction_id: int) -> Turret:
	var selected: Turret = runtime.turret_roster.entity(runtime.selected_next_turret.get(faction_id, 0))
	if selected != null and not selected.is_destroyed:
		return selected
	return runtime.turret_roster.next_live_turret(faction_id, runtime.last_dispatched_turret.get(faction_id, 0))


func _switch_next_turret(faction_id: int, actor: int = 0) -> void:
	if not _actor_allowed(faction_id, actor):
		return
	if not runtime.multi_turret_lab or is_game_over or is_simulation_frozen():
		return
	var targets: Array[int] = runtime.turret_roster.live_ids(faction_id)
	if targets.size() < 2:
		return
	var current: int = runtime.turret_roster.id_of(_next_lab_turret(faction_id))
	var index: int = targets.find(current)
	if index < 0:
		index = 0
	runtime.selected_next_turret[faction_id] = targets[(index + 1) % targets.size()]
	_refresh_lab_route(faction_id)


func _lab_turret_role(turret: Turret, faction_id: int) -> String:
	if turret == null or not is_instance_valid(turret):
		return "无"
	if turret.facility:
		return "设施"
	var primary: Turret = runtime.turret_roster.entity(faction_id + 1)
	return "主炮" if turret == primary else "副炮"


func _refresh_lab_route(faction_id: int) -> void:
	var card: Control = _ui_runtime_ref("top_bar_segments", {})[faction_id]
	var switcher: Button = card.get_node("SwitchNextTurret")
	var label: Label = _ui_runtime_ref("top_bar_state_labels", {})[faction_id]
	var count: int = runtime.turret_roster.live_ids(faction_id).size()
	var allowed: bool = _actor_allowed(faction_id, int(FactionAIState.Controller.HUMAN))
	switcher.disabled = count < 2 or not allowed
	switcher.mouse_filter = Control.MOUSE_FILTER_IGNORE if switcher.disabled else Control.MOUSE_FILTER_STOP
	switcher.tooltip_text = "切换下一发射炮台" if allowed else "AI 控制，无法切换"
	var next := _next_lab_turret(faction_id)
	for turret: Turret in runtime.combat_turrets.values():
		if turret.faction_id == faction_id and turret.shows_next_volley != (turret == next):
			turret.shows_next_volley = turret == next
			turret.queue_redraw()
	if count == 0:
		label.text = "已淘汰"
		return
	var role: String = _lab_turret_role(next, faction_id)
	label.text = ("下批：%s · 点此切换" if count > 1 else "%s独守") % role


func _create_control_chambers() -> void:
	runtime.chambers = GameSceneBuilder.create_control_chambers(self, chamber_layer if chamber_layer != null else board_root, runtime.battlefield, runtime.turrets, _board_layout, chamber_scale, BOARD_SPACE, runtime.match_random)
	for fid in runtime.chambers.keys():
		var ch = runtime.chambers[fid]
		if ch == null or not is_instance_valid(ch):
			continue
		for pair in [
			["release_requested", "_on_release_sfx"],
			["ball_landed", "_on_ball_landed_sfx"],
			["gate_multiplier_applied", "_on_gate_multiplier_sfx"],
		]:
			var signal_name: String = String(pair[0])
			# The court reports actual deposits below, including partial fills.
			if runtime.map_id == MapRules.ROYAL_COURT and signal_name == "release_requested":
				continue
			if not ch.has_signal(signal_name):
				continue
			var callback: Callable = Callable(self, String(pair[1]))
			var sig: Signal = ch.get(signal_name)
			if not sig.is_connected(callback):
				sig.connect(callback)
	_sync_chamber_game_elapsed_time()

func _create_ui() -> void:
	var game_hud: CanvasLayer = GameHUDScene.instantiate()
	game_hud.name = "UICanvas"
	game_hud.layer = 3
	game_layer.add_child(game_hud)
	game_hud.setup_static(self, _view_size, runtime.current_layout, is_mobile_layout)
	var card_click_cb: Callable = Callable(self, "_on_hud_faction_card_clicked")
	if game_hud.has_signal("faction_card_clicked") and not game_hud.is_connected("faction_card_clicked", card_click_cb):
		game_hud.connect("faction_card_clicked", card_click_cb)
	var hud_nodes: Dictionary = game_hud.get_static_parts()

	runtime.set_hud_parts(hud_nodes)
	var settings_panel = _hud_ref("settings_panel")
	var settings_changed := Callable(self, "_on_player_settings_changed")
	if settings_panel != null and settings_panel.has_signal("settings_changed"):
		if not settings_panel.is_connected("settings_changed", settings_changed):
			settings_panel.connect("settings_changed", settings_changed)
	_apply_performance_setting()
	runtime.set_ui_runtime_parts({
		"top_bar_segments": hud_nodes.get("top_bar_segments", {}),
		"top_bar_labels": hud_nodes.get("top_bar_labels", {}),
		"top_bar_name_labels": hud_nodes.get("top_bar_name_labels", {}),
		"top_bar_state_labels": hud_nodes.get("top_bar_state_labels", {}),
		"top_bar_total_width": hud_nodes.get("top_bar_total_width", 0.0),
	})
	runtime.set_hud_ref("opening_banner", null)

	_on_scores_changed(runtime.battlefield.count_cells_by_team())

func _create_event_roulette_system() -> void:
	var ui_canvas = _hud_ref("ui_canvas")
	if game_layer == null or ui_canvas == null:
		return

	runtime.event_view = EventRouletteScene.instantiate()
	runtime.event_view.setup(_view_size, runtime.current_layout, is_mobile_layout)
	ui_canvas.add_child(runtime.event_view)

	var event_controller_script = load("res://scripts/EventRouletteController.gd")
	runtime.event_controller = event_controller_script.new()
	runtime.event_controller.random_source = runtime.match_random.get_stream(MatchRandom.Stream.EVENT)
	runtime.event_controller.name = "EventRouletteController"
	game_layer.add_child(runtime.event_controller)
	runtime.event_controller.setup(self, runtime.battlefield, runtime.chambers, runtime.turrets, _hud_ref("event_label"), runtime.event_view)
	_apply_event_log_setting()

	var finished_callable: Callable = Callable(self, "_on_event_round_finished")
	if not runtime.event_controller.event_round_finished.is_connected(finished_callable):
		runtime.event_controller.event_round_finished.connect(finished_callable)
	var banner_callable: Callable = Callable(self, "_on_event_banner_requested")
	if not runtime.event_controller.banner_requested.is_connected(banner_callable):
		runtime.event_controller.banner_requested.connect(banner_callable)
	var chamber_refresh_callable: Callable = Callable(self, "_on_event_chamber_ui_refresh_requested")
	if not runtime.event_controller.chamber_ui_refresh_requested.is_connected(chamber_refresh_callable):
		runtime.event_controller.chamber_ui_refresh_requested.connect(chamber_refresh_callable)

	_refresh_event_log()

func _create_control_buttons() -> void:
	var button_nodes: Dictionary = GameHudView.create_control_buttons(self, game_layer, runtime.chambers, runtime.current_layout, _view_size, is_mobile_layout)
	_set_ui_runtime_ref("add_ball_buttons", button_nodes.get("add_ball_buttons", {}))
	_set_ui_runtime_ref("add_ball_button_base_positions", button_nodes.get("add_ball_button_base_positions", {}))
	_apply_chamber_action_button_visibility(_ui_runtime_ref("add_ball_buttons", {}))
	for faction_id in _ui_runtime_ref("add_ball_buttons", {}).keys():
		_refresh_add_ball_button(faction_id)


func _apply_chamber_action_button_visibility(buttons: Dictionary) -> void:
	var hide_buttons: bool = _hide_chamber_action_buttons()
	for faction_id in buttons.keys():
		var button = buttons[faction_id]
		if button != null and is_instance_valid(button):
			button.visible = not hide_buttons
			button.mouse_filter = Control.MOUSE_FILTER_IGNORE if hide_buttons else Control.MOUSE_FILTER_STOP

func _add_ball_to_chamber(faction_id: int) -> void:
	if _development_active():
		# G4-D ruling D3: no free add-ball in any development direction. In
		# RESERVE the same HUD button is the paid purchase and must go through the
		# shared eligibility + debit path; production/construction reject it.
		if runtime.development.mode(faction_id) == int(DevelopmentState.Mode.RESERVE):
			_buy_add_ball(faction_id, int(FactionAIState.Controller.HUMAN))
		return
	if runtime.construction_lab:
		# Construction uses its own debug panel; never reuse the free add-ball
		# entry or the reserve paid entry.
		return
	if runtime.reserve_lab:
		# The free entry is closed in the reserve experiment; the same button
		# becomes the paid purchase.
		_buy_add_ball(faction_id, int(FactionAIState.Controller.HUMAN))
		return
	if not runtime.chambers.has(faction_id):
		return
	runtime.chambers[faction_id].add_control_ball()
	_refresh_add_ball_button(faction_id)

func _on_ball_count_changed(faction_id: int, _count: int) -> void:
	_refresh_add_ball_button(faction_id)

func _refresh_add_ball_button(faction_id: int) -> void:
	if runtime.construction_lab:
		var construction_button = _ui_runtime_ref("add_ball_buttons", {}).get(faction_id, null)
		if construction_button != null and is_instance_valid(construction_button):
			construction_button.set_button_status("locked", "建设")
			construction_button.tooltip_text = "使用建设实验面板建造辅助炮台"
		return
	if _development_active():
		_refresh_development_add_ball_button(faction_id)
		return
	GameHudView.refresh_add_ball_button(faction_id, _ui_runtime_ref("add_ball_buttons", {}), runtime.chambers)
	var economy: ReserveEconomy = _active_reserve_economy()
	if economy == null:
		return
	var buttons: Dictionary = _ui_runtime_ref("add_ball_buttons", {})
	var button = buttons.get(faction_id, null)
	if button == null or not is_instance_valid(button):
		return
	var chamber = runtime.chambers.get(faction_id)
	var cost: int = economy.add_ball_cost()
	var balance: int = economy.balance(faction_id)
	var ball_count: int = chamber.balls.size() if chamber != null and is_instance_valid(chamber) else 0
	var pending: int = int(chamber.pending_count) if chamber != null and is_instance_valid(chamber) else 0
	var block: String = _reserve_add_ball_block(faction_id)
	if block == "full":
		button.set_button_status("full", "满球")
	elif block == "jammed":
		button.set_button_status("locked", "干扰")
	elif block == "damaged":
		button.set_button_status("damaged", "损坏")
	elif balance < cost:
		button.set_button_status("locked", "%d/%d" % [balance, cost])
	elif block != "":
		button.set_button_status("locked", "加球")
	else:
		button.set_button_status("normal", "加球")
	button.tooltip_text = "储备 %d/%d · 价格 %d\n控制球 %d/%d · 待发 %d" % [
		balance, ReserveEconomy.CAPACITY, cost, ball_count, GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER, pending
	]


# G4-D: the free HUD add-ball entry stays closed in every direction. It only
# becomes a paid purchase while the faction is in RESERVE.
func _refresh_development_add_ball_button(faction_id: int) -> void:
	var buttons: Dictionary = _ui_runtime_ref("add_ball_buttons", {})
	var button = buttons.get(faction_id, null)
	if button == null or not is_instance_valid(button):
		return
	var chamber = runtime.chambers.get(faction_id)
	var ball_count: int = chamber.balls.size() if chamber != null and is_instance_valid(chamber) else 0
	var pending: int = int(chamber.pending_count) if chamber != null and is_instance_valid(chamber) else 0
	var current: int = runtime.development.mode(faction_id)
	var economy: ReserveEconomy = _active_reserve_economy()
	if current != int(DevelopmentState.Mode.RESERVE) or economy == null:
		button.set_button_status("locked", "储备")
		button.tooltip_text = "综合模式关闭免费加球；切到储备方向才能购买"
		return
	var cost: int = economy.add_ball_cost()
	var balance: int = economy.balance(faction_id)
	var block: String = _reserve_add_ball_block(faction_id)
	if block == "full":
		button.set_button_status("full", "满球")
	elif block == "jammed":
		button.set_button_status("locked", "干扰")
	elif block == "damaged":
		button.set_button_status("damaged", "损坏")
	elif balance < cost:
		button.set_button_status("locked", "%d/%d" % [balance, cost])
	elif block != "":
		button.set_button_status("locked", "加球")
	else:
		button.set_button_status("normal", "加球")
	button.tooltip_text = "储备 %d/%d · 价格 %d\n控制球 %d/%d · 待发 %d" % [
		balance, ReserveEconomy.CAPACITY, cost, ball_count, GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER, pending
	]


# Single eligibility rule shared by the HUD, the lab panel and the purchase
# itself. Locked is allowed; jam/full/damage/barrier/end state are not.
func _reserve_add_ball_block(faction_id: int) -> String:
	if is_game_over:
		return "game_over"
	if _restore_barrier_active:
		return "restore_barrier"
	if is_simulation_frozen():
		return "frozen"
	var economy: ReserveEconomy = _active_reserve_economy()
	if economy == null:
		return "no_economy"
	if _development_active() and runtime.development.mode(faction_id) != int(DevelopmentState.Mode.RESERVE):
		return "mode"
	if not runtime.chambers.has(faction_id):
		return "no_chamber"
	var chamber = runtime.chambers[faction_id]
	if chamber == null or not is_instance_valid(chamber):
		return "no_chamber"
	if chamber.is_damaged:
		return "damaged"
	if chamber.is_jammed():
		return "jammed"
	if chamber.balls.size() >= GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
		return "full"
	return ""


func _reserve_blast_block(faction_id: int) -> String:
	if is_game_over:
		return "game_over"
	if _restore_barrier_active:
		return "restore_barrier"
	if is_simulation_frozen():
		return "frozen"
	var economy: ReserveEconomy = _active_reserve_economy()
	if economy == null:
		return "no_economy"
	if _development_active() and runtime.development.mode(faction_id) != int(DevelopmentState.Mode.RESERVE):
		return "mode"
	if runtime.turret_roster == null or runtime.turret_roster.live_ids(faction_id).is_empty():
		return "eliminated"
	if not runtime.chambers.has(faction_id):
		return "no_chamber"
	var chamber = runtime.chambers[faction_id]
	if chamber == null or not is_instance_valid(chamber):
		return "no_chamber"
	if chamber.is_damaged:
		return "damaged"
	if _lucky_blast_candidates(faction_id).is_empty():
		return "no_candidates"
	return ""

func _on_chamber_release_requested(faction_id, bullet_count, chamber) -> bool:
	if is_game_over:
		chamber.abort_release_lock()
		_refresh_add_ball_button(faction_id)
		return false

	if runtime.fire_system == null:
		# Classic / lab pipeline: the chamber stays locked for the whole burst and
		# the volley belongs to one turret. Kept for compatibility.
		return _legacy_release(faction_id, bullet_count, chamber)

	if runtime.turrets.has(faction_id):
		var target: Turret = runtime.turrets[faction_id]
		if runtime.multi_turret_lab:
			if is_simulation_frozen() or not is_instance_valid(chamber) or chamber != runtime.chambers.get(faction_id):
				return false
			# F2-A: a second submission may land while the previous burst is still
			# draining, so "busy" no longer rejects the round. The queue accepts it.
			target = _next_lab_turret(faction_id)
			if not is_instance_valid(target) or not target.can_accept_shots():
				chamber.abort_release_lock()
				_refresh_add_ball_button(faction_id)
				return false
		# 火力 → 弹种分配。P0 只解锁普通弹，分配总发数等于火力值，和旧行为一致；
		# P2 起弹种真正进入弹幕时，只需改这里的发射方式，不动分配与配置。
		var volley: Dictionary = _build_volley(int(bullet_count))
		var shot_count: int = WeaponRuleset.total_shots(volley)
		if shot_count <= 0:
			chamber.abort_release_lock()
			_refresh_add_ball_button(faction_id)
			return false
		if not is_instance_valid(target) or not target.can_accept_shots():
			chamber.abort_release_lock()
			_refresh_add_ball_button(faction_id)
			return false
		# F2-A: the faction ceiling now lives on the combined inventory, not on
		# "one burst at a time". Accept what fits and keep the rest in pending.
		var allowance: int = maxi(0, GameConfig.get_faction_fire_inventory_cap() - _faction_fire_inventory(faction_id))
		var accepted: int = 0
		if runtime.fire_system != null:
			accepted = runtime.fire_system.add(faction_id, mini(shot_count, allowance))
		else:
			accepted = target.enqueue_shots(mini(shot_count, allowance))
		if accepted <= 0:
			chamber.abort_release_lock()
			_refresh_add_ball_button(faction_id)
			return false
		if runtime.multi_turret_lab:
			chamber.set_linked_turret(target)
			runtime.last_dispatched_turret[faction_id] = runtime.turret_roster.id_of(target)
			runtime.selected_next_turret.erase(faction_id)
			_refresh_lab_route(faction_id)
		# The chamber does not stay locked for the burst any more: the fire it
		# handed over is now the faction inventory, and the next round is gated by
		# a short submission cooldown instead.
		chamber.commit_submission(accepted)
		if runtime.map_id == MapRules.ROYAL_COURT:
			_on_release_sfx(faction_id, accepted)
		_refresh_add_ball_button(faction_id)
		return true
	return false


# Classic/lab release path (unchanged since G4): chamber locked for the burst,
# the volley belongs to one turret, multi-turret routing stays per turret.
func _legacy_release(faction_id, bullet_count, chamber) -> bool:
	if runtime.turrets.has(faction_id):
		var target: Turret = runtime.turrets[faction_id]
		if runtime.multi_turret_lab:
			if is_simulation_frozen() or not is_instance_valid(chamber) or chamber != runtime.chambers.get(faction_id):
				return false
			# One chamber owns one active burst. A second signal must not
			# launch a concurrent batch or consume a second routing cursor.
			if is_instance_valid(chamber.linked_turret) and chamber.linked_turret.burst_remaining > 0:
				return false
			target = _next_lab_turret(faction_id)
			if not is_instance_valid(target) or target.burst_remaining > 0:
				chamber.abort_release_lock()
				_refresh_add_ball_button(faction_id)
				return false
		var volley: Dictionary = _build_volley(int(bullet_count))
		var shot_count: int = WeaponRuleset.total_shots(volley)
		if shot_count <= 0:
			chamber.abort_release_lock()
			_refresh_add_ball_button(faction_id)
			return false
		if not is_instance_valid(target) or not target.can_fire_burst():
			chamber.abort_release_lock()
			_refresh_add_ball_button(faction_id)
			return false
		if runtime.multi_turret_lab:
			chamber.set_linked_turret(target)
			runtime.last_dispatched_turret[faction_id] = runtime.turret_roster.id_of(target)
			runtime.selected_next_turret.erase(faction_id)
			_refresh_lab_route(faction_id)
			chamber.chamber_state.lock(shot_count)
		chamber.start_locked(shot_count)
		_refresh_add_ball_button(faction_id)
		if not target.fire_burst(shot_count):
			chamber.abort_release_lock()
			_refresh_add_ball_button(faction_id)
			return false
		return true
	return false


# F2-A2 inventory readout: shared faction pool plus any legacy per-turret queue
# still draining (restored saves, multi-turret lab). A pure function, so it needs
# no save block of its own beyond the FireSystem pool.
func _faction_fire_inventory(faction_id: int) -> int:
	var total: int = 0
	if runtime.fire_system != null and faction_id >= 0 and faction_id < runtime.faction_count:
		total += int(runtime.fire_system.inventory[faction_id])
	if runtime.turret_roster == null:
		return total
	for turret_id in runtime.turret_roster.live_ids(faction_id):
		var turret = runtime.turret_roster.entity(turret_id)
		if turret != null and is_instance_valid(turret):
			total += maxi(0, int(turret.burst_remaining))
	return total


func get_faction_fire_inventory(faction_id: int) -> int:
	return _faction_fire_inventory(faction_id)


# F2-E Fire Flood entry point. Player and AI share this path; permission is the
# same actor check every other faction action uses.
func _request_fire_flood(faction_id: int, actor: int = 0) -> Dictionary:
	if runtime.fire_system == null or is_game_over or _restore_barrier_active or is_simulation_frozen():
		return {"ok": false, "reason": "inactive", "amount": 0}
	if faction_id < 0 or faction_id >= runtime.faction_count:
		return {"ok": false, "reason": "faction", "amount": 0}
	if not _actor_allowed(faction_id, actor):
		return {"ok": false, "reason": "actor", "amount": 0}
	var selection: Dictionary = _fire_flood_turret(faction_id)
	var turret = selection.get("turret", null)
	if turret == null:
		return {"ok": false, "reason": "no_turret", "amount": 0}
	var entity_id: int = int(selection.get("entity_id", 0))
	var result: Dictionary = runtime.fire_system.cast_flood(faction_id, float(turret.rotation), entity_id)
	if bool(result.get("ok", false)):
		var amount: int = int(result.get("amount", 0))
		_confirm_player_action(faction_id, actor, "泄洪")
		# The war-review record for the reserve phase is emitted by FireSystem's
		# event sink at cast time; fired/cancel phases are recorded the same way.
		_show_center_banner("火力泄洪", "%s 释放 %d 发" % [commander_name(faction_id), amount], GameConfig.faction_color(faction_id), true)
		_refresh_add_ball_button(faction_id)
	return result


# F2-C0 fire reserve target: 0 = continuous fire (only a running flood reserve
# is withheld), >0 = stockpile floor in shots (turrets fire only above it; a
# flood may still spend the floor). Same actor check as every other action.
func set_fire_reserve_target(faction_id: int, actor: int, target: int) -> bool:
	if runtime.fire_system == null or is_game_over or _restore_barrier_active or is_simulation_frozen():
		return false
	if faction_id < 0 or faction_id >= runtime.faction_count:
		return false
	if not _actor_allowed(faction_id, actor):
		return false
	var selection: Dictionary = _fire_flood_turret(faction_id)
	if selection.get("turret", null) == null:
		return false
	if not runtime.fire_system.set_reserve_target(faction_id, target):
		return false
	_confirm_player_action(faction_id, actor, "蓄力" if target > 0 else "连发")
	_refresh_add_ball_button(faction_id)
	return true


# Toggle helper: enabled = default stockpile target (512), disabled = 0.
func set_fire_policy(faction_id: int, actor: int, stockpile_enabled: bool) -> bool:
	var target: int = GameConfig.FIRE_RESERVE_TARGET_DEFAULT if stockpile_enabled else 0
	return set_fire_reserve_target(faction_id, actor, target)


func is_faction_stockpiling(faction_id: int) -> bool:
	return runtime.fire_system != null and runtime.fire_system.is_stockpiling(faction_id)


func get_faction_reserve_target(faction_id: int) -> int:
	return runtime.fire_system.get_reserve_target(faction_id) if runtime.fire_system != null else 0


# F3 fire aggregation gear is chosen in the match-start config and locked for
# the whole match (no live setter). Read-only accessor for UI / reports.
func get_fire_aggregation_weight() -> int:
	return runtime.fire_system.get_aggregation_weight() if runtime.fire_system != null else 1


# F2-C1 turret upgrade: per-entity, paid in construction materials, same actor
# rule for player and AI. Only the regular fire interval changes (Turret reads
# upgrade_level in _next_burst_interval); chamber production, the flood budget
# and bullet damage are untouched.
func upgrade_turret(entity_id: int, faction_id: int, actor: int = 0) -> Dictionary:
	if is_game_over or _restore_barrier_active or is_simulation_frozen():
		return {"ok": false, "reason": "inactive", "cost": 0, "level": 0}
	if faction_id < 0 or faction_id >= runtime.faction_count or not _actor_allowed(faction_id, actor):
		return {"ok": false, "reason": "actor", "cost": 0, "level": 0}
	if runtime.fire_system == null:
		return {"ok": false, "reason": "legacy_pipeline", "cost": 0, "level": 0}
	var development: DevelopmentState = runtime.development
	if development == null:
		return {"ok": false, "reason": "no_economy", "cost": 0, "level": 0}
	var turret = null
	if not runtime.combat_turrets.is_empty():
		turret = runtime.combat_turrets.get(entity_id)
	else:
		turret = runtime.turrets.get(faction_id)
	if turret == null or not is_instance_valid(turret) or bool(turret.is_destroyed):
		return {"ok": false, "reason": "no_turret", "cost": 0, "level": 0}
	if int(turret.faction_id) != faction_id:
		return {"ok": false, "reason": "wrong_faction", "cost": 0, "level": 0}
	var level: int = int(turret.upgrade_level)
	if level >= GameConfig.TURRET_UPGRADE_MAX_LEVEL:
		return {"ok": false, "reason": "max_level", "cost": 0, "level": level}
	var cost: int = GameConfig.get_turret_upgrade_cost(level)
	if development.material_balance(faction_id) < cost:
		return {"ok": false, "reason": "materials", "cost": cost, "level": level}
	if not development.spend_material(faction_id, cost):
		return {"ok": false, "reason": "spend_failed", "cost": cost, "level": level}
	turret.upgrade_level = level + 1
	turret.upgrade_flash = 1.0
	if turret == runtime.turrets.get(faction_id):
		_confirm_player_action(faction_id, actor, "升级")
	presentation_events.structure.emit(&"upgrade", turret)
	turret.queue_redraw()
	_war_review_record("turret_upgrade", faction_id, "entity=%d level=%d cost=%d" % [entity_id, int(turret.upgrade_level), cost], entity_id, {"level": int(turret.upgrade_level), "cost": cost})
	_refresh_add_ball_button(faction_id)
	return {"ok": true, "reason": "", "cost": cost, "level": int(turret.upgrade_level)}


func get_turret_upgrade_level(entity_id: int) -> int:
	if runtime == null or runtime.combat_turrets.is_empty():
		return 0
	var turret = runtime.combat_turrets.get(entity_id)
	if turret == null or not is_instance_valid(turret):
		return 0
	return int(turret.upgrade_level)


# F2-C1 AI investment intent lives in the shared planner (Goal.UPGRADE_TURRET):
# the AI first decides building vs upgrading vs other goals, then accumulates
# materials in CONSTRUCTION mode for the chosen intent. This helper picks the
# lowest-level live upgradeable turret across the whole roster (auxiliary first
# on ties), so it works before an auxiliary exists and after a primary dies.
func _ai_pick_upgrade_target(faction_id: int, aux_id: int) -> Dictionary:
	if runtime.turret_roster == null:
		return {"entity_id": 0, "level": -1, "cost": 0}
	var live_ids: Array[int] = runtime.turret_roster.live_ids(faction_id)
	var best_id: int = 0
	var best_level: int = 999
	for entity_id in live_ids:
		var turret = runtime.combat_turrets.get(entity_id)
		if turret == null or not is_instance_valid(turret) or bool(turret.is_destroyed):
			continue
		if int(turret.faction_id) != faction_id:
			continue
		var level: int = int(turret.upgrade_level)
		if level >= GameConfig.TURRET_UPGRADE_MAX_LEVEL:
			continue
		if level < best_level or (level == best_level and entity_id == aux_id):
			best_level = level
			best_id = entity_id
	if best_id <= 0:
		return {"entity_id": 0, "level": -1, "cost": 0}
	return {
		"entity_id": best_id,
		"level": best_level,
		"cost": GameConfig.get_turret_upgrade_cost(best_level),
	}


# Shared regular/flood turret selection. The representative mapping may lag a
# destruction in edge paths, so prefer the live representative and otherwise
# take the lowest live roster entity (normally the auxiliary when the primary
# is gone). Human and AI both call this through the shared flood entry.
func _fire_flood_turret(faction_id: int) -> Dictionary:
	if runtime == null or runtime.fire_system == null:
		return {"turret": null, "entity_id": 0}
	if faction_id < 0 or faction_id >= runtime.faction_count:
		return {"turret": null, "entity_id": 0}
	if runtime.turret_roster != null:
		var live_ids: Array[int] = runtime.turret_roster.live_ids(faction_id)
		if live_ids.is_empty():
			return {"turret": null, "entity_id": 0}
		var rep = runtime.turrets.get(faction_id)
		if rep != null and is_instance_valid(rep) and not bool(rep.is_destroyed):
			var rep_id: int = int(runtime.turret_roster.id_of(rep))
			if rep_id > 0 and live_ids.has(rep_id):
				return {"turret": rep, "entity_id": rep_id}
		var sorted_ids: Array[int] = live_ids.duplicate()
		sorted_ids.sort()
		for entity_id in sorted_ids:
			var candidate = runtime.turret_roster.entity(int(entity_id))
			if candidate == null or not is_instance_valid(candidate):
				continue
			if bool(candidate.is_destroyed) or int(candidate.faction_id) != faction_id:
				continue
			return {"turret": candidate, "entity_id": int(entity_id)}
		return {"turret": null, "entity_id": 0}
	var fallback = runtime.turrets.get(faction_id)
	if fallback != null and is_instance_valid(fallback) and not bool(fallback.is_destroyed):
		return {"turret": fallback, "entity_id": 0}
	return {"turret": null, "entity_id": 0}


# Coarse fan value for profile-3 AI flood decisions: sample a small fixed fan
# in front of the selected turret and measure how much of the non-own area is
# enemy (allies are worth 0; neutral cells are worth a little). Read-only and
# cheap; it is not a trajectory or threat-map simulation.
func _fire_flood_direction_value(faction_id: int, turret) -> float:
	if turret == null or not is_instance_valid(turret):
		return 0.0
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return 0.0
	var cell_size: float = float(field.cell_size)
	var map_size: float = float(field.grid_size) * cell_size
	var fan_range: float = map_size * GameConfig.FIRE_FLOOD_RANGE_RATIO
	var local_origin: Vector2 = field.to_local(turret.global_position)
	var base_angle: float = float(turret.rotation)
	var half: float = GameConfig.FIRE_FLOOD_HALF_ANGLE_RAD
	var relations: DiplomacyState = runtime.diplomacy
	var enemy_samples: int = 0
	var neutral_samples: int = 0
	var relevant_samples: int = 0
	for ray in range(9):
		var t: float = float(ray) / 8.0
		var angle: float = base_angle - half + 2.0 * half * t
		var dir := Vector2.RIGHT.rotated(angle)
		for frac in [0.25, 0.45, 0.65, 0.85]:
			var point: Vector2 = local_origin + dir * fan_range * float(frac)
			var cell := Vector2i(int(floor(point.x / cell_size)), int(floor(point.y / cell_size)))
			if not field.is_inside(cell):
				continue
			var owner: int = int(field.owners[cell.x][cell.y])
			if owner == faction_id or (relations != null and relations.are_allies(faction_id, owner)):
				continue
			if owner < 0 or owner == field.neutral_owner_id():
				neutral_samples += 1
				relevant_samples += 1
				continue
			if runtime.turret_roster != null and runtime.turret_roster.live_ids(owner).is_empty():
				continue
			enemy_samples += 1
			relevant_samples += 1
	if relevant_samples <= 0:
		return 0.0
	return clampf((float(enemy_samples) + 0.25 * float(neutral_samples)) / float(relevant_samples), 0.0, 1.0)


func _maybe_ai_fire_flood(faction_id: int, snapshot = null) -> Dictionary:
	if runtime.fire_system == null or runtime.ai_state == null:
		return {"evaluated": false, "ok": false, "reason": "inactive"}
	if faction_id < 0 or faction_id >= runtime.faction_count:
		return {"evaluated": false, "ok": false, "reason": "faction"}
	var fs = runtime.fire_system
	if bool(fs.flood_active[faction_id]) or float(fs.flood_cooldown[faction_id]) > 0.0:
		return {"evaluated": false, "ok": false, "reason": "busy"}
	var profile: int = int(runtime.ai_state.profile_version)
	if profile < 3:
		# Frozen historical behaviour for profile 1/2 saves and comparisons.
		var trigger: int = int(ceil(float(fs.inventory_cap()) * GameConfig.FIRE_FLOOD_AI_TRIGGER_RATIO))
		if int(fs.inventory[faction_id]) < trigger:
			return {"evaluated": true, "ok": false, "reason": "threshold", "profile": profile}
		var legacy_result: Dictionary = _request_fire_flood(faction_id, int(FactionAIState.Controller.AI))
		return {
			"evaluated": true, "ok": bool(legacy_result.get("ok", false)),
			"reason": "threshold", "profile": profile, "cast": bool(legacy_result.get("ok", false)),
			"amount": int(legacy_result.get("amount", 0)),
		}
	var snap = snapshot if snapshot != null else battle_snapshot()
	if snap == null:
		return {"evaluated": false, "ok": false, "reason": "no_snapshot"}
	var selection: Dictionary = _fire_flood_turret(faction_id)
	var turret = selection.get("turret", null)
	if turret == null:
		return {"evaluated": true, "ok": false, "reason": "no_turret", "profile": profile}
	var planned: int = int(fs.flood_plan_amount(faction_id))
	var direction_value: float = _fire_flood_direction_value(faction_id, turret)
	var decision: Dictionary = FactionAIPlanner.flood_decision(
		snap, faction_id, planned, int(fs.inventory[faction_id]), fs.inventory_cap(), direction_value
	)
	decision["evaluated"] = true
	decision["profile"] = profile
	decision["cast"] = false
	if bool(decision.get("ok", false)):
		var cast_result: Dictionary = _request_fire_flood(faction_id, int(FactionAIState.Controller.AI))
		decision["cast"] = bool(cast_result.get("ok", false))
		decision["cast_amount"] = int(cast_result.get("amount", 0))
		if not bool(cast_result.get("ok", false)):
			decision["ok"] = false
			decision["reason"] = "cast_failed:" + str(cast_result.get("reason", ""))
	return decision

func _build_volley(fire: int) -> Dictionary:
	if runtime.match_config != null and runtime.match_config.has_method("allocate_volley"):
		return runtime.match_config.allocate_volley(fire)
	return {WeaponRuleset.BulletType.STANDARD: maxi(0, fire)}


# --- G4-B reserve economy -------------------------------------------------

func _create_reserve_panel() -> void:
	if game_layer == null or not is_instance_valid(game_layer):
		return
	var existing = game_layer.get_node_or_null("ReserveLabPanel")
	if existing != null and is_instance_valid(existing):
		existing.queue_free()
	var panel = ReserveLabPanelScript.new()
	panel.name = "ReserveLabPanel"
	game_layer.add_child(panel)
	panel.setup(self)


func _toggle_reserve_gate(faction_id: int) -> void:
	if not runtime.reserve_lab or is_game_over or _restore_barrier_active:
		return
	if faction_id < 0 or faction_id >= runtime.faction_count:
		return
	runtime.reserve_gates[faction_id] = not bool(runtime.reserve_gates[faction_id])
	var chamber = runtime.chambers.get(faction_id)
	if chamber != null and is_instance_valid(chamber):
		chamber.set_reserve_enabled(bool(runtime.reserve_gates[faction_id]))
	_refresh_add_ball_button(faction_id)


# G4-B4: left-gate reserve reward. Main owns the legality checks; the chamber
# only calls this after a real left-gate landing. Returning 0 makes the chamber
# fall back to the normal multiplier settlement.
func _reserve_reward(faction_id: int) -> int:
	var economy: ReserveEconomy = _active_reserve_economy()
	if economy == null:
		return 0
	if economy.income_model() != int(ReserveEconomy.IncomeModel.MULTIPLIER):
		return 0
	if is_game_over or _restore_barrier_active or is_simulation_frozen():
		return 0
	if _development_active() and runtime.development.mode(faction_id) != int(DevelopmentState.Mode.RESERVE):
		return 0
	if not runtime.chambers.has(faction_id):
		return 0
	var chamber = runtime.chambers[faction_id]
	if chamber == null or not is_instance_valid(chamber):
		return 0
	if chamber.is_damaged or chamber.is_jammed():
		return 0
	if runtime.turret_roster == null or runtime.turret_roster.live_ids(faction_id).is_empty():
		return 0
	return economy.claim_multiplier_reserve(faction_id)


# Synchronous reserve transaction. Validate everything, fire the remainder, then
# commit the reserve balance: P = D + Q, and Q is what actually entered the
# turret queue. If the route rejects Q, nothing is committed.
func _reserve_release(pending: int, faction_id: int) -> Dictionary:
	var economy: ReserveEconomy = _active_reserve_economy()
	if economy == null \
		or economy.income_model() != int(ReserveEconomy.IncomeModel.PENDING_DIVERT):
		return {"ok": false, "diverted": 0, "queued": 0}
	if is_game_over or _restore_barrier_active or is_simulation_frozen():
		return {"ok": false, "diverted": 0, "queued": 0}
	if economy == null or runtime.turret_roster == null:
		return {"ok": false, "diverted": 0, "queued": 0}
	if _development_active():
		# Combined mode never uses the historical pending-diversion gate.
		return {"ok": false, "diverted": 0, "queued": 0}
	if not runtime.chambers.has(faction_id):
		return {"ok": false, "diverted": 0, "queued": 0}
	var chamber = runtime.chambers[faction_id]
	if chamber == null or not is_instance_valid(chamber):
		return {"ok": false, "diverted": 0, "queued": 0}
	if chamber.is_damaged or chamber.is_locked or chamber.is_jammed():
		return {"ok": false, "diverted": 0, "queued": 0}
	if runtime.turret_roster.live_ids(faction_id).is_empty():
		return {"ok": false, "diverted": 0, "queued": 0}
	var plan: Dictionary = economy.plan_divert(pending, faction_id)
	if not bool(plan.get("ok", false)):
		return {"ok": false, "diverted": 0, "queued": 0}
	var queued: int = int(plan.get("queued", 0))
	if queued <= 0:
		return {"ok": false, "diverted": 0, "queued": 0}
	if not _on_chamber_release_requested(faction_id, queued, chamber):
		return {"ok": false, "diverted": 0, "queued": 0}
	if not economy.commit_divert(faction_id, int(plan.get("diverted", 0))):
		# plan_divert already bounded D by the free capacity, so this cannot
		# happen in a single-threaded tick. Keep the guard explicit.
		return {"ok": false, "diverted": 0, "queued": 0}
	chamber.settle_reserve_fire(1)
	reserve_diverted_total += int(plan.get("diverted", 0))
	reserve_queued_total += queued
	_refresh_add_ball_button(faction_id)
	return {"ok": true, "diverted": int(plan.get("diverted", 0)), "queued": queued}


# --- G4-C construction ----------------------------------------------------

func _construction_materials_reward(faction_id: int) -> int:
	var state: ConstructionState = _active_construction()
	if state == null:
		return 0
	if is_game_over or _restore_barrier_active or is_simulation_frozen():
		return 0
	if _development_active() and runtime.development.mode(faction_id) != int(DevelopmentState.Mode.CONSTRUCTION):
		return 0
	if not runtime.chambers.has(faction_id):
		return 0
	var chamber = runtime.chambers[faction_id]
	if chamber == null or not is_instance_valid(chamber):
		return 0
	if chamber.is_damaged or chamber.is_jammed():
		return 0
	if runtime.turret_roster == null or runtime.turret_roster.live_ids(faction_id).is_empty():
		return 0
	# Legacy construction/lab economy: a built faction can no longer gather.
	# New fire economy (F2-C1): materials stay producible after the auxiliary is
	# built, because they are also the turret upgrade currency.
	if state.auxiliary_id(faction_id) != 0 and not _materials_after_build_enabled():
		return 0
	var received := state.claim_multiplier_materials(faction_id)
	if received > 0 and runtime.contest is Royal and runtime.contest.evolution != null and faction_id == runtime.human_faction:
		var tax: int = runtime.contest.evolution.withhold(received, match_tick)
		if tax > 0:
			state.spend(faction_id, tax)
			received -= tax
	return received


func _materials_after_build_enabled() -> bool:
	return runtime.fire_system != null or (runtime.development != null and runtime.development.materials_after_build)


func _toggle_construction_gate(faction_id: int) -> bool:
	var state: ConstructionState = _active_construction()
	if state == null:
		return false
	if is_game_over or _restore_barrier_active or is_simulation_frozen():
		return false
	if _development_active():
		# The gate is a derived view of the mode in combined mode.
		return false
	if state.auxiliary_id(faction_id) != 0:
		return false
	var next_value: bool = not state.gate_enabled(faction_id)
	if not state.set_gate_enabled(faction_id, next_value):
		return false
	var chamber = runtime.chambers.get(faction_id)
	if chamber != null and is_instance_valid(chamber):
		chamber.set_construction_materials_enabled(next_value)
	return true


func _construction_build_block(faction_id: int) -> String:
	var state: ConstructionState = _active_construction()
	if state == null:
		return "not_active"
	if is_game_over:
		return "game_over"
	if _restore_barrier_active:
		return "restore_barrier"
	if is_simulation_frozen():
		return "frozen"
	if faction_id < 0 or faction_id >= runtime.faction_count:
		return "invalid_faction"
	if _development_active() and runtime.development.mode(faction_id) != int(DevelopmentState.Mode.CONSTRUCTION):
		return "mode"
	if state.auxiliary_id(faction_id) != 0:
		return "already_built"
	if state.balance(faction_id) < ConstructionState.COST:
		return "materials"
	if runtime.turret_roster == null or runtime.turret_roster.live_ids(faction_id).is_empty():
		return "eliminated"
	if runtime.combat_turrets.size() >= state.max_auxiliary_id:
		return "entity_cap"
	if runtime.turret_roster.next_id() > state.max_auxiliary_id:
		return "entity_cap"
	return ""


func _can_build_auxiliary(faction_id: int) -> bool:
	return _construction_build_block(faction_id).is_empty()


func _construction_position(cell: Vector2i) -> Vector2:
	var field: Battlefield = runtime.battlefield
	return field.to_global((Vector2(cell) + Vector2(0.5, 0.5)) * float(field.cell_size))


func _construction_local_position(cell: Vector2i) -> Vector2:
	return (Vector2(cell) + Vector2(0.5, 0.5)) * float(runtime.battlefield.cell_size)


const SWEEP_HALF_ANGLE: float = PI * 50.0 / 180.0
const SWEEP_SAMPLES: int = 21


func _construction_sweep_angles(aim: float) -> Array[float]:
	var angles: Array[float] = []
	for index in range(SWEEP_SAMPLES):
		var t: float = float(index) / float(SWEEP_SAMPLES - 1)
		angles.append(aim - SWEEP_HALF_ANGLE + 2.0 * SWEEP_HALF_ANGLE * t)
	return angles


func _construction_muzzle_outside(local_position: Vector2) -> bool:
	var field: Battlefield = runtime.battlefield
	var map_size: float = float(field.grid_size * field.cell_size)
	var map_center := Vector2.ONE * map_size * 0.5
	var aim: float = (map_center - local_position).angle()
	var muzzle_distance: float = GameConfig.TURRET_RADIUS + 17.0
	# The turret swings through the whole +-50 degree arc, so the endpoint test
	# alone could accept a site whose interior samples leave the board.
	for angle in _construction_sweep_angles(aim):
		var spawn: Vector2 = local_position + Vector2.RIGHT.rotated(angle) * muzzle_distance
		if not field.contains_local_point(spawn, 0.0):
			return true
	return false


func _construction_sweep_clear_for(terrain, map_size: float, local_position: Vector2, radius: float) -> bool:
	if terrain == null:
		return true
	var aim: float = (Vector2.ONE * map_size * 0.5 - local_position).angle()
	var muzzle_distance: float = radius + 17.0
	# Sample the swept fan, not only its two ends: several radial steps cover
	# the area between the turret body and the muzzle arc.
	for angle in _construction_sweep_angles(aim):
		var direction := Vector2.RIGHT.rotated(angle)
		for step in [0.5, 0.75, 1.0]:
			var point: Vector2 = local_position + direction * muzzle_distance * float(step)
			if not terrain.has_turret_clearance(point, radius):
				return false
	return true


func _construction_sweep_clear(field: Battlefield, local_position: Vector2, radius: float) -> bool:
	if field == null or field.fortress == null:
		return true
	return _construction_sweep_clear_for(field.fortress, float(field.grid_size * field.cell_size), local_position, radius)


func _construction_site_issue(faction_id: int, cell: Vector2i) -> String:
	if _active_construction() == null:
		return "未启用"
	var field: Battlefield = runtime.battlefield
	if not field.is_inside(cell) or not field.is_effective_cell(cell):
		return "战场外"
	if int(field.owners[cell.x][cell.y]) != faction_id:
		return "非己方领土"
	var local_position := _construction_local_position(cell)
	var map_size: float = float(field.grid_size * field.cell_size)
	var radius: float = GameConfig.TURRET_RADIUS
	if field.fortress != null:
		if not field.fortress.has_turret_clearance(local_position, radius):
			return "墙体冲突"
		if not _construction_sweep_clear(field, local_position, radius):
			return "炮口墙体冲突"
	if not field.contains_local_point(local_position, radius):
		return "炮体越界"
	if _construction_muzzle_outside(local_position):
		return "炮口越界"
	var world_position: Vector2 = field.to_global(local_position)
	for turret in runtime.combat_turrets.values():
		if turret == null or not is_instance_valid(turret):
			continue
		if world_position.distance_to(turret.global_position) < 2.0 * radius + 2.0:
			return "太靠近炮塔"
	return ""


func _find_default_construction_cell(faction_id: int, personality_preference: bool = false) -> Vector2i:
	var field: Battlefield = runtime.battlefield
	var primary: Turret = runtime.turrets.get(faction_id)
	var anchor := Vector2i(field.grid_size / 2, field.grid_size / 2)
	if primary != null and is_instance_valid(primary):
		anchor = field.world_to_cell(primary.global_position)
	var anchor_pos := Vector2(anchor) + Vector2(0.5, 0.5)
	# Profile-3 AI placement personality: keep legality/clearance identical, but
	# let DEFENSE prefer safe rear sites, ASSAULT/BLAST prefer forward sites
	# near the nearest enemy turret, and ECONOMY prefer close-to-own coverage.
	var enemy_points: Array[Vector2] = []
	var personality: int = int(FactionAIState.Personality.ASSAULT)
	if personality_preference and runtime.ai_state != null:
		personality = int(runtime.ai_state.personality[faction_id])
		var cell_size: float = float(field.cell_size)
		var relations: DiplomacyState = runtime.diplomacy
		var live_turrets: Array = runtime.combat_turrets.values()
		for t in live_turrets:
			if t == null or not is_instance_valid(t) or bool(t.is_destroyed):
				continue
			var tf: int = int(t.faction_id)
			if tf < 0 or tf == faction_id or (relations != null and relations.are_allies(faction_id, tf)) or tf >= runtime.faction_count:
				continue
			enemy_points.append(field.to_local(t.global_position) / cell_size)
		if enemy_points.is_empty():
			enemy_points.append(Vector2.ONE * float(field.grid_size) * 0.5)
	var best := Vector2i(-1, -1)
	var best_distance: float = INF
	var best_score: float = -INF
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			var candidate := Vector2i(x, y)
			if not _construction_site_issue(faction_id, candidate).is_empty():
				continue
			var candidate_pos := Vector2(candidate) + Vector2(0.5, 0.5)
			if personality_preference:
				var own_near: float = candidate_pos.distance_to(anchor_pos)
				var enemy_near: float = INF
				for ep in enemy_points:
					enemy_near = minf(enemy_near, candidate_pos.distance_to(ep))
				if not is_finite(enemy_near):
					enemy_near = 0.0
				var score: float = 0.0
				match personality:
					int(FactionAIState.Personality.DEFENSE):
						score = enemy_near - 0.15 * own_near
					int(FactionAIState.Personality.ECONOMY):
						score = -1.0 * own_near + 0.25 * enemy_near
					int(FactionAIState.Personality.BLAST):
						score = -0.75 * enemy_near - 0.10 * own_near
					_:
						score = -1.0 * enemy_near - 0.05 * own_near
				if score > best_score:
					best_score = score
					best = candidate
				continue
			var distance: float = Vector2(candidate - anchor).length_squared()
			if distance < best_distance:
				best_distance = distance
				best = candidate
	if runtime.telemetry != null:
		runtime.telemetry.set_buildable(
			faction_id,
			int(BattleTelemetry.Buildable.AVAILABLE) if best.x >= 0 else int(BattleTelemetry.Buildable.UNAVAILABLE)
		)
	return best


func _begin_construction_placement(faction_id: int, actor: int = 0) -> void:
	if not _actor_allowed(faction_id, actor):
		return
	if _construction_faction == faction_id:
		_cancel_construction_placement()
		return
	if not _can_build_auxiliary(faction_id):
		return
	# Placement modes are mutually exclusive in both directions: entering
	# construction targeting cancels any live local-gravity placement preview.
	if _local_gravity_target_faction >= 0:
		_cancel_local_gravity_targeting()
	_cancel_construction_placement()
	_construction_faction = faction_id
	_construction_preview = ConstructionPreviewScript.new()
	_construction_preview.name = "ConstructionPreview"
	_construction_preview.cell_size = runtime.battlefield.cell_size
	_construction_preview.z_index = 20
	runtime.battlefield.add_child(_construction_preview)
	var start_cell := _find_default_construction_cell(faction_id)
	if start_cell.x < 0:
		start_cell = runtime.construction.auxiliary_cell(faction_id, runtime.battlefield.grid_size)
	_update_construction_preview(start_cell)


func _cancel_construction_placement() -> void:
	_construction_faction = -1
	_construction_touch_cell = Vector2i(-1, -1)
	if _construction_preview != null and is_instance_valid(_construction_preview):
		_construction_preview.hide()
		_construction_preview.queue_free()
	_construction_preview = null


func _update_construction_preview(cell: Vector2i) -> void:
	if _construction_preview == null or not is_instance_valid(_construction_preview):
		return
	if not runtime.battlefield.is_inside(cell):
		_construction_preview.hide()
		return
	_construction_preview.show_cell(cell, _construction_site_issue(_construction_faction, cell))


func _construction_cell_at(viewport_position: Vector2) -> Vector2i:
	var field: Battlefield = runtime.battlefield
	var local_position := field.get_global_transform_with_canvas().affine_inverse() * viewport_position
	return Vector2i((local_position / float(field.cell_size)).floor())


func _confirm_construction_placement(cell: Vector2i) -> void:
	_update_construction_preview(cell)
	if _try_build_auxiliary(_construction_faction, cell, int(FactionAIState.Controller.HUMAN)):
		_cancel_construction_placement()


func _try_build_auxiliary(faction_id: int, cell: Vector2i, actor: int = 0) -> bool:
	if not _actor_allowed(faction_id, actor):
		return false
	if not _can_build_auxiliary(faction_id):
		return false
	if not _construction_site_issue(faction_id, cell).is_empty():
		return false
	var state: ConstructionState = _active_construction()
	if state == null or not bool(state.plan_build(faction_id, true).get("ok", false)):
		return false
	if runtime.match_random == null:
		return false
	var candidate_id: int = runtime.turret_roster.next_id()
	if candidate_id <= runtime.faction_count or candidate_id > state.max_auxiliary_id:
		return false
	var turret := Turret.new()
	turret.aim_at_center = true
	turret.sweep_random = runtime.match_random.get_extra_turret_stream(candidate_id)
	turret.projectile_random = runtime.match_random.get_stream(MatchRandom.Stream.PROJECTILE, faction_id)
	if turret.sweep_random == null:
		turret.free()
		return false
	turret.setup(faction_id, _construction_position(cell), runtime.battlefield, runtime.bullet_pool)
	turret.max_health = ceili(float(turret.max_health) / 2.0)
	turret.health = turret.max_health
	turret.name = "AuxiliaryTurret_%d" % candidate_id
	turret.is_auxiliary = true
	turret.show_lab_aim = true
	turret.set_all_turrets(runtime.combat_turrets)
	# Last recoverable check before the node enters the tree and consumes its
	# sweep RNG in _ready(). A duplicate tracking slot is an internal contract
	# violation, not a user error; fail before any world/account mutation.
	if not runtime.bullet_pool.can_track_turret(candidate_id, turret):
		turret.free()
		return false
	board_root.add_child(turret)
	var entity_id: int = runtime.turret_roster.register(turret)
	if entity_id != candidate_id:
		_abort_construction_internal_error("construction: entity id drifted (%d != %d)" % [entity_id, candidate_id])
		return false
	runtime.combat_turrets[entity_id] = turret
	turret.set_all_turrets(runtime.combat_turrets)
	_bind_multi_turret_signals(turret, true)
	if not runtime.bullet_pool.track_turret(entity_id, turret):
		_abort_construction_internal_error("construction: failed to track new turret %d" % entity_id)
		return false
	if not state.commit_build(faction_id, entity_id):
		_abort_construction_internal_error("construction: failed to commit build for faction %d" % faction_id)
		return false
	_confirm_player_action(faction_id, actor, "建成")
	if _development_active():
		# G4-C ruling D2: a successful build closes CONSTRUCTION and returns the
		# faction to production. This internal transition is part of the already
		# committed build transaction, so it cannot be blocked by the public
		# switch guards (chamber damage, freeze) that applied before the build.
		runtime.development.set_mode(faction_id, int(DevelopmentState.Mode.PRODUCTION))
		if _construction_faction == faction_id:
			_cancel_construction_placement()
		_apply_development_derived(faction_id)
	else:
		var chamber = runtime.chambers.get(faction_id)
		if chamber != null and is_instance_valid(chamber):
			chamber.set_construction_materials_enabled(false)
	if runtime.telemetry != null:
		# Built (or otherwise resolved): the cached site probe no longer applies.
		runtime.telemetry.set_buildable(faction_id, int(BattleTelemetry.Buildable.UNKNOWN))
	_refresh_add_ball_button(faction_id)
	_bind_visual_turret(turret)
	presentation_events.structure.emit(&"build", turret)
	_war_review_record("build", faction_id, "aux=%d cell=%d,%d" % [
		entity_id, cell.x, cell.y
	], entity_id, {"cell": [cell.x, cell.y], "cost": ConstructionState.COST})
	return true


func _abort_construction_internal_error(message: String) -> void:
	# A registered/tracked entity cannot be safely un-registered without a
	# historical-ID release API. Stop the abnormal match instead of continuing
	# with a partially committed construction transaction.
	push_error(message)
	_show_center_banner("建设异常", message, Color(1.0, 0.36, 0.36), false)
	if is_game_over:
		return
	is_game_over = true
	if audio_manager != null:
		audio_manager.leave_battle()
	_stop_all_actions_for_game_over()


func _buy_add_ball(faction_id: int, actor: int = 0) -> bool:
	if not _actor_allowed(faction_id, actor):
		return false
	var economy: ReserveEconomy = _active_reserve_economy()
	if economy == null or not runtime.chambers.has(faction_id):
		return false
	var chamber = runtime.chambers.get(faction_id)
	if chamber == null or not is_instance_valid(chamber):
		return false
	if not _reserve_add_ball_block(faction_id).is_empty():
		return false
	var bought: bool = economy.try_buy_control_ball(
		faction_id, true, Callable(chamber, "add_control_ball_for_purchase")
	)
	if bought:
		_refresh_add_ball_button(faction_id)
		_war_review_record("buy_ball", faction_id, "cost=%d balls=%d" % [
			economy.add_ball_cost(), chamber.balls.size()
		], 0, {"cost": economy.add_ball_cost(), "balls": chamber.balls.size()})
		_show_center_banner(
			GameConfig.faction_name(faction_id) + " · 购买加球",
			"储备 -%d；控制球 %d/%d" % [economy.add_ball_cost(), chamber.balls.size(), GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER],
			GameConfig.faction_color(faction_id),
			true
		)
	return bought


func _buy_lucky_blast(faction_id: int, actor: int = 0) -> int:
	if not _actor_allowed(faction_id, actor):
		return 0
	var economy: ReserveEconomy = _active_reserve_economy()
	if economy == null or runtime.turret_roster == null:
		return 0
	if not runtime.chambers.has(faction_id):
		return 0
	var chamber = runtime.chambers.get(faction_id)
	if chamber == null or not is_instance_valid(chamber) or chamber.is_damaged:
		return 0
	if not _reserve_blast_block(faction_id).is_empty():
		return 0
	var candidates: Array = _lucky_blast_candidates(faction_id)
	var changed: int = economy.try_buy_lucky_blast(
		faction_id, true, candidates, Callable(self, "_apply_lucky_blast").bind(faction_id)
	)
	if changed > 0:
		_refresh_add_ball_button(faction_id)
		_war_review_record("buy_blast", faction_id, "cost=%d cells=%d" % [
			economy.lucky_blast_cost(), changed
		], 0, {"cost": economy.lucky_blast_cost(), "changed_cells": changed})
		_show_center_banner(
			"幸运爆炸",
			"夺取 %d 格领土" % changed,
			GameConfig.faction_color(faction_id),
			true
		)
	return changed


func _lucky_blast_candidates(faction_id: int) -> Array:
	var started: int = Time.get_ticks_usec()
	var out: Array = []
	if runtime.battlefield == null:
		last_blast_query_us = Time.get_ticks_usec() - started
		return out
	var field = runtime.battlefield
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			var cell := Vector2i(x, y)
			if not field.is_effective_cell(cell):
				continue
			if (runtime.map_id == MapRules.THRONE and Contest.KEEP.has_point(cell)) \
					or (runtime.map_id == MapRules.ROYAL_COURT and Royal.gate_at(cell) >= 0):
				continue
			var owner: int = int(field.owners[x][y])
			if owner < 0 or owner == faction_id:
				continue
			# D1 ally immunity: an ally's territory is never a blast target.
			if runtime.diplomacy != null and runtime.diplomacy.are_allies(faction_id, owner):
				continue
			out.append(Vector2i(x, y))
	last_blast_query_us = Time.get_ticks_usec() - started
	return out


# Territory-only effect: no turret damage, no facility claim, no wall damage.
# Argument order matches ReserveEconomy.try_buy_lucky_blast's bind order:
# the effect receives (center, radius) and Main's faction bind is appended.
func _apply_lucky_blast(center: Vector2i, radius: int, faction_id: int) -> int:
	var changed: int = 0
	var field = runtime.battlefield
	if field == null:
		return 0
	for dx in range(-radius, radius + 1):
		for dy in range(-radius, radius + 1):
			if dx * dx + dy * dy > radius * radius:
				continue
			var cell := center + Vector2i(dx, dy)
			# Random territorial blasts cannot bypass the inner gates.
			if (runtime.map_id == MapRules.THRONE and Contest.KEEP.has_point(cell)) \
					or (runtime.map_id == MapRules.ROYAL_COURT and Royal.gate_at(cell) >= 0):
				continue
			# D1 ally immunity: a blast radius never takes allied territory.
			if runtime.diplomacy != null and runtime.diplomacy.are_allies(faction_id, field.owner_at(cell)):
				continue
			changed += field.claim_cell(cell, faction_id)
	if changed > 0:
		presentation_events.blast.emit(center, radius, faction_id)
	return changed

# F2-A: in the decoupled pipeline the turret queue drains independently of the
# chamber. In the classic/lab pipeline the chamber lock still follows the burst.
func _on_turret_burst_progress(faction_id, remaining, source: Turret = null) -> void:
	if runtime.fire_system == null and runtime.chambers.has(faction_id):
		var chamber: ControlChamber = runtime.chambers[faction_id]
		if not runtime.multi_turret_lab or source == chamber.linked_turret:
			chamber.update_locked_remaining(remaining)
	_refresh_add_ball_button(faction_id)

func _on_turret_burst_lock_changed(faction_id, locked, source: Turret = null) -> void:
	if runtime.fire_system == null and runtime.chambers.has(faction_id):
		var chamber: ControlChamber = runtime.chambers[faction_id]
		if not runtime.multi_turret_lab or source == chamber.linked_turret:
			chamber.set_locked(locked)
	_refresh_add_ball_button(faction_id)

func _court_finish(victim: int, source: Turret, eliminated: bool) -> void:
	if not runtime.contest is Royal or not is_instance_valid(source):
		return
	var me: int = runtime.human_faction
	var killer := source.final_shooter
	var released := 0
	if eliminated and victim > 0:
		var cells: Array = runtime.contest.release_land(runtime, victim, source)
		released = cells.size()
	var env = runtime.contest.diplomacy
	var p: Dictionary = env.pact
	var joined: bool = p.get("foe") == victim and p.status == Royal.Envoys.AGREED and env.remaining(match_tick) > 0 and killer in [me, p.partner]
	if me < 0 or (killer != me and not joined):
		if released > 0 and me >= 0 and victim != me and _diplomacy_faction_alive(me):
			_show_center_banner(GameConfig.faction_name(victim) + "溃败", "%d 格失守 · 点空地抢占" % released, Color("#ffda8b"), true)
		return
	var together: bool = joined and p.proof == 3
	var who := "我方" if killer == me else GameConfig.faction_name(killer)
	var title := "联手击溃" if together else who + "击溃"
	if not eliminated:
		title = "联手拆炮" if together else who + "拆炮"
	var detail := GameConfig.faction_name(victim) + ("出局" if eliminated else "仍有炮塔存活")
	if together:
		detail += "  ·  " + who + "最后一击"
	if released > 0:
		title += " · " + GameConfig.faction_name(victim)
		detail = "%s · 点空地连占" % (who + "收尾" if together else "%d 格失守" % released)
	_show_center_banner(title, detail, GameConfig.faction_color(killer).lightened(0.4), true)
	if is_instance_valid(battle_fx) and battle_fx_enabled and (eliminated or together):
		battle_fx.joint_win(source, [me, p.partner] if together else [killer])


func _on_turret_destroyed(faction_id: int, source: Turret = null) -> void:
	# A neutral facility can be destroyed only through a state that should not
	# occur in v1 (no re-claim, no neutral damage). Keep the handler safe anyway:
	# there is no chamber or representative to update for faction -1.
	if faction_id < 0:
		return
	var entity_id: int = 0
	if source != null and is_instance_valid(source) and runtime.turret_roster != null:
		entity_id = int(runtime.turret_roster.id_of(source))
	var eliminated: bool = runtime.turret_roster == null or runtime.turret_roster.live_ids(faction_id).is_empty()
	if eliminated:
		presentation_events.eliminated.emit(faction_id)
	_war_review_record("turret_destroyed", faction_id, "entity=%d" % entity_id, entity_id, {
		"primary": entity_id == faction_id + 1,
		"shooter": source.final_shooter if is_instance_valid(source) else -1,
		"eliminated": eliminated,
	})
	if eliminated:
		_war_review_record("elimination", faction_id, "entity=%d" % entity_id, entity_id, {})
		# F3 settlement: an eliminated faction's active flood is cancelled (its
		# reserve is released; inventory and emit_accum stay conserved in place,
		# never transferred/refunded/deleted).
		if runtime.fire_system != null:
			runtime.fire_system.cancel_flood(faction_id)
		# D1: elimination clears the alliance (no land inheritance, no blame).
		# Same-tick order: this callback runs inside child physics, so clearing
		# is immediate for any later bullet/collision in the same tick; the
		# final-two rule is enforced right here too (no next-tick window).
		if runtime.diplomacy != null:
			var treaties: DiplomacyState = runtime.diplomacy
			for side in treaties.faction_count:
				if treaties.objective[side] == faction_id and side < treaties.ally_of(side):
					var result := DiplomacyState.Joint.report(treaties, side, faction_id, match_tick)
					AllianceCampaign.settle_relief(self, side, faction_id)
					DiplomacyState.Aftermath.begin(self, side, result)
					_war_review_record("diplomacy", side, "campaign_won", treaties.ally_of(side), result)
					if runtime.human_faction in result.members:
						if is_instance_valid(_player_command_panel):
							_player_command_panel.joint_banner.victory(result)
						if result.joint_kill:
							_show_center_banner("联军大捷", "%s完成最后一击 · %s出局" % [
								GameConfig.faction_name(result.killer), GameConfig.faction_name(faction_id)
							], Color("#ffda8b"), true)
						if result.joint_kill and is_instance_valid(battle_fx) and is_instance_valid(source):
							battle_fx.joint_win(source, result.attackers)
			var former_ally: int = runtime.diplomacy.on_faction_eliminated(faction_id)
			if former_ally >= 0:
				_war_review_record("diplomacy", faction_id, "dissolve ally=%d eliminated" % former_ally, 0, {
					"phase": "ally_eliminated", "faction": faction_id, "ally": former_ally,
				})
			_diplomacy_enforce_final_two()
		# D2: an eliminated faction's active local field ends immediately.
		if runtime.local_gravity != null:
			if runtime.local_gravity.cancel_for_faction(faction_id):
				_war_review_record("local_gravity", faction_id, "cancel eliminated", 0, {
					"phase": "cancel", "reason": "eliminated",
				})
			if _local_gravity_target_faction == faction_id:
				_cancel_local_gravity_targeting()
	# First reserve land for a possible postwar negotiation.
	_court_finish(faction_id, source, eliminated)
	if runtime.chambers.has(faction_id):
		var chamber: ControlChamber = runtime.chambers[faction_id]
		if eliminated:
			chamber.set_damaged()
		elif runtime.multi_turret_lab:
			var survivor: Turret = runtime.turret_roster.next_live_turret(faction_id)
			# The old faction view is used by event eligibility and HUD;
			# it must point to a living representative, not a dead primary.
			if runtime.turrets.get(faction_id) == source:
				runtime.turrets[faction_id] = survivor
				if player_view != null and player_view.faction == faction_id:
					player_view.bind(runtime, faction_id, player_view.angle, battle_fx_enabled)
			if chamber.linked_turret == source:
				# Destroyed turret already emitted zero progress/unlock.
				# Unfired shots are lost, as in classic; no extra batch/refund.
				chamber.set_linked_turret(survivor)
	_refresh_add_ball_button(faction_id)
	if runtime.multi_turret_lab:
		_refresh_lab_route(faction_id)
		_on_scores_changed(current_score_counts)
	_check_winner()

# Both primary hits in a single physics step must be seen together.
func _settle_contest() -> void:
	var c = runtime.contest
	if c == null or is_game_over or _restore_barrier_active or match_tick <= c.settled or match_tick == 0:
		return
	c.settled = match_tick
	if c.mode == Contest.THRONE:
		var before: int = c.king
		c.count_tiles(runtime.battlefield)
		c.advance(runtime.turret_roster.live_factions())
		if before != c.king:
			_on_scores_changed(current_score_counts)
			_show_center_banner("王座易主" if c.king >= 0 else "王座失守",
				GameConfig.faction_name(c.king) + "开始守城" if c.king >= 0 else "重夺 9 格即可称王", Color("#ffd178"), true)
	var result: Dictionary = c.verdict(runtime)
	if court_trial != null:
		if court_trial.step(self, result.ended):
			_finish_court_trial()
		elif bounty_active() and match_tick % MatchClock.TICKS_PER_SECOND == 0:
			_update_battle_meta()
		return
	if c is Royal and c.trained:
		c.settle_training(self, result.ended)
	if result.ended:
		_end_match(result)


func _check_winner() -> void:
	if runtime.contest != null:
		return
	if is_game_over:
		return
	if game_layer == null or runtime.battlefield == null or runtime.turrets.is_empty():
		return

	var mode_name: String = GameConfig.get_game_mode_name()
	var counts: Dictionary = runtime.battlefield.count_cells_by_team()

	var time_expired: bool = mode_name == GameConfig.GAME_MODE_TIMED and game_elapsed_time >= GameConfig.get_time_limit_seconds()
	var total_cells: int = _battlefield_total_cells()

	var result: Dictionary = WinConditionEvaluator.evaluate(mode_name, runtime.turrets, counts, total_cells, time_expired, runtime.turret_roster, runtime.faction_count)

	if not result.ended:
		return
	_end_match(result)


func _end_match(result: Dictionary) -> void:
	# Sample the real final state before any presentation cleanup clears bullets.
	_war_review_summary(match_tick)
	_cancel_pending_industrialization_at_end(match_tick)
	_terminate_gravity_at_end(match_tick)
	_terminate_local_gravity_at_end(match_tick)
	if runtime.contest is Royal:
		var teams: String = runtime.contest.reveal()
		var title := "我方胜利" if runtime.human_faction in result.winners else "我方落败"
		var keep = runtime.turret_roster.entity(1)
		var decisive: String = result.sub_text
		if keep.is_destroyed and keep.final_shooter >= 0:
			decisive += "  ·  %s最后一击" % GameConfig.faction_name(keep.final_shooter)
		var victors := PackedStringArray()
		for f in result.winners:
			victors.append(GameConfig.faction_name(f))
		var credit := "、".join(victors) + (" 共同获胜" if victors.size() > 1 else " 独胜")
		if runtime.formal_config.has("career_id") and first_siege == null:
			var me: int = runtime.human_faction
			var reward := CourtBuild.settle(runtime.formal_config.career_id, me in result.winners, me in runtime.contest.owners)
			credit += "  ·  " + reward
		_war_review_record("end", result.winner, Royal.MODE, 0, {"draw": false, "court": true,
			"winners": result.winners, "teams": teams, "sub_text": decisive, "fallen": keep.is_destroyed})
		presentation_events.finished.emit(result.winner)
		GameStateCoordinator._apply_game_over(self, _hud_ref("winner_label"), title, decisive + "\n" + credit + "\n" + teams, Color("#ffda8b"))
		if first_siege == null and runtime.battlefield.court_art_enabled() and runtime.human_faction >= 0:
			BannerController.court_letter(_hud_ref("opening_banner"), runtime, result.winners)
		return
	if runtime.contest != null and runtime.contest.mode == Contest.CAPITALS:
		var c = runtime.contest
		var winners := []
		for f in 6:
			if c.patron[f] == result.winner:
				winners.append(f)
		var title := "双都同陷 · 平局" if result.draw else ("我方胜利" if runtime.human_faction in winners else "我方落败")
		_war_review_record("end", result.winner, "capitals", 0, {"draw": result.draw, "winners": winners, "teams": c.reveal(), "sub_text": result.sub_text})
		presentation_events.finished.emit(result.winner)
		GameStateCoordinator._apply_game_over(self, _hud_ref("winner_label"), title, c.reveal(), Color("#ffda8b"))
		return
	if result.draw:
		_war_review_record("end", -1, "draw", 0, {"draw": true, "sub_text": result.sub_text})
		_finish_as_draw(result.sub_text)
	else:
		_war_review_record("end", int(result.winner), "winner", 0, {
			"draw": false, "sub_text": result.sub_text,
		})
		_finish_with_winner(result.winner, result.sub_text)

func _terminate_gravity_at_end(tick: int) -> void:
	# The war may end inside 360-405 s. Mark a distinct early termination; never
	# advance a future tick or claim the natural 405 s end.
	if runtime.gravity_field == null:
		return
	# The war can also end exactly on (or after) the natural end tick, in the
	# same frame the field would have ended. Drive the natural end there instead
	# of leaving the field active or inventing an early termination.
	if tick >= int(runtime.gravity_field.end_tick):
		_tick_gravity_lens(tick)
		return
	if not runtime.gravity_field.terminate_early(tick):
		return
	if runtime.bullet_pool != null:
		runtime.bullet_pool.set_gravity_field(null)
	_war_review_record("event_apply", -1, "gravity_lens end war", 0, {
		"event": "gravity_lens", "phase": "end", "reason": "war_end", "tick": tick,
	})
	_show_center_banner(
		"引力透镜结束",
		"战争结束，引力场提前终止",
		Color(0.48, 0.78, 1.0),
		true
	)


func _terminate_local_gravity_at_end(tick: int) -> void:
	# Match end/abort ends every active local field immediately and records an
	# explicit war-review fact (distinct from natural expiry or elimination).
	if runtime.local_gravity == null:
		return
	var state = runtime.local_gravity
	var cancelled: Array = []
	for faction_id in range(state.faction_count):
		var active_field = state.field_for_faction(faction_id)
		if active_field != null:
			cancelled.append({
				"faction": int(faction_id),
				"start_tick": int(active_field.start_tick),
				"end_tick": int(active_field.end_tick),
			})
	if cancelled.is_empty():
		_cancel_local_gravity_targeting()
		return
	state.cancel_all()
	_cancel_local_gravity_targeting()
	for entry in cancelled:
		var fid: int = int(entry.get("faction", -1))
		_war_review_record("local_gravity", fid, "cancel war_end", 0, {
			"phase": "cancel", "reason": "war_end", "faction": fid,
			"tick": tick, "start_tick": int(entry.get("start_tick", 0)),
			"end_tick": int(entry.get("end_tick", 0)),
		})
	if _local_gravity_renderer != null and is_instance_valid(_local_gravity_renderer):
		_local_gravity_renderer.queue_redraw()


func _cancel_pending_industrialization_at_end(tick: int) -> void:
	# Queued rewards are not delivered. Cancel them before the end-of-match unlock
	# can apply the queued modifier, and record the cancellation as a real fact.
	if runtime.phase_event == null or not runtime.phase_event.is_enabled():
		return
	if runtime.phase_event.cancel_pending_rewards(tick) <= 0:
		return
	_war_review_industrialization_rewards(tick)


func _finish_with_winner(faction_id: int, sub_text: String) -> void:
	presentation_events.finished.emit(faction_id)
	GameStateCoordinator.finish_with_winner(self, _hud_ref("winner_label"), faction_id, sub_text)

func _finish_as_draw(sub_text: String) -> void:
	presentation_events.finished.emit(-1)
	GameStateCoordinator.finish_as_draw(self, _hud_ref("winner_label"), sub_text)

func _stop_all_actions_for_game_over() -> void:
	_terminate_local_gravity_at_end(match_tick)
	_cancel_local_gravity_targeting()
	if dev_speed != null:
		dev_speed.finish_match()
	# F3 match-end settlement: cancel any running flood cast (reserve released;
	# inventory and emit_accum remain conserved as unspent, no live firing).
	if runtime.fire_system != null:
		runtime.fire_system.cancel_all_floods()
	GameStateCoordinator.stop_actions_for_game_over(
		runtime.combat_turrets if runtime.multi_turret_lab else runtime.turrets,
		runtime.chambers,
		Callable(self, "_refresh_add_ball_button"),
		Callable(self, "_clear_bullets"),
		runtime.event_controller,
		runtime.event_view
	)

func _on_scores_changed(counts: Dictionary) -> void:
	current_score_counts = counts.duplicate()
	# Turret state is presentation input only: it changes what the card says,
	# never what the simulation does. A faction can sit at 0% with its turret
	# alive, and that must not read as eliminated.
	var turret_states: Dictionary = {}
	for faction_id in range(runtime.faction_count):
		var turret = runtime.turrets.get(faction_id)
		turret_states[faction_id] = turret != null and is_instance_valid(turret) \
			and bool(turret.is_destroyed)
	var status_texts: Dictionary = {}
	if runtime.formal_mode:
		for faction_id in range(runtime.faction_count):
			var alive: bool = runtime.turret_roster == null or not runtime.turret_roster.live_ids(faction_id).is_empty()
			if runtime.current_layout.get("court_strip", false) and runtime.turret_roster != null:
				turret_states[faction_id] = not alive
			var label_text: String = "存活"
			if not alive:
				label_text = "已淘汰"
			else:
				if faction_id == int(runtime.human_faction):
					label_text = "我方"
				elif faction_id == int(runtime.observed_faction):
					label_text = "观察"
				if runtime.diplomacy != null:
					var dsum: Dictionary = get_diplomacy_summary(faction_id)
					var partner := int(dsum.get("ally", -1))
					var human := int(runtime.human_faction)
					if human >= 0 and runtime.diplomacy.goal(human) == faction_id:
						label_text = "合围目标"
					elif human >= 0 and runtime.diplomacy.goal(faction_id) == human:
						label_text = "围攻我方"
					elif partner >= 0:
						if runtime.diplomacy.are_allies(faction_id, human):
							label_text = "援军" if runtime.diplomacy.support[faction_id] >= 0 else "盟友"
						else:
							label_text = "我方" if faction_id == human else "盟·" + _v07_short_faction_name(partner)
					elif int(dsum.get("pending_in", -1)) >= 0:
						label_text += "·待复"
					elif int(dsum.get("pending_out", -1)) >= 0:
						label_text += "·已提"
			if runtime.contest is Royal:
				if not alive:
					label_text = "出局·" + runtime.contest.visible_role(faction_id, runtime.human_faction, false)
				elif faction_id == 0:
					label_text = "君主"
				elif label_text == "存活" and runtime.contest.targets[faction_id] >= 0:
					label_text = runtime.contest.clue(faction_id)
			elif alive and runtime.contest != null:
				if runtime.contest.mode == Contest.CAPITALS and faction_id in [0, 3]:
					label_text = "我方首都" if runtime.contest.patron[runtime.human_faction] == faction_id else "敌方首都"
				elif runtime.contest.king == faction_id:
					label_text = "守擂中"
			if alive and faction_id == runtime.human_faction and runtime.multi_turret_lab \
					and runtime.turret_roster.live_ids(faction_id).size() > 1:
				label_text = "切换·" + _lab_turret_role(_next_lab_turret(faction_id), faction_id)
			status_texts[faction_id] = label_text
	RuntimeHudController.update_top_bar(
		counts,
		_ui_runtime_ref("top_bar_segments", {}),
		_ui_runtime_ref("top_bar_labels", {}),
		_ui_runtime_ref("top_bar_name_labels", {}),
		_ui_runtime_ref("top_bar_state_labels", {}),
		turret_states,
		is_mobile_layout,
		runtime.multi_turret_lab,
		_battlefield_total_cells(),
		_faction_display_names(),
		status_texts,
		int(runtime.human_faction) if runtime.formal_mode else -1,
		int(runtime.observed_faction) if runtime.formal_mode else -1
	)
	if runtime.current_layout.get("court_strip", false):
		var canvas = _hud_ref("ui_canvas")
		if is_instance_valid(canvas):
			canvas.update_court_strip(counts, runtime.human_faction, turret_states, runtime.observed_faction)
	_update_battle_meta()


func _update_battle_meta() -> void:
	var clock = _hud_ref("timer_label")
	var leader = null if runtime.current_layout.get("court_strip", false) else _hud_ref("leader_label")
	RuntimeHudController.update_meta(clock, _hud_ref("stage_label"), leader, current_score_counts, game_elapsed_time, _battlefield_total_cells(), runtime.faction_count, _faction_display_names(), runtime.turrets)
	if runtime.contest is Royal and is_instance_valid(leader):
		leader.text = leader.text.replace("领先：", "领土 ").replace("并列：", "领土并列 ")
	if court_trial != null and is_instance_valid(clock):
		clock.text = court_trial.clock_text()
		clock.add_theme_font_size_override("font_size",16)
	elif is_instance_valid(clock) and runtime.fire_system != null and runtime.fire_system.opening_ticks_left > 0:
		clock.text = "首轮 %d秒" % ceili(float(runtime.fire_system.opening_ticks_left) / MatchClock.TICKS_PER_SECOND)


func _faction_display_names(nickname: bool = false) -> Dictionary:
	var names := MapRules.faction_display_names(runtime.map_id, runtime.faction_count, nickname)
	if nickname and MapRules.faction_setup(runtime.map_id).is_empty():
		for f in names:
			names[f] = commander_name(f)
	return names


func commander_name(f: int) -> String:
	return FormalMatchConfigScript.commander_name(GameConfig.faction_nickname(f), f,
		runtime.human_faction, runtime.formal_config.get("callsign", ""))

func _show_center_banner(title_text: String, sub_text: String, accent: Color, auto_hide: bool) -> void:
	_set_hud_ref(
		"opening_banner",
		BannerController.show(
			self,
			_hud_ref("ui_canvas"),
			_hud_ref("opening_banner"),
			_view_size,
			runtime.current_layout,
			title_text,
			sub_text,
			accent,
			auto_hide
		)
	)

func _sync_chamber_game_elapsed_time() -> void:
	for chamber in runtime.chambers.values():
		if chamber != null and is_instance_valid(chamber):
			chamber.set_game_elapsed_time(game_elapsed_time)
			chamber.queue_redraw()

func _flush_battle_view() -> void:
	if is_instance_valid(runtime.battlefield):
		runtime.battlefield.flush_visual_update()
		runtime.battlefield.flush_score_emit()
	if is_instance_valid(runtime.bullet_pool) and is_instance_valid(runtime.bullet_pool.trail_layer):
		runtime.bullet_pool.trail_layer.queue_redraw()

func _toggle_pause() -> void:
	if dev_speed != null:
		dev_speed.clock.cancel_step()
	if GameStateCoordinator.should_ignore_pause(is_game_over, game_layer):
		return
	_cancel_construction_placement()
	_cancel_local_gravity_targeting()
	if is_instance_valid(_player_command_panel):
		_player_command_panel.field_orders.close()
	GameStateCoordinator.apply_pause_toggle(
		get_tree(),
		_hud_ref("pause_overlay"),
		_hud_ref("pause_button"),
		Callable(self, "_save_on_pause")
	)
	_set_formal_panel_paused(get_tree().paused)
	# Pausing must not leave battle sounds ringing, and resuming must not replay
	# a backlog: events are played immediately, so stopping is the whole story.
	if audio_manager != null:
		audio_manager.on_pause_changed(get_tree().paused)

func _save_on_pause() -> void:
	var hint := "教学不存档，退出后可重新练习。"
	if court_trial is Bounty:
		hint = "赏金行动已独立保存，可从残局挑战继续。" if _save_game_progress().ok else "行动保存失败，请恢复战斗后重试。"
	elif court_trial != null:
		hint = "挑战不占用普通存档，退出后重新挑战。"
		if court_trial.series != null:
			hint = "退出后保留远征比分和补给，本场从头开始。"
	elif first_siege == null:
		var result := _save_game_progress()
		hint = "进度已保存，可以继续或退出。" if result.get("ok", false) else "保存失败，请稍后重试。"
	var canvas = _hud_ref("ui_canvas")
	if is_instance_valid(canvas):
		canvas.pause_panel.get_node("PauseHintLabel").text = hint


func _set_formal_panel_paused(paused_now: bool) -> void:
	if game_layer == null:
		return
	var panel = game_layer.get_node_or_null("FormalMatchPanel")
	if panel != null and is_instance_valid(panel):
		if panel.has_meta("v071_legacy_hidden"):
			return
		# The formal panel sits on layer 85, above the pause overlay at layer 3.
		panel.visible = not paused_now


func court_surface() -> int:
	return maxi(0, PlayerSettingsStore.SURFACES.find(player_settings.get("court_surface", "frost")))


func select_court_surface(mode: int) -> void:
	if mode < 0 or mode >= PlayerSettingsStore.SURFACES.size() or mode == court_surface():
		return
	player_settings.court_surface = PlayerSettingsStore.SURFACES[mode]
	var settings = _hud_ref("settings_panel")
	if is_instance_valid(settings):
		settings.sync_surface(mode)
	PlayerSettingsStore.save_settings(player_settings)
	court_surface_changed.emit(mode)


func _apply_effect_setting() -> void:
	var reduced := bool(player_settings.get("low_effect_mode", false))
	if ArtStyleScript.player_low_effect == reduced:
		return
	ArtStyleScript.player_low_effect = reduced
	if runtime != null and is_instance_valid(runtime.battlefield):
		var board = runtime.battlefield
		board.queue_redraw()
		_refresh_chassis()
		if is_instance_valid(board.fortress_renderer):
			board.fortress_renderer.queue_redraw()


func _on_player_settings_changed(settings: Dictionary) -> void:
	var previous_surface := court_surface()
	var event_log_changed: bool = bool(player_settings.get("show_event_log", true)) != bool(settings.get("show_event_log", true))
	var previous_window_mode: String = DisplaySettings.window_mode_from_settings(player_settings)
	player_settings = settings.duplicate()
	_apply_effect_setting()
	if previous_surface != court_surface():
		court_surface_changed.emit(court_surface())
	# Volume moves the bus graph immediately; the panel already wrote the value
	# through, so a restart is not needed for any of these.
	_apply_audio_settings()
	_apply_performance_setting()
	DisplaySettings.apply(player_settings)
	if DisplaySettings.window_mode_from_settings(player_settings) != previous_window_mode:
		# Explicit user choice from the settings panel: apply immediately even
		# if this process was launched with a fixed probe resolution.
		DisplaySettings.apply_window_mode(player_settings, true)
	if event_log_changed:
		_apply_event_log_setting()

func _apply_performance_setting() -> void:
	var enabled: bool = bool(player_settings.get("show_performance_info", false))
	RuntimeHudController.set_performance_visible(enabled)
	var compact_bar_hides: bool = _player_command_panel != null and is_instance_valid(_player_command_panel) \
		and _player_command_panel.is_compact_layout() and _player_command_panel.has_method("_command_live") \
		and _player_command_panel._command_live()
	for key in ["fps_label", "fps_bg"]:
		var control = _hud_ref(key)
		if control != null and is_instance_valid(control):
			control.visible = enabled and not is_mobile_layout and not compact_bar_hides

func _apply_event_log_setting() -> void:
	var enabled: bool = bool(player_settings.get("show_event_log", true))
	if runtime.event_controller != null and is_instance_valid(runtime.event_controller):
		runtime.event_controller.event_log_visible = enabled
	var clean_hide: bool = _v071_formal_player_ui_active()
	for key in ["event_log_label", "event_log_toggle_btn"]:
		var control = _hud_ref(key)
		if control != null and is_instance_valid(control):
			control.visible = enabled and not clean_hide
	_refresh_event_log()


func _toggle_war_event_overlay() -> void:
	var label = _hud_ref("event_log_label")
	var toggle = _hud_ref("event_log_toggle_btn")
	if label == null or not is_instance_valid(label):
		return
	var show_now: bool = not label.visible
	label.visible = show_now
	if toggle != null and is_instance_valid(toggle):
		toggle.visible = show_now
	if show_now:
		_refresh_event_log()


func _toggle_debug_info_ui() -> void:
	player_settings["show_performance_info"] = not bool(player_settings.get("show_performance_info", false))
	PlayerSettingsStore.save_settings(player_settings)
	_apply_performance_setting()


func _v07_short_faction_name(fid: int) -> String:
	if fid < 0 or fid >= runtime.faction_count:
		return "全局"
	if not MapRules.faction_setup(runtime.map_id).is_empty():
		return MapRules.faction_display_name(runtime.map_id, fid)
	return GameConfig.faction_name(fid)


func _format_war_feed_record(entry: Dictionary) -> String:
	var kind: String = str(entry.get("kind", ""))
	var fid: int = int(entry.get("faction", -1))
	var detail: String = str(entry.get("detail", ""))
	var payload: Dictionary = entry.get("payload", {}) if entry.get("payload") is Dictionary else {}
	var fname: String = _v07_short_faction_name(fid)
	match kind:
		"diplomacy":
			var partner: int = int(payload.get("ally", payload.get("b", entry.get("entity_id", -1))))
			if payload.has("partner"):
				partner = int(payload.get("partner", partner))
			var foe := int(payload.get("objective", -1))
			if detail == "settlement":
				return str(payload.get("outcome", "边境划分"))
			if detail == "reward":
				return "%s 履约，给援军 %s %d 格" % [fname, _v07_short_faction_name(partner), payload.cells]
			if detail == "relief":
				return "%s 支援 %s，三方合围 %s" % [fname, _v07_short_faction_name(partner), _v07_short_faction_name(foe)]
			if detail in ["peace", "renew", "mutual"]:
				var action: String = DiplomacyState.Terms.LABELS[detail]
				return "%s 与 %s %s" % [fname, _v07_short_faction_name(partner), action]
			if detail == "aid":
				return "%s 向 %s 增援 %d 火力" % [fname, _v07_short_faction_name(partner), payload.fire]
			if detail == "counter":
				return "%s 要求 %s 加价至 %d 格" % [fname, _v07_short_faction_name(partner), payload.cells]
			if detail in ["campaign_end", "campaign_won"]:
				var outcome := "合围告捷" if payload.get("joint_kill", false) else "目标出局"
				return "%s 与 %s %s" % [fname, _v07_short_faction_name(partner), "合围期满" if detail == "campaign_end" else outcome]
			if foe >= 0 and detail.contains("accept"):
				return "%s 与 %s 合围 %s" % [fname, _v07_short_faction_name(partner), _v07_short_faction_name(foe)]
			if detail.contains("accept"):
				return "%s 与 %s 结盟" % [fname, _v07_short_faction_name(partner)]
			if detail.contains("betray"):
				return "%s 背叛 %s" % [fname, _v07_short_faction_name(partner)]
			if detail.contains("forced_dissolve") or detail.contains("dissolve"):
				return "%s 与 %s 盟约解除" % [fname, _v07_short_faction_name(partner)]
			if detail.contains("propose"):
				var target: int = int(payload.get("target", partner))
				return "%s 向 %s 提议结盟" % [fname, _v07_short_faction_name(target)]
			if detail.contains("expire"):
				return "一项结盟提案已过期"
			if detail.contains("reject"):
				var reason := str(payload.get("reason", ""))
				if reason.begins_with("terms_changed"):
					return "补偿地块已变化，提案失效"
				if reason == "two_left":
					return "仅余两方，无法结盟"
				if reason == "counter_refused":
					return "对方拒绝加价"
				return "一项结盟提案被拒绝"
			return "外交关系发生变化"
		"build":
			return "%s 建成副炮台" % fname
		"turret_upgrade":
			return "%s 升级炮台到 Lv.%d" % [fname, int(payload.get("level", 0)) + 1]
		"turret_destroyed":
			if bool(payload.get("eliminated", false)):
				return ""
			return "%s 一座炮台被摧毁" % fname
		"elimination":
			return "%s 被淘汰" % fname
		"buy_blast":
			return "%s 发动幸运爆炸" % fname
		"fire_flood":
			return "%s 发动火力泄洪" % fname
		"event_apply":
			var event_name: String = str(payload.get("event", ""))
			if event_name == "central_collapse":
				return "中央十字崩塌"
			if event_name == "industrialization":
				return "全民工业化"
			if event_name == "gravity_lens":
				return "引力透镜启动"
			return "全局事件触发"
		"event_preview":
			var event_name2: String = str(payload.get("event", ""))
			if event_name2 == "central_collapse":
				return "中央崩塌预警"
			if event_name2 == "industrialization":
				return "工业化预警"
			if event_name2 == "gravity_lens":
				return "引力透镜预警"
	return ""


func _bottom_event_text_for_ui() -> String:
	if not _v071_formal_player_ui_active():
		return ""
	var items: Array[String] = []
	if runtime.war_review != null and runtime.war_review.records is Array:
		var records: Array = runtime.war_review.records
		for i in range(records.size() - 1, -1, -1):
			var entry: Dictionary = records[i]
			var text: String = _format_war_feed_record(entry)
			if text != "":
				items.append(text)
				if items.size() >= 2:
					break
	items.reverse()
	if items.is_empty():
		return "战争事件：对局结束" if is_game_over else "战争事件：战局展开中"
	return "战争事件：" + "  ·  ".join(items)

func _refresh_event_log() -> void:
	var event_log_label = _hud_ref("event_log_label")
	if event_log_label == null or not is_instance_valid(event_log_label):
		return
	if runtime.event_controller == null or not is_instance_valid(runtime.event_controller):
		return
	if not runtime.event_controller.has_method("get_event_log_text"):
		return
	var log_text: String = runtime.event_controller.get_event_log_text(8)
	if log_text.is_empty():
		return
	if event_log_label.has_method("update_event_log"):
		event_log_label.update_event_log(log_text)
	else:
		event_log_label.text = log_text

func _on_event_round_finished(_payload: Dictionary) -> void:
	if dev_speed != null:
		dev_speed.record_event()
	_refresh_event_log()

func _on_event_banner_requested(title_text: String, sub_text: String, accent: Color, auto_hide: bool) -> void:
	_show_center_banner(title_text, sub_text, accent, auto_hide)

func _on_event_chamber_ui_refresh_requested(faction_id: int) -> void:
	_refresh_add_ball_button(faction_id)

func _load_menu_preferences() -> void:
	if not FileAccess.file_exists(MENU_PREF_PATH):
		return
	var file: FileAccess = FileAccess.open(MENU_PREF_PATH, FileAccess.READ)
	if file == null:
		return
	var raw_text: String = file.get_as_text()
	file.close()
	if raw_text.is_empty():
		return
	var test_json = JSON.new()
	if test_json.parse(raw_text) != OK:
		return
	var data = test_json.get_data()
	if not (data is Dictionary):
		return
	selected_grid_size = LayoutProfiles.sanitize_grid_size(int(data.get("grid_size", 40)))
	selected_palette_name = _sanitize_pref_palette(str(data.get("palette_name", "默认随机")))
	selected_quality_name = _sanitize_pref_quality(str(data.get("quality_name", GameConfig.QUALITY_MEDIUM)))
	selected_game_mode_name = _sanitize_pref_mode(str(data.get("game_mode_name", GameConfig.GAME_MODE_BASIC)))
	selected_time_limit_minutes = clampi(int(data.get("time_limit_minutes", GameConfig.DEFAULT_TIMED_MODE_MINUTES)), GameConfig.TIMED_MODE_MIN_MINUTES, GameConfig.TIMED_MODE_MAX_MINUTES)
	selected_save_slot = clampi(int(data.get("save_slot", 1)), 1, SAVE_SLOT_COUNT)

func _sanitize_pref_palette(value: String) -> String:
	if value == "默认随机":
		return value
	for pn in GameConfig.get_palette_names():
		if pn == value:
			return value
	return "默认随机"

func _sanitize_pref_quality(value: String) -> String:
	for qn in GameConfig.get_quality_names():
		if qn == value:
			return value
	return GameConfig.QUALITY_MEDIUM

func _sanitize_pref_mode(value: String) -> String:
	for mn in GameConfig.get_game_mode_names():
		if mn == value:
			return value
	return GameConfig.GAME_MODE_BASIC

func _save_menu_preferences() -> void:
	var data: Dictionary = {
		"grid_size": selected_grid_size,
		"palette_name": selected_palette_name,
		"quality_name": selected_quality_name,
		"game_mode_name": selected_game_mode_name,
		"time_limit_minutes": selected_time_limit_minutes,
		"save_slot": selected_save_slot,
	}
	var file: FileAccess = FileAccess.open(MENU_PREF_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("[Main] cannot write menu preferences")
		return
	file.store_string(JSON.stringify(data, "\t", false, true))
	file.close()

func reset_menu_preferences() -> void:
	selected_grid_size = 40
	selected_palette_name = "默认随机"
	selected_quality_name = GameConfig.QUALITY_MEDIUM
	selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	selected_time_limit_minutes = GameConfig.DEFAULT_TIMED_MODE_MINUTES
	_save_menu_preferences()
	_create_start_menu()

func _save_and_exit_to_menu() -> void:
	if runtime.battlefield != null and first_siege == null and (court_trial == null or (court_trial is Bounty and not is_game_over)):
		var save_result: Dictionary = _save_game_progress()
		if not bool(save_result.get("ok", true)):
			# 退出是用户明确动作，恢复未完成时只能取消保存；把原因留在菜单上，
			# 不能让玩家以为进度已经写进去了。
			pending_menu_status_message = "%s，已退出且保留原有存档" % str(save_result.get("error_message", "保存失败"))
	_cleanup_game_layer()
	get_tree().paused = false
	_create_start_menu()

func _cleanup_menu() -> void:
	if menu_layer != null:
		menu_layer.queue_free()
		menu_layer = null
	menu_title_label = null
	menu_start_button = null
	menu_continue_button = null
	menu_status_label = null

# Desk-sized windows have room for a taller logical canvas. Keep the
# window's own stretch mode and restore the original canvas on exit.
func _fit_court_canvas() -> void:
	var window := get_window()
	var roomy := window.size.x >= 1440 and window.size.y >= 810
	var target := Vector2i(1194, 768) if roomy else _court_canvas_base
	if window.content_scale_size != target:
		window.content_scale_size = target


func _cleanup_game_layer() -> void:
	court_trial = null
	first_siege = null
	if is_instance_valid(battle_fx):
		battle_fx.free()
	battle_fx = null
	_cancel_construction_placement()
	_cancel_local_gravity_targeting()
	_local_gravity_renderer = null
	if dev_speed != null:
		dev_speed.reset_match()
	# 屏障状态不能跨局继承，否则新一局会带着上一局的冻结/队列。
	bullet_restore_queue.reset()
	_restore_barrier_active = false
	_restore_barrier_lift_pending = false
	_restore_barrier_previous_mode = Node.PROCESS_MODE_PAUSABLE
	# 使任何已排队但未执行的延迟解除失效，不能解冻下一局。
	_restore_barrier_token += 1
	_restore_barrier_layer_id = 0
	restore_batches_completed = 0
	restore_bullets_created = 0
	GameStateCoordinator.reset_pause_and_winner_state(_hud_ref("pause_overlay"), _hud_ref("pause_button"), _hud_ref("winner_label"))
	if game_layer != null:
		game_layer.process_mode = Node.PROCESS_MODE_DISABLED
		game_layer.queue_free()
		game_layer = null
	if _court_canvas_base != Vector2i.ZERO:
		# The scale change schedules a redraw before queued controls are freed.
		if is_instance_valid(_player_command_panel):
			_player_command_panel.hide()
		var base := _court_canvas_base
		_court_canvas_base = Vector2i.ZERO
		get_window().content_scale_size = base
		_view_size = _resolve_view_size()
	board_root = null
	chamber_layer = null
	player_view = null
	board_chassis = null
	_player_command_panel = null
	# A fresh match must not inherit the previous one's sound tail. Connections
	# themselves die with the turrets and chambers, which are recreated per match.
	if audio_manager != null:
		audio_manager.leave_battle()
	if presentation_events != null:
		presentation_events.reset_counts()
	if runtime.phase_event != null and is_instance_valid(runtime.phase_event):
		runtime.phase_event.queue_free()
	_gravity_hint = null
	if _war_review_page != null or _war_review_layer != null:
		_dispose_war_review_nodes()
		_war_review_paused_before = false
		get_tree().paused = false
	runtime.reset()
	bullet_restore_queue.reset()
	GameConfig.clear_lab_time_limit()

func _get_save_path(slot_index: int) -> String:
	return SaveFlowController.get_save_path(slot_index, SAVE_PATH_TEMPLATE, SAVE_SLOT_COUNT)

func _has_save_file(slot_index: int = -1) -> bool:
	return SaveFlowController.has_save_file(
		slot_index,
		selected_save_slot,
		SAVE_SLOT_COUNT,
		SAVE_PATH_TEMPLATE,
		LEGACY_SAVE_PATH,
		LEGACY_SLOT_SAVE_PATH_TEMPLATE
	)

func _get_save_slot_summaries() -> Array:
	return SaveFlowController.build_save_slot_summaries(
		SAVE_SLOT_COUNT,
		Callable(self, "_load_saved_data")
	)

func _clear_bullets() -> void:
	if runtime.bullet_pool == null:
		return
	if runtime.bullet_pool.has_method("clear_active"):
		runtime.bullet_pool.clear_active()
	else:
		for node in runtime.bullet_pool.get_children():
			node.queue_free()

func _restore_bullet_states(states, saved_quality_name: String = "") -> bool:
	if runtime.bullet_pool == null or runtime.battlefield == null:
		return false
	if game_layer == null or not is_instance_valid(game_layer):
		# 没有对局层就没有可冻结/解除的边界，不能把队列留在半激活状态。
		push_error("[Main] restore requested without a game layer")
		return false

	var ordered: Dictionary = SaveGameCodec.sort_bullet_states_by_serial(states)
	if not bool(ordered.get("ok", false)):
		# 恢复入口拒绝非法序号时不能继续清空战场再解冻，否则会把损坏档
		# 变成一个“合法但少弹”的对局。
		pending_menu_status_message = "存档炮弹序号无效：%s" % str(ordered.get("error", "unknown"))
		push_error(pending_menu_status_message)
		return false
	var ordered_states: Array = ordered.get("bullets", [])
	# 容量按存档自己的画质算；跨画质续局时当前画质随后会被存档覆盖。
	var quality_for_capacity: String = saved_quality_name if saved_quality_name != "" else GameConfig.get_quality_name()
	var restore_limit: int = GameConfig.get_max_active_bullets_for_quality(quality_for_capacity)
	if ordered_states.size() > restore_limit:
		pending_menu_status_message = "存档炮弹数量 %d 超过画质 %s 的恢复上限 %d" % [
			ordered_states.size(), quality_for_capacity, restore_limit
		]
		push_error(pending_menu_status_message)
		return false

	_clear_bullets()
	# 屏障必须在应用存档的当帧就生效：等 Main 下一次 _physics_process 才冻结，
	# 会让炮台/控制仓/炮弹先多跑一格。
	_restore_barrier_token += 1
	_restore_barrier_layer_id = game_layer.get_instance_id() if game_layer != null and is_instance_valid(game_layer) else 0
	restore_batches_completed = 0
	restore_bullets_created = 0
	if game_layer != null and is_instance_valid(game_layer):
		_restore_barrier_previous_mode = game_layer.process_mode
		game_layer.process_mode = Node.PROCESS_MODE_DISABLED
	_restore_barrier_active = true
	bullet_restore_queue.load_states(ordered_states, restore_limit)
	return true


# 恢复屏障：建弹期间冻结整个模拟世界；最后一批完成后空一整帧再放开，
# 让所有炮弹在同一个模拟边界统一开始推进。
func _run_restore_barrier_frame() -> void:
	if game_layer != null and is_instance_valid(game_layer):
		game_layer.process_mode = Node.PROCESS_MODE_DISABLED

	if bullet_restore_queue.pending_count() > 0:
		_process_pending_bullet_restore()
		if bullet_restore_queue.pending_count() > 0:
			return

	if not _restore_barrier_lift_pending:
		# 队列已空：进入 RELEASE_PENDING，本帧仍冻结。
		_restore_barrier_lift_pending = true
		return

	# 下一帧同样保持冻结，帧末才真正解除；当帧解除会让子树补跑一格。
	# token + 对局节点身份一起绑定：恢复中被退出/重开时，旧回调自动失效。
	call_deferred("_release_restore_barrier", _restore_barrier_token, _restore_barrier_layer_id)


func _release_restore_barrier(token: int, layer_id: int) -> void:
	if token != _restore_barrier_token or not _restore_barrier_active:
		return
	if layer_id == 0 or game_layer == null or not is_instance_valid(game_layer) or game_layer.get_instance_id() != layer_id:
		return
	_restore_barrier_lift_pending = false
	_restore_barrier_active = false
	game_layer.process_mode = _restore_barrier_previous_mode
	# A real sample at the resume tick. append_summary() dedupes the same tick,
	# so a restored ledger cannot gain a duplicate boundary.
	_war_review_summary(match_tick)


func is_simulation_frozen() -> bool:
	return _restore_barrier_active or get_tree().paused


# --- G5-A1 battle observation ------------------------------------------------
# Read-only. Nothing here may draw RNG, change owners/accounts, spawn bullets or
# alter child order. Consumers get BattleSnapshot copies, never live nodes.

func _observe_battle_tick() -> void:
	if runtime.war_review != null and match_tick > 0 \
		and match_tick % WarReviewRecorderScript.SUMMARY_INTERVAL_TICKS == 0:
		_war_review_summary(match_tick)
	if runtime.telemetry == null:
		return
	runtime.telemetry.note_tick(match_tick)
	if _restore_barrier_active:
		return
	if runtime.battlefield == null or not is_instance_valid(runtime.battlefield):
		return
	# Sample exact 1-second boundaries from the match origin. Anchoring to
	# `tick % 60` keeps the phase identical after a cold restore, so a restored
	# match produces the same sample ticks as the continuous one.
	if match_tick % BattleTelemetry.SAMPLE_INTERVAL_TICKS != 0:
		return
	if runtime.telemetry.last_sampled_tick >= match_tick:
		return
	runtime.telemetry.record_sample(match_tick, _battle_territory_counts())


# Saves mirror the authority tick into the observer before serialising, so a
# save taken between observation hooks still writes one coherent tick. If the
# save lands exactly on a sample boundary that has not been recorded yet, record
# it now: the world is precisely at that completed tick, and this keeps the
# restored history identical to the continuous one instead of adding the sample
# on the first frame after restore.
func _synced_match_tick() -> int:
	if runtime.telemetry != null:
		runtime.telemetry.note_tick(match_tick)
		if match_tick % BattleTelemetry.SAMPLE_INTERVAL_TICKS == 0 \
			and runtime.telemetry.last_sampled_tick < match_tick \
			and runtime.battlefield != null and is_instance_valid(runtime.battlefield):
			runtime.telemetry.record_sample(match_tick, _battle_territory_counts())
	return match_tick


func _battle_territory_counts() -> Array:
	var counts: Array = []
	for _f in range(runtime.faction_count):
		counts.append(0)
	if runtime.battlefield == null or not is_instance_valid(runtime.battlefield):
		return counts
	var raw: Dictionary = runtime.battlefield.count_cells_by_team()
	for faction_id in range(runtime.faction_count):
		counts[faction_id] = int(raw.get(faction_id, 0))
	return counts

func _on_production_bullet_spawned(faction_id: int, logical_weight: int = 1) -> void:
	if runtime.telemetry != null:
		runtime.telemetry.note_production_shot(faction_id, logical_weight)


# --- D1 diplomacy ----------------------------------------------------------

func _ensure_diplomacy_state() -> void:
	if runtime.diplomacy == null:
		runtime.diplomacy = DiplomacyState.new(runtime.faction_count)
	if runtime.bullet_pool != null and is_instance_valid(runtime.bullet_pool):
		runtime.bullet_pool.diplomacy = runtime.diplomacy


func get_diplomacy_state():
	return runtime.diplomacy


func _diplomacy_faction_alive(faction_id: int) -> bool:
	if faction_id < 0 or faction_id >= runtime.faction_count:
		return false
	if runtime.turret_roster == null:
		return runtime.turrets.has(faction_id) and runtime.turrets[faction_id] != null and not bool(runtime.turrets[faction_id].is_destroyed)
	return not runtime.turret_roster.live_ids(faction_id).is_empty()


func _diplomacy_live_count() -> int:
	var count: int = 0
	for faction_id in range(runtime.faction_count):
		if _diplomacy_faction_alive(faction_id):
			count += 1
	return count


# Cells currently occupied by any turret entity (primaries, auxiliaries and
# neutral/claimed facilities). Such cells are never offered as compensation.
func _diplomacy_turret_cells() -> Dictionary:
	var out: Dictionary = {}
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return out
	var sources: Array = [runtime.turrets]
	if not runtime.combat_turrets.is_empty():
		sources.append(runtime.combat_turrets)
	for source in sources:
		if not (source is Dictionary):
			continue
		for turret in (source as Dictionary).values():
			if turret == null or not is_instance_valid(turret):
				continue
			var cell: Vector2i = field.world_to_cell(turret.global_position)
			if field.is_inside(cell):
				out[cell] = true
	return out


# Proposer-owned cells 4-adjacent to target-owned cells, sorted deterministically.
# Cells occupied by any turret are excluded from the eligible pool.
func _diplomacy_border_cells(proposer: int, target: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return out
	var occupied: Dictionary = _diplomacy_turret_cells()
	var grid: int = int(field.grid_size)
	for x in range(grid):
		for y in range(grid):
			if int(field.owners[x][y]) != proposer:
				continue
			var cell := Vector2i(x, y)
			if occupied.has(cell):
				continue
			var touches: bool = false
			for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx: int = x + delta.x
				var ny: int = y + delta.y
				if nx < 0 or ny < 0 or nx >= grid or ny >= grid:
					continue
				if int(field.owners[nx][ny]) == target:
					touches = true
					break
			if touches:
				out.append(cell)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.x == b.x:
			return a.y < b.y
		return a.x < b.x
	)
	return out


# Accept-time re-validation of the exact original compensation cells. Returns
# "" when valid, otherwise a stable error code. Never substitutes new cells.
func _diplomacy_validate_compensation_cells(proposer: int, target: int, cells: Array) -> String:
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return "no_battlefield"
	if cells.is_empty():
		return "empty_cells"
	var proposer_cells: int = int(field.owner_counts.get(proposer, 0))
	if proposer_cells <= cells.size():
		return "proposer_last_cell"
	var occupied: Dictionary = _diplomacy_turret_cells()
	var seen: Dictionary = {}
	for raw in cells:
		if not raw is Vector2i:
			return "bad_cell"
		var cell: Vector2i = raw
		if seen.has(cell):
			return "duplicate_cell"
		seen[cell] = true
		if not field.is_inside(cell):
			return "outside"
		if int(field.owners[cell.x][cell.y]) != proposer:
			return "owner_changed"
		if occupied.has(cell):
			return "turret_cell"
		var touches_target: bool = false
		for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = cell.x + delta.x
			var ny: int = cell.y + delta.y
			if nx < 0 or ny < 0 or nx >= field.grid_size or ny >= field.grid_size:
				continue
			if int(field.owners[nx][ny]) == target:
				touches_target = true
				break
		if not touches_target:
			return "no_shared_border"
	return ""


func get_diplomacy_proposal_terms(proposer: int, target: int, tier: int = 1, foe: int = -1) -> Dictionary:
	if runtime.diplomacy == null:
		return {"ok": false, "reason": "no_diplomacy", "cells": [], "eligible": [], "count": 0}
	var state = runtime.diplomacy
	if not state._valid_faction(proposer) or not state._valid_faction(target):
		return {"ok": false, "reason": "faction", "cells": [], "eligible": [], "count": 0}
	if proposer == target:
		return {"ok": false, "reason": "self", "cells": [], "eligible": [], "count": 0}
	if not _diplomacy_faction_alive(proposer) or not _diplomacy_faction_alive(target):
		return {"ok": false, "reason": "dead", "cells": [], "eligible": [], "count": 0}
	# Permanent final-two rule: once only two factions remain, no new alliance
	# may be proposed (this closes the dissolve -> re-land-grab -> dissolve loop).
	if _diplomacy_live_count() <= 2:
		return {"ok": false, "reason": "two_left", "cells": [], "eligible": [], "count": 0}
	if state.has_ally(proposer) or state.has_ally(target):
		return {"ok": false, "reason": "has_ally", "cells": [], "eligible": [], "count": 0}
	if state.proposal_blocked(proposer, target, match_tick):
		return {"ok": false, "reason": "blocked", "cells": [], "eligible": [], "count": 0}
	if state.has_pending_for(proposer) or state.has_pending_for(target):
		return {"ok": false, "reason": "pending", "cells": [], "eligible": [], "count": 0}
	if tier < 0 or tier > 2 or ((tier != 1 or foe != -1) and not AllianceCampaign.enabled(runtime)) \
			or not DiplomacyState.valid_objective(runtime.faction_count, proposer, target, foe) \
			or (foe >= 0 and not _diplomacy_faction_alive(foe)):
		return {"ok": false, "reason": "objective", "cells": [], "eligible": [], "count": 0}
	var eligible: Array[Vector2i] = _diplomacy_border_cells(proposer, target)
	if eligible.is_empty():
		# A border that is entirely covered by turrets has no deal to offer.
		return {"ok": false, "reason": "no_border", "cells": [], "eligible": [], "count": 0}
	var field = runtime.battlefield
	var proposer_cells: int = int(field.owner_counts.get(proposer, 0))
	var target_cells: int = int(field.owner_counts.get(target, 0))
	var desired: int = DiplomacyState.compensation_cell_count(proposer_cells, target_cells, eligible.size())
	if desired <= 0:
		return {"ok": false, "reason": "no_compensation", "cells": [], "eligible": eligible, "count": 0}
	if AllianceCampaign.enabled(runtime):
		desired = AllianceCampaign.price(desired, tier, mini(eligible.size(), proposer_cells - 1))
		if desired <= 0:
			return {"ok": false, "reason": "no_compensation", "cells": [], "eligible": eligible, "count": 0}
	var chosen: Array[Vector2i] = []
	for i in range(desired):
		chosen.append(eligible[i])
	return {"ok": true, "reason": "", "cells": chosen, "eligible": eligible, "count": desired}


# Full terms of a pending proposal, including remaining response time in ticks.
func get_diplomacy_pending_terms(proposer: int, target: int) -> Dictionary:
	if runtime.diplomacy == null:
		return {}
	var entry: Dictionary = runtime.diplomacy.get_pending(proposer, target)
	if entry.is_empty():
		return {}
	var cells = entry.get("cells", [])
	var expiry: int = int(entry.get("expiry_tick", 0))
	return {
		"proposer": proposer,
		"target": target,
		"cells": (cells as Array).size() if cells is Array else 0,
		"expiry_tick": expiry,
		"remaining_ticks": maxi(0, expiry - match_tick),
		"objective": int(entry.get("objective", -1)),
		"protection_ticks": GameConfig.DIPLOMACY_PROTECTION_TICKS,
	}


func _diplomacy_third_party_dominant_cells(snapshot: BattleSnapshot, proposer: int, target: int) -> int:
	var best: int = 0
	if snapshot == null:
		return 0
	for other in range(snapshot.faction_count()):
		if other == proposer or other == target:
			continue
		var odata: Dictionary = snapshot.faction(other)
		if not bool(odata.get("alive", false)):
			continue
		best = maxi(best, int(odata.get("territory_cells", 0)))
	return best


func _diplomacy_ai_evaluation(proposer: int, target: int, land_count: int, foe: int = -1) -> Dictionary:
	if runtime.contest != null and runtime.contest.conflicts(target, proposer, foe):
		return {"accept": false, "score": -1.0, "reason": "另有打算，换个目标"}
	var snapshot: BattleSnapshot = battle_snapshot()
	var pdata: Dictionary = snapshot.faction(proposer)
	var tdata: Dictionary = snapshot.faction(target)
	var personality: int = int(runtime.ai_state.personality[target]) if runtime.ai_state != null else -1
	var verdict := DiplomacyAI.evaluate_proposal(
		int(pdata.get("territory_cells", 0)),
		int(tdata.get("territory_cells", 0)),
		float(tdata.get("health_total", 0)) / float(maxi(1, int(tdata.get("health_max_total", 1)))),
		int(tdata.get("territory_delta", 0)),
		bool(tdata.get("territory_delta_ok", false)),
		land_count,
		int(runtime.diplomacy.betrayal_count[proposer]) if runtime.diplomacy != null else 0,
		personality,
		_diplomacy_third_party_dominant_cells(snapshot, proposer, target)
	)
	return AllianceCampaign.evaluate(verdict, snapshot, runtime.diplomacy, proposer, target, foe) if foe >= 0 else verdict


func _note_diplomacy_proposal_failed(proposer: int) -> void:
	if runtime.diplomacy == null:
		return
	runtime.diplomacy.set_ai_proposal_cooldown(
		proposer, match_tick + GameConfig.DIPLOMACY_AI_PROPOSAL_FAIL_COOLDOWN_TICKS
	)


# Bilateral proposal. Target AI decides immediately; a human/script target
# stores a pending proposal (expires after DIPLOMACY_PROPOSAL_EXPIRY_TICKS)
# and answers through respond_alliance(). No land moves before acceptance.
func propose_alliance(proposer: int, target: int, actor: int = 0, tier: int = 1, foe: int = -1) -> Dictionary:
	if runtime.diplomacy == null or not runtime.formal_mode or is_game_over or _restore_barrier_active or is_simulation_frozen():
		return {"ok": false, "reason": "inactive", "accepted": false, "pending": false, "cells": 0}
	var state = runtime.diplomacy
	if not state._valid_faction(proposer) or not state._valid_faction(target):
		return {"ok": false, "reason": "faction", "accepted": false, "pending": false, "cells": 0}
	if not _actor_allowed(proposer, actor):
		return {"ok": false, "reason": "actor", "accepted": false, "pending": false, "cells": 0}
	var terms: Dictionary = get_diplomacy_proposal_terms(proposer, target, tier, foe)
	if not bool(terms.get("ok", false)):
		return {"ok": false, "reason": str(terms.get("reason", "terms")), "accepted": false, "pending": false, "cells": 0}
	var cells: Array = terms.get("cells", [])
	var expiry_tick: int = match_tick + GameConfig.DIPLOMACY_PROPOSAL_EXPIRY_TICKS
	if not state.add_pending(proposer, target, expiry_tick, cells.duplicate(), foe):
		return {"ok": false, "reason": "pending", "accepted": false, "pending": false, "cells": 0}
	presentation_events.proposal.emit(proposer, target)
	_war_review_record("diplomacy", proposer, "propose target=%d cells=%d" % [target, cells.size()], target, {
		"phase": "propose", "objective": foe, "proposer": proposer, "target": target, "cells": cells.size(),
	})
	if runtime.ai_state != null and runtime.ai_state.is_ai(target):
		var evaluation: Dictionary = _diplomacy_ai_evaluation(proposer, target, cells.size(), foe)
		var resolved: Dictionary = _resolve_diplomacy_proposal(
			proposer, target, bool(evaluation.get("accept", false)),
			int(FactionAIState.Controller.AI), str(evaluation.get("reason", ""))
		)
		resolved["pending"] = false
		resolved["evaluation"] = evaluation
		return resolved
	return {
		"ok": true, "reason": "", "accepted": false, "pending": true,
		"proposer": proposer, "target": target, "cells": cells.size(),
		"expiry_tick": expiry_tick,
		"protection_ticks": GameConfig.DIPLOMACY_PROTECTION_TICKS,
	}


func respond_alliance(proposer: int, target: int, accept: bool, actor: int = 0, counter: bool = false) -> Dictionary:
	if runtime.diplomacy == null or not runtime.formal_mode or is_game_over or _restore_barrier_active or is_simulation_frozen():
		return {"ok": false, "reason": "inactive", "accepted": false, "pending": false, "cells": 0}
	var state = runtime.diplomacy
	if not state._valid_faction(target) or not state._valid_faction(proposer):
		return {"ok": false, "reason": "faction", "accepted": false, "pending": false, "cells": 0}
	if not _actor_allowed(target, actor):
		return {"ok": false, "reason": "actor", "accepted": false, "pending": false, "cells": 0}
	var entry: Dictionary = state.get_pending(proposer, target)
	if entry.is_empty():
		return {"ok": false, "reason": "no_proposal", "accepted": false, "pending": false, "cells": 0}
	if match_tick >= int(entry.get("expiry_tick", 0)):
		state.remove_pending(proposer, target)
		_war_review_record("diplomacy", proposer, "expire target=%d" % target, target, {
			"phase": "proposal_expire", "proposer": proposer, "target": target,
		})
		_note_diplomacy_proposal_failed(proposer)
		return {"ok": false, "reason": "expired", "accepted": false, "pending": false, "cells": 0}
	if counter:
		if not accept or int(entry.get("objective", -1)) < 0 or not runtime.ai_state.is_ai(proposer) or target != runtime.human_faction:
			return {"ok": false, "reason": "invalid_counter", "accepted": false}
		var revised := AllianceCampaign.counter(self, proposer, target, entry)
		_war_review_record("diplomacy", target, "counter", proposer,
			{"phase": "counter", "partner": proposer, "cells": ceili(entry.cells.size() * 1.5)})
		if revised.is_empty():
			return _resolve_diplomacy_proposal(proposer, target, false, actor, "counter_refused")
		return _resolve_diplomacy_proposal(proposer, target, true, actor, "", revised)
	return _resolve_diplomacy_proposal(proposer, target, accept, actor, "")


func _resolve_diplomacy_proposal(proposer: int, target: int, accept: bool, responder_actor: int, reason: String, revised: Array = []) -> Dictionary:
	var state = runtime.diplomacy
	var entry: Dictionary = state.remove_pending(proposer, target)
	var foe := int(entry.get("objective", -1))
	if entry.is_empty():
		return {"ok": false, "reason": "no_proposal", "accepted": false, "pending": false, "cells": 0}
	if not accept:
		if foe >= 0 and runtime.ai_state.is_ai(proposer):
			state.set_proposal_block(proposer, target, match_tick + AllianceCampaign.REPEAT_BLOCK)
		_war_review_record("diplomacy", proposer, "reject target=%d %s" % [target, reason], target, {
			"phase": "reject", "proposer": proposer, "target": target, "reason": reason,
		})
		_note_diplomacy_proposal_failed(proposer)
		return {"ok": true, "reason": reason, "accepted": false, "pending": false, "cells": 0, "proposer": proposer, "target": target}
	# Re-validate everything before the atomic transfer + relation commit.
	if state.has_ally(proposer) or state.has_ally(target):
		_note_diplomacy_proposal_failed(proposer)
		return {"ok": false, "reason": "has_ally", "accepted": false, "pending": false, "cells": 0}
	if not _diplomacy_faction_alive(proposer) or not _diplomacy_faction_alive(target) or (foe >= 0 and not _diplomacy_faction_alive(foe)):
		_note_diplomacy_proposal_failed(proposer)
		return {"ok": false, "reason": "dead", "accepted": false, "pending": false, "cells": 0}
	if _diplomacy_live_count() <= 2:
		_war_review_record("diplomacy", proposer, "reject target=%d two_left" % target, target, {
			"phase": "reject", "proposer": proposer, "target": target, "reason": "two_left",
		})
		_note_diplomacy_proposal_failed(proposer)
		return {"ok": false, "reason": "two_left", "accepted": false, "pending": false, "cells": 0}
	var cells: Array = entry.get("cells", []) if revised.is_empty() else revised
	# The original proposed cells must still satisfy every condition; if the map
	# changed we reject the original deal instead of substituting new cells.
	var cell_issue: String = _diplomacy_validate_compensation_cells(proposer, target, cells)
	if cell_issue != "":
		_war_review_record("diplomacy", proposer, "reject target=%d terms_changed:%s" % [target, cell_issue], target, {
			"phase": "reject", "proposer": proposer, "target": target, "reason": "terms_changed:%s" % cell_issue,
		})
		_note_diplomacy_proposal_failed(proposer)
		return {
			"ok": false, "reason": "terms_changed", "detail": cell_issue,
			"accepted": false, "pending": false, "cells": 0,
		}
	var transferred: int = runtime.battlefield.transfer_cells(cells, proposer, target)
	if transferred <= 0 or transferred != cells.size():
		if transferred > 0:
			runtime.battlefield.transfer_cells(cells, target, proposer)
		_note_diplomacy_proposal_failed(proposer)
		return {"ok": false, "reason": "transfer_failed", "accepted": false, "pending": false, "cells": 0}
	if not state.activate_alliance(proposer, target, match_tick, GameConfig.DIPLOMACY_PROTECTION_TICKS, foe):
		runtime.battlefield.transfer_cells(cells, target, proposer)
		_note_diplomacy_proposal_failed(proposer)
		return {"ok": false, "reason": "activate_failed", "accepted": false, "pending": false, "cells": 0}
	_war_review_record("diplomacy", proposer, "accept target=%d cells=%d" % [target, transferred], target, {
		"phase": "accept", "objective": foe, "proposer": proposer, "target": target, "cells": transferred,
		"protection_end_tick": int(state.protection_end_tick[target]),
	})
	_on_scores_changed(current_score_counts)
	_show_center_banner(
		"合围盟约" if foe >= 0 else "外交结盟",
		("%s 与 %s 合围 %s · 60 秒" % [_v07_short_faction_name(proposer), _v07_short_faction_name(target), _v07_short_faction_name(foe)]) if foe >= 0 else "%s 与 %s 结盟；%s 获得 %d 格土地补偿" % [
			commander_name(proposer), commander_name(target),
			commander_name(target), transferred,
		],
		GameConfig.faction_color(proposer).lightened(0.25),
		true
	)
	_refresh_add_ball_button(proposer)
	_refresh_add_ball_button(target)
	return {
		"ok": true, "reason": "", "accepted": true, "pending": false, "cells": transferred,
		"proposer": proposer, "target": target,
		"protection_end_tick": int(state.protection_end_tick[target]),
	}


func betray_alliance(faction_id: int, actor: int = 0) -> Dictionary:
	if runtime.diplomacy == null or not runtime.formal_mode or is_game_over or _restore_barrier_active or is_simulation_frozen():
		return {"ok": false, "reason": "inactive", "partner": -1}
	var state = runtime.diplomacy
	if not state._valid_faction(faction_id):
		return {"ok": false, "reason": "faction", "partner": -1}
	if not _actor_allowed(faction_id, actor):
		return {"ok": false, "reason": "actor", "partner": -1}
	if not state.has_ally(faction_id):
		return {"ok": false, "reason": "no_ally", "partner": -1}
	if not state.can_betray(faction_id, match_tick):
		return {
			"ok": false, "reason": "protection", "partner": int(state.ally[faction_id]),
			"protection_remaining": state.protection_remaining(faction_id, match_tick),
		}
	var result: Dictionary = state.break_alliance(faction_id, match_tick, true, GameConfig.DIPLOMACY_BETRAYAL_BLOCK_TICKS)
	if not bool(result.get("ok", false)):
		return result
	var partner: int = int(result.get("partner", -1))
	_war_review_record("diplomacy", faction_id, "betray partner=%d" % partner, partner, {
		"phase": "betray", "faction": faction_id, "partner": partner,
		"betrayal_count": int(state.betrayal_count[faction_id]),
	})
	_on_scores_changed(current_score_counts)
	_show_center_banner(
		"外交背叛",
		"%s 背叛了 %s！盟约解除，土地不退" % [
			commander_name(faction_id), commander_name(partner),
		],
		Color(1.0, 0.52, 0.32),
		true
	)
	_refresh_add_ball_button(faction_id)
	_refresh_add_ball_button(partner)
	return {
		"ok": true, "reason": "betrayal", "partner": partner,
		"betrayal_count": int(state.betrayal_count[faction_id]),
		"block_until": int(state.proposal_block_until[faction_id][partner]),
	}


func get_diplomacy_summary(faction_id: int) -> Dictionary:
	if runtime.diplomacy == null or faction_id < 0 or faction_id >= runtime.faction_count:
		return {"active": false, "ally": -1, "initiator": false, "protection_remaining": 0, "pending_in": -1, "pending_out": -1}
	var state = runtime.diplomacy
	var pending_in: int = -1
	var pending_out: int = -1
	for entry in state.pending:
		if int(entry.get("target", -1)) == faction_id:
			pending_in = int(entry.get("proposer", -1))
		elif int(entry.get("proposer", -1)) == faction_id:
			pending_out = int(entry.get("target", -1))
	return {
		"active": true,
		"ally": state.ally_of(faction_id),
		"initiator": state.is_initiator(faction_id),
		"protection_remaining": state.protection_remaining(faction_id, match_tick),
		"betrayals": int(state.betrayal_count[faction_id]),
		"pending_in": pending_in,
		"pending_out": pending_out,
	}


# Permanent final-two rule + endgame forced dissolution. Called at tick start
# and immediately from the elimination callback so there is never a persisted
# state where two survivors can form a new alliance. Returns true if an
# alliance was force-dissolved.
func _diplomacy_enforce_final_two() -> bool:
	if runtime.diplomacy == null or runtime.turret_roster == null:
		return false
	var state = runtime.diplomacy
	var live: Array = runtime.turret_roster.live_factions()
	if live.size() > 2:
		return false
	state.talks.clear()
	var dropped: Array = state.clear_pending()
	for entry in dropped:
		var proposer: int = int(entry.get("proposer", -1))
		var target: int = int(entry.get("target", -1))
		_war_review_record("diplomacy", proposer, "expire target=%d two_left" % target, target, {
			"phase": "proposal_expire", "proposer": proposer, "target": target, "reason": "two_left",
		})
		_note_diplomacy_proposal_failed(proposer)
	if live.size() != 2:
		return false
	var a: int = mini(int(live[0]), int(live[1]))
	var b: int = maxi(int(live[0]), int(live[1]))
	if not state.are_allies(a, b):
		return false
	state.break_alliance(a, match_tick, false, 0)
	var block_until: int = match_tick + GameConfig.DIPLOMACY_FORCED_DISSOLVE_BLOCK_TICKS
	state.set_proposal_block(a, b, block_until)
	state.set_proposal_block(b, a, block_until)
	_war_review_record("diplomacy", a, "forced_dissolve ally=%d" % b, b, {
		"phase": "forced_dissolve", "a": a, "b": b, "block_until": block_until,
	})
	_show_center_banner("盟约到期", "只剩两方，战争继续", Color(1.0, 0.72, 0.36), true)
	return true


func _tick_diplomacy() -> void:
	if runtime.diplomacy == null or not runtime.formal_mode or is_game_over:
		return
	var state = runtime.diplomacy
	if _restore_barrier_active:
		return
	state.combat_tick = match_tick
	var expired_proposals: Array = state.expire_pending(match_tick)
	for entry in expired_proposals:
		var proposer: int = int(entry.get("proposer", -1))
		var target: int = int(entry.get("target", -1))
		_war_review_record("diplomacy", proposer, "expire target=%d" % target, target, {
			"phase": "proposal_expire", "proposer": proposer, "target": target,
		})
		_note_diplomacy_proposal_failed(proposer)
	for receiver in state.expire_protections(match_tick):
		_war_review_record("diplomacy", int(receiver), "protection_end ally=%d" % int(state.ally[receiver]), int(state.ally[receiver]), {
			"phase": "protection_expire", "receiver": int(receiver), "ally": int(state.ally[receiver]),
		})
	# Independent factions: when only two live factions remain and they are
	# allied, the alliance ends (no shared victory, no land return) and normal
	# war resumes; new alliances are permanently forbidden from this point on.
	_diplomacy_enforce_final_two()
	if AllianceCampaign.enabled(runtime):
		AllianceCampaign.update(self)
		if not state.talks.is_empty():
			DiplomacyState.Aftermath.tick(self)
	FieldOrders.update(self)
	if runtime.contest != null:
		runtime.contest.aim(self)


func _maybe_ai_diplomacy(faction_id: int, snapshot) -> void:
	if runtime.diplomacy == null or runtime.ai_state == null or snapshot == null:
		return
	var state = runtime.diplomacy
	if not state._valid_faction(faction_id) or not _diplomacy_faction_alive(faction_id):
		return
	# With only two survivors left no new alliance is legal and any existing
	# one is handled by the forced-dissolution rule, so AI diplomacy stands down.
	if _diplomacy_live_count() <= 2:
		return
	var data: Dictionary = snapshot.faction(faction_id)
	var health_ratio: float = float(data.get("health_total", 0)) / float(maxi(1, int(data.get("health_max_total", 1))))
	var delta: int = int(data.get("territory_delta", 0))
	var delta_ok: bool = bool(data.get("territory_delta_ok", false))
	if not state.has_ally(faction_id):
		if AllianceCampaign.enabled(runtime):
			AllianceCampaign.try_offer(self, faction_id, snapshot)
			return
		if state.has_pending_for(faction_id) or match_tick < GameConfig.DIPLOMACY_AI_MIN_PROPOSAL_TICK:
			return
		if state.ai_proposal_cooling(faction_id, match_tick):
			return
		var pressured: bool = health_ratio < 0.65 or (delta_ok and delta <= -40)
		# Lightweight balancing: even without direct pressure, a clearly dominant
		# third faction makes a diplomatic counterweight attractive.
		var self_cells: int = int(data.get("territory_cells", 0))
		var strongest_other: int = 0
		for other in range(snapshot.faction_count()):
			if other == faction_id:
				continue
			var odata: Dictionary = snapshot.faction(other)
			if not bool(odata.get("alive", false)):
				continue
			strongest_other = maxi(strongest_other, int(odata.get("territory_cells", 0)))
		var needs_balance: bool = self_cells > 0 and float(strongest_other) >= float(self_cells) * GameConfig.DIPLOMACY_AI_BALANCE_THRESHOLD_RATIO
		if not pressured and not needs_balance:
			return
		var best_target: int = -1
		var best_score: float = -999.0
		for other in range(runtime.faction_count):
			if other == faction_id:
				continue
			if not _diplomacy_faction_alive(other):
				continue
			var terms: Dictionary = get_diplomacy_proposal_terms(faction_id, other)
			if not bool(terms.get("ok", false)):
				continue
			var eval_result: Dictionary = _diplomacy_ai_evaluation(faction_id, other, int(terms.get("count", 0)))
			# Do not spam an AI target that we can predict will reject; human and
			# scripted targets cannot be predicted and are still proposed to.
			if runtime.ai_state.is_ai(other) and not bool(eval_result.get("accept", false)):
				continue
			var score: float = float(eval_result.get("score", -999.0))
			if score > best_score:
				best_score = score
				best_target = other
		if best_target >= 0:
			propose_alliance(faction_id, best_target, int(FactionAIState.Controller.AI))
		return
	if AllianceCampaign.enabled(runtime):
		AllianceCampaign.coordinate(self, faction_id)
		DiplomacyState.Terms.ai_review(self, faction_id)
		if state.support[faction_id] >= 0:
			return
	# Campaigns also allow the receiver to turn against a runaway ally.
	var foe := int(state.objective[faction_id])
	if not state.is_initiator(faction_id) and foe < 0:
		return
	if match_tick - int(state.alliance_started_tick[faction_id]) < GameConfig.DIPLOMACY_AI_BETRAY_MIN_TICKS:
		return
	var ally_id: int = state.ally_of(faction_id)
	if ally_id < 0 or not _diplomacy_faction_alive(ally_id):
		return
	if runtime.contest is Royal and ally_id == 0 and runtime.contest.protects(faction_id):
		return
	if runtime.contest != null and runtime.contest.mode == Contest.CAPITALS and runtime.contest.patron[faction_id] == ally_id:
		return
	var ally_data: Dictionary = snapshot.faction(ally_id)
	var ally_health: float = float(ally_data.get("health_total", 0)) / float(maxi(1, int(ally_data.get("health_max_total", 1))))
	var own_safe: bool = health_ratio > 0.60 and (not delta_ok or delta >= -10)
	var runaway := foe >= 0 and int(ally_data.territory_cells) > int(data.territory_cells) * 1.55 \
		and int(ally_data.territory_cells) > int(snapshot.faction(foe).territory_cells) * 1.25
	var betrayal := own_safe and (ally_health < 0.35 or runaway)
	if foe >= 0:
		if state.protection_remaining(faction_id, match_tick) > 0:
			return
		betrayal = DiplomacyState.Joint.weighs_betrayal(self, faction_id, ally_id, ally_health < 0.35, runaway, own_safe)
	if betrayal:
		betray_alliance(faction_id, int(FactionAIState.Controller.AI))


# --- D2 active local gravity -------------------------------------------------

func _ensure_local_gravity_state() -> void:
	if runtime.local_gravity == null:
		runtime.local_gravity = LocalGravitySystemScript.new(runtime.faction_count)
	if runtime.bullet_pool != null and is_instance_valid(runtime.bullet_pool) and runtime.bullet_pool.has_method("set_local_gravity"):
		runtime.bullet_pool.set_local_gravity(runtime.local_gravity)
	_ensure_local_gravity_renderer()


func _ensure_local_gravity_renderer() -> bool:
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return false
	if _local_gravity_renderer != null and is_instance_valid(_local_gravity_renderer) \
		and _local_gravity_renderer.get_parent() == field:
		_local_gravity_renderer.system = runtime.local_gravity
		return true
	var renderer = LocalGravityRendererScript.new()
	renderer.name = "LocalGravityRenderer"
	renderer.z_index = 14
	field.add_child(renderer)
	renderer.system = runtime.local_gravity
	renderer.preview_faction = -1
	_local_gravity_renderer = renderer
	return true


func get_local_gravity_state():
	return runtime.local_gravity


func get_local_gravity_active_field(faction_id: int):
	if runtime.local_gravity == null:
		return null
	return runtime.local_gravity.field_for_faction(faction_id)


# Shared legality check for the HUD, human targeting and the AI entry. The
# actual spend/commit happens atomically in activate_local_gravity().
func get_local_gravity_activation_block(faction_id: int) -> String:
	if runtime.local_gravity == null or not runtime.formal_mode:
		return "inactive"
	if is_game_over or _restore_barrier_active or is_simulation_frozen():
		return "inactive"
	if not runtime.local_gravity._valid_faction(faction_id) or not _diplomacy_faction_alive(faction_id):
		return "dead"
	var state = runtime.local_gravity
	if state.has_active_field(faction_id):
		return "active"
	if match_tick < int(state.cooldown_until[faction_id]):
		return "cooldown"
	var economy: ReserveEconomy = _active_reserve_economy()
	if economy == null:
		return "no_reserve"
	if economy.balance(faction_id) < GameConfig.LOCAL_GRAVITY_RESERVE_COST:
		return "reserve"
	return ""


func get_local_gravity_summary(faction_id: int) -> Dictionary:
	if runtime.local_gravity == null or not runtime.formal_mode \
		or not runtime.local_gravity._valid_faction(faction_id):
		return {
			"active": false, "remaining_ticks": 0, "cooldown_remaining": 0,
			"cost": GameConfig.LOCAL_GRAVITY_RESERVE_COST, "block": "inactive",
			"radius_cells": GameConfig.LOCAL_GRAVITY_RADIUS_CELLS,
			"duration_ticks": GameConfig.LOCAL_GRAVITY_DURATION_TICKS,
		}
	var state = runtime.local_gravity
	var field = state.field_for_faction(faction_id)
	var remaining: int = maxi(0, int(field.end_tick) - match_tick) if field != null else 0
	return {
		"active": field != null,
		"remaining_ticks": remaining,
		"cooldown_remaining": state.cooldown_remaining(faction_id, match_tick),
		"cost": GameConfig.LOCAL_GRAVITY_RESERVE_COST,
		"block": get_local_gravity_activation_block(faction_id),
		"radius_cells": GameConfig.LOCAL_GRAVITY_RADIUS_CELLS,
		"duration_ticks": GameConfig.LOCAL_GRAVITY_DURATION_TICKS,
	}


# Shared legal activation entry for player, scripted actions and AI.
# `center_local` is in battlefield local coordinates (same space as bullet
# positions after battlefield.to_local()). Never damages, spawns fire or slows.
func activate_local_gravity(faction_id: int, center_local: Vector2, actor: int = 0) -> Dictionary:
	if runtime.local_gravity == null or not runtime.formal_mode \
		or is_game_over or _restore_barrier_active or is_simulation_frozen():
		return {"ok": false, "reason": "inactive", "faction": faction_id}
	if not runtime.local_gravity._valid_faction(faction_id):
		return {"ok": false, "reason": "faction", "faction": faction_id}
	if not _actor_allowed(faction_id, actor):
		return {"ok": false, "reason": "actor", "faction": faction_id}
	var block: String = get_local_gravity_activation_block(faction_id)
	if block != "":
		return {"ok": false, "reason": block, "faction": faction_id}
	var state = runtime.local_gravity
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return {"ok": false, "reason": "inactive", "faction": faction_id}
	var map_size: float = float(field.grid_size * field.cell_size)
	var cell_size: float = float(field.cell_size)
	if not center_local.is_finite():
		return {"ok": false, "reason": "position", "faction": faction_id}
	if field.has_method("contains_local_point") and not field.contains_local_point(center_local, 0.0):
		return {"ok": false, "reason": "position", "faction": faction_id}
	var new_field = state.create_field(faction_id, center_local, map_size, cell_size)
	if new_field == null:
		return {"ok": false, "reason": "position", "faction": faction_id}
	var cost: int = GameConfig.LOCAL_GRAVITY_RESERVE_COST
	if cost > 0:
		if runtime.development == null or not runtime.development.spend_reserve(faction_id, cost):
			return {"ok": false, "reason": "reserve", "faction": faction_id}
	if not state.commit_field(new_field, match_tick):
		if cost > 0 and runtime.development != null and runtime.development.reserve != null:
			runtime.development.reserve.commit_divert(faction_id, cost)
		return {"ok": false, "reason": "commit_failed", "faction": faction_id}
	_war_review_record("local_gravity", faction_id, "activate radius=%.1f end=%d" % [new_field.outer_radius, new_field.end_tick], 0, {
		"phase": "activate", "faction": faction_id,
		"center": [new_field.center.x, new_field.center.y],
		"radius": new_field.outer_radius, "core_radius": new_field.core_radius,
		"start_tick": new_field.start_tick, "end_tick": new_field.end_tick,
		"cooldown_until": int(state.cooldown_until[faction_id]), "cost": cost,
	})
	if runtime.observed_faction == faction_id or runtime.human_faction == faction_id:
		_show_center_banner(
			"局部引力",
			"%s 发动局部引力场 · %.1f 秒" % [
				MapRules.faction_display_name(runtime.map_id, faction_id),
				float(GameConfig.LOCAL_GRAVITY_DURATION_TICKS) / 60.0,
			],
			GameConfig.faction_color(faction_id).lightened(0.2),
			true
		)
	if _local_gravity_renderer != null and is_instance_valid(_local_gravity_renderer):
		_local_gravity_renderer.queue_redraw()
	return {
		"ok": true, "reason": "", "faction": faction_id,
		"center": new_field.center, "radius": new_field.outer_radius,
		"core_radius": new_field.core_radius,
		"start_tick": new_field.start_tick, "end_tick": new_field.end_tick,
		"cooldown_until": int(state.cooldown_until[faction_id]), "cost": cost,
	}


func _local_gravity_center_at(viewport_position: Vector2) -> Vector2:
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return Vector2.ZERO
	return field.get_global_transform_with_canvas().affine_inverse() * viewport_position


func _begin_local_gravity_targeting(faction_id: int, actor: int = 0) -> bool:
	if runtime.local_gravity == null or not runtime.formal_mode or is_game_over or is_simulation_frozen():
		return false
	if not _actor_allowed(faction_id, actor):
		return false
	if _local_gravity_target_faction == faction_id:
		_cancel_local_gravity_targeting()
		return true
	if get_local_gravity_activation_block(faction_id) != "":
		return false
	_cancel_construction_placement()
	_local_gravity_target_faction = faction_id
	if not _ensure_local_gravity_renderer():
		_local_gravity_target_faction = -1
		return false
	var field = runtime.battlefield
	var map_size: float = float(field.grid_size * field.cell_size)
	var start_center := Vector2.ONE * map_size * 0.5
	var own_turret = runtime.turrets.get(faction_id)
	if own_turret != null and is_instance_valid(own_turret):
		start_center = field.to_local(own_turret.global_position)
	_update_local_gravity_preview(start_center)
	return true


func _cancel_local_gravity_targeting() -> void:
	_local_gravity_target_faction = -1
	if _local_gravity_renderer != null and is_instance_valid(_local_gravity_renderer):
		_local_gravity_renderer.preview_faction = -1
		_local_gravity_renderer.queue_redraw()


func _update_local_gravity_preview(center_local: Vector2) -> void:
	if _local_gravity_target_faction < 0:
		return
	var field = runtime.battlefield
	if field == null or _local_gravity_renderer == null or not is_instance_valid(_local_gravity_renderer):
		return
	var map_size: float = float(field.grid_size * field.cell_size)
	var cell_size: float = float(field.cell_size)
	var inside: bool = center_local.is_finite() and field.contains_local_point(center_local, 0.0)
	var valid: bool = false
	if inside and runtime.local_gravity != null:
		valid = runtime.local_gravity.create_field(_local_gravity_target_faction, center_local, map_size, cell_size) != null \
			and get_local_gravity_activation_block(_local_gravity_target_faction) == ""
	_local_gravity_renderer.preview_faction = _local_gravity_target_faction
	_local_gravity_renderer.preview_center = center_local
	_local_gravity_renderer.preview_radius = cell_size * GameConfig.LOCAL_GRAVITY_RADIUS_CELLS
	_local_gravity_renderer.preview_valid = valid
	_local_gravity_renderer.queue_redraw()


func _confirm_local_gravity_targeting(center_local: Vector2) -> bool:
	if _local_gravity_target_faction < 0:
		return false
	var faction_id: int = _local_gravity_target_faction
	var result: Dictionary = activate_local_gravity(faction_id, center_local, int(FactionAIState.Controller.HUMAN))
	if bool(result.get("ok", false)):
		_confirm_player_action(faction_id, int(FactionAIState.Controller.HUMAN), "引力")
		_cancel_local_gravity_targeting()
		return true
	_update_local_gravity_preview(center_local)
	return false


func _handle_local_gravity_targeting_input(event: InputEvent) -> bool:
	if _local_gravity_target_faction < 0 or get_tree().paused or is_game_over:
		return false
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_cancel_local_gravity_targeting()
		get_viewport().set_input_as_handled()
		return true
	if event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		_update_local_gravity_preview(_local_gravity_center_at(event.position))
		return true
	if event is InputEventMouseButton and event.pressed and event.device != InputEvent.DEVICE_ID_EMULATION:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_cancel_local_gravity_targeting()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_confirm_local_gravity_targeting(_local_gravity_center_at(event.position))
		else:
			return false
		get_viewport().set_input_as_handled()
		return true
	if event is InputEventScreenTouch and event.pressed and event.device != InputEvent.DEVICE_ID_EMULATION:
		_confirm_local_gravity_targeting(_local_gravity_center_at(event.position))
		get_viewport().set_input_as_handled()
		return true
	return false


func _tick_local_gravity() -> void:
	if runtime.local_gravity == null or not runtime.formal_mode or is_game_over:
		return
	if _restore_barrier_active:
		return
	var expired: Array = runtime.local_gravity.tick(match_tick)
	for faction_id in expired:
		_war_review_record("local_gravity", int(faction_id), "expire", 0, {
			"phase": "expire", "reason": "natural", "faction": int(faction_id),
		})
	if not expired.is_empty() and _local_gravity_renderer != null and is_instance_valid(_local_gravity_renderer):
		_local_gravity_renderer.queue_redraw()


# Logical fire still carried by a faction's own normal/aggregated shells whose
# centers fall inside a candidate lens. Flood/gravity-immune shells and shells
# of allies/enemies can never be affected by this faction's local field.
func _local_gravity_affected_fire(faction_id: int, center_local: Vector2, radius: float) -> int:
	var pool = runtime.bullet_pool
	var field = runtime.battlefield
	if pool == null or field == null or not is_instance_valid(field):
		return 0
	var radius_sq: float = float(radius) * float(radius)
	var total: int = 0
	for bullet in pool.active_bullets:
		if bullet == null or not is_instance_valid(bullet) or not bool(bullet.is_active):
			continue
		if int(bullet.faction_id) != faction_id:
			continue
		if bool(bullet.is_flood) or bool(bullet.gravity_immune):
			continue
		var local_pos: Vector2 = field.to_local(bullet.global_position)
		if local_pos.distance_squared_to(center_local) <= radius_sq:
			total += maxi(1, int(bullet.remaining_fire))
	return total


# AI uses the exact same legality/spend/commit entry as the player. Heuristic:
# when affordable, off cooldown and no field active, evaluate deterministic
# candidate lens centers (mid-path toward the strongest non-allied enemy plus
# each own eligible shell position) and cast only when the best candidate
# covers at least LOCAL_GRAVITY_AI_MIN_AFFECTED_FIRE points of own LOGICAL fire
# (remaining_fire sum, not shell count), placing the lens at that candidate.
func _maybe_ai_local_gravity(faction_id: int, snapshot) -> void:
	if runtime.local_gravity == null or runtime.ai_state == null or snapshot == null or not runtime.formal_mode:
		return
	if get_local_gravity_activation_block(faction_id) != "":
		return
	var pool = runtime.bullet_pool
	if pool == null:
		return
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return
	var relations: DiplomacyState = runtime.diplomacy
	var best_enemy: int = -1
	var best_cells: int = -1
	for other in range(snapshot.faction_count()):
		if other == faction_id or (relations != null and relations.are_allies(faction_id, other)):
			continue
		var odata: Dictionary = snapshot.faction(other)
		if not bool(odata.get("alive", false)):
			continue
		var cells: int = int(odata.get("territory_cells", 0))
		if cells > best_cells:
			best_cells = cells
			best_enemy = other
	if best_enemy < 0:
		return
	var own_turret = runtime.turrets.get(faction_id)
	var enemy_turret = runtime.turrets.get(best_enemy)
	if own_turret == null or not is_instance_valid(own_turret) \
		or enemy_turret == null or not is_instance_valid(enemy_turret):
		return
	var map_size: float = float(field.grid_size) * float(field.cell_size)
	var cell_size: float = float(field.cell_size)
	var radius: float = cell_size * GameConfig.LOCAL_GRAVITY_RADIUS_CELLS
	var own_local: Vector2 = field.to_local(own_turret.global_position)
	var enemy_local: Vector2 = field.to_local(enemy_turret.global_position)
	var candidates: Array = []
	for fraction in [0.4, 0.55, 0.7]:
		candidates.append(own_local.lerp(enemy_local, fraction))
	for bullet in pool.active_bullets:
		if bullet == null or not is_instance_valid(bullet) or not bool(bullet.is_active):
			continue
		if int(bullet.faction_id) != faction_id:
			continue
		if bool(bullet.is_flood) or bool(bullet.gravity_immune):
			continue
		candidates.append(field.to_local(bullet.global_position))
	var state = runtime.local_gravity
	var best_center := Vector2.ZERO
	var best_value: int = -1
	var seen: Dictionary = {}
	for raw_center in candidates:
		var candidate: Vector2 = raw_center
		if not candidate.is_finite():
			continue
		candidate = Vector2(clampf(candidate.x, 0.0, map_size), clampf(candidate.y, 0.0, map_size))
		var key: String = "%.4f,%.4f" % [candidate.x, candidate.y]
		if seen.has(key):
			continue
		seen[key] = true
		if field.has_method("contains_local_point") and not field.contains_local_point(candidate, 0.0):
			continue
		if state.create_field(faction_id, candidate, map_size, cell_size) == null:
			continue
		var value: int = _local_gravity_affected_fire(faction_id, candidate, radius)
		if value > best_value:
			best_value = value
			best_center = candidate
	if best_value < GameConfig.LOCAL_GRAVITY_AI_MIN_AFFECTED_FIRE:
		return
	activate_local_gravity(faction_id, best_center, int(FactionAIState.Controller.AI))


func _restore_local_gravity(block) -> bool:
	if not runtime.formal_mode:
		if runtime.local_gravity != null:
			return false
		return true
	if runtime.local_gravity == null:
		runtime.local_gravity = LocalGravitySystemScript.new(runtime.faction_count)
	var has_block: bool = block is Dictionary and not (block as Dictionary).is_empty()
	if has_block:
		var field = runtime.battlefield
		if field == null or not is_instance_valid(field):
			return false
		var map_size: float = float(field.grid_size * field.cell_size)
		var cell_size: float = float(field.cell_size)
		if not runtime.local_gravity.import_state(block, runtime.faction_count, map_size, cell_size, match_tick):
			return false
	if runtime.bullet_pool != null and is_instance_valid(runtime.bullet_pool) and runtime.bullet_pool.has_method("set_local_gravity"):
		runtime.bullet_pool.set_local_gravity(runtime.local_gravity)
	_ensure_local_gravity_renderer()
	return true


func _validate_restored_local_gravity() -> bool:
	if not runtime.formal_mode:
		return runtime.local_gravity == null
	if runtime.local_gravity == null:
		return false
	var alive: Array = []
	for faction_id in range(runtime.faction_count):
		alive.append(_diplomacy_faction_alive(faction_id))
	var check: Dictionary = runtime.local_gravity.validate_against_match(match_tick, alive)
	if not bool(check.get("ok", false)):
		push_warning("[LocalGravity] restored state rejected: %s" % str(check.get("error", "unknown")))
		return false
	return true


# The single read entry point for AI, HUD and reports. Returns values only.
func battle_snapshot() -> BattleSnapshot:
	return BattleSnapshotScript.capture(
		match_tick,
		runtime.battlefield,
		runtime.chambers,
		runtime.turret_roster,
		runtime.development,
		runtime.telemetry,
		is_game_over,
		runtime.selected_next_turret,
		runtime.last_dispatched_turret,
		runtime.fire_system,
		runtime.diplomacy
	)


# Deterministic site query, run only when someone is actually preparing to
# build. The tri-state cache is updated as a side effect so a per-second AI
# decision never has to scan the map.
func query_buildable_site(faction_id: int) -> Dictionary:
	var unknown_state: int = int(BattleTelemetry.Buildable.UNKNOWN)
	if not _can_build_auxiliary(faction_id):
		return {"ok": false, "state": unknown_state, "cell": Vector2i(-1, -1)}
	var started: int = Time.get_ticks_usec()
	var prefer_personality: bool = runtime.ai_state != null \
		and runtime.ai_state.is_ai(faction_id) \
		and int(runtime.ai_state.profile_version) >= 3
	var cell: Vector2i = _find_default_construction_cell(faction_id, prefer_personality)
	last_site_query_us = Time.get_ticks_usec() - started
	var state: int = int(BattleTelemetry.Buildable.AVAILABLE) if cell.x >= 0 else int(BattleTelemetry.Buildable.UNAVAILABLE)
	return {"ok": cell.x >= 0, "state": state, "cell": cell}


func _restore_battle_telemetry(data: Dictionary) -> bool:
	var block = data.get("battle_telemetry", null)
	if block != null:
		var restored := BattleTelemetryScript.new()
		if not restored.import_state(block, runtime.faction_count):
			return false
		runtime.telemetry = restored
		match_tick = restored.tick
		return true
	# Compatibility boundary: saves written before G5-A1 have no tick and no
	# window. Derive the tick once from elapsed time, then observe honestly from
	# the restore moment instead of inventing 30 seconds of history.
	var derived_tick: int = 0
	if data.has("match_tick"):
		var raw_tick = data.get("match_tick")
		if not raw_tick is int or int(raw_tick) < 0:
			return false
		derived_tick = int(raw_tick)
	else:
		derived_tick = int(round(maxf(0.0, game_elapsed_time) * float(MatchClock.TICKS_PER_SECOND)))
	var fresh := BattleTelemetryScript.new()
	fresh.begin_at(derived_tick, runtime.faction_count)
	runtime.telemetry = fresh
	match_tick = derived_tick
	return true

# --- G5-A2 target-driven AI ---------------------------------------------------
# Planning is read-only. All world changes go through the same economy/build
# transactions the player uses, and each faction commits at most one paid action
# per decision round.

func set_faction_controller(faction_id: int, kind: int) -> bool:
	if runtime.ai_state == null or faction_id < 0 or faction_id >= runtime.faction_count:
		return false
	if kind != int(FactionAIState.Controller.HUMAN) and kind != int(FactionAIState.Controller.AI) \
		and not (not runtime.formal_mode and kind == int(FactionAIState.Controller.SCRIPT)):
		return false
	if runtime.formal_mode and str(runtime.formal_config.get("play_mode", "")) != FormalMatchConfigScript.PLAY_LAB:
		return false
	if not runtime.ai_state.set_controller(faction_id, kind, match_tick):
		return false
	if player_view != null:
		_sync_player_view()
	# A new owner cancels the old owner's unfinished placement preview. No
	# balance, turret or bullet is touched.
	if _construction_faction == faction_id:
		_cancel_construction_placement()
	if _local_gravity_target_faction == faction_id:
		_cancel_local_gravity_targeting()
	return true


func set_faction_personality(faction_id: int, persona: int) -> bool:
	if runtime.ai_state == null or faction_id < 0 or faction_id >= runtime.faction_count:
		return false
	return runtime.ai_state.set_personality(faction_id, persona)


# Debug entry: a development match driven by four AI factions. Ordinary menu and
# continue paths never call this; controllers stay SCRIPT unless explicit.
func start_ai_lab(
	grid_size: int,
	controllers: Array = [2, 2, 2, 2],
	personalities: Array = [0, 1, 2, 3],
	profile: int = FactionAIState.PROFILE_VERSION
) -> bool:
	if not OS.is_debug_build() or not grid_size in [20, 30, 40, 50, 60]:
		return false
	if controllers.size() != 4 or personalities.size() != 4:
		return false
	if profile < int(FactionAIState.PROFILE_LEGACY) or profile > int(FactionAIState.PROFILE_MAX):
		return false
	if not start_development_lab(grid_size):
		return false
	runtime.ai_state.profile_version = profile
	for faction in range(4):
		if not set_faction_controller(faction, int(controllers[faction])):
			return false
		if not set_faction_personality(faction, int(personalities[faction])):
			return false
	return true


# G5-B0: formal match entry. The initial config is an input; FactionAIState is
# the live controller authority after the match starts.
func start_formal_match(config: Dictionary, experimental_map: bool = false) -> bool:
	if _restore_barrier_active:
		return false
	# G5-E4-C: a negative seed means "let the battle pick one". The pool has to
	# draw from the same seed the battle actually uses, so the real seed is fixed
	# here - before the draw, before validation and before MatchRandom is built.
	var prepared: Dictionary = (config as Dictionary).duplicate(true)
	if int(prepared.get("seed", FormalMatchConfigScript.DEFAULT_SEED)) < 0:
		prepared["seed"] = _fresh_formal_seed()
	# G5-E4-C: the pool draw happens here, before validation, so the config that
	# gets validated, saved and restored is already a single concrete event.
	var resolved: Dictionary = FormalMatchConfigScript.resolve_dynamic(prepared)
	var check: Dictionary = FormalMatchConfigScript.validate(resolved)
	if not bool(check.get("ok", false)):
		push_warning("[Formal] invalid config: %s" % str(check.get("error", "unknown")))
		return false
	var clean: Dictionary = check.get("config", {})
	if clean.has("scenario"):
		clean.initial_personalities = Contest.personalities(clean.seed, MapRules.faction_count(clean.map_id))
	# Lab-only maps need both the lab mode and a playable definition. Apply
	# this to restarts too, without inferring eligibility from a UI flag.
	var map_id_clean: String = str(clean.get("map_id", MapRules.DEFAULT_MAP))
	if not MapRules.is_formal_available(map_id_clean) and not MapRules.is_scenario(map_id_clean):
		if str(clean.get("play_mode", "")) != FormalMatchConfigScript.PLAY_LAB or not MapRules.is_experimental_available(map_id_clean):
			if experimental_map:
				push_warning("[Formal] experimental map is not implemented: %s" % map_id_clean)
			else:
				push_warning("[Formal] map is not available for formal play: %s" % map_id_clean)
			return false
	var grid: int = int(clean.get("grid_size", 40))
	var initial_check: Dictionary = MapRules.validate_initial_conditions(map_id_clean, grid)
	if not bool(initial_check.get("ok", false)):
		push_warning("[Formal] invalid map initial conditions: %s" % str(initial_check.get("error", "unknown")))
		return false
	var win_condition: String = str(clean.get("win_condition", FormalMatchConfigScript.WIN_ELIMINATION))
	selected_grid_size = grid
	selected_save_slot = clampi(int(clean.get("save_slot", selected_save_slot)), 1, SAVE_SLOT_COUNT)
	var slot_was_occupied: bool = _has_save_file(selected_save_slot)
	var overwrite_confirmed: bool = bool(clean.get("overwrite_confirmed", false))
	selected_game_mode_name = GameConfig.GAME_MODE_TIMED if win_condition == FormalMatchConfigScript.WIN_TIME_LIMIT else GameConfig.GAME_MODE_BASIC
	selected_time_limit_minutes = clampi(int(clean.get("time_limit_minutes", 15)), GameConfig.TIMED_MODE_MIN_MINUTES, GameConfig.TIMED_MODE_MAX_MINUTES)
	match_seed = int(clean.get("seed", 12345))
	runtime.formal_mode = true
	runtime.formal_config = clean.duplicate(true)
	if not _apply_map_identity(clean):
		return false
	if not _start_development_match(grid, DevelopmentState.COMBINED_DEFAULT_ADD_BALL_PRICE, DevelopmentState.COMBINED_DEFAULT_LUCKY_BLAST_PRICE, clean):
		return false
	runtime.formal_mode = true
	runtime.formal_config = clean.duplicate(true)
	if not _apply_map_identity(clean):
		return false
	runtime.human_faction = int(clean.get("human_faction", -1))
	runtime.observed_faction = int(clean.get("observed_faction", 0))
	# F2: formal matches run the decoupled shared-inventory pipeline. Attached
	# after the match identity is final because the board reset clears runtime.
	_ensure_fire_system()
	# F3: the aggregation gear is a match-start rule; once the match starts it
	# is locked (no live setter). Old saves overwrite it from their fire_system
	# block on restore.
	if runtime.fire_system != null:
		runtime.fire_system.set_aggregation_weight(
			int(clean.get("fire_aggregation_weight", GameConfig.FIRE_AGGREGATION_WEIGHT_DEFAULT))
		)
	# D1: formal matches run the diplomacy layer; classic/lab keep it null.
	_ensure_diplomacy_state()
	# D2: formal matches own the active local gravity layer.
	_ensure_local_gravity_state()
	runtime.formal_slot_was_occupied = slot_was_occupied
	runtime.formal_overwrite_confirmed = overwrite_confirmed
	runtime.formal_save_written = false
	var controllers: Array = clean.get("initial_controllers", [])
	var personalities: Array = clean.get("initial_personalities", [])
	for faction in range(runtime.faction_count):
		if not runtime.ai_state.set_controller(faction, int(controllers[faction]), 0):
			return false
		if not runtime.ai_state.set_personality(faction, int(personalities[faction])):
			return false
	runtime.ai_state.profile_version = int(clean.get("ai_profile", 2))
	if not _setup_formal_map_entities(clean):
		return false
	# M1-4 T0: map-defined starting balls / turret levels / resources are applied
	# once here, at the formal new-match initialization entry. Restore never calls
	# this path; it keeps the saved state exactly.
	if not _apply_map_initial_setup():
		push_warning("[Formal] map initial setup failed")
		return false
	if str(clean.get("rule_preset", FormalMatchConfigScript.RULE_STANDARD)) == FormalMatchConfigScript.RULE_DYNAMIC:
		var event_id: String = str(clean.get("event_id", ""))
		var event_ok: bool = false
		if event_id == FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE:
			event_ok = enable_central_collapse_event(
				int(clean.get("event_preview_tick", FormalMatchConfigScript.CENTRAL_PREVIEW_TICK)),
				int(clean.get("event_apply_tick", FormalMatchConfigScript.CENTRAL_APPLY_TICK)),
				int(clean.get("event_width", 0))
			)
		elif event_id == FormalMatchConfigScript.EVENT_INDUSTRIALIZATION:
			event_ok = _enable_formal_industrialization(
				int(clean.get("event_preview_tick", FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK)),
				int(clean.get("event_apply_tick", FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK))
			)
		elif event_id == FormalMatchConfigScript.EVENT_GRAVITY_LENS:
			event_ok = _enable_formal_gravity_lens(clean)
		if not event_ok:
			push_warning("[Formal] dynamic war event failed to enable")
			return false
	var play_mode: String = str(clean.get("play_mode", ""))
	if play_mode == FormalMatchConfigScript.PLAY_SPECTATE or play_mode == FormalMatchConfigScript.PLAY_COMMAND:
		# G5-D2: formal spectate and command record by default. The lab stays opt-in.
		enable_war_review()
		# A real opening sample, not a zero placeholder.
		_war_review_summary(0)
	if clean.has("scenario"):
		runtime.contest = Royal.new(clean) if clean.scenario == Royal.MODE else Contest.new(clean)
	_create_formal_panel()
	_show_center_banner(
		"首轮装填 · %d 火力" % (FormalMatchConfigScript.OPENING_FIRE + (CourtBuild.opening_bonus(clean.training) if clean.has("training") else 0)) if clean.get("opening_volley", false) else FormalMatchConfigScript.play_mode_label(play_mode),
		_formal_banner_subtitle(clean),
		GameConfig.faction_color(runtime.observed_faction).lightened(0.25),
		true
	)
	return true


# Only an explicitly chosen event is public up front: the pool draw stays secret
# until its preview. Resolution stamps event_pool_version, so the rule follows the
# origin of the event rather than the play mode.
# A negative seed asks for a fresh one. Formal matches keep the resolved value so
# the pool draw, MatchRandom and the saved identity all use the same number.
func _fresh_formal_seed() -> int:
	var value: int = int(Time.get_unix_time_from_system() * 1000.0) ^ randi()
	return absi(value)


func _dynamic_event_is_public(config: Dictionary) -> bool:
	return int(config.get("event_pool_version", 0)) == 0


func _formal_banner_subtitle(config: Dictionary) -> String:
	if runtime.contest != null:
		return runtime.contest.role(runtime.human_faction)
	if str(config.get("rule_preset", FormalMatchConfigScript.RULE_STANDARD)) == FormalMatchConfigScript.RULE_DYNAMIC:
		if not _dynamic_event_is_public(config):
			return "动态战争 · 三种事件等概率 · 预告时揭晓 · 经典平原"
		match str(config.get("event_id", "")):
			FormalMatchConfigScript.EVENT_INDUSTRIALIZATION:
				return "动态战争 · 260 秒预告 / 270 秒全民工业化 · 经典平原"
			FormalMatchConfigScript.EVENT_GRAVITY_LENS:
				return "动态战争 · 350 秒预告 / 360–405 秒引力透镜 · 经典平原"
		return "动态战争 · 350 秒预告 / 360 秒中央崩塌 · 经典平原"
	var play_mode: String = str(config.get("play_mode", ""))
	var subtitle_factions: int = MapRules.faction_count(str(config.get("map_id", MapRules.DEFAULT_MAP)))
	var subtitle_map: String = str(config.get("map_id", MapRules.DEFAULT_MAP))
	if subtitle_map == MapRules.RING_MAZE:
		return "环形迷宫 · 击破铜色闸门，争夺中央 64 格"
	var subtitle_custom: bool = not MapRules.faction_setup(subtitle_map).is_empty()
	if play_mode == FormalMatchConfigScript.PLAY_SPECTATE:
		var observed_name: String = MapRules.faction_display_name(subtitle_map, int(config.get("observed_faction", 0))) \
			if subtitle_custom else FormalMatchConfigScript.faction_name(int(config.get("observed_faction", 0)))
		return "%d 阵营自主战争 · 观察对象 %s" % [subtitle_factions, observed_name]
	if play_mode == FormalMatchConfigScript.PLAY_COMMAND:
		var human_name: String = MapRules.faction_display_name(subtitle_map, int(config.get("human_faction", 0))) \
			if subtitle_custom else config.get("callsign", FormalMatchConfigScript.faction_name(int(config.get("human_faction", 0))))
		return "你控制 %s；其余 %d 个阵营由 AI 指挥" % [human_name, maxi(0, subtitle_factions - 1)]
	return "战争实验室 · 自定义控制者与性格"


func _setup_formal_map_entities(config: Dictionary) -> bool:
	if not runtime.map_fortress_layout.is_empty():
		var field = runtime.battlefield
		if field == null or not is_instance_valid(field):
			return false
		# M1-3 T0: formal map wall types come from the map definition, not an
		# unconditional permanent conversion (legacy B1 still declares permanent).
		var specs: Array = MapRules.wall_specs(runtime.map_id, field.grid_size)
		if specs.is_empty():
			return false
		var field_shape: String = str(field.get("shape_id")) if field.get("shape_id") != null else ""
		var terrain := FortressTerrain.new(field.grid_size, field.cell_size, false, [], specs, field_shape)
		if not terrain.is_valid_layout():
			return false
		for turret in runtime.combat_turrets.values():
			if turret == null or not is_instance_valid(turret):
				continue
			if not terrain.has_turret_clearance(field.to_local(turret.global_position), GameConfig.TURRET_RADIUS):
				return false
		if not field.attach_fortress(terrain):
			return false
		runtime.fortress_lab = true
		return true
	if not runtime.map_has_facilities:
		return true
	var layout: String = runtime.map_facility_layout.to_lower()
	if not layout in FACILITY_LAYOUT_IDS:
		return false
	var field = runtime.battlefield
	if field == null or not is_instance_valid(field):
		return false
	for point in _facility_points(field.grid_size, layout):
		if not _create_facility_turret(point * float(field.cell_size)):
			return false
	for turret in runtime.combat_turrets.values():
		if turret != null and is_instance_valid(turret):
			turret.set_all_turrets(runtime.combat_turrets)
	runtime.bullet_pool.set_tracked_turrets(runtime.combat_turrets)
	return true


# M1-4 T0: map-defined faction initial setup (control balls, primary turret
# upgrade level, initial resources). Pure state assignment: no purchase, build,
# upgrade-spend or production calls, and no map-id branches live here.
func _apply_map_initial_setup() -> bool:
	if not runtime.formal_mode:
		return false
	if runtime.map_initial_setup_applied:
		return true
	var entries: Array = MapRules.faction_setup(runtime.map_id)
	var symmetric_fire: int = MapRules.initial_fire_inventory(runtime.map_id)
	if runtime.formal_config.get("opening_volley", false):
		symmetric_fire = FormalMatchConfigScript.OPENING_FIRE
		runtime.fire_system.opening_ticks_left = FormalMatchConfigScript.OPENING_TICKS
	if entries.is_empty() and symmetric_fire <= 0:
		runtime.map_initial_setup_applied = true
		return true
	if entries.is_empty():
		# M1-6C: symmetric silent starting fire for ordinary maps (32 on
		# classic_plains / octagon_8). Pure initial state, granted once here;
		# no production accounting and never replayed on restore.
		if runtime.fire_system == null:
			return false
		for faction_id in range(runtime.faction_count):
			var amount := symmetric_fire
			if runtime.formal_config.has("training") and faction_id == runtime.human_faction:
				amount += CourtBuild.opening_bonus(runtime.formal_config.training)
				if not runtime.development.apply_initial_resources(faction_id, {
					"reserve": CourtBuild.reserve(runtime.formal_config),
					"materials": CourtBuild.materials(runtime.formal_config)
				}):
					return false
			if not runtime.fire_system.grant_initial_inventory(faction_id, amount):
				return false
		runtime.map_initial_setup_applied = true
		return true
	for raw in entries:
		if not raw is Dictionary:
			return false
		var entry: Dictionary = raw
		var faction_id: int = int(entry.get("faction", -1))
		if faction_id < 0 or faction_id >= runtime.faction_count:
			return false
		var chamber = runtime.chambers.get(faction_id)
		if chamber == null or not is_instance_valid(chamber):
			return false
		if not chamber.set_initial_control_ball_count(int(entry.get("initial_control_balls", 1))):
			return false
		var turret = runtime.turrets.get(faction_id)
		if turret == null or not is_instance_valid(turret):
			return false
		var ui_level: int = int(entry.get("turret_level", 1))
		turret.upgrade_level = clampi(ui_level - 1, 0, GameConfig.TURRET_UPGRADE_MAX_LEVEL)
		turret.queue_redraw()
		var resources: Dictionary = entry.get("extra_resources", {})
		if runtime.development != null:
			if not runtime.development.apply_initial_resources(faction_id, resources):
				return false
		elif int(resources.get("reserve", 0)) != 0 or int(resources.get("materials", 0)) != 0:
			return false
		var initial_fire: int = int(resources.get("fire_inventory", 0))
		if runtime.fire_system != null:
			if not runtime.fire_system.grant_initial_inventory(faction_id, initial_fire):
				return false
		elif initial_fire != 0:
			return false
	runtime.map_initial_setup_applied = true
	return true


func _create_formal_panel() -> void:
	if game_layer == null:
		return
	for f in runtime.chambers:
		var chamber: ControlChamber = runtime.chambers[f]
		chamber.commander_name = commander_name(f)
		chamber._update_label()
	_sync_player_view()
	if runtime.contest != null and not runtime.contest.is_inside_tree():
		runtime.contest.battle = self
		game_layer.add_child(runtime.contest)
		if runtime.contest is Royal:
			runtime.battlefield.neutral_captured.connect(runtime.contest.spread)
		if runtime.contest is Royal and (runtime.contest.trained or runtime.contest.ai_level == Royal.STRATEGIC):
			runtime.contest.bind_guns(runtime)
			runtime.contest.siege.feedback.connect(presentation_events.siege.emit)
	for node_name in ["DevelopmentLabPanel", "PlayerCommandPanel"]:
		var existing = game_layer.get_node_or_null(node_name)
		if existing != null and is_instance_valid(existing):
			existing.queue_free()
	_player_command_panel = null
	# Legacy full-control panel: lab mode keeps it visibly; command/spectate
	# keep the node (hidden) so existing debug/lab surfaces and tests retain
	# their full control contract without showing a large overlay by default.
	var panel = DevelopmentLabPanelScript.new()
	panel.name = "FormalMatchPanel"
	game_layer.add_child(panel)
	panel.setup(self, true, runtime.human_faction)
	var play_mode: String = str(runtime.formal_config.get("play_mode", ""))
	if play_mode != FormalMatchConfigScript.PLAY_LAB:
		# Keep the compatibility controls and explicit _refresh() for probes.
		# Relayout of every hidden faction row otherwise stalls every 13th frame.
		# Populate localized labels once before the first container layout.
		# Later explicit debug refreshes must not expand a still-empty panel.
		panel._refresh()
		panel.set_process(false)
		panel.set_meta("v071_legacy_hidden", true)
		_hide_legacy_formal_panel_visuals(panel)
	elif runtime.map_id == MapRules.RING_MAZE and not panel.is_panel_collapsed():
		panel._toggle_panel_visibility()
	if panel.has_method("refit"):
		panel.refit(_view_size)
	if play_mode != FormalMatchConfigScript.PLAY_LAB:
		var player_panel = PlayerCommandPanelScript.new()
		player_panel.name = "PlayerCommandPanel"
		game_layer.add_child(player_panel)
		player_panel.setup(self)
		_player_command_panel = player_panel
		if runtime.contest != null:
			var hud = preload("res://scripts/ui/CourtHUD.gd").new() if runtime.contest is Royal else preload("res://scripts/ui/ContestHUD.gd").new()
			player_panel.add_child(hud)
			hud.setup(self)
		_apply_event_log_setting()
		_apply_performance_setting()
		_on_scores_changed(current_score_counts)


# Command/spectate use the new player-facing UI. The legacy full-control panel
# remains in the tree (hidden/transparent, input-transparent) so its complete
# lab/debug data surface stays available and existing debug entry points keep
# working without showing a large overlay by default.
func _hide_legacy_formal_panel_visuals(panel) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	var container = panel.get("_panel_container")
	if container != null and is_instance_valid(container):
		container.modulate = Color(1.0, 1.0, 1.0, 0.0)
		_disable_control_input_tree(container)
		# The internal layout must still settle while the node is alpha-hidden.
		container.visible = true
	var toggle = panel.get("_panel_toggle_button")
	if toggle != null and is_instance_valid(toggle):
		toggle.visible = false
		toggle.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _disable_control_input_tree(node: Node) -> void:
	if node is Control:
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in node.get_children():
		_disable_control_input_tree(child)


func _on_hud_faction_card_clicked(faction_id: int) -> void:
	if _player_command_panel != null and is_instance_valid(_player_command_panel):
		_player_command_panel.select_faction(faction_id)


func set_observed_faction(faction_id: int) -> bool:
	if not runtime.formal_mode or faction_id < 0 or faction_id >= runtime.faction_count:
		return false
	runtime.observed_faction = faction_id
	_on_scores_changed(current_score_counts)
	return true


# G5-E1 experiment switch. Disabled by default in every normal entry.
func enable_industrialization_event(preview_tick: int = 15600, apply_tick: int = 16200) -> bool:
	if runtime.formal_mode:
		return false
	if runtime.central_collapse != null:
		return false
	if runtime.gravity_field != null:
		return false
	if runtime.phase_event == null:
		return false
	return runtime.phase_event.enable_industrialization(preview_tick, apply_tick)


# G5-E2-A controlled entry. It is intentionally narrower than the industrial
# event: classic plains, the neutral-territory experiment, no fortress, no
# facilities. Normal menus never call it.
func enable_central_collapse_event(
	preview_tick: int = CentralCollapseEventScript.PREVIEW_TICK,
	apply_tick: int = CentralCollapseEventScript.APPLY_TICK,
	width: int = 0
) -> bool:
	if runtime.battlefield == null or not is_instance_valid(runtime.battlefield):
		return false
	# One-shot experiment: never replace or re-arm a live event.
	if runtime.central_collapse != null:
		return false
	if runtime.gravity_field != null:
		return false
	if runtime.phase_event != null and runtime.phase_event.is_active():
		return false
	if runtime.map_id != MapRules.CLASSIC_PLAINS:
		return false
	if runtime.territory_rule != MapRules.TERRITORY_NEUTRAL_EXPERIMENT:
		return false
	if runtime.battlefield.fortress != null or runtime.map_has_facilities:
		return false
	var grid_size: int = int(runtime.battlefield.grid_size)
	var event_width: int = width if width > 0 else CentralCollapseEventScript.width_for_grid(grid_size)
	var event = CentralCollapseEventScript.new()
	if not event.enable(grid_size, preview_tick, apply_tick, event_width):
		return false
	runtime.central_collapse = event
	return true


func _enable_formal_industrialization(preview_tick: int, apply_tick: int) -> bool:
	# Formal path: the lab entry keeps its own guard. This only arms the event the
	# validated initial config asked for, with the frozen formal window.
	if not runtime.formal_mode or runtime.phase_event == null:
		return false
	if _formal_dynamic_event_id() != FormalMatchConfigScript.EVENT_INDUSTRIALIZATION:
		return false
	if runtime.central_collapse != null or runtime.gravity_field != null:
		return false
	if preview_tick != FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK \
		or apply_tick != FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK:
		return false
	return runtime.phase_event.enable_industrialization(preview_tick, apply_tick)
func _enable_formal_gravity_lens(clean: Dictionary) -> bool:
	# Formal path: the frozen 45% geometry comes from the validated config; the
	# lab entry keeps its own free parameters.
	if not runtime.formal_mode or _formal_dynamic_event_id() != FormalMatchConfigScript.EVENT_GRAVITY_LENS:
		return false
	var enabled: bool = enable_gravity_lens_event(
		int(clean.get("event_preview_tick", FormalMatchConfigScript.GRAVITY_PREVIEW_TICK)),
		int(clean.get("event_apply_tick", FormalMatchConfigScript.GRAVITY_APPLY_TICK)),
		int(clean.get("event_end_tick", FormalMatchConfigScript.GRAVITY_END_TICK)),
		float(clean.get("event_turn_rate", FormalMatchConfigScript.GRAVITY_TURN_RATE)),
		float(clean.get("event_outer_ratio", FormalMatchConfigScript.GRAVITY_OUTER_RATIO)),
		float(clean.get("event_core_cells", FormalMatchConfigScript.GRAVITY_CORE_CELLS)),
		float(clean.get("event_falloff", FormalMatchConfigScript.GRAVITY_FALLOFF)),
		str(clean.get("event_model", FormalMatchConfigScript.GRAVITY_MODEL))
	)
	if enabled:
		_install_gravity_hint()
	return enabled


func _formal_dynamic_event_id() -> String:
	if not runtime.formal_mode:
		return ""
	if str(runtime.formal_config.get("rule_preset", FormalMatchConfigScript.RULE_STANDARD)) != FormalMatchConfigScript.RULE_DYNAMIC:
		return ""
	return str(runtime.formal_config.get("event_id", ""))


func _install_gravity_hint() -> void:
	if runtime.battlefield == null or runtime.gravity_field == null:
		return
	if _gravity_hint != null and is_instance_valid(_gravity_hint):
		_gravity_hint.field = runtime.gravity_field
		_gravity_hint.queue_redraw()
		return
	_gravity_hint = GravityFieldHintScript.new()
	_gravity_hint.name = "GravityFieldHint"
	_gravity_hint.field = runtime.gravity_field
	runtime.battlefield.add_child(_gravity_hint)
	_gravity_hint.queue_redraw()


func _tick_central_collapse(match_tick: int) -> void:
	var result: Dictionary = runtime.central_collapse.tick(match_tick, runtime.battlefield)
	if bool(result.get("failed", false)):
		push_error("[CentralCollapse] failed: %s" % str(result.get("error", "unknown")))
		return
	if bool(result.get("preview", false)):
		_war_review_record("event_preview", -1, "central_collapse", 0, {
			"event": "central_collapse", "apply_tick": int(runtime.central_collapse.apply_tick()),
		})
		_show_center_banner(
			"中央崩塌预警",
			"10 秒后地图中央十字区域中立化",
			Color(1.0, 0.62, 0.30),
			true
		)
	if bool(result.get("applied", false)):
		var changed: int = int(result.get("changed", 0))
		var width: int = int(result.get("width", 0))
		_war_review_record("event_apply", -1, "central_collapse changed=%d" % changed, 0, {
			"event": "central_collapse", "changed": changed, "width": width,
			"region_cells": int(result.get("region_cells", 0)),
			"loss": runtime.central_collapse.loss(),
		})
		print("[CentralCollapse] tick=%d width=%d region=%d changed=%d" % [
			match_tick, width, int(result.get("region_cells", 0)), changed,
		])
		_show_center_banner(
			"中央十字崩塌",
			"中央 %d 格宽区域中立化 · 实际 %d 格" % [width, changed],
			Color(1.0, 0.62, 0.30),
			true
		)


# G5-E3-B controlled entry. The gravity lens is an optional experiment: it is
# attached only inside its window and never changes the default Bullet path.
func enable_gravity_lens_event(
	preview_tick: int = 21000,
	apply_tick: int = 21600,
	end_tick: int = 24300,
	turn_rate: float = 1.0,
	outer_ratio: float = 0.30,
	core_cells: float = 1.0,
	falloff: float = 0.25,
	model_id: String = GravityFieldScript.MODEL_ONE_WAY
) -> bool:
	if runtime.battlefield == null or not is_instance_valid(runtime.battlefield):
		return false
	if runtime.gravity_field != null:
		return false
	if runtime.central_collapse != null:
		return false
	if runtime.phase_event != null and runtime.phase_event.is_active():
		return false
	if runtime.map_id != MapRules.CLASSIC_PLAINS:
		return false
	if runtime.battlefield.fortress != null or runtime.map_has_facilities:
		return false
	if not is_finite(turn_rate) or turn_rate <= 0.0:
		return false
	if not is_finite(outer_ratio) or outer_ratio <= 0.0 or outer_ratio > GravityFieldScript.MAX_OUTER_RATIO:
		return false
	if not is_finite(core_cells) or core_cells <= 0.0 or core_cells > GravityFieldScript.MAX_CORE_CELLS:
		return false
	if not is_finite(falloff) or falloff < 0.0 or falloff >= 1.0:
		return false
	var field = GravityFieldScript.new()
	var map_size: float = float(runtime.battlefield.grid_size * runtime.battlefield.cell_size)
	var center := Vector2.ONE * map_size * 0.5
	var outer: float = map_size * outer_ratio
	var core: float = float(runtime.battlefield.cell_size) * core_cells
	if not field.setup(center, outer, core, turn_rate, falloff, model_id):
		return false
	if not field.validate_geometry(map_size, float(runtime.battlefield.cell_size)):
		return false
	if not field.configure_window(preview_tick, apply_tick, end_tick):
		return false
	runtime.gravity_field = field
	return true


func _tick_gravity_lens(match_tick: int) -> void:
	var result: Dictionary = runtime.gravity_field.tick_window(match_tick)
	if bool(result.get("preview", false)):
		_war_review_record("event_preview", -1, "gravity_lens", 0, {
			"event": "gravity_lens", "apply_tick": int(runtime.gravity_field.apply_tick),
		})
		_show_center_banner(
			"引力透镜预警",
			"10 秒后中央引力区开始弯曲弹道",
			Color(0.48, 0.78, 1.0),
			true
		)
	if bool(result.get("started", false)):
		runtime.bullet_pool.set_gravity_field(runtime.gravity_field)
		_war_review_record("event_apply", -1, "gravity_lens start", 0, {
			"event": "gravity_lens", "phase": "start",
		})
		_show_center_banner(
			"引力透镜",
			"中央区域开始弯曲普通炮弹",
			Color(0.48, 0.78, 1.0),
			true
		)
	if bool(result.get("ended", false)):
		runtime.bullet_pool.set_gravity_field(null)
		_war_review_record("event_apply", -1, "gravity_lens end", 0, {
			"event": "gravity_lens", "phase": "end", "reason": "natural",
		})
		_show_center_banner(
			"引力透镜结束",
			"炮弹保留当前运动方向",
			Color(0.48, 0.78, 1.0),
			true
		)


# G5-D1 controlled entry. The recorder is read-only: it observes successful
# transactions and never owns state or draws random numbers. Default off.
func enable_war_review(mark_start_tick: int = -1) -> bool:
	if runtime.war_review != null:
		return false
	runtime.war_review = WarReviewRecorderScript.new()
	if mark_start_tick > 0:
		# Old saves have no history. Record only where recording actually starts.
		runtime.war_review.record(mark_start_tick, "session_start", -1, "", 0, {})
	_refresh_war_review_entry()
	return true


func has_war_review() -> bool:
	return runtime.war_review != null


func open_war_review() -> bool:
	if runtime.war_review == null:
		return false
	if _war_review_page != null and is_instance_valid(_war_review_page):
		return true
	var meta: Dictionary = {
		"compacted": runtime.war_review.compacted_count(),
		"match_tick": match_tick,
		"seed": int(runtime.match_random.root_seed) if runtime.match_random != null else match_seed,
		"play_mode_label": FormalMatchConfigScript.play_mode_label(str(runtime.formal_config.get("play_mode", "")))
			if runtime.formal_mode else "经典战争",
		"map_label": MapRules.display_name(runtime.map_id),
		"faction_names": _faction_display_names(true),
	}
	if runtime.contest is Royal:
		meta.court_sides = _faction_display_names()
	var summary: Dictionary = WarReviewSummaryScript.build(runtime.war_review.records, meta)
	_war_review_paused_before = get_tree().paused
	if not _war_review_paused_before:
		# Read-only pause: no auto-save, no construction cancel, no state change.
		# Reuse the same low-level effects the normal pause path applies.
		if dev_speed != null:
			dev_speed.clock.cancel_step()
		if audio_manager != null:
			audio_manager.on_pause_changed(true)
		get_tree().paused = true
	var layer := CanvasLayer.new()
	layer.name = "WarReviewLayer"
	layer.layer = 120
	add_child(layer)
	_war_review_layer = layer
	_war_review_page = WarReviewPageScript.new()
	_war_review_page.name = "WarReviewPage"
	layer.add_child(_war_review_page)
	_war_review_page.setup(summary, meta, Callable(self, "close_war_review"))
	if is_game_over and runtime.formal_mode:
		_war_review_page.offer_rematch(_rematch_from_review)
	return true


func _rematch_from_review() -> void:
	if is_game_over and runtime.formal_mode and is_instance_valid(_war_review_page):
		close_war_review()
		restart_formal_match()


func close_war_review() -> void:
	_dispose_war_review_nodes()
	if not _war_review_paused_before:
		get_tree().paused = false
		if audio_manager != null:
			audio_manager.on_pause_changed(false)
	_war_review_paused_before = false


func _dispose_war_review_nodes() -> void:
	if _war_review_page != null and is_instance_valid(_war_review_page):
		_war_review_page.queue_free()
	_war_review_page = null
	if _war_review_layer != null and is_instance_valid(_war_review_layer):
		_war_review_layer.queue_free()
	_war_review_layer = null


func _refresh_war_review_entry() -> void:
	var available: bool = runtime.war_review != null
	if available:
		_install_pause_review_button()
	else:
		_remove_pause_review_button()
	if game_layer == null:
		return
	var panel = game_layer.get_node_or_null("FormalMatchPanel")
	if panel != null and is_instance_valid(panel) and panel.has_method("set_war_review_available"):
		panel.set_war_review_available(available)


func _remove_pause_review_button() -> void:
	var overlay = _hud_ref("pause_overlay")
	if overlay == null or not is_instance_valid(overlay):
		return
	var panel = overlay.get_node_or_null("PausePanel")
	if panel == null:
		return
	var button = panel.get_node_or_null("WarReviewButton")
	if button != null and is_instance_valid(button):
		button.queue_free()


# The pause overlay is ALWAYS-process, so this is the one entry point that also
# works while the match is paused. The formal panel header covers play and end.
func _install_pause_review_button() -> void:
	if runtime.war_review == null:
		return
	var overlay = _hud_ref("pause_overlay")
	if overlay == null or not is_instance_valid(overlay):
		return
	var panel = overlay.get_node_or_null("PausePanel")
	if panel == null or panel.has_node("WarReviewButton"):
		return
	var bg = panel.get_node_or_null("Bg")
	panel.size = Vector2(260.0, 180.0)
	if bg != null and bg is Control:
		bg.size = Vector2(252.0, 172.0)
	var button := Button.new()
	button.name = "WarReviewButton"
	button.text = "战报"
	button.position = Vector2(22.0, 140.0)
	button.size = Vector2(216.0, 34.0)
	button.add_theme_font_size_override("font_size", 15)
	button.pressed.connect(Callable(self, "open_war_review"))
	panel.add_child(button)
	var overlay_size: Vector2 = overlay.size
	if overlay_size.x <= 0.0:
		overlay_size = get_viewport_rect().size
	panel.position = (overlay_size - panel.size) * 0.5


func _war_review_record(kind: String, faction: int, detail: String = "", entity_id: int = 0, payload: Dictionary = {}) -> void:
	if runtime.war_review == null or _war_review_suppress:
		return
	runtime.war_review.record(match_tick, kind, faction, detail, entity_id, payload)


func _war_review_summary(tick: int) -> void:
	if runtime.war_review == null or _war_review_suppress or runtime.battlefield == null:
		return
	if _restore_barrier_active:
		return
	var counts: Dictionary = runtime.battlefield.count_cells_by_team()
	var total_cells: int = int(runtime.battlefield.total_cells()) if runtime.battlefield.has_method("total_cells") else int(runtime.battlefield.grid_size) * int(runtime.battlefield.grid_size)
	var source: Dictionary = runtime.combat_turrets if not runtime.combat_turrets.is_empty() else runtime.turrets
	var faction_records: Dictionary = {}
	var neutral_facilities: int = 0
	for turret in source.values():
		if turret != null and is_instance_valid(turret) and bool(turret.facility) and turret.is_neutral():
			neutral_facilities += 1
	for faction in range(runtime.faction_count):
		var health_total: int = 0
		var live_turrets: int = 0
		for turret in source.values():
			if turret == null or not is_instance_valid(turret) or int(turret.faction_id) != faction:
				continue
			health_total += int(turret.health)
			if not bool(turret.is_destroyed):
				live_turrets += 1
		var eliminated: bool = false
		var chamber = runtime.chambers.get(faction)
		if chamber != null and is_instance_valid(chamber) and bool(chamber.is_damaged):
			eliminated = true
		faction_records[str(faction)] = {
			"territory": int(counts.get(faction, 0)),
			"health": health_total,
			"live": live_turrets,
			"eliminated": eliminated,
		}
	var neutral_territory: int = int(runtime.battlefield.count_neutral_cells()) \
		if runtime.battlefield.has_method("count_neutral_cells") else maxi(0, total_cells - _territory_sum(counts))
	var leader: int = -1
	var best: int = -1
	var tied: bool = false
	for faction in range(runtime.faction_count):
		if faction_records[str(faction)].live <= 0:
			continue
		var territory: int = int(faction_records[str(faction)].get("territory", 0))
		if territory > best:
			best = territory
			leader = faction
			tied = false
		elif territory == best:
			tied = true
	if tied or best <= 0:
		leader = -1
	var active_bullets: int = int(runtime.bullet_pool.get_active_count()) if runtime.bullet_pool != null else 0
	runtime.war_review.append_summary(tick, faction_records, neutral_territory, neutral_facilities, leader, active_bullets)


func _territory_sum(counts: Dictionary) -> int:
	var total: int = 0
	for faction in range(runtime.faction_count):
		total += int(counts.get(faction, 0))
	return total


func _phase_event_flags() -> Array:
	if runtime.phase_event == null:
		return [false, false]
	return [bool(runtime.phase_event.is_announced()), bool(runtime.phase_event.is_triggered())]


func _war_review_industrialization_rewards(tick: int) -> void:
	if runtime.phase_event == null:
		return
	for faction in range(runtime.faction_count):
		var status: String = str(runtime.phase_event.faction_status(faction))
		var delivered_tick: int = int(runtime.phase_event.faction_delivered_tick(faction))
		if status == "queued":
			_war_review_record("event_reward", faction, "queued", 0, {
				"event": "industrialization", "status": "queued", "faction": faction,
				"amount": int(runtime.phase_event.faction_actual_amount(faction)),
			})
		if delivered_tick == tick and status in ["added", "pending", "cancelled"]:
			_war_review_record("event_reward", faction, status, 0, {
				"event": "industrialization", "status": status, "faction": faction,
				"amount": int(runtime.phase_event.faction_actual_amount(faction)),
			})


func _restore_war_review(data, match_tick_value: int = -1) -> bool:
	if data == null or not data is Dictionary or (data as Dictionary).is_empty():
		# Old saves have no ledger. Do not invent a past that was never recorded.
		runtime.war_review = null
		if runtime.formal_mode and _formal_war_review_by_default():
			# Start recording from here, with an explicit marker at this tick.
			enable_war_review(match_tick_value)
		else:
			_refresh_war_review_entry()
		return true
	var recorder = WarReviewRecorderScript.new()
	if not recorder.import_state(data, match_tick_value):
		return false
	_war_review_suppress = true
	runtime.war_review = recorder
	_war_review_suppress = false
	_refresh_war_review_entry()
	return true


func _formal_war_review_by_default() -> bool:
	if not runtime.formal_mode:
		return false
	var play_mode: String = str(runtime.formal_config.get("play_mode", ""))
	return play_mode == FormalMatchConfigScript.PLAY_SPECTATE or play_mode == FormalMatchConfigScript.PLAY_COMMAND


func start_court_trial(trial) -> bool:
	if not start_formal_match(trial.config(selected_save_slot)):
		return false
	_close_formal_setup()
	court_trial = trial
	trial.deploy(runtime)
	if trial is Bounty:
		trial.saved = Bounty.retire()
		if not trial.saved:
			pending_menu_status_message = "旧赏金行动未能关闭，请检查存档目录。"
		_show_center_banner("赏金撤离  ·  60 秒", "点选不同敌炮集火，攒够 32 金后撤离", Color("#ffda8b"), true)
		_update_battle_meta()
		return true
	var title := "双门坚守  ·  90 秒"
	if trial.series != null:
		title = "远征第 %d 战  ·  %s" % [trial.series.record.length()+1,trial.series.score()]
	_show_center_banner(title,"点击乙门集火，连续控制两门 20 秒",Color("#ffda8b"),true)
	_hud_ref("ui_canvas").save_exit_button.text = "退出挑战"
	_update_battle_meta()
	return true


func bounty_active() -> bool:
	return court_trial is Bounty


func resume_bounty() -> bool:
	var prepared := Bounty.checkpoint()
	var run := Bounty.new()
	if not prepared.get("ok", false) or not run.restore(prepared.data):
		return false
	_continue_from_prepared_payload(prepared)
	if runtime.battlefield == null or not runtime.contest is Royal:
		return false
	court_trial = run
	_close_formal_setup()
	_update_battle_meta()
	return true


func _finish_court_trial() -> void:
	if is_game_over:
		return
	is_game_over = true
	if court_trial is Bounty:
		court_trial.saved = Bounty.retire()
	if court_trial.series != null:
		court_trial.series.settle(court_trial.won)
		court_trial.series.save()
	_war_review_summary(match_tick)
	_stop_all_actions_for_game_over()
	var layer := CanvasLayer.new()
	layer.layer = 125
	game_layer.add_child(layer)
	var panel = preload("res://scripts/ui/CourtTrialPanel.gd").new()
	panel.name = "TrialResult"
	layer.add_child(panel)
	panel.open(self,court_trial)


func restart_formal_match() -> bool:
	if court_trial is Bounty:
		return start_court_trial(Bounty.new())
	if court_trial != null:
		if court_trial.series != null and is_game_over:
			return false
		return start_court_trial(preload("res://scripts/CourtTrial.gd").new(court_trial.series))
	if first_siege != null:
		return _start_first_siege()
	if not runtime.formal_mode or runtime.formal_config.is_empty():
		return false
	var config: Dictionary = runtime.formal_config.duplicate(true)
	if runtime.match_random != null:
		config["seed"] = int(runtime.match_random.root_seed)
	config["overwrite_confirmed"] = runtime.formal_overwrite_confirmed
	if config.has("career_id"):
		config.career_id = CourtBuild.new_run()
	return start_formal_match(config)


func _start_first_siege() -> bool:
	const Lesson = preload("res://scripts/ui/FirstSiege.gd")
	if first_siege == null and (not is_instance_valid(menu_layer) or not menu_layer.visible or is_instance_valid(_formal_setup_panel)):
		return false
	if not start_formal_match(Lesson.config(selected_save_slot)):
		return false
	first_siege = Lesson.new()
	game_layer.add_child(first_siege)
	first_siege.setup(self)
	_apply_board_transform()
	_refresh_chassis()
	return true


func _quick_slot() -> int:
	# Keep the selected slot when possible. Even an interrupted save is reserved.
	for offset in SAVE_SLOT_COUNT:
		var slot := 1 + posmod(selected_save_slot - 1 + offset, SAVE_SLOT_COUNT)
		if _has_save_file(slot) or FileAccess.file_exists(SaveFlowController.get_temp_path(_get_save_path(slot))):
			continue
		return slot
	return -1


func _quick_start(map_id: String, seat: int, match_seed: int, scenario: String) -> void:
	if not is_instance_valid(menu_layer) or not menu_layer.visible or is_instance_valid(_formal_setup_panel):
		return
	var slot := _quick_slot()
	if slot < 0:
		_show_menu_status("没有空存档槽。可继续对局，或在自定义部署中选择要覆盖的存档。")
		return
	_show_formal_setup(map_id, 1, seat, match_seed, scenario)
	_formal_setup_panel.start_quick(slot)


func _show_formal_setup(map_id: String = "", mode: int = 1, seat: int = 0, match_seed: int = 0, scenario: String = "") -> void:
	if _formal_setup_panel != null and is_instance_valid(_formal_setup_panel):
		_formal_setup_panel.queue_free()
	_formal_setup_panel = FormalPlaySetupPanelScript.new()
	_formal_setup_panel.name = "FormalPlaySetupPanel"
	add_child(_formal_setup_panel)
	_formal_setup_panel.setup(self)
	if not map_id.is_empty():
		_formal_setup_panel.apply_entry(map_id, mode, seat, match_seed, scenario)
	if _formal_setup_panel.has_method("refit"):
		_formal_setup_panel.refit(_view_size)
	if menu_layer != null and is_instance_valid(menu_layer):
		menu_layer.visible = false


func _close_formal_setup() -> void:
	if _formal_setup_panel != null and is_instance_valid(_formal_setup_panel):
		_formal_setup_panel.queue_free()
	_formal_setup_panel = null
	if menu_layer != null and is_instance_valid(menu_layer):
		menu_layer.visible = true


func _start_flank_drill() -> void:
	var enemy: Turret = runtime.turrets[1]
	enemy.take_damage(maxi(0, enemy.health - 12))
	runtime.diplomacy.activate_alliance(0, 2, match_tick, GameConfig.DIPLOMACY_PROTECTION_TICKS, 1)
	_on_scores_changed(current_score_counts)
	_show_center_banner("合围残局", "联手击毁%s，决定如何划界" % GameConfig.faction_name(1), Color("#ffda8b"), true)


func _start_formal_from_setup(config: Dictionary) -> bool:
	var started: bool = start_formal_match(config)
	if started:
		_close_formal_setup()
	return started


func _actor_allowed(faction_id: int, actor: int) -> bool:
	if runtime.ai_state == null:
		return actor == int(FactionAIState.Controller.SCRIPT)
	if faction_id < 0 or faction_id >= runtime.faction_count:
		return false
	var owner: int = int(runtime.ai_state.controller_kind[faction_id])
	if owner == int(FactionAIState.Controller.AI):
		return actor == int(FactionAIState.Controller.AI)
	if owner == int(FactionAIState.Controller.HUMAN):
		return actor == int(FactionAIState.Controller.HUMAN)
	# SCRIPT keeps the historical manual path: tests and human UI both work, but
	# an AI may never seize a scripted faction.
	return actor != int(FactionAIState.Controller.AI)


func _should_run_ai_decisions() -> bool:
	if runtime.ai_state == null or runtime.development == null or runtime.telemetry == null:
		return false
	if not runtime.development_lab:
		return false
	if _restore_barrier_active or is_game_over or get_tree().paused:
		return false
	if match_tick <= 0 or match_tick % FactionAIPlanner.DECISION_INTERVAL_TICKS != 0:
		return false
	for faction in range(runtime.faction_count):
		if runtime.ai_state.is_ai(faction) and int(runtime.ai_state.last_decision_tick[faction]) < match_tick:
			return true
	return false


func _run_ai_decision_round() -> void:
	if not _should_run_ai_decisions():
		return
	# One snapshot for every planner. No faction may act during this phase.
	var plan_started: int = Time.get_ticks_usec()
	var snapshot: BattleSnapshot = battle_snapshot()
	var plans: Dictionary = {}
	for faction in range(runtime.faction_count):
		if not runtime.ai_state.is_ai(faction):
			continue
		if int(runtime.ai_state.last_decision_tick[faction]) >= match_tick:
			continue
		plans[faction] = FactionAIPlanner.decide(snapshot, runtime.ai_state, faction, match_tick)
	last_ai_plan_us = Time.get_ticks_usec() - plan_started

	var commit_started: int = Time.get_ticks_usec()
	var round_log: Dictionary = {"tick": match_tick, "snapshot_tick": snapshot.tick, "factions": {}}
	for faction in range(runtime.faction_count):
		if not plans.has(faction):
			continue
		var plan: Dictionary = plans[faction]
		var chosen_goal: int = int(plan.get("goal", int(FactionAIState.Goal.PRODUCE)))
		runtime.ai_state.note_decision(faction, match_tick)
		if chosen_goal != int(runtime.ai_state.goal[faction]):
			runtime.ai_state.goal[faction] = chosen_goal
			runtime.ai_state.goal_started_tick[faction] = match_tick
		var execution: Dictionary = _execute_ai_goal(faction, chosen_goal, snapshot)
		# F2-E: profile 1/2 keep the old inventory threshold; profile 3 uses the
		# lightweight battlefield-value decision (same cast entry, cost and
		# cooldown). Deterministic, no RNG.
		var flood_decision_log: Dictionary = _maybe_ai_fire_flood(faction, snapshot)
		_maybe_ai_diplomacy(faction, snapshot)
		_maybe_ai_local_gravity(faction, snapshot)
		round_log["factions"][faction] = {
			"goal": chosen_goal,
			"goal_name": FactionAIPlanner.goal_name(chosen_goal),
			"score": float(plan.get("score", 0.0)),
			"best_goal": int(plan.get("best_goal", chosen_goal)),
			"best_score": float(plan.get("best_score", 0.0)),
			"switched": bool(plan.get("switched", false)),
			"emergency": bool(plan.get("emergency", false)),
			"reason": str(plan.get("reason", "")),
			"scores": plan.get("scores", {}),
			"evaluations": plan.get("evaluations", {}),
			"profile": int(runtime.ai_state.profile_version),
			"recovery_until": int(runtime.ai_state.blast_recovery_until_tick[faction]),
			"action": int(execution.get("action", int(FactionAIState.Action.NONE))),
			"ok": bool(execution.get("ok", false)),
			"detail": str(execution.get("reason", "")),
			"cost": int(execution.get("cost", 0)),
			"changed_cells": int(execution.get("changed_cells", 0)),
			"flood": flood_decision_log,
		}
	last_ai_commit_us = Time.get_ticks_usec() - commit_started
	last_ai_round = round_log
	if OS.get_environment("BALLWAR_AI_TRACE") == "1":
		print("[AI] tick=%d %s" % [match_tick, JSON.stringify(round_log, "", true, true)])


func _execute_ai_goal(faction_id: int, goal: int, snapshot: BattleSnapshot) -> Dictionary:
	var data: Dictionary = snapshot.faction(faction_id)
	if not bool(data.get("alive", false)):
		return {"action": int(FactionAIState.Action.NONE), "ok": false, "reason": "eliminated"}
	var development: DevelopmentState = runtime.development
	if development == null:
		return {"action": int(FactionAIState.Action.NONE), "ok": false, "reason": "no_economy"}
	var mode: int = int(development.mode(faction_id))
	var action: int = int(FactionAIState.Action.NONE)

	match goal:
		int(FactionAIState.Goal.PRODUCE):
			if runtime.ai_state.failure_blocks(faction_id, int(FactionAIState.Action.SWITCH_PRODUCTION), match_tick):
				return {"action": action, "ok": false, "reason": "backoff"}
			if mode == int(DevelopmentState.Mode.PRODUCTION):
				return {"action": action, "ok": true, "reason": "producing"}
			if set_development_mode(faction_id, int(DevelopmentState.Mode.PRODUCTION), int(FactionAIState.Controller.AI)):
				return {"action": int(FactionAIState.Action.SWITCH_PRODUCTION), "ok": true, "reason": "switched"}
			return _ai_failure(faction_id, int(FactionAIState.Action.SWITCH_PRODUCTION), "switch_failed")

		int(FactionAIState.Goal.INVEST_BALL):
			if int(data.get("control_balls", 0)) >= int(data.get("max_control_balls", FactionAIPlanner.MAX_CONTROL_BALLS)):
				return {"action": action, "ok": false, "reason": "balls_full"}
			if mode != int(DevelopmentState.Mode.RESERVE) \
				and runtime.ai_state.failure_blocks(faction_id, int(FactionAIState.Action.SWITCH_RESERVE), match_tick):
				return {"action": action, "ok": false, "reason": "switch_backoff"}
			if mode != int(DevelopmentState.Mode.RESERVE):
				if not set_development_mode(faction_id, int(DevelopmentState.Mode.RESERVE), int(FactionAIState.Controller.AI)):
					return _ai_failure(faction_id, int(FactionAIState.Action.SWITCH_RESERVE), "switch_failed")
				mode = int(DevelopmentState.Mode.RESERVE)
				action = int(FactionAIState.Action.SWITCH_RESERVE)
			if development.reserve_balance(faction_id) < int(data.get("add_ball_price", 0)):
				return {"action": action, "ok": true, "reason": "accumulating"}
			if runtime.ai_state.failure_blocks(faction_id, int(FactionAIState.Action.BUY_BALL), match_tick):
				return {"action": action, "ok": false, "reason": "buy_backoff"}
			if _buy_add_ball(faction_id, int(FactionAIState.Controller.AI)):
				return {"action": int(FactionAIState.Action.BUY_BALL), "ok": true, "reason": "bought", "cost": int(data.get("add_ball_price", 0))}
			return _ai_failure(faction_id, int(FactionAIState.Action.BUY_BALL), _reserve_add_ball_block(faction_id))

		int(FactionAIState.Goal.USE_BLAST):
			if mode != int(DevelopmentState.Mode.RESERVE) \
				and runtime.ai_state.failure_blocks(faction_id, int(FactionAIState.Action.SWITCH_RESERVE), match_tick):
				return {"action": action, "ok": false, "reason": "switch_backoff"}
			if mode != int(DevelopmentState.Mode.RESERVE):
				if not set_development_mode(faction_id, int(DevelopmentState.Mode.RESERVE), int(FactionAIState.Controller.AI)):
					return _ai_failure(faction_id, int(FactionAIState.Action.SWITCH_RESERVE), "switch_failed")
				mode = int(DevelopmentState.Mode.RESERVE)
				action = int(FactionAIState.Action.SWITCH_RESERVE)
			if development.reserve_balance(faction_id) < int(data.get("lucky_blast_price", 0)):
				return {"action": action, "ok": true, "reason": "accumulating"}
			if runtime.ai_state.failure_blocks(faction_id, int(FactionAIState.Action.BUY_BLAST), match_tick):
				return {"action": action, "ok": false, "reason": "buy_backoff"}
			var changed: int = _buy_lucky_blast(faction_id, int(FactionAIState.Controller.AI))
			if changed > 0:
				if int(runtime.ai_state.profile_version) >= 2:
					runtime.ai_state.note_blast_recovery(
						faction_id, match_tick + FactionAIPlanner.BLAST_RECOVERY_TICKS
					)
				return {
					"action": int(FactionAIState.Action.BUY_BLAST),
					"ok": true,
					"reason": "bought",
					"cost": int(data.get("lucky_blast_price", 0)),
					"changed_cells": changed,
				}
			return _ai_failure(faction_id, int(FactionAIState.Action.BUY_BLAST), _reserve_blast_block(faction_id))

		int(FactionAIState.Goal.BUILD_AUXILIARY):
			if development.is_built(faction_id):
				return {"action": action, "ok": false, "reason": "already_built"}
			if mode != int(DevelopmentState.Mode.CONSTRUCTION) \
				and runtime.ai_state.failure_blocks(faction_id, int(FactionAIState.Action.SWITCH_CONSTRUCTION), match_tick):
				return {"action": action, "ok": false, "reason": "switch_backoff"}
			if mode != int(DevelopmentState.Mode.CONSTRUCTION):
				if not set_development_mode(faction_id, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.AI)):
					return _ai_failure(faction_id, int(FactionAIState.Action.SWITCH_CONSTRUCTION), "switch_failed")
				mode = int(DevelopmentState.Mode.CONSTRUCTION)
				action = int(FactionAIState.Action.SWITCH_CONSTRUCTION)
			if development.material_balance(faction_id) < ConstructionState.COST:
				return {"action": action, "ok": true, "reason": "accumulating"}
			if runtime.ai_state.failure_blocks(faction_id, int(FactionAIState.Action.BUILD_AUXILIARY), match_tick):
				return {"action": action, "ok": false, "reason": "build_backoff"}
			var query: Dictionary = query_buildable_site(faction_id)
			if not bool(query.get("ok", false)):
				return _ai_failure(faction_id, int(FactionAIState.Action.BUILD_AUXILIARY), "no_site")
			var cell: Vector2i = query.get("cell", Vector2i(-1, -1))
			if _try_build_auxiliary(faction_id, cell, int(FactionAIState.Controller.AI)):
				return {"action": int(FactionAIState.Action.BUILD_AUXILIARY), "ok": true, "reason": "built", "cost": ConstructionState.COST}
			return _ai_failure(faction_id, int(FactionAIState.Action.BUILD_AUXILIARY), _construction_build_block(faction_id))

		int(FactionAIState.Goal.UPGRADE_TURRET):
			if runtime.fire_system == null:
				return {"action": action, "ok": false, "reason": "no_fire_mode"}
			var aux_id: int = int(development.auxiliary_id(faction_id))
			# Profile 1/2 (old saves and historical comparisons) keep the old
			# auxiliary prerequisite. Profile 3 evaluates any live, non-maxed
			# turret, including the primary before an auxiliary exists and an
			# auxiliary after its primary was destroyed.
			if aux_id <= 0 and int(runtime.ai_state.profile_version) < 3:
				return {"action": action, "ok": false, "reason": "need_auxiliary"}
			var target: Dictionary = _ai_pick_upgrade_target(faction_id, aux_id)
			var target_id: int = int(target.get("entity_id", 0))
			var target_cost: int = int(target.get("cost", 0))
			if target_id <= 0 or target_cost <= 0:
				return {"action": action, "ok": false, "reason": "maxed"}
			if mode != int(DevelopmentState.Mode.CONSTRUCTION) \
				and runtime.ai_state.failure_blocks(faction_id, int(FactionAIState.Action.SWITCH_CONSTRUCTION), match_tick):
				return {"action": action, "ok": false, "reason": "switch_backoff"}
			if mode != int(DevelopmentState.Mode.CONSTRUCTION):
				if not set_development_mode(faction_id, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.AI)):
					return _ai_failure(faction_id, int(FactionAIState.Action.SWITCH_CONSTRUCTION), "switch_failed")
				mode = int(DevelopmentState.Mode.CONSTRUCTION)
				action = int(FactionAIState.Action.SWITCH_CONSTRUCTION)
			if development.material_balance(faction_id) < target_cost:
				return {"action": action, "ok": true, "reason": "accumulating", "cost": target_cost}
			if runtime.ai_state.failure_blocks(faction_id, int(FactionAIState.Action.UPGRADE_TURRET), match_tick):
				return {"action": action, "ok": false, "reason": "upgrade_backoff"}
			var upgraded: Dictionary = upgrade_turret(target_id, faction_id, int(FactionAIState.Controller.AI))
			if bool(upgraded.get("ok", false)):
				return {
					"action": int(FactionAIState.Action.UPGRADE_TURRET),
					"ok": true,
					"reason": "upgraded",
					"cost": int(upgraded.get("cost", target_cost)),
					"entity_id": target_id,
					"level": int(upgraded.get("level", int(target.get("level", 0)) + 1)),
				}
			return _ai_failure(faction_id, int(FactionAIState.Action.UPGRADE_TURRET), str(upgraded.get("reason", "upgrade_failed")))

	return {"action": action, "ok": false, "reason": "unknown_goal"}


func _ai_failure(faction_id: int, action: int, reason: String) -> Dictionary:
	if runtime.ai_state != null:
		runtime.ai_state.note_failure(
			faction_id, action, match_tick + FactionAIPlanner.FAILURE_BACKOFF_TICKS, match_tick
		)
	return {"action": action, "ok": false, "reason": reason}


func _restore_ai_state(data: Dictionary) -> bool:
	var block = data.get("ai_state", null)
	if block == null:
		# Pre-A2 saves had no controller concept. Keep their historical SCRIPT
		# behaviour instead of silently starting an AI.
		var legacy := FactionAIStateScript.new()
		legacy.begin_match(int(FactionAIState.PROFILE_LEGACY), runtime.faction_count)
		runtime.ai_state = legacy
		return true
	var restored := FactionAIStateScript.new()
	restored.faction_count = runtime.faction_count
	if not restored.import_state(block, match_tick, runtime.faction_count):
		return false
	runtime.ai_state = restored
	return true


func _process_pending_bullet_restore() -> void:
	if runtime.bullet_pool == null or runtime.battlefield == null:
		bullet_restore_queue.reset()
		return

	var batch: Array = bullet_restore_queue.take_batch(GameConfig.get_restore_per_frame())
	if not batch.is_empty():
		restore_batches_completed += 1
	# Restored bullets must collide with the same target set production bullets
	# use. runtime.turrets only holds the four faction representatives; in
	# multi-entity modes (fortress/facility/construction/development) the extra
	# entities would become invisible to a restored bullet.
	var targets: Dictionary = runtime.combat_turrets if runtime.multi_turret_lab else runtime.turrets
	for state in batch:
		if not (state is Dictionary):
			continue

		var bullet
		if runtime.bullet_pool.has_method("spawn_bullet_from_state"):
			bullet = runtime.bullet_pool.spawn_bullet_from_state(state, runtime.battlefield, targets)
		else:
			bullet = Bullet.new()
			bullet.restore_from_state(state, runtime.battlefield, targets)
			bullet.activate()
			runtime.bullet_pool.add_child(bullet)
		if bullet != null:
			restore_bullets_created += 1

func _formal_save_state() -> Dictionary:
	if not runtime.formal_mode:
		return {}
	return {
		"play_mode": str(runtime.formal_config.get("play_mode", "")),
		"human_faction": int(runtime.human_faction),
		"observed_faction": int(runtime.observed_faction),
		"map_id": runtime.map_id,
		"map_version": runtime.map_version,
		"territory_rule": runtime.territory_rule,
		"initial_config": runtime.formal_config.duplicate(true),
		"formal_match_started": true,
		"contest": runtime.contest.save() if runtime.contest != null else null,
	}


func _apply_map_identity(config: Dictionary) -> bool:
	var map_id: String = str(config.get("map_id", MapRules.DEFAULT_MAP))
	var version: int = int(config.get("map_version", MapRules.DEFAULT_VERSION))
	var definition: Dictionary = MapRules.resolve(map_id, version)
	if definition.is_empty():
		return false
	if not MapRules.is_playable_available(map_id):
		return false
	runtime.map_id = map_id
	runtime.map_version = version
	runtime.map_entity_capacity = int(definition.get("entity_capacity", 8))
	runtime.map_shape_id = MapRules.shape_id(map_id)
	runtime.faction_count = MapRules.faction_count(map_id)
	var territory_raw: String = str(config.get("territory_rule", MapRules.TERRITORY_CLASSIC))
	if not MapRules.territory_rule_known(territory_raw):
		return false
	runtime.territory_rule = territory_raw
	runtime.map_allows_neutral = MapRules.neutral_allowed_for_map(map_id, territory_raw)
	runtime.map_facility_layout = MapRules.facility_layout(map_id)
	runtime.map_has_facilities = not runtime.map_facility_layout.is_empty()
	runtime.map_fortress_layout = MapRules.fortress_layout(map_id)
	# C3: the facility map reserves IDs 5/6 for neutral facilities and lets
	# auxiliary builds use 7-10. Classic keeps the historical 5-8 range.
	if runtime.development != null and runtime.development.construction != null:
		runtime.development.construction.set_max_auxiliary_id(MapRules.auxiliary_max_id(map_id))
	return true


func _map_aux_max_for_save(data: Dictionary) -> int:
	var map_id: String = str(data.get("map_id", MapRules.DEFAULT_MAP))
	return MapRules.auxiliary_max_id(map_id)


func _restore_formal_state(data) -> bool:
	if data == null or not data is Dictionary or (data as Dictionary).is_empty():
		return true
	var state: Dictionary = data
	var config = state.get("initial_config", null)
	var check: Dictionary = FormalMatchConfigScript.validate(config)
	if not bool(check.get("ok", false)):
		return false
	var clean: Dictionary = check.get("config", {})
	var map_id_clean: String = str(clean.get("map_id", MapRules.DEFAULT_MAP))
	if not MapRules.is_playable_available(map_id_clean):
		return false
	if state.has("map_id") and str(state.get("map_id", "")) != str(clean.get("map_id", "")):
		return false
	if state.has("map_version") and int(state.get("map_version", -1)) != int(clean.get("map_version", -1)):
		return false
	if state.has("territory_rule") and str(state.get("territory_rule", "")) != str(clean.get("territory_rule", "")):
		return false
	var play_mode: String = str(state.get("play_mode", clean.get("play_mode", "")))
	if play_mode != str(clean.get("play_mode", "")):
		return false
	var expected_factions: int = MapRules.faction_count(map_id_clean)
	var human: int = int(state.get("human_faction", -1))
	if human < -1 or human >= expected_factions:
		return false
	var observed: int = int(state.get("observed_faction", 0))
	if observed < 0 or observed >= expected_factions:
		return false
	runtime.formal_mode = true
	runtime.formal_config = clean.duplicate(true)
	if not _apply_map_identity(clean):
		return false
	runtime.human_faction = human
	runtime.observed_faction = observed
	runtime.formal_slot_was_occupied = true
	runtime.formal_overwrite_confirmed = true
	runtime.formal_save_written = true
	if clean.get("scenario") == Royal.MODE:
		if not Royal.valid_court(state.get("contest"), match_tick, clean.human_faction, clean.has("training"), clean.get("stratagem", -1), clean.get("court_ai", Royal.STANDARD), clean.get("training", {})):
			return false
	elif not Contest.valid(clean, state.get("contest"), match_tick):
		return false
	if clean.has("scenario"):
		if clean.scenario == Royal.MODE:
			runtime.contest = Royal.new(clean, state.contest)
			runtime.contest.measure(runtime.battlefield, runtime.turret_roster.live_factions())
		else:
			runtime.contest = Contest.new(clean, state.contest)
		runtime.contest.settled = match_tick
	_create_formal_panel()
	return true


func _restore_global_event(data, match_tick_value: int = -1) -> bool:
	var formal_event: String = _formal_dynamic_event_id()
	var empty: bool = data == null or not data is Dictionary or (data as Dictionary).is_empty()
	if empty:
		# A formal industrialization match must carry its live event block.
		if formal_event == FormalMatchConfigScript.EVENT_INDUSTRIALIZATION:
			return false
		if runtime.phase_event != null:
			runtime.phase_event.reset()
		return true
	if runtime.formal_mode:
		# Only the configured formal event may be restored enabled.
		if formal_event != FormalMatchConfigScript.EVENT_INDUSTRIALIZATION:
			return false
		var check: Dictionary = FormalMatchConfigScript.check_live_event_state(
			runtime.formal_config, data,
			int(runtime.battlefield.grid_size) if runtime.battlefield != null else 40
		)
		if not bool(check.get("ok", false)):
			return false
	if runtime.phase_event == null:
		runtime.phase_event = GlobalPhaseEventScript.new()
		runtime.phase_event.setup(self)
		add_child(runtime.phase_event)
	return runtime.phase_event.import_state(data, match_tick_value)


func _restore_central_collapse(data, match_tick: int = -1) -> bool:
	if data == null or not data is Dictionary or (data as Dictionary).is_empty():
		runtime.central_collapse = null
		return true
	if runtime.map_id != MapRules.CLASSIC_PLAINS or runtime.territory_rule != MapRules.TERRITORY_NEUTRAL_EXPERIMENT:
		return false
	var event = CentralCollapseEventScript.new()
	if not event.import_state(data, int(runtime.battlefield.grid_size), match_tick):
		return false
	if runtime.formal_mode \
		and str(runtime.formal_config.get("rule_preset", FormalMatchConfigScript.RULE_STANDARD)) == FormalMatchConfigScript.RULE_DYNAMIC:
		var event_check: Dictionary = FormalMatchConfigScript.check_live_event_state(
			runtime.formal_config, data, int(runtime.battlefield.grid_size)
		)
		if not bool(event_check.get("ok", false)):
			return false
	runtime.central_collapse = event
	return true


func _bind_fire_presentation() -> void:
	_bind_shot(runtime.fire_system.flood_shot)
	runtime.fire_system.event_sink = Callable(self, "_on_fire_flood_event")
	if runtime.bullet_pool != null and is_instance_valid(runtime.bullet_pool):
		runtime.bullet_pool.fire_system = runtime.fire_system


# F2: attach shared inventory only to formal matches. Classic and lab keep the locked chamber pipeline.
func _ensure_fire_system() -> void:
	if runtime.fire_system == null:
		runtime.fire_system = FireSystem.new()
		runtime.fire_system.set_faction_count(runtime.faction_count)
	_bind_fire_presentation()
	# F2-C1: the new fire pipeline decouples material production from the
	# auxiliary-built state (upgrades need materials too). Classic/lab matches
	# never call this and keep the old economy rule.
	if runtime.development != null:
		runtime.development.materials_after_build = true


# War-review ledger: flood reserve / fired / cancel are recorded at the exact
# tick FireSystem emits them (no polling, no reconstructed numbers).
func _on_fire_flood_event(faction_id: int, phase: String, payload: Dictionary) -> void:
	var amount: int = 0
	match phase:
		"reserve":
			amount = int(payload.get("amount", 0))
		"fired":
			amount = int(payload.get("emitted", 0))
		"cancel":
			amount = int(payload.get("unspent", 0))
	_war_review_record("fire_flood", faction_id, "%s=%d" % [phase, amount], 0, payload)


func _restore_fire_system(block) -> bool:
	var has_block: bool = block is Dictionary and not (block as Dictionary).is_empty()
	# No fire_system block means the save predates F2 (or is classic/lab): keep
	# that match on the legacy locked-chamber pipeline. Its chamber may still be
	# locked and it must keep receiving the burst unlock/progress signals, which
	# only happen while fire_system is null. Do not create an inventory here.
	if not has_block:
		return true
	if runtime.fire_system == null:
		runtime.fire_system = FireSystem.new()
		runtime.fire_system.set_faction_count(runtime.faction_count)
	if not runtime.fire_system.import_state(block, runtime.faction_count):
		return false
	if runtime.formal_config.get("opening_volley", false):
		runtime.fire_system.opening_ticks_left = maxi(0, FormalMatchConfigScript.OPENING_TICKS - match_tick)
	_bind_fire_presentation()
	# New-pipeline save: material production stays open after the auxiliary is
	# built. A save without this block is restored on the legacy economy.
	if runtime.development != null:
		runtime.development.materials_after_build = true
	return true


func _restore_diplomacy(block) -> bool:
	if not runtime.formal_mode:
		if runtime.diplomacy != null:
			return false
		return true
	if runtime.diplomacy == null:
		runtime.diplomacy = DiplomacyState.new(runtime.faction_count)
	var has_block: bool = block is Dictionary and not (block as Dictionary).is_empty()
	if has_block:
		if not runtime.diplomacy.import_state(block, runtime.faction_count):
			return false
	# A historical formal save without a diplomacy block starts with an empty
	# diplomacy state (no alliances, no pending proposals, zero credit history).
	if runtime.bullet_pool != null and is_instance_valid(runtime.bullet_pool):
		runtime.bullet_pool.diplomacy = runtime.diplomacy
	return true


# Restore-time cross-validation: the imported diplomacy state must agree with
# the restored faction count, alive factions and match tick (dead factions may
# not be allied/in pending; timers must match the current tick; final two rule).
func _validate_restored_diplomacy() -> bool:
	if not runtime.formal_mode:
		return runtime.diplomacy == null
	if runtime.diplomacy == null:
		return false
	var alive: Array = []
	for faction_id in range(runtime.faction_count):
		alive.append(_diplomacy_faction_alive(faction_id))
	var order: Dictionary = runtime.diplomacy.sector
	if not order.is_empty() and (order.side != runtime.human_faction or runtime.formal_config.get("play_mode") != "command" \
			or not runtime.battlefield.is_effective_cell(Vector2i(order.x, order.y))):
		return false
	if not runtime.diplomacy.compatible_terms(runtime.map_id):
		return false
	var check: Dictionary = runtime.diplomacy.validate_against_match(match_tick, alive)
	if not bool(check.get("ok", false)):
		push_warning("[Diplomacy] restored state rejected: %s" % str(check.get("error", "unknown")))
		return false
	return true


func _restore_gravity_lens(data, match_tick: int = -1) -> bool:
	if data == null or not data is Dictionary or (data as Dictionary).is_empty():
		runtime.gravity_field = null
		if runtime.bullet_pool != null:
			runtime.bullet_pool.set_gravity_field(null)
		return true
	if runtime.map_id != MapRules.CLASSIC_PLAINS:
		return false
	var field = GravityFieldScript.new()
	if not field.import_state(data, match_tick):
		return false
	var map_size: float = float(runtime.battlefield.grid_size * runtime.battlefield.cell_size)
	var cell_size: float = float(runtime.battlefield.cell_size)
	if not field.validate_geometry(map_size, cell_size):
		return false
	if runtime.formal_mode and _formal_dynamic_event_id() == FormalMatchConfigScript.EVENT_GRAVITY_LENS:
		var check: Dictionary = FormalMatchConfigScript.check_live_event_state(runtime.formal_config, data, int(runtime.battlefield.grid_size))
		if not bool(check.get("ok", false)):
			return false
		var outer_ratio: float = float(runtime.formal_config.get("event_outer_ratio", FormalMatchConfigScript.GRAVITY_OUTER_RATIO))
		var core_cells: float = float(runtime.formal_config.get("event_core_cells", FormalMatchConfigScript.GRAVITY_CORE_CELLS))
		if not is_equal_approx(field.outer_radius, map_size * outer_ratio) \
			or not is_equal_approx(field.core_radius, cell_size * core_cells):
			return false
	runtime.gravity_field = field
	if runtime.bullet_pool != null:
		runtime.bullet_pool.set_gravity_field(field if field.active else null)
	if runtime.formal_mode and _formal_dynamic_event_id() == FormalMatchConfigScript.EVENT_GRAVITY_LENS:
		_install_gravity_hint()
	return true


func _save_game_progress() -> Dictionary:
	var raid := court_trial is Bounty
	if court_trial != null and (not raid or is_game_over):
		return {"ok": false,"error_message":"挑战不占普通存档"}
	if first_siege != null:
		return {"ok": false, "error_message": "首局教学不占存档"}
	if _restore_barrier_active or bullet_restore_queue.pending_count() > 0:
		# 恢复未完成时存档只会写出半个战场，不能覆盖已有的有效存档。
		return {"ok": false, "error_message": "恢复尚未完成，暂不能保存"}
	if runtime.central_collapse != null and runtime.central_collapse.has_failed():
		# A failed neutralization transaction must never replace a valid save.
		return {"ok": false, "error_message": "中央崩塌状态失败，不能覆盖存档"}
	if not raid and runtime.formal_mode and runtime.formal_slot_was_occupied \
		and not runtime.formal_overwrite_confirmed and not runtime.formal_save_written:
		return {"ok": false, "error_message": "目标存档槽已有存档，请确认覆盖或选择空槽"}
	var extra_state: Dictionary = {
		"multi_turret_lab": runtime.multi_turret_lab,
		"fortress_lab": runtime.fortress_lab,
		"facility_lab": runtime.facility_lab,
		"reserve_lab": runtime.reserve_lab,
		"reserve_economy": runtime.reserve_economy,
		"reserve_gates": runtime.reserve_gates,
		"construction_lab": runtime.construction_lab,
		"construction": runtime.construction,
		"development_lab": runtime.development_lab,
		"development": runtime.development,
		# A save can happen before Main's next observation hook; mirror the
		# authority tick first so payload.tick, match_tick and the window agree.
		"match_tick": _synced_match_tick() if runtime.telemetry != null else -1,
		"battle_telemetry": runtime.telemetry,
		"ai_state": runtime.ai_state,
		"formal_state": _formal_save_state(),
		"map_id": runtime.map_id,
		"map_version": runtime.map_version,
		"territory_rule": runtime.territory_rule,
		"global_event": runtime.phase_event.export_state() if runtime.phase_event != null and runtime.phase_event.is_active() else {},
		"central_collapse": runtime.central_collapse.export_state() if runtime.central_collapse != null else {},
		"gravity_lens": runtime.gravity_field.export_state() if runtime.gravity_field != null else {},
		"fire_system": runtime.fire_system.export_state() if runtime.fire_system != null else {},
		"diplomacy": runtime.diplomacy.export_state() if runtime.diplomacy != null else {},
		"local_gravity": runtime.local_gravity.export_state() if runtime.local_gravity != null else {},
		"war_review": runtime.war_review.export_state() if runtime.war_review != null else {},
		"combat_turrets": runtime.combat_turrets,
		"turret_roster": runtime.turret_roster,
		"representative_turrets": runtime.turrets,
		"selected_next_turret": runtime.selected_next_turret,
		"last_dispatched_turret": runtime.last_dispatched_turret,
		"fortress": runtime.battlefield.fortress if runtime.battlefield != null else null,
	}
	if raid:
		extra_state.bounty = court_trial.snapshot()
	var result: Dictionary = SaveFlowController.write_game_progress_result(
		selected_save_slot,
		Bounty.PATH if raid else SAVE_PATH_TEMPLATE,
		1 if raid else SAVE_SLOT_COUNT,
		runtime.chambers,
		runtime.turrets,
		runtime.battlefield,
		runtime.bullet_pool,
		runtime.event_controller,
		game_elapsed_time,
		is_game_over,
		_hud_ref("winner_label"),
		runtime.match_random,
		win_check_timer,
		extra_state
	)
	if not bool(result.get("ok", false)):
		pending_menu_status_message = str(result.get("error_message", "保存失败"))
		push_warning(pending_menu_status_message)
		if _hud_ref("ui_canvas") != null:
			_show_center_banner("保存失败", pending_menu_status_message, Color(1.0, 0.50, 0.36), true)
	elif not raid:
		runtime.formal_save_written = true
	return result

func _load_saved_data(slot_index: int = -1, allow_legacy: bool = true) -> Dictionary:
	return SaveFlowController.load_saved_data(
		slot_index,
		selected_save_slot,
		SAVE_SLOT_COUNT,
		SAVE_PATH_TEMPLATE,
		LEGACY_SAVE_PATH,
		allow_legacy,
		LEGACY_SLOT_SAVE_PATH_TEMPLATE
	)

func _select_save_slot(slot_index: int) -> void:
	selected_save_slot = SaveFlowController.normalize_slot(slot_index, selected_save_slot, SAVE_SLOT_COUNT)
	_save_menu_preferences()
	_show_menu_status(SaveFlowController.build_slot_selection_status_message(selected_save_slot, _has_save_file(selected_save_slot)))
	_refresh_menu_save_slots()

func _refresh_menu_save_slots() -> void:
	var summaries: Array = _get_save_slot_summaries()
	if menu_layer != null and is_instance_valid(menu_layer) and menu_layer.has_method("refresh_slots"):
		menu_layer.refresh_slots(summaries)

func _show_menu_status(message: String) -> void:
	if menu_status_label != null and is_instance_valid(menu_status_label):
		menu_status_label.text = message
	else:
		push_warning(message)

func _continue_saved_game() -> void:
	var prepared: Dictionary = SaveFlowController.prepare_continue_payload(
		-1,
		selected_save_slot,
		SAVE_SLOT_COUNT,
		SAVE_PATH_TEMPLATE,
		LEGACY_SAVE_PATH,
		true,
		LEGACY_SLOT_SAVE_PATH_TEMPLATE
	)
	if not bool(prepared.get("ok", false)):
		_show_menu_status(str(prepared.get("error_message", "存档读取失败或存档已损坏")))
		var warning_message: String = str(prepared.get("warning_message", ""))
		if warning_message != "":
			push_warning(warning_message)
		return

	_continue_from_prepared_payload(prepared)

func _restore_extra_entities(data: Dictionary) -> bool:
	var mode: String = str(data.get("entity_mode", "classic"))
	var economy_mode: String = str(data.get("economy_mode", ""))
	var construction_mode: bool = mode == "construction"
	var development_mode: bool = construction_mode and economy_mode == "development"
	var wants_multi: bool = mode in ["multi_turret", "fortress_multi", "facility_multi", "construction"]
	var wants_fortress: bool = mode in ["fortress", "fortress_multi"] \
		or (construction_mode and MapRules.fortress_layout(str(data.get("map_id", MapRules.DEFAULT_MAP))) != "")
	if data.has("development_state") and not development_mode:
		return false
	if development_mode and data.has("construction_state"):
		return false
	if wants_multi and not _restore_combat_entities(data):
		return false
	if development_mode:
		if not _restore_development_state(data):
			return false
	elif construction_mode:
		if not _restore_construction_state(data):
			return false
	if wants_fortress:
		if not data.has("fortress") or not _restore_fortress(data):
			return false
		# Restored entities must also respect the wall layer. The codec already
		# rejects body/wall overlap; this keeps the restore entry consistent even
		# when called from a controlled fixture.
		if runtime.battlefield.fortress != null:
			for turret in runtime.combat_turrets.values():
				if turret == null or not is_instance_valid(turret):
					continue
				if not runtime.battlefield.fortress.has_turret_clearance(
					runtime.battlefield.to_local(turret.global_position), GameConfig.TURRET_RADIUS
				):
					return false
	elif data.has("fortress"):
		# A classic/multi save with a fortress block is inconsistent: the mode
		# and the payload disagree about which rules this match is running.
		return false
	if data.has("reserve_state") and economy_mode != "reserve":
		return false
	return true


func _restore_reserve_state(data: Dictionary) -> bool:
	var block = data.get("reserve_state", {})
	var economy = ReserveEconomy.new(int(data.get("match_seed", -1)), ReserveEconomy.PricePreset.STANDARD, int(ReserveEconomy.IncomeModel.PENDING_DIVERT), runtime.faction_count)
	if not economy.import_state(block, runtime.faction_count):
		return false
	runtime.reserve_economy = economy
	runtime.reserve_lab = true
	var gates = block.get("gates", [])
	if not gates is Array or (gates as Array).size() != runtime.faction_count:
		return false
	runtime.reserve_gates = []
	for _f in range(runtime.faction_count):
		runtime.reserve_gates.append(false)
	for faction_id in range(runtime.faction_count):
		if not gates[faction_id] is bool:
			return false
		runtime.reserve_gates[faction_id] = bool(gates[faction_id])
	for faction_id in runtime.chambers.keys():
		var chamber = runtime.chambers[faction_id]
		if chamber == null or not is_instance_valid(chamber):
			continue
		chamber.reserve_income_mode = economy.income_model()
		chamber.reserve_release = Callable(self, "_reserve_release").bind(int(faction_id))
		chamber.reserve_reward = Callable(self, "_reserve_reward").bind(int(faction_id))
		chamber.set_reserve_enabled(bool(runtime.reserve_gates[int(faction_id)]))
	_create_reserve_panel()
	return true


func _restore_construction_state(data: Dictionary) -> bool:
	var block = data.get("construction_state", {})
	var state := ConstructionState.new(runtime.faction_count)
	state.set_max_auxiliary_id(MapRules.auxiliary_max_id(str(data.get("map_id", MapRules.DEFAULT_MAP))))
	if not state.import_state(block, false, runtime.faction_count):
		return false
	runtime.construction = state
	runtime.construction_lab = true
	for turret_id in runtime.combat_turrets.keys():
		var turret = runtime.combat_turrets[turret_id]
		if turret == null or not is_instance_valid(turret):
			return false
		if int(turret_id) <= runtime.faction_count:
			continue
		var faction_id: int = int(turret.faction_id)
		if state.auxiliary_id(faction_id) != int(turret_id):
			return false
	for faction_id in range(runtime.faction_count):
		var aux_id: int = state.auxiliary_id(faction_id)
		if aux_id > 0:
			if aux_id <= runtime.faction_count:
				return false
			var aux = runtime.combat_turrets.get(aux_id)
			if aux == null or not is_instance_valid(aux) or int(aux.faction_id) != faction_id:
				return false
			if state.gate_enabled(faction_id):
				return false
		var chamber = runtime.chambers.get(faction_id)
		if chamber != null and is_instance_valid(chamber):
			chamber.construction_reward = Callable(self, "_construction_materials_reward").bind(faction_id)
			chamber.set_construction_materials_enabled(state.gate_enabled(faction_id))
	_create_construction_panel()
	return true


# G4-D: restore the combined economy as pure state, then derive the chamber view.
# The single development_state block is the only economy authority; reserve_state
# and construction_state must not appear in this payload.
func _restore_development_state(data: Dictionary) -> bool:
	var block = data.get("development_state", {})
	if not block is Dictionary:
		return false
	var development := DevelopmentState.new(int(data.get("match_seed", -1)), DevelopmentState.COMBINED_DEFAULT_ADD_BALL_PRICE, DevelopmentState.COMBINED_DEFAULT_LUCKY_BLAST_PRICE, runtime.faction_count)
	development.construction.set_max_auxiliary_id(MapRules.auxiliary_max_id(str(data.get("map_id", MapRules.DEFAULT_MAP))))
	# The save's fire_system block is the new-pipeline marker (validated by the
	# codec): only those saves may keep a built faction in CONSTRUCTION / gather
	# materials after building. Historical saves restore on the legacy economy.
	var raw_fire_block = data.get("fire_system", null)
	var has_fire_block: bool = raw_fire_block is Dictionary and not (raw_fire_block as Dictionary).is_empty()
	development.materials_after_build = has_fire_block
	if not development.import_state(block, runtime.faction_count):
		return false
	# Auxiliary ids must line up with the restored stable entity IDs before any
	# chamber is rewired: the save block is not allowed to invent an auxiliary.
	for turret_id in runtime.combat_turrets.keys():
		var turret = runtime.combat_turrets[turret_id]
		if turret == null or not is_instance_valid(turret):
			return false
		if int(turret_id) <= runtime.faction_count:
			continue
		if bool(turret.facility):
			continue
		var owner_id: int = int(turret.faction_id)
		if development.auxiliary_id(owner_id) != int(turret_id):
			return false
	runtime.development = development
	runtime.development_lab = true
	runtime.multi_turret_lab = true
	for faction_id in range(runtime.faction_count):
		var aux_id: int = development.auxiliary_id(faction_id)
		if aux_id > 0:
			var aux = runtime.combat_turrets.get(aux_id)
			if aux == null or not is_instance_valid(aux) or int(aux.faction_id) != faction_id:
				return false
			if development.mode(faction_id) == int(DevelopmentState.Mode.CONSTRUCTION) \
				and not development.materials_after_build:
				return false
		var chamber = runtime.chambers.get(faction_id)
		if chamber == null or not is_instance_valid(chamber):
			continue
		_wire_development_chamber(chamber, faction_id)
		_apply_development_derived(faction_id)
	_create_development_panel()
	return true


func _restore_fortress(data: Dictionary) -> bool:
	if runtime.battlefield == null or not is_instance_valid(runtime.battlefield):
		return false
	var fortress: Dictionary = data.get("fortress", {})
	var raw_specs = fortress.get("specs", [])
	var raw_health = fortress.get("wall_health", [])
	if not raw_specs is Array or raw_specs.is_empty() or not raw_health is Array:
		return false
	var specs: Array = []
	for raw in raw_specs:
		if not raw is Dictionary:
			return false
		var origin = raw.get("origin", [])
		var size = raw.get("size", [])
		if not origin is Array or origin.size() != 2 or not size is Array or size.size() != 2:
			return false
		specs.append({
			"origin": Vector2i(int(origin[0]), int(origin[1])),
			"size": Vector2i(int(size[0]), int(size[1])),
			"breakable": bool(raw.get("breakable", false)),
		})
	# Formal fortress/terrain maps take wall geometry and types from the map
	# definition; a save may only contribute wall health. A different layout or
	# wall type is rejected instead of silently rebuilt.
	var restore_map_id: String = str(data.get("map_id", MapRules.DEFAULT_MAP))
	var formal_layout: String = ""
	if str(data.get("entity_mode", "")) == "construction":
		formal_layout = MapRules.fortress_layout(restore_map_id)
	if not formal_layout.is_empty():
		var canonical: Array = MapRules.wall_specs(restore_map_id, runtime.battlefield.grid_size)
		if canonical.size() != specs.size():
			return false
		var verified: Array = []
		for index in range(canonical.size()):
			var expected: Dictionary = canonical[index]
			var actual: Dictionary = specs[index]
			var expected_origin: Vector2i = expected["origin"]
			var expected_size: Vector2i = expected["size"]
			var expected_breakable: bool = bool(expected.get("breakable", false))
			if (actual["origin"] as Vector2i) != expected_origin or (actual["size"] as Vector2i) != expected_size:
				return false
			if bool(actual["breakable"]) != expected_breakable:
				return false
			verified.append({"origin": expected_origin, "size": expected_size, "breakable": expected_breakable})
		specs = verified
	var restore_shape: String = str(runtime.battlefield.get("shape_id")) if runtime.battlefield.get("shape_id") != null else ""
	var terrain := FortressTerrain.new(runtime.battlefield.grid_size, runtime.battlefield.cell_size, false, [], specs, restore_shape)
	if not terrain.is_valid_layout():
		return false
	# Restore health BEFORE clearance: destroyed walls are not active obstacles,
	# so a turret built on a former wall footprint is a legal restored state.
	if not terrain.restore_wall_health(raw_health):
		return false
	var turret_source: Dictionary = runtime.combat_turrets if runtime.multi_turret_lab else runtime.turrets
	for turret in turret_source.values():
		if turret == null or not is_instance_valid(turret):
			continue
		if not terrain.has_turret_clearance(runtime.battlefield.to_local(turret.global_position), GameConfig.TURRET_RADIUS):
			return false
	if not runtime.battlefield.attach_fortress(terrain):
		return false
	runtime.fortress_lab = true
	return true


func _restore_combat_entities(data: Dictionary) -> bool:
	var mode: String = str(data.get("entity_mode", ""))
	var facility_mode: bool = mode == "facility_multi"
	var construction_mode: bool = mode == "construction"
	var has_facilities: bool = MapRules.facility_layout(str(data.get("map_id", MapRules.DEFAULT_MAP))) != ""
	var aux_max: int = _map_aux_max_for_save(data)
	var fc: int = runtime.faction_count
	var rows = data.get("combat_entities", [])
	if construction_mode:
		var min_rows: int = 6 if has_facilities else fc
		var max_rows: int = 10 if has_facilities else aux_max
		if not rows is Array or rows.size() < min_rows or rows.size() > max_rows:
			return false
	else:
		var expected_rows: int = 6 if facility_mode else 8
		if not rows is Array or rows.size() != expected_rows:
			return false
	# Validate the whole row set before touching the freshly built match. A
	# partial restore must never leave entity state half applied.
	var normalized: Array = []
	var seen_ids: Dictionary = {}
	var faction_counts: Array[int] = []
	var auxiliary_counts: Array[int] = []
	for _f in range(fc):
		faction_counts.append(0)
		auxiliary_counts.append(0)
	var max_id: int = 0
	var construction_aux_max: int = ceili(float(GameConfig.get_turret_max_health(runtime.battlefield.grid_size)) / 2.0)
	for row in rows:
		if not row is Dictionary:
			return false
		var entity_id: int = int(row.get("entity_id", 0))
		var faction_id: int = int(row.get("faction_id", -1))
		var raw_position = row.get("position", [])
		if entity_id <= 0 or entity_id > TurretRoster.MAX_ENTITY_ID or seen_ids.has(entity_id):
			return false
		if faction_id < (-1 if (facility_mode or (construction_mode and has_facilities)) else 0) or faction_id >= fc:
			return false
		if not raw_position is Array or raw_position.size() != 2:
			return false
		var local_position := Vector2(float(raw_position[0]), float(raw_position[1]))
		if not local_position.is_finite():
			return false
		# IDs 1..fc are the primaries and keep their faction. Extra slots never
		# reuse a primary slot; facility_multi fixes them at 5 and 6.
		if entity_id <= fc and faction_id != entity_id - 1:
			return false
		if facility_mode and entity_id > fc:
			var row_destroyed: bool = bool(row.get("turret_destroyed", false))
			var row_health: int = int(row.get("turret_health", -1))
			var row_max: int = int(row.get("max_health", -1))
			var row_burst: int = int(row.get("turret_burst_remaining", 0))
			if faction_id == -1 and (row_destroyed or row_max <= 0 or row_health != row_max or row_burst != 0):
				return false
			if faction_id >= 0 and row_destroyed and row_burst != 0:
				return false
		if facility_mode and entity_id > 6:
			return false
		if construction_mode and entity_id > fc:
			if has_facilities and entity_id <= 6:
				# G4-A lifecycle: neutral = full HP/alive/no queue; owned = may
				# be damaged and firing; destroyed = zero HP, empty queue, stable
				# id and owner. A facility never revives or turns neutral again.
				var facility_destroyed: bool = bool(row.get("turret_destroyed", false))
				var facility_health: int = int(row.get("turret_health", -1))
				var facility_max: int = int(row.get("max_health", -1))
				var turret_max: int = GameConfig.get_turret_max_health(runtime.battlefield.grid_size)
				if facility_max != turret_max or facility_health < 0 or facility_health > facility_max:
					return false
				var facility_layout_points: Array = MapRules.facility_points(
					str(data.get("map_id", MapRules.DEFAULT_MAP)), runtime.battlefield.grid_size
				)
				if facility_layout_points.size() != 2:
					return false
				var expected_point: Vector2 = facility_layout_points[entity_id - 5] * float(runtime.battlefield.cell_size)
				if local_position.distance_to(expected_point) > 0.01:
					return false
				var facility_burst_remaining = row.get("turret_burst_remaining", 0)
				var facility_burst_total = row.get("turret_burst_total", 0)
				var facility_burst_locked = row.get("turret_burst_locked", false)
				if not facility_burst_remaining is int or int(facility_burst_remaining) < 0 or int(facility_burst_remaining) > GameConfig.get_max_pending_count():
					return false
				if not facility_burst_total is int or int(facility_burst_total) < 0 or int(facility_burst_total) > GameConfig.get_max_pending_count():
					return false
				if not facility_burst_locked is bool:
					return false
				var facility_queue_empty: bool = int(facility_burst_remaining) == 0 \
					and int(facility_burst_total) == 0 and not bool(facility_burst_locked)
				if faction_id == -1:
					if facility_destroyed or facility_health != facility_max or not facility_queue_empty:
						return false
				elif facility_destroyed and not facility_queue_empty:
					return false
			else:
				var aux_min_id: int = 6 if has_facilities else fc
				if entity_id <= aux_min_id or entity_id > aux_max or faction_id < 0:
					return false
				auxiliary_counts[faction_id] += 1
				if auxiliary_counts[faction_id] > 1:
					return false
				var row_destroyed: bool = bool(row.get("turret_destroyed", false))
				var row_health: int = int(row.get("turret_health", -1))
				var row_max: int = int(row.get("max_health", -1))
				var row_burst: int = int(row.get("turret_burst_remaining", 0))
				if row_max != construction_aux_max:
					return false
				if row_destroyed and (row_burst != 0 or int(row.get("turret_burst_total", 0)) != 0 or bool(row.get("turret_burst_locked", false))):
					return false
		seen_ids[entity_id] = true
		if faction_id >= 0:
			faction_counts[faction_id] += 1
		max_id = maxi(max_id, entity_id)
		normalized.append({
			"row": row,
			"id": entity_id,
			"faction": faction_id,
			"position": local_position,
		})
	if construction_mode:
		var max_faction_entities: int = 4 if has_facilities else 2
		for count in faction_counts:
			if count < 1 or count > max_faction_entities:
				return false
		if max_id != rows.size():
			return false
		for entity_id in range(1, max_id + 1):
			if not seen_ids.has(entity_id):
				return false
		if has_facilities:
			for facility_id in [5, 6]:
				if not seen_ids.has(facility_id):
					return false
	elif facility_mode:
		for count in faction_counts:
			if count < 1 or count > 3:
				return false
		for facility_id in range(5, 7):
			if not seen_ids.has(facility_id):
				return false
	else:
		for count in faction_counts:
			if count != 2:
				return false
	for primary_id in range(1, fc + 1):
		if not seen_ids.has(primary_id):
			return false
	var next_entity_id: int = int(data.get("next_entity_id", max_id + 1))
	if construction_mode:
		if next_entity_id != max_id + 1 or next_entity_id > aux_max + 1:
			return false
	elif next_entity_id <= max_id or next_entity_id > TurretRoster.MAX_ENTITY_ID + 1:
		return false

	var base_primaries: Dictionary = runtime.turrets.duplicate()
	var combat: Dictionary = {}
	var bindings: Array = []
	var map_has_spawns: bool = not MapRules.turret_spawns(runtime.map_id).is_empty()
	for item in normalized:
		var entity_id: int = int(item["id"])
		var faction_id: int = int(item["faction"])
		var local_position: Vector2 = item["position"]
		var turret: Turret = null
		if entity_id <= fc:
			var candidate = base_primaries.get(faction_id)
			if is_instance_valid(candidate) and int(candidate.faction_id) == faction_id and int(runtime.turret_roster.id_of(candidate)) == entity_id:
				turret = candidate
		if turret == null:
			turret = Turret.new()
			turret.facility = (facility_mode and entity_id <= 6) or (construction_mode and has_facilities and entity_id <= 6)
			turret.setup(faction_id, runtime.battlefield.to_global(local_position), runtime.battlefield, runtime.bullet_pool)
			turret.aim_at_center = construction_mode and entity_id > (6 if has_facilities else fc)
			if entity_id <= fc and map_has_spawns:
				for spawn_entry in MapRules.turret_spawns(runtime.map_id):
					if int(spawn_entry.get("faction", -1)) != faction_id:
						continue
					var spawn_aim: String = str(spawn_entry.get("aim", "center"))
					if spawn_aim == "ring360":
						turret.ring_scan = true
						turret.ring_scan_speed = float(spawn_entry.get("scan_speed", 0.95))
						turret.aim_at_center = false
					elif spawn_aim == "center":
						turret.aim_at_center = true
					break
			turret.name = "RestoredTurret_%d" % entity_id
			turret.is_auxiliary = entity_id > fc and not turret.facility
			turret.show_lab_aim = true
			if runtime.match_random != null:
				if entity_id > fc:
					turret.sweep_random = runtime.match_random.get_extra_turret_stream(entity_id)
				else:
					turret.sweep_random = runtime.match_random.get_stream(MatchRandom.Stream.TURRET, faction_id)
				if faction_id >= 0:
					turret.projectile_random = runtime.match_random.get_stream(MatchRandom.Stream.PROJECTILE, faction_id)
			board_root.add_child(turret)
			_bind_multi_turret_signals(turret, true)
		else:
			turret.global_position = runtime.battlefield.to_global(local_position)
			turret.show_lab_aim = true
			_bind_multi_turret_signals(turret, false)
		turret.max_health = maxi(1, int(item["row"].get("max_health", turret.max_health)))
		turret.restore_from_state(item["row"])
		if turret.facility:
			_bind_facility_claim(turret)
		combat[entity_id] = turret
		bindings.append({"id": entity_id, "turret": turret})
	if not runtime.turret_roster.restore_bindings(bindings, next_entity_id):
		return false
	runtime.combat_turrets = combat
	runtime.multi_turret_lab = true
	runtime.facility_lab = facility_mode
	runtime.map_has_facilities = has_facilities
	var reps: Dictionary = data.get("representative_entity_ids", {})
	for faction_id in range(fc):
		var rep_id: int = int(reps.get(str(faction_id), 0))
		var representative = combat.get(rep_id)
		if representative == null or int(representative.faction_id) != faction_id:
			return false
		# A living faction must point at a living turret; a fully destroyed
		# faction keeps its last (destroyed) representative record.
		var live_ids: Array[int] = runtime.turret_roster.live_ids(faction_id)
		if (facility_mode or construction_mode) and not live_ids.is_empty() and bool(representative.is_destroyed):
			return false
		runtime.turrets[faction_id] = representative
	for turret in combat.values():
		turret.set_all_turrets(combat)
	runtime.bullet_pool.set_tracked_turrets(combat)
	runtime.selected_next_turret.clear()
	var next_map: Dictionary = data.get("selected_next_turret", {})
	for key in next_map.keys():
		runtime.selected_next_turret[int(key)] = int(next_map[key])
	runtime.last_dispatched_turret.clear()
	var last_map: Dictionary = data.get("last_dispatched_turret", {})
	for key in last_map.keys():
		runtime.last_dispatched_turret[int(key)] = int(last_map[key])
	var linked: Dictionary = data.get("chamber_linked_turrets", {})
	for key in linked.keys():
		var faction_id: int = int(key)
		var linked_id: int = int(linked[key])
		if linked_id > 0 and combat.has(linked_id) and runtime.chambers.has(faction_id):
			var linked_turret = combat[linked_id]
			var linked_chamber = runtime.chambers[faction_id]
			if construction_mode and linked_turret.is_destroyed \
				and (linked_chamber.is_locked or int(linked_chamber.locked_remaining) > 0):
				return false
			linked_chamber.set_linked_turret(linked_turret)
	_install_lab_route_switchers()
	return true


func _apply_saved_state(restore_input) -> bool:
	if runtime.battlefield == null:
		return false

	var restore_plan: RestorePlan = restore_input if restore_input is RestorePlan else RestorePlan.build_from_clean_data(restore_input if restore_input is Dictionary else {})
	var restore_data: Dictionary = restore_plan.to_restore_dictionary()

	var win_timer_text: String = str(restore_data.get("win_check_timer_text", ""))
	if restore_data.has("win_check_timer"):
		# 新存档的数值字段逐位精确；旧存档只有文本，才回退到文本。
		win_check_timer = float(restore_data.get("win_check_timer", win_check_timer))
	elif not win_timer_text.is_empty():
		win_check_timer = SaveGameCodec.text_to_float(win_timer_text, win_check_timer)
	var restore_version: String = str(restore_data.get("save_version", ""))
	var legacy_missing_owners: bool = not restore_version.begins_with("2.2")
	var territory_parse: Dictionary = MapRules.parse_territory_rule(restore_data)
	var restore_identity: Dictionary = MapRules.parse_save_identity(restore_data)
	var restore_map_id: String = str(restore_identity.get("map_id", runtime.map_id)) if bool(restore_identity.get("ok", false)) else str(runtime.map_id)
	var restore_allows_neutral: bool = bool(territory_parse.get("ok", false)) and MapRules.neutral_allowed_for_map(
		restore_map_id, str(territory_parse.get("territory_rule", MapRules.TERRITORY_CLASSIC))
	)
	if not SaveStateApplier.apply_owners(runtime.battlefield, restore_data, Callable(self, "_on_scores_changed"), restore_allows_neutral, legacy_missing_owners):
		return false
	# G5-A1: the observation window is AI input, so it is restored with the same
	# strictness as economy state. Legacy saves start a fresh window at the
	# restore tick instead of fabricating the missing 30 seconds.
	if not _restore_battle_telemetry(restore_data):
		return false
	if not _restore_ai_state(restore_data):
		return false
	if not _restore_formal_state(restore_data.get("formal_state", null)):
		return false
	if not _restore_global_event(restore_data.get("global_event", null), int(restore_data.get("match_tick", -1))):
		return false
	var central_block = restore_data.get("central_collapse", null)
	var gravity_block = restore_data.get("gravity_lens", null)
	var has_central: bool = central_block is Dictionary and not (central_block as Dictionary).is_empty()
	var has_gravity: bool = gravity_block is Dictionary and not (gravity_block as Dictionary).is_empty()
	if has_central and has_gravity:
		return false
	var global_block = restore_data.get("global_event", {})
	if global_block is Dictionary and not (global_block as Dictionary).is_empty() \
		and (has_central or has_gravity):
		return false
	if not _restore_central_collapse(central_block, int(restore_data.get("match_tick", -1))):
		return false
	if runtime.formal_mode \
		and _formal_dynamic_event_id() == FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE \
		and runtime.central_collapse == null:
		return false
	if not _restore_gravity_lens(gravity_block, int(restore_data.get("match_tick", -1))):
		return false
	if not _restore_fire_system(restore_data.get("fire_system", null)):
		return false
	if not _restore_diplomacy(restore_data.get("diplomacy", null)):
		return false
	if not _restore_local_gravity(restore_data.get("local_gravity", null)):
		return false
	if not _restore_war_review(restore_data.get("war_review", null), int(restore_data.get("match_tick", -1))):
		return false
	SaveStateApplier.apply_factions(
		runtime.chambers,
		runtime.turrets,
		restore_plan.faction_states,
		func(chamber): chamber.set_locked(false),
		Callable(self, "_refresh_add_ball_button")
	)
	if not _validate_restored_diplomacy():
		return false
	if not _validate_restored_local_gravity():
		return false
	if str(restore_data.get("economy_mode", "")) == "reserve":
		if not _restore_reserve_state(restore_data):
			return false
	# 炮台 burst_remaining 已恢复；BulletPool 的队列总量是它的派生缓存，
	# 必须按恢复后的值重建，否则炮台射击节奏会在续局后换档。
	if runtime.bullet_pool != null and is_instance_valid(runtime.bullet_pool) and runtime.bullet_pool.has_method("set_tracked_turrets"):
		var tracked_turrets: Dictionary = runtime.combat_turrets if runtime.multi_turret_lab else runtime.turrets
		runtime.bullet_pool.set_tracked_turrets(tracked_turrets)
		# 队列总量是节流后的缓存，可能落后于炮台剩余数；有存档值时用存档值。
		if restore_data.has("bullet_pool_tracked_queue_total"):
			runtime.bullet_pool.tracked_queue_total = maxi(0, int(restore_data.get("bullet_pool_tracked_queue_total", 0)))

	SaveStateApplier.apply_event_state(runtime.event_controller, {"event_state": restore_plan.event_state})

	_refresh_event_log()

	if runtime.bullet_pool != null and is_instance_valid(runtime.bullet_pool):
		runtime.bullet_pool.next_spawn_serial = maxi(1, int(restore_data.get("next_spawn_serial", 1)))
	if not _restore_bullet_states(
		restore_plan.bullet_states,
		str(restore_data.get("quality_name", GameConfig.get_quality_name()))
	):
		return false

	is_game_over = SaveStateApplier.apply_game_over_state(restore_plan.game_over_state, _hud_ref("winner_label"))
	if is_game_over:
		if audio_manager != null:
			audio_manager.leave_battle()
		_stop_all_actions_for_game_over()
	return true

func _continue_from_prepared_payload(prepared: Dictionary) -> void:
	var execution_plan: Dictionary = SaveFlowController.prepare_continue_start_plan(prepared.get("data", {}), selected_time_limit_minutes)
	var status_message: String = str(prepared.get("status_message", ""))
	if status_message != "":
		var banner: Dictionary = execution_plan.get("banner", {}).duplicate(true)
		banner["subtitle"] = "%s\n%s" % [str(banner.get("subtitle", "继续作战")), status_message]
		execution_plan["banner"] = banner
	var execution_data: Dictionary = execution_plan.get("data", {})
	var restore_plan: RestorePlan = RestorePlan.build_from_clean_data(execution_data)
	_apply_continue_start_plan(execution_plan, restore_plan)

func _apply_continue_start_plan(execution_plan: Dictionary, restore_plan: RestorePlan) -> void:
	var execution_start_values: Dictionary = execution_plan.get("start_values", {})
	var execution_banner: Dictionary = execution_plan.get("banner", {})
	var execution_data: Dictionary = execution_plan.get("data", {})
	SaveFlowController.apply_continue_start_plan(execution_plan, self)
	_continue_match_seed = int(execution_data.get("match_seed", -1))
	var saved_states = execution_data.get("match_random_states", [])
	_continue_random_states = saved_states if saved_states is Array else []
	var start_map_config: Dictionary = {}
	var saved_formal = execution_data.get("formal_state", null)
	if saved_formal is Dictionary and saved_formal.get("initial_config") is Dictionary:
		start_map_config = (saved_formal.get("initial_config", {}) as Dictionary).duplicate(true)
	else:
		var saved_identity: Dictionary = MapRules.parse_save_identity(execution_data)
		if bool(saved_identity.get("ok", false)):
			var saved_territory: Dictionary = MapRules.parse_territory_rule(execution_data)
			start_map_config = {
				"map_id": str(saved_identity.get("map_id", MapRules.DEFAULT_MAP)),
				"map_version": int(saved_identity.get("map_version", MapRules.DEFAULT_VERSION)),
				"territory_rule": str(saved_territory.get("territory_rule", MapRules.TERRITORY_CLASSIC)),
			}
	_start_game(int(execution_start_values.get("grid_size", 40)), true, false, 0.0, start_map_config)
	var saved_lab_seconds: float = float(execution_data.get("lab_time_limit_seconds", 0.0))
	if saved_lab_seconds > 0.0:
		GameConfig.set_lab_time_limit_seconds(saved_lab_seconds)
	game_elapsed_time = float(execution_start_values.get("game_elapsed_time", 0.0))
	_sync_chamber_game_elapsed_time()
	# A continue is transactional: if any authoritative part of the save cannot
	# be rebuilt, discard the half-built match and leave the save untouched.
	if not _restore_extra_entities(restore_plan.source_data):
		_abort_continue_restore("存档恢复失败：多实体或要塞状态无法重建")
		return
	if not _apply_saved_state(restore_plan):
		_abort_continue_restore("存档恢复失败：炮弹、事件或对局状态无法重建")
		return
	if runtime.match_random != null and not _continue_random_states.is_empty():
		if not runtime.match_random.restore_states(_continue_random_states):
			_abort_continue_restore("存档恢复失败：随机数状态无效")
			return
	_continue_match_seed = -1
	_continue_random_states = []
	_show_center_banner(
		str(execution_banner.get("title", "领土战争")),
		str(execution_banner.get("subtitle", "继续作战")),
		execution_banner.get("accent", Color(0.84, 0.96, 1.0)),
		bool(execution_banner.get("auto_hide", true))
	)


func _abort_continue_restore(reason: String) -> void:
	# Never continue a match whose rules were silently downgraded. Cleanup also
	# invalidates any pending barrier release and clears the lab time override.
	pending_menu_status_message = reason
	push_warning("[Main] %s" % reason)
	_continue_match_seed = -1
	_continue_random_states = []
	_cleanup_game_layer()
	get_tree().paused = false
	_create_start_menu()

