extends SceneTree

# Determinism probe (stage 0A).
#
# Runs one classic match headlessly with a fixed seed and writes a per-tick
# trace of simulation state, so two runs can be compared tick by tick to find
# the FIRST divergent tick.
#
# Deliberately excluded from the simulation digest:
#   - FPS, frame times, memory, render pressure (they are perf, not state)
#   - HUD values, trail/particle counts, animation state
#
# Usage: bash scripts/tests/determinism_probe.sh <label> [seconds]
# Exit codes: 0 ok, 2 invalid config, 3 no battlefield, 4 trace write failed,
# 5 user data is not isolated.

const MainScene = preload("res://scripts/Main.gd")
const IsolatedUserProfile = preload("res://scripts/IsolatedUserProfile.gd")
const FortressLayoutsScript = preload("res://scripts/FortressLayouts.gd")

const GRID_SIZE: int = 40
const TRACE_FLUSH_EVERY: int = 120

var _main = null
var _probe = null
var _ticks_per_second: int = 60
var _tick: int = 0

var _seed_used: int = 0
var _max_seconds: float = 90.0
var _label: String = "run"
# Audio arm for the on/off trace comparison:
#   on    - default, the shipped audio graph runs for the whole match
#   off   - audio node exists but play() short-circuits (a player muting the bus)
#   none  - audio node is freed before the match starts, so the presentation bus
#           has no subscriber at all (the strongest "audio does not exist" arm)
var _audio_arm: String = "on"

var _trace_file: FileAccess = null
var _trace_lines: Array[String] = []
var _trace_path: String = ""

# Optional verbose window: dumps the raw per-object signatures instead of hashes,
# so a divergent tick can be read directly instead of guessed from a hash change.
var _detail_file: FileAccess = null
var _detail_from: int = -1
var _detail_to: int = -1

var _initial_owners_hash: int = 0
var _initial_health_total: int = -1
var _last_leader: int = -1
var _lead_changes: int = 0

var _first_bullet_tick: int = -1
var _first_cell_change_tick: int = -1
var _first_health_drop_tick: int = -1
var _first_destroy_tick: int = -1
var _first_event_start_tick: int = -1
var _first_event_apply_tick: int = -1
var _last_event_effect: String = ""

var _end_reason: String = "unknown"
var _save_resume_at: float = 0.0
var _resumed: bool = false
var _save_only_at: float = 0.0
var _bullet_set_mismatches: int = 0
var _continue_saved: bool = false
var _cold_restore_reported: bool = false
var _start_tick: int = 0
var _entity_mode: String = "classic"
var _fortress_layout: String = "B1"
var _fixture_tick: int = 0
var _fixture_kind: String = ""
var _fixture_wall: int = 3
var _fixture_target_hp: int = 0
var _fixture_ok: bool = true
var _fixture_detail: String = ""
var _fixture_bullet_ids: Array[int] = []
var _fixture_applied: bool = false
var _fixture_failed: bool = false
var _save_when: String = ""
var _save_min_at: float = 0.0
var _adaptive_saved: bool = false
var _dev_post_tick: int = 0
var _telem_at: Array = []
var _telem_printed: Dictionary = {}
var _cut_tick_written: int = -1


# Counts how many times each clock actually runs, and the real delta sums.
class ClockProbe extends Node:
	var process_calls: int = 0
	var process_delta_sum: float = 0.0
	var process_delta_min: float = 999.0
	var process_delta_max: float = 0.0
	var physics_calls: int = 0
	var physics_delta_sum: float = 0.0
	var physics_delta_min: float = 999.0
	var physics_delta_max: float = 0.0

	func _process(delta: float) -> void:
		process_calls += 1
		process_delta_sum += delta
		process_delta_min = minf(process_delta_min, delta)
		process_delta_max = maxf(process_delta_max, delta)

	func _physics_process(delta: float) -> void:
		physics_calls += 1
		physics_delta_sum += delta
		physics_delta_min = minf(physics_delta_min, delta)
		physics_delta_max = maxf(physics_delta_max, delta)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_seed_used = _env_int("BALLWAR_MATCH_SEED", 12345)
	_max_seconds = _env_float("BALLWAR_MATCH_SECONDS", 90.0)
	_label = _env_string("BALLWAR_TRACE_LABEL", "run")
	_audio_arm = _env_string("BALLWAR_AUDIO", "on").strip_edges().to_lower()
	if not ["on", "off", "none"].has(_audio_arm):
		printerr("[Probe] BALLWAR_AUDIO must be on|off|none, got '%s'." % _audio_arm)
		quit(2)
		return
	_save_resume_at = _env_float("BALLWAR_SAVE_RESUME_AT", 0.0)
	_save_only_at = _env_float("BALLWAR_SAVE_ONLY_AT", 0.0)
	_continue_saved = _env_int("BALLWAR_CONTINUE_SAVED", 0) == 1
	_start_tick = maxi(0, _env_int("BALLWAR_START_TICK", 0))
	_entity_mode = _env_string("BALLWAR_ENTITY_MODE", "classic").strip_edges().to_lower()
	_fortress_layout = _env_string("BALLWAR_FORTRESS_LAYOUT", "B1")
	_fixture_tick = maxi(0, _env_int("BALLWAR_FIXTURE_TICK", 0))
	_fixture_kind = _env_string("BALLWAR_FIXTURE_KIND", "").strip_edges().to_lower()
	_fixture_wall = clampi(_env_int("BALLWAR_FIXTURE_WALL", 3), 1, 8)
	_fixture_target_hp = clampi(_env_int("BALLWAR_FIXTURE_HP", 0), 0, 3)
	_save_when = _env_string("BALLWAR_SAVE_WHEN", "").strip_edges().to_lower()
	_save_min_at = _env_float("BALLWAR_SAVE_MIN_AT", 0.0)
	_dev_post_tick = maxi(0, _env_int("BALLWAR_DEV_POST_TICK", 0))
	for part in _env_string("BALLWAR_TELEM_AT", "").split(",", false):
		var text: String = part.strip_edges()
		if text.is_valid_int():
			_telem_at.append(int(text))
	if not ["classic", "multi", "fortress", "fortress_multi", "facility"].has(_entity_mode):
		printerr("[Probe] BALLWAR_ENTITY_MODE must be classic|multi|fortress|fortress_multi|facility")
		quit(2)
		return
	if not ["", "natural"].has(_save_when):
		printerr("[Probe] BALLWAR_SAVE_WHEN must be empty|natural")
		quit(2)
		return
	_ticks_per_second = MatchClock.TICKS_PER_SECOND

	var profile_ok: bool = IsolatedUserProfile.is_fresh("BALLWAR_PROBE_TOKEN", ".ballwar-probe")
	if not profile_ok and _continue_saved:
		profile_ok = IsolatedUserProfile.is_isolated("BALLWAR_PROBE_TOKEN", ".ballwar-probe-resume")
	if not profile_ok:
		printerr("[Probe] Refusing to run outside a fresh probe profile. Use determinism_probe.sh.")
		quit(5)
		return
	if not _label.is_valid_filename() or not is_finite(_max_seconds) or _max_seconds <= 0.0:
		printerr("[Probe] Invalid trace label or duration.")
		quit(2)
		return

	print("[Probe] label=%s seed=%d window=%.1fs tick_rate=%d" % [_label, _seed_used, _max_seconds, _ticks_per_second])

	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)

	_main = MainScene.new()
	_main.name = "ProbeMain"
	_main.match_seed = _seed_used
	_main.selected_grid_size = GRID_SIZE
	_main.selected_palette_name = _env_string("BALLWAR_TEST_PALETTE", "经典")
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5

	_probe = ClockProbe.new()
	_probe.name = "ClockProbe"

	get_root().add_child(_main)
	get_root().add_child(_probe)
	await process_frame

	if not _apply_audio_arm():
		quit(2)
		return

	if not _continue_saved:
		_start_probe_match()
		_hook_event_probe()
		if _env_int("BALLWAR_INDUSTRIALIZATION", 0) == 1:
			if not _main.enable_industrialization_event(15600, 16200):
				printerr("[Probe] industrialization event failed to enable")
				quit(2)
				return
	else:
		_main._continue_saved_game()
		# Exact restore boundary: print before any physics frame can advance the
		# match further, so the cross-process check compares like with like.
		_print_telemetry("resume", 0)
		_hook_event_probe()
		# 冷启动时场景在物理步之后才进树，第一帧不会 tick；从 start_tick-1 起算，
		# 让循环里第一次记录正好落在 start_tick。
		_tick = maxi(0, _start_tick - 1)
		_resumed = true
	if _env_int("BALLWAR_WAR_REVIEW", 0) == 1 and _main.runtime.war_review == null:
		if not _main.enable_war_review():
			printerr("[Probe] war review recorder failed to enable")
			quit(2)
			return

	if _main.runtime == null or _main.runtime.battlefield == null:
		print("[Probe] ERROR: battlefield was not created")
		quit(3)
		return

	if not _assert_config():
		quit(2)
		return

	_trace_path = "user://trace_%s.tsv" % _label
	_trace_file = FileAccess.open(_trace_path, FileAccess.WRITE)
	if _trace_file == null:
		print("[Probe] ERROR: cannot open trace file %s" % _trace_path)
		quit(4)
		return

	_open_detail_window()

	_initial_owners_hash = _owners_hash()
	_initial_health_total = _health_total_now()
	_write_trace_header()
	if not _continue_saved:
		_record_tick()
	var speed: int = _env_int("BALLWAR_TEST_SPEED", 1)
	if speed != 1:
		if _main.dev_speed == null or speed not in MatchClock.SPEEDS:
			printerr("[Probe] Test speed requires an isolated DEV-SPEED session and a supported rate.")
			quit(2)
			return
		_main.dev_speed.clock.set_speed(speed)

	var max_ticks: int = int(ceil(_max_seconds * float(_ticks_per_second)))
	var started_usec: int = Time.get_ticks_usec()
	await _capture_loop(max_ticks)
	var wall_seconds: float = float(Time.get_ticks_usec() - started_usec) / 1000000.0
	print("[Probe] speed_target=%dx wall=%.3fs effective=%.3fx" % [
		speed, wall_seconds, (float(_tick - _start_tick) * MatchClock.STEP_SECONDS) / maxf(wall_seconds, 0.000001)
	])
	_flush_trace()
	var footer_written: bool = _trace_file.store_line("# end\t%s\t%d\t%d" % [_end_reason, _tick, max_ticks])
	_trace_file.flush()
	var trace_error: Error = _trace_file.get_error()
	_trace_file.close()
	_close_detail()
	if not footer_written or trace_error != OK:
		printerr("[Probe] Cannot finish trace.")
		quit(4)
		return
	_print_summary()
	_write_audio_report()
	if _main.runtime.war_review != null:
		print("[Probe] WAR_REVIEW records=%d summaries=%d compacted=%d" % [
			_main.runtime.war_review.records.size(),
			_main.runtime.war_review.summary_count(),
			_main.runtime.war_review.compacted_count(),
		])
	if not _resumed and _fixture_kind != "" and not _fixture_applied:
		printerr("[Probe] FAIL: fixture %s never applied before the run ended" % _fixture_kind)
		quit(7)
		return
	if _fixture_failed:
		printerr("[Probe] FAIL: fixture %s did not reach its target state" % _fixture_kind)
		quit(7)
		return
	if _bullet_set_mismatches > 0:
		printerr("[T21X] FAIL: step_order/active_bullets mismatch on %d ticks" % _bullet_set_mismatches)
		quit(6)
		return
	quit(0)


# Applies the audio arm BEFORE the match exists, so every arm starts from the
# same node tree minus the audio node. Returns false on an unusable arm.
#
# The point of three arms instead of two: "off" still runs the whole presentation
# bus and the throttling code, while "none" removes the subscriber entirely. If
# only "none" matches and "off" does not, the divergence lives in the event
# plumbing rather than in audio playback - that difference is the useful part.
func _apply_audio_arm() -> bool:
	if _main.audio_manager == null:
		print("[Probe] AUDIO arm=%s (no audio node present)" % _audio_arm)
		return true
	match _audio_arm:
		"on":
			pass
		"off":
			_main.audio_manager.set_enabled(false)
		"none":
			_main.remove_child(_main.audio_manager)
			_main.audio_manager.free()
			_main.audio_manager = null
		_:
			return false
	print("[Probe] AUDIO arm=%s" % _audio_arm)
	return true


# Proof that the arm actually did something. An "audio on" run in which nothing
# was ever played would match an "audio off" run for the wrong reason, and that
# is the vacuous comparison this file has to avoid.
func _write_audio_report() -> void:
	var played: Dictionary = {}
	var emitted: Dictionary = {}
	if _main != null and is_instance_valid(_main):
		# Read the bus directly, not through AudioManager: in the "none" arm there
		# is no AudioManager left to ask, and the question "did the GAME emit the
		# same events in every arm" has to be answerable for all three arms.
		if _main.presentation_events != null:
			emitted = _main.presentation_events.snapshot()
		if _main.audio_manager != null:
			played = _main.audio_manager.play_counts()
	var total_played: int = 0
	for key in played.keys():
		total_played += int(played[key])
	var total_emitted: int = 0
	for key in emitted.keys():
		total_emitted += int(emitted[key])
	var report: Dictionary = {
		"arm": _audio_arm,
		"label": _label,
		"seed": _seed_used,
		"ticks": _tick,
		"event_counts": emitted,
		"event_total": total_emitted,
		"played_counts": played,
		"played_total": total_played,
	}
	var path: String = "user://audio_%s.json" % _label
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
		f.close()
	print("[Probe] AUDIO_REPORT %s" % JSON.stringify(report))


func _start_probe_match() -> void:
	if _env_int("BALLWAR_AI_LAB", 0) == 1:
		var personas: Array = [0, 1, 2, 3]
		var raw_personas: String = _env_string("BALLWAR_AI_PERSONALITIES", "")
		if raw_personas.strip_edges() != "":
			personas = []
			for part in raw_personas.split(",", false):
				var text: String = part.strip_edges()
				if text.is_valid_int():
					personas.append(int(text))
		if personas.size() != 4:
			printerr("[Probe] BALLWAR_AI_PERSONALITIES must list four personalities")
			return
		var profile: int = _env_int("BALLWAR_AI_PROFILE", int(FactionAIState.PROFILE_LEGACY))
		if not _main.start_ai_lab(GRID_SIZE, [2, 2, 2, 2], personas, profile):
			printerr("[Probe] AI lab failed to start")
			return
		_apply_ai_probe_fixture()
		return
	if _env_int("BALLWAR_DEVELOPMENT_LAB", 0) == 1:
		var price_mode: String = _env_string("BALLWAR_DEV_PRICE_MODE", "default").strip_edges().to_lower()
		var add_price: int = 80 if price_mode == "e2" else 50
		var blast_price: int = 70 if price_mode == "e2" else 100
		if not _main.start_development_lab(GRID_SIZE, add_price, blast_price):
			printerr("[Probe] development lab failed to start")
			return
		_apply_development_probe_fixture()
		return
	if _env_int("BALLWAR_CONSTRUCTION_LAB", 0) == 1:
		if not _main.start_construction_lab(GRID_SIZE):
			printerr("[Probe] construction lab failed to start")
			return
		return
	if _env_int("BALLWAR_RESERVE_LAB", 0) == 1:
		var preset_name: String = _env_string("BALLWAR_RESERVE_PRESET", "half").strip_edges().to_lower()
		var preset: int = ReserveEconomy.PricePreset.HALF_PRICE if preset_name == "half" else ReserveEconomy.PricePreset.STANDARD
		var income_name: String = _env_string("BALLWAR_RESERVE_INCOME", "multiplier").strip_edges().to_lower()
		var income_model: int = int(ReserveEconomy.IncomeModel.PENDING_DIVERT if income_name == "pending" else ReserveEconomy.IncomeModel.MULTIPLIER)
		if not _main.start_reserve_lab(GRID_SIZE, preset, income_model):
			printerr("[Probe] reserve economy lab failed to start")
			return
		for faction_id in range(4):
			_main._toggle_reserve_gate(faction_id)
		return
	match _entity_mode:
		"multi":
			if not _main.start_multi_turret_lab(GRID_SIZE):
				printerr("[Probe] multi-turret lab failed to start")
		"fortress":
			if not _main.start_fortress_lab(GRID_SIZE, _fortress_layout):
				printerr("[Probe] fortress lab failed to start")
		"fortress_multi":
			if not _main.start_multi_turret_lab(GRID_SIZE):
				printerr("[Probe] fortress_multi multi lab failed to start")
			elif not _attach_probe_fortress():
				printerr("[Probe] fortress_multi terrain failed to attach")
		"facility":
			if not _main.start_facility_lab(GRID_SIZE, "lr"):
				printerr("[Probe] facility lab failed to start")
		_:
			_main._start_game(GRID_SIZE, true, false)


# G5-A4 cross-process fixture: fund the profile-2 defense build and the blast
# purchase so the save cut happens after both, with the blast recovery already
# active. Base and save runs apply it at tick 0; the resume process must restore
# the recovery from the save instead of re-applying the fixture.
func _apply_ai_probe_fixture() -> void:
	if _env_string("BALLWAR_AI_FIXTURE", "") != "build_blast":
		return
	var development: DevelopmentState = _main.runtime.development
	if development == null or _main.runtime.ai_state == null:
		printerr("[Probe] AI fixture without development state")
		return
	var ok: bool = development.import_state({
		"modes": [
			int(DevelopmentState.Mode.PRODUCTION),
			int(DevelopmentState.Mode.PRODUCTION),
			int(DevelopmentState.Mode.RESERVE),
			int(DevelopmentState.Mode.CONSTRUCTION),
		],
		"reserve_balances": [0, 0, 200, 0],
		"material_balances": [0, 0, 0, 50],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	})
	if not ok:
		printerr("[Probe] AI fixture import failed")
		return
	for faction_id in range(4):
		_main._apply_development_derived(faction_id)
	# Treat tick 0 as a prior decision so the 300-tick hold keeps the seeded
	# goals through the first boundary. Both goals execute at tick 60.
	for faction in [2, 3]:
		_main.runtime.ai_state.last_decision_tick[faction] = 0
		_main.runtime.ai_state.goal_started_tick[faction] = 0
	_main.runtime.ai_state.goal[2] = int(FactionAIState.Goal.USE_BLAST)
	_main.runtime.ai_state.goal[3] = int(FactionAIState.Goal.BUILD_AUXILIARY)
	print("[Probe] AI_FIXTURE build_blast profile=%d reserve=%s materials=%s" % [
		int(_main.runtime.ai_state.profile_version),
		str(development.export_state().get("reserve_balances", [])),
		str(development.export_state().get("material_balances", [])),
	])


# G4-D cross-process fixture: four different directions, both accounts, one paid
# add-ball, one lucky blast, and one auxiliary build. Base and save runs apply it
# identically at tick 0; the resume run must not re-apply it.
func _apply_development_probe_fixture() -> void:
	var development: DevelopmentState = _main.runtime.development
	if development == null:
		printerr("[Probe] development fixture without development state")
		return
	var price_mode: String = _env_string("BALLWAR_DEV_PRICE_MODE", "default").strip_edges().to_lower()
	var add_price: int = 50
	var blast_price: int = 100
	var reserve_balances: Array = [150, 0, 0, 200]
	if price_mode == "e2":
		# G4-E2 first-playtest pair. Balances leave enough for the post-cut
		# purchase so the resume run must charge 80/70 without a manual reset.
		add_price = 80
		blast_price = 70
		reserve_balances = [160, 0, 0, 140]
	elif price_mode != "default":
		printerr("[Probe] BALLWAR_DEV_PRICE_MODE must be default|e2")
		return
	var ok: bool = development.import_state({
		"modes": [
			int(DevelopmentState.Mode.RESERVE),
			int(DevelopmentState.Mode.CONSTRUCTION),
			int(DevelopmentState.Mode.CONSTRUCTION),
			int(DevelopmentState.Mode.RESERVE),
		],
		"reserve_balances": reserve_balances,
		"material_balances": [0, 60, 50, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": add_price,
		"lucky_blast_price": blast_price,
	})
	if not ok:
		printerr("[Probe] development fixture import failed")
		return
	for faction_id in range(4):
		_main._apply_development_derived(faction_id)
	var bought: bool = _main._buy_add_ball(0)
	var blasted: int = _main._buy_lucky_blast(3)
	var cell: Vector2i = _main._find_default_construction_cell(2)
	var built: bool = _main._try_build_auxiliary(2, cell)
	for faction_id in range(4):
		_main._apply_development_derived(faction_id)
	print("[Probe] DEV_FIXTURE bought=%s blast=%d built=%s aux=%d modes=%s reserve=%s materials=%s prices=%d/%d" % [
		str(bought), blasted, str(built), development.auxiliary_id(2),
		str(development.export_state().get("modes", [])),
		str(development.export_state().get("reserve_balances", [])),
		str(development.export_state().get("material_balances", [])),
		int(development.add_ball_price), int(development.lucky_blast_price),
	])


# Runs after the cross-process save cut. The resume process must reproduce the
# same purchases and the same blast RNG draw from the restored state.
func _apply_development_post_action() -> void:
	var development: DevelopmentState = _main.runtime.development
	if development == null:
		return
	var chamber = _main.runtime.chambers.get(0)
	var balls_before: int = chamber.balls.size() if chamber != null and is_instance_valid(chamber) else -1
	var bought: bool = _main._buy_add_ball(0)
	var blasted: int = _main._buy_lucky_blast(3)
	var balls_after: int = chamber.balls.size() if chamber != null and is_instance_valid(chamber) else -1
	var cells: int = _main.runtime.battlefield.count_cells_by_team().get(3, 0) if _main.runtime.battlefield != null else -1
	# Red is still in CONSTRUCTION at the save cut with unspent materials. Build
	# after restore: the account must keep its balance and the transaction must
	# return the faction to production.
	var red_mode_before: int = development.mode(1)
	var red_materials_before: int = development.material_balance(1)
	var red_cell: Vector2i = _main._find_default_construction_cell(1)
	var red_built: bool = _main._try_build_auxiliary(1, red_cell)
	var red_mode_after: int = development.mode(1)
	var red_materials_after: int = development.material_balance(1)
	var aux = _main.runtime.combat_turrets.get(5)
	var aux_health: int = int(aux.health) if aux != null and is_instance_valid(aux) else -1
	var aux_max: int = int(aux.max_health) if aux != null and is_instance_valid(aux) else -1
	print("[Probe] DEV_POST tick=%d bought=%s blast=%d reserve=%s balls=%d->%d territory3=%d red_mode=%d->%d red_materials=%d->%d red_built=%s red_aux=%d aux5_health=%d/%d prices=%d/%d" % [
		_tick, str(bought), blasted,
		str(development.export_state().get("reserve_balances", [])),
		balls_before, balls_after, cells,
		red_mode_before, red_mode_after, red_materials_before, red_materials_after,
		str(red_built), development.auxiliary_id(1), aux_health, aux_max,
		int(development.add_ball_price), int(development.lucky_blast_price),
	])


func _attach_probe_fortress() -> bool:
	var specs: Array = FortressLayoutsScript.specs(_fortress_layout, GRID_SIZE)
	var terrain
	if specs.is_empty():
		terrain = FortressTerrain.new(GRID_SIZE, _main.runtime.battlefield.cell_size, false, [2, 3])
	else:
		terrain = FortressTerrain.new(GRID_SIZE, _main.runtime.battlefield.cell_size, false, [], specs)
	if not terrain.is_valid_layout():
		return false
	for turret in _main.runtime.combat_turrets.values():
		if turret == null or not is_instance_valid(turret):
			continue
		if not terrain.has_turret_clearance(_main.runtime.battlefield.to_local(turret.global_position), GameConfig.TURRET_RADIUS):
			return false
	if not _main.runtime.battlefield.attach_fortress(terrain):
		return false
	_main.runtime.fortress_lab = true
	return true


func _apply_fixture() -> void:
	_fixture_ok = true
	_fixture_detail = ""
	_fixture_bullet_ids.clear()
	var terrain = _main.runtime.battlefield.fortress if _main.runtime.battlefield != null else null

	if _fixture_kind == "volley":
		for faction_id in _main.runtime.chambers.keys():
			var chamber = _main.runtime.chambers[faction_id]
			if chamber != null and is_instance_valid(chamber) and not chamber.is_locked:
				_main._on_chamber_release_requested(faction_id, 8, chamber)
		var queued: int = _total_burst_queue()
		var pending: int = 0
		for chamber in _main.runtime.chambers.values():
			if chamber != null and is_instance_valid(chamber):
				pending += int(chamber.pending_count)
		_fixture_ok = queued > 0 or pending > 0 or _active_bullet_count() > 0
		_fixture_detail = "queued=%d pending=%d bullets=%d" % [queued, pending, _active_bullet_count()]
		return

	if _fixture_kind == "facility_claim":
		# Production spawn path: the bullet is created after this tick's pool
		# step, so it starts moving on the next tick (spawn_frame skip), exactly
		# like a real shot. No test-only spawn_frame rewrite.
		var target = null
		var target_id: int = 0
		for entity_id in _main.runtime.combat_turrets:
			var turret = _main.runtime.combat_turrets[entity_id]
			if turret != null and is_instance_valid(turret) and turret.facility and turret.is_neutral():
				target = turret
				target_id = int(entity_id)
				break
		if target == null:
			_fixture_ok = false
			_fixture_detail = "no neutral facility"
			return
		var pool = _main.runtime.bullet_pool
		var bullet = pool.spawn_bullet(GameConfig.Faction.BLUE, target.global_position, Vector2.RIGHT,
			_main.runtime.battlefield, _main.runtime.combat_turrets)
		# Force the first hit check; otherwise the bullet may capture the anchor
		# cell and despawn before the randomized 0-55 ms check expires. Movement
		# still follows the production spawn_frame skip (no early advance).
		bullet.turret_hit_check_timer = 0.0
		_fixture_ok = true
		_fixture_detail = "facility=%d" % target_id
		return

	if _fixture_kind == "route":
		var before: Dictionary = _main.runtime.selected_next_turret.duplicate()
		for faction_id in _main.runtime.chambers.keys():
			_main._switch_next_turret(int(faction_id))
		var after: Dictionary = _main.runtime.selected_next_turret.duplicate()
		_fixture_ok = after != before and not after.is_empty()
		_fixture_detail = "selected_before=%s selected_after=%s" % [str(before), str(after)]
		return

	if _fixture_kind == "lifecycle":
		var roster = _main.runtime.turret_roster
		var live: Array[int] = roster.live_ids(0)
		if live.is_empty():
			_fixture_ok = false
			_fixture_detail = "no live faction-0 entity"
			return
		var destroyed_id: int = int(roster.id_of(_main.runtime.turrets.get(0)))
		if not live.has(destroyed_id):
			destroyed_id = live[0]
		var victim = roster.entity(destroyed_id)
		var rep_before: int = int(roster.id_of(_main.runtime.turrets.get(0)))
		var route_before: Dictionary = _main.runtime.selected_next_turret.duplicate()
		var linked_before: int = int(roster.id_of(_main.runtime.chambers[0].linked_turret)) if _main.runtime.chambers.has(0) else 0
		if victim != null and is_instance_valid(victim):
			victim.take_damage(int(victim.health))
		_main._switch_next_turret(1)
		var rep_after: int = int(roster.id_of(_main.runtime.turrets.get(0)))
		var route_after: Dictionary = _main.runtime.selected_next_turret.duplicate()
		var linked_after: int = int(roster.id_of(_main.runtime.chambers[0].linked_turret)) if _main.runtime.chambers.has(0) else 0
		_fixture_ok = victim != null and victim.is_destroyed and rep_after > 0 and rep_after != destroyed_id
		_fixture_ok = _fixture_ok and route_after != route_before and linked_after != linked_before
		_fixture_detail = "destroyed=%d rep=%d->%d route=%s->%s linked=%d->%d" % [
			destroyed_id, rep_before, rep_after, str(route_before), str(route_after), linked_before, linked_after
		]
		return

	if _fixture_kind == "combo":
		if not _require_wall_terrain(terrain, "combo"):
			return
		for faction_id in _main.runtime.chambers.keys():
			var chamber = _main.runtime.chambers[faction_id]
			if chamber != null and is_instance_valid(chamber) and not chamber.is_locked:
				_main._on_chamber_release_requested(faction_id, 8, chamber)
		var wall2: int = int(terrain.wall_hp(2))
		if wall2 > 1:
			terrain.damage_wall(2, wall2 - 1)
		var wall3: int = int(terrain.wall_hp(3))
		if wall3 > 0:
			terrain.damage_wall(3, wall3)
		_spawn_fixture_bullet(terrain.wall_rect(3), 0.5)
		var controller = _main.runtime.event_controller
		if controller != null and is_instance_valid(controller) and not controller.is_presenting_event:
			controller._start_event_round()
		var presenting: bool = controller != null and is_instance_valid(controller) and bool(controller.is_presenting_event)
		_fixture_ok = int(terrain.wall_hp(2)) == 1 and int(terrain.wall_hp(3)) == 0 and presenting
		_fixture_detail = "wall2=%d wall3=%d event_presenting=%s" % [
			int(terrain.wall_hp(2)), int(terrain.wall_hp(3)), str(presenting)
		]
		return

	if _fixture_kind == "reserve_locked_buy":
		if not _main.runtime.reserve_lab or _main.runtime.reserve_economy == null:
			_fixture_ok = false
			_fixture_detail = "reserve lab is not running"
			return
		var economy = _main.runtime.reserve_economy
		var chamber = _main.runtime.chambers.get(GameConfig.Faction.BLUE)
		var turret: Turret = _main.runtime.turrets.get(GameConfig.Faction.BLUE)
		if chamber == null or not is_instance_valid(chamber) or turret == null or not is_instance_valid(turret):
			_fixture_ok = false
			_fixture_detail = "no blue chamber or turret"
			return
		var state: Dictionary = economy.export_state()
		if not economy.import_state({
			"preset": int(state.get("preset", 0)),
			"income_model": int(state.get("income_model", economy.income_model())),
			"balances": [150, 0, 0, 0],
			"blast_state": str(state.get("blast_state", "1")),
		}):
			_fixture_ok = false
			_fixture_detail = "cannot fund the purchase"
			return
		if not chamber.is_locked:
			if not turret.can_fire_burst():
				_fixture_ok = false
				_fixture_detail = "turret busy before the lock fixture"
				return
			chamber.pending_count = 50
			chamber.chamber_state.pending_count = 50
			chamber.start_locked(50)
			if not turret.fire_burst(50):
				chamber.abort_release_lock()
				_fixture_ok = false
				_fixture_detail = "turret refused the lock fixture burst"
				return
		var balls_before: int = chamber.balls.size()
		var pending_before: int = int(chamber.pending_count)
		var burst_before: int = int(turret.burst_remaining)
		var bought: bool = _main._buy_add_ball(GameConfig.Faction.BLUE)
		_fixture_ok = bought and chamber.balls.size() == balls_before + 1 \
			and int(chamber.pending_count) == pending_before \
			and int(turret.burst_remaining) == burst_before and chamber.is_locked
		_fixture_detail = "locked=%s bought=%s balls=%d->%d balance=%d burst=%d" % [
			str(chamber.is_locked), str(bought), balls_before, chamber.balls.size(),
			economy.balance(GameConfig.Faction.BLUE), int(turret.burst_remaining)
		]
		return

	if _fixture_kind in ["construction_build", "construction_destroy_aux"]:
		if not _main.runtime.construction_lab or _main.runtime.construction == null:
			_fixture_ok = false
			_fixture_detail = "construction lab is not running"
			return
		var state: ConstructionState = _main.runtime.construction
		var snapshot: Dictionary = state.export_state()
		var balances: Array = (snapshot.get("balances", [0, 0, 0, 0]) as Array).duplicate()
		balances[0] = ConstructionState.COST
		if not state.import_state({
			"balances": balances,
			"auxiliary_ids": snapshot.get("auxiliary_ids", [0, 0, 0, 0]),
			"gate_enabled": snapshot.get("gate_enabled", [false, false, false, false]),
		}):
			_fixture_ok = false
			_fixture_detail = "cannot fund construction"
			return
		var cell: Vector2i = _main._find_default_construction_cell(0)
		if cell.x < 0:
			_fixture_ok = false
			_fixture_detail = "no legal construction site"
			return
		var built: bool = _main._try_build_auxiliary(0, cell)
		var aux: Turret = _main.runtime.combat_turrets.get(5)
		if built and _fixture_kind == "construction_destroy_aux" and aux != null and is_instance_valid(aux):
			aux.take_damage(aux.health)
		_fixture_ok = built and aux != null and is_instance_valid(aux) \
			and state.auxiliary_id(0) == 5 and not state.gate_enabled(0)
		if _fixture_kind == "construction_destroy_aux":
			_fixture_ok = _fixture_ok and bool(aux.is_destroyed)
		_fixture_detail = "built=%s cell=%s aux=%s destroyed=%s balance=%d" % [
			str(built), str(cell), str(state.auxiliary_id(0)),
			str(aux != null and is_instance_valid(aux) and aux.is_destroyed), state.balance(0)
		]
		return

	if _fixture_kind in ["damage", "destroy", "pass", "multi"]:
		if not _require_wall_terrain(terrain, _fixture_kind):
			return
		var current_hp: int = int(terrain.wall_hp(_fixture_wall))
		var target_hp: int = 0 if _fixture_kind != "damage" else _fixture_target_hp
		if _fixture_kind == "multi":
			# D07: four bullets hit the same live wall in one tick. The first
			# three actually spend its HP and recycle; the fourth, with a higher
			# spawn serial, crosses the footprint that same tick.
			if current_hp != FortressTerrain.WALL_HEALTH:
				_fixture_ok = false
				_fixture_detail = "multi fixture needs a full wall, hp=%d" % current_hp
				return
			for ratio in [0.25, 0.45, 0.65, 0.85]:
				var bullet = _spawn_fixture_bullet(terrain.wall_rect(_fixture_wall), ratio)
				if bullet != null:
					_fixture_bullet_ids.append(int(bullet.get_instance_id()))
			_fixture_ok = _fixture_bullet_ids.size() == 4
			_fixture_detail = "spawned=%d wall_hp_before=%d" % [_fixture_bullet_ids.size(), current_hp]
			return
		if current_hp > target_hp:
			terrain.damage_wall(_fixture_wall, current_hp - target_hp)
		if _fixture_kind == "pass":
			var bullet = _spawn_fixture_bullet(terrain.wall_rect(_fixture_wall), 0.5)
			_fixture_ok = bullet != null
			_fixture_detail = "wall_hp=%d bullet=%s" % [int(terrain.wall_hp(_fixture_wall)), str(bullet != null)]
		else:
			_fixture_ok = int(terrain.wall_hp(_fixture_wall)) == target_hp
			_fixture_detail = "wall=%d hp=%d target=%d" % [_fixture_wall, int(terrain.wall_hp(_fixture_wall)), target_hp]
		return


func _require_wall_terrain(terrain, kind: String) -> bool:
	if terrain == null or not terrain.is_valid_layout():
		_fixture_ok = false
		_fixture_detail = "%s requires a valid fortress" % kind
		return false
	return true


func _active_bullet_count() -> int:
	if _main == null or _main.runtime == null or _main.runtime.bullet_pool == null:
		return 0
	return int(_main.runtime.bullet_pool.get_active_count())


func _spawn_fixture_bullet(wall: Rect2, y_ratio: float):
	var start := Vector2(wall.position.x - 1.0, wall.position.y + wall.size.y * y_ratio)
	var cell: Vector2i = _main.runtime.battlefield.world_to_cell(_main.runtime.battlefield.to_global(start))
	var faction_id: int = int(_main.runtime.battlefield.owners[cell.x][cell.y]) if _main.runtime.battlefield.is_inside(cell) else 0
	var bullet = _main.runtime.bullet_pool.spawn_bullet(faction_id, _main.runtime.battlefield.to_global(start), Vector2.RIGHT, _main.runtime.battlefield, {})
	bullet.spawn_frame = -1
	return bullet


func _verify_fixture_target() -> bool:
	if _fixture_kind == "":
		return true
	if not _fixture_ok:
		print("[Probe] FIXTURE_FAIL kind=%s detail=%s" % [_fixture_kind, _fixture_detail])
		return false
	if _fixture_kind in ["construction_build", "construction_destroy_aux"]:
		var aux = _main.runtime.combat_turrets.get(5)
		var state = _main.runtime.construction
		if aux == null or not is_instance_valid(aux) or state == null or state.auxiliary_id(0) != 5:
			print("[Probe] FIXTURE_FAIL construction auxiliary missing")
			return false
		if _fixture_kind == "construction_destroy_aux" and not bool(aux.is_destroyed):
			print("[Probe] FIXTURE_FAIL construction auxiliary not destroyed")
			return false
		if _fixture_kind == "construction_build" and bool(aux.is_destroyed):
			print("[Probe] FIXTURE_FAIL construction auxiliary unexpectedly destroyed")
			return false
	if _fixture_kind == "facility_claim" and _fixture_applied:
		var claimed: bool = false
		for entity_id in _main.runtime.combat_turrets:
			var facility_turret = _main.runtime.combat_turrets[entity_id]
			if facility_turret != null and is_instance_valid(facility_turret) and facility_turret.facility and not facility_turret.is_neutral():
				claimed = true
		if not claimed:
			print("[Probe] FIXTURE_FAIL facility_claim did not claim")
			return false
	var terrain = _main.runtime.battlefield.fortress if _main.runtime.battlefield != null else null
	if _fixture_kind == "multi":
		if terrain == null or int(terrain.wall_hp(_fixture_wall)) != 0:
			print("[Probe] FIXTURE_FAIL multi wall_hp=%s" % str(terrain.wall_hp(_fixture_wall) if terrain != null else "none"))
			return false
		var live_count: int = 0
		for index in range(_fixture_bullet_ids.size()):
			var bullet = instance_from_id(_fixture_bullet_ids[index])
			if bullet != null and is_instance_valid(bullet) and bool(bullet.is_active):
				live_count += 1
				if index < 3:
					print("[Probe] FIXTURE_FAIL multi bullet %d survived" % index)
					return false
			elif index == 3:
				print("[Probe] FIXTURE_FAIL multi pass-through bullet was consumed")
				return false
		if live_count != 1:
			print("[Probe] FIXTURE_FAIL multi live=%d" % live_count)
			return false
	if _fixture_kind == "volley" and _active_bullet_count() == 0 and _total_burst_queue() == 0:
		print("[Probe] FIXTURE_FAIL volley no bullets or queued shots")
		return false
	if _fixture_kind in ["damage", "destroy"] and terrain != null:
		var expected: int = 0 if _fixture_kind == "destroy" else _fixture_target_hp
		if int(terrain.wall_hp(_fixture_wall)) != expected:
			print("[Probe] FIXTURE_FAIL %s wall_hp=%d want=%d" % [_fixture_kind, int(terrain.wall_hp(_fixture_wall)), expected])
			return false
	if _fixture_kind == "combo":
		var controller = _main.runtime.event_controller
		if terrain == null or int(terrain.wall_hp(3)) != 0 or int(terrain.wall_hp(2)) != 1:
			print("[Probe] FIXTURE_FAIL combo walls")
			return false
		if controller == null or not is_instance_valid(controller) or not bool(controller.is_presenting_event):
			print("[Probe] FIXTURE_FAIL combo event not presenting")
			return false
	if _fixture_kind == "lifecycle":
		var roster = _main.runtime.turret_roster
		var rep_id: int = int(roster.id_of(_main.runtime.turrets.get(0)))
		var rep = roster.entity(rep_id)
		if rep == null or bool(rep.is_destroyed):
			print("[Probe] FIXTURE_FAIL lifecycle representative is dead")
			return false
	return true


func _print_fixture_cut() -> void:
	var terrain = _main.runtime.battlefield.fortress if _main.runtime.battlefield != null else null
	var controller = _main.runtime.event_controller
	var presenting: bool = controller != null and is_instance_valid(controller) and bool(controller.is_presenting_event)
	print("[Probe] FIXTURE_CUT kind=%s tick=%d bullets=%d wall_hp=%s event_presenting=%s selected=%s last=%s reps=%s" % [
		_fixture_kind, _tick, _active_bullet_count(),
		str(terrain.export_wall_health() if terrain != null else []),
		str(presenting),
		str(_main.runtime.selected_next_turret),
		str(_main.runtime.last_dispatched_turret),
		str(_main.runtime.turrets.keys()),
	])


func _natural_cut_ready(min_tick: int) -> bool:
	var terrain = _main.runtime.battlefield.fortress if _main.runtime.battlefield != null else null
	if terrain == null or not terrain.is_valid_layout():
		return false
	var damaged: bool = false
	for hp in terrain.export_wall_health():
		if int(hp) < FortressTerrain.WALL_HEALTH:
			damaged = true
			break
	if not damaged or _active_bullet_count() <= 0:
		return false
	var controller = _main.runtime.event_controller
	if controller != null and is_instance_valid(controller) and bool(controller.is_presenting_event):
		return true
	# "Prefer an event" is not "wait forever for one": after a bounded window the
	# natural wall-damage + in-flight-bullet cut is accepted on its own.
	return _tick >= min_tick + int(20.0 * float(_ticks_per_second))


# G5-A1 cross-process evidence: dump the observation window at the save cut and
# at the cold restore boundary. The two lines must be byte-identical.
func _print_telemetry(tag: String, probe_tick: int) -> void:
	if _main == null or _main.runtime == null or _main.runtime.telemetry == null:
		return
	var state: Dictionary = _main.runtime.telemetry.export_state()
	print("[TELEM] %s probe_tick=%d %s" % [
		tag,
		probe_tick,
		JSON.stringify(state, "", true, true),
	])


# Dump the window when it reaches a requested sample tick, so the uninterrupted
# run and the cold-restored run can be compared after the cut, not just at it.
func _maybe_print_telemetry_sample() -> void:
	if _telem_at.is_empty() or _main == null or _main.runtime == null or _main.runtime.telemetry == null:
		return
	var sample_tick: int = int(_main.runtime.telemetry.last_sampled_tick)
	if sample_tick < 0 or not _telem_at.has(sample_tick) or _telem_printed.has(sample_tick):
		return
	_telem_printed[sample_tick] = true
	print("[TELEM] at tick=%d %s" % [
		sample_tick,
		JSON.stringify(_main.runtime.telemetry.export_state(), "", true, true),
	])


func _write_cut_tick() -> void:
	_cut_tick_written = _tick
	var file: FileAccess = FileAccess.open("user://g2d_cut.json", FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({
			"tick": _tick,
			"elapsed": float(_main.game_elapsed_time),
			"label": _label,
			"elapsed_text": "%.2f" % float(_main.game_elapsed_time),
		}))
		file.close()
	print("[T21CUT2] tick=%d elapsed=%.3f label=%s" % [_tick, float(_main.game_elapsed_time), _label])


func _capture_loop(max_ticks: int) -> void:
	var resume_tick: int = int(round(_save_resume_at * float(_ticks_per_second)))
	while _tick < max_ticks:
		await physics_frame
		if _main != null and _main.has_method("is_simulation_frozen") and bool(_main.is_simulation_frozen()):
			continue
		_maybe_print_telemetry_sample()
		if _continue_saved and not _cold_restore_reported:
			_cold_restore_reported = true
			if _main.runtime != null and _main.runtime.bullet_pool != null:
				var cold_pool = _main.runtime.bullet_pool
				print("[T21RS] tick=%d bullets=%d next=%d batches=%d created=%d recycled=%d expired=%d" % [
					_tick + 1,
					cold_pool.get_active_count(),
					cold_pool.next_spawn_serial,
					_main.restore_batches_completed,
					_main.restore_bullets_created,
					cold_pool.recycled_bullets_total,
					cold_pool.expired_bullets_total,
				])
		_tick += 1
		if _fixture_tick > 0 and _tick == _fixture_tick and (not _resumed or _fixture_kind in ["facility_claim", "construction_build", "construction_destroy_aux"]):
			_apply_fixture()
			_fixture_applied = true
			print("[Probe] FIXTURE_APPLY kind=%s tick=%d ok=%s detail=%s" % [
				_fixture_kind, _tick, str(_fixture_ok), _fixture_detail
			])
		if _dev_post_tick > 0 and _tick == _dev_post_tick and _main.runtime.development_lab:
			_apply_development_post_action()
		if not _resumed and _save_only_at > 0.0 and _tick >= int(round(_save_only_at * float(_ticks_per_second))):
			if _fixture_kind == "" or _fixture_applied:
				if not _verify_fixture_target():
					_fixture_failed = true
					_end_reason = "fixture_failed"
					break
				_print_fixture_cut()
			var save_pool = _main.runtime.bullet_pool if _main.runtime != null else null
			if save_pool != null:
				print("[T21CUT] tick=%d bullets=%d next=%d recycled=%d expired=%d" % [
					_tick,
					save_pool.get_active_count(),
					save_pool.next_spawn_serial,
					save_pool.recycled_bullets_total,
					save_pool.expired_bullets_total,
				])
			var save_result: Dictionary = _main._save_game_progress()
			_resumed = true
			if not bool(save_result.get("ok", false)):
				_end_reason = "save_only_failed"
				break
			_print_telemetry("cut", _tick)
			_write_cut_tick()
			print("[Probe] saved at tick %d and exiting for the cross-process test" % _tick)
			_flush_trace()
			_close_detail()
			quit(0)
			return
		if not _resumed and _save_when == "natural" and not _adaptive_saved:
			var min_tick: int = int(ceil(_save_min_at * float(_ticks_per_second)))
			if _tick >= min_tick and _natural_cut_ready(min_tick):
				if _fixture_kind == "" or _fixture_applied:
					if not _verify_fixture_target():
						_fixture_failed = true
						_end_reason = "fixture_failed"
						break
					_print_fixture_cut()
				var adaptive_pool = _main.runtime.bullet_pool if _main.runtime != null else null
				if adaptive_pool != null:
					print("[T21CUT] tick=%d bullets=%d next=%d recycled=%d expired=%d natural=1" % [
						_tick,
						adaptive_pool.get_active_count(),
						adaptive_pool.next_spawn_serial,
						adaptive_pool.recycled_bullets_total,
						adaptive_pool.expired_bullets_total,
					])
				var adaptive_saved: Dictionary = _main._save_game_progress()
				_adaptive_saved = true
				_resumed = true
				if not bool(adaptive_saved.get("ok", false)):
					_end_reason = "adaptive_save_failed"
					break
				_print_telemetry("cut", _tick)
				_write_cut_tick()
				print("[Probe] saved natural cut at tick %d and exiting" % _tick)
				_flush_trace()
				_close_detail()
				quit(0)
				return
		if not _resumed and _save_resume_at > 0.0 and _tick >= resume_tick:
			var cut_pool = _main.runtime.bullet_pool if _main.runtime != null else null
			if cut_pool != null:
				print("[T21CUT] tick=%d bullets=%d next=%d recycled=%d expired=%d" % [
					_tick,
					cut_pool.get_active_count(),
					cut_pool.next_spawn_serial,
					cut_pool.recycled_bullets_total,
					cut_pool.expired_bullets_total,
				])
			var saved: Dictionary = _main._save_game_progress()
			if not bool(saved.get("ok", false)):
				_end_reason = "resume_save_failed"
				break
			_print_telemetry("cut", _tick)
			_main._save_and_exit_to_menu()
			_main._continue_saved_game()
			_print_telemetry("cut_in_process_restore", _tick)
			# 屏障在 _restore_bullet_states 里已同步激活，这里只需等它解除。
			var guard: int = 0
			while _main.has_method("is_simulation_frozen") and bool(_main.is_simulation_frozen()) and guard < 600:
				await physics_frame
				guard += 1
			if _main.runtime != null and _main.runtime.bullet_pool != null:
				var restored_pool = _main.runtime.bullet_pool
				print("[T21RS] tick=%d bullets=%d next=%d batches=%d created=%d recycled=%d expired=%d" % [
					_tick,
					restored_pool.get_active_count(),
					restored_pool.next_spawn_serial,
					_main.restore_batches_completed,
					_main.restore_bullets_created,
					restored_pool.recycled_bullets_total,
					restored_pool.expired_bullets_total,
				])
			_resumed = true
		var in_window: bool = (_tick >= 295 and _tick <= 305) or (_detail_from >= 0 and _tick >= _detail_from and _tick <= _detail_to)
		if _main.runtime != null and _main.runtime.bullet_pool != null and in_window:
			var pool = _main.runtime.bullet_pool
			var first_serial: int = -1
			if pool.step_order.size() > 0 and pool.step_order[0] != null and is_instance_valid(pool.step_order[0]):
				first_serial = int(pool.step_order[0].spawn_serial)
			var ec = _main.runtime.event_controller
			var presenting: String = "n/a"
			var pending_text: String = "n/a"
			var cast_left: String = "n/a"
			if ec != null and is_instance_valid(ec):
				presenting = str(ec.is_presenting_event)
				pending_text = "%d:%s" % [int(ec._pending_payload.get("faction_id", -1)), str(ec._pending_payload.get("final_effect", ""))]
				cast_left = var_to_bytes(float(ec._presentation_time_left)).hex_encode()
			print("[T21R] tick=%d elapsed=%s frozen=%s bullets=%d slots=%d step_calls=%d next=%d first_serial=%d presenting=%s pending=%s cast_left=%s" % [
				_tick,
				var_to_bytes(float(_main.game_elapsed_time)).hex_encode(),
				str(_main.is_simulation_frozen()),
				_main.runtime.bullet_pool.get_active_count(),
				pool.step_order.size(),
				pool.step_calls,
				pool.next_spawn_serial,
				first_serial,
				presenting,
				pending_text,
				cast_left,
			])
		_record_tick()
		if _main.is_game_over:
			_end_reason = "game_over"
			break
	if _end_reason == "unknown":
		_end_reason = "time_cap"


func _assert_bullet_sets_match(pool_obj, ordered_bullets: Array) -> void:
	# 完整性：step_order 与 active_bullets 必须覆盖同一批活弹，长度、序号唯一、
	# 节点身份都要对得上。集合去重会掩盖“同一发弹在推进列表里出现两次”。
	var active_bullets: Array = []
	for candidate in pool_obj.get_active_bullets():
		if candidate != null and is_instance_valid(candidate) and candidate.is_active:
			active_bullets.append(candidate)
	var step_live: Array = []
	for candidate in ordered_bullets:
		if candidate != null and is_instance_valid(candidate) and candidate.is_active:
			step_live.append(candidate)
	var ok: bool = active_bullets.size() == step_live.size()
	var step_ids: Dictionary = {}
	var step_serials: Dictionary = {}
	if ok:
		for candidate in step_live:
			var instance_id: int = candidate.get_instance_id()
			var serial: int = int(candidate.spawn_serial)
			if step_ids.has(instance_id) or step_serials.has(serial):
				ok = false
				break
			step_ids[instance_id] = true
			step_serials[serial] = true
	var active_ids: Dictionary = {}
	var active_serials: Dictionary = {}
	if ok:
		for candidate in active_bullets:
			var instance_id: int = candidate.get_instance_id()
			var serial: int = int(candidate.spawn_serial)
			if active_ids.has(instance_id) or active_serials.has(serial) or not step_ids.has(instance_id):
				ok = false
				break
			active_ids[instance_id] = true
			active_serials[serial] = true
	if ok:
		for instance_id in step_ids.keys():
			if not active_ids.has(instance_id):
				ok = false
				break
	if ok:
		for serial in step_serials.keys():
			if not active_serials.has(serial):
				ok = false
				break
	if ok:
		return
	_bullet_set_mismatches += 1
	if _bullet_set_mismatches <= 5:
		print("[T21X] bullet set mismatch tick=%d step=%d active=%d unique_step_serials=%d unique_active_serials=%d" % [
			_tick, step_live.size(), active_bullets.size(), step_serials.size(), active_serials.size()
		])


func _hook_event_probe() -> void:
	if _main == null or _main.runtime == null:
		return
	var controller = _main.runtime.event_controller
	if controller == null or not is_instance_valid(controller):
		return
	if controller.event_round_started.is_connected(_on_probe_event_started):
		return
	controller.event_round_started.connect(_on_probe_event_started)
	controller.event_round_finished.connect(_on_probe_event_finished)


func _on_probe_event_started(payload: Dictionary) -> void:
	var sequence: Array = []
	for effect_name in payload.get("effect_sequence", []):
		sequence.append(str(effect_name))
	print("[T21EV] start tick=%d faction=%d effect=%s seq=%s" % [
		_tick,
		int(payload.get("faction_id", -1)),
		str(payload.get("final_effect", "")),
		JSON.stringify(sequence),
	])


func _on_probe_event_finished(payload: Dictionary) -> void:
	print("[T21EV] finish tick=%d faction=%d effect=%s" % [
		_tick,
		int(payload.get("faction_id", -1)),
		str(payload.get("final_effect", "")),
	])


func _record_tick() -> void:
	if _trace_file == null:
		return
	var state: Dictionary = _sim_state()
	# perf columns (proc/phys) are recorded but never hashed into sim_hash
	_trace_lines.append("%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d" % [
		_tick,
		int(state["sim_hash"]),
		int(state["owners_h"]),
		int(state["turret_h"]),
		int(state["chamber_h"]),
		int(state["bullet_h"]),
		int(state["event_h"]),
		int(state["bullets"]),
		int(state["leader"]),
		int(state["health_total"]),
		_probe.process_calls,
		_probe.physics_calls,
		# Measured FPS is a wall-clock value, never simulation state. It is logged
		# only to correlate divergence with the FPS-gated code paths in Turret.
		floori(Engine.get_frames_per_second())
	])

	_track_milestones(state)
	_write_detail(state)
	if _trace_lines.size() >= TRACE_FLUSH_EVERY:
		_flush_trace()


# Simulation-only state. Nothing here may depend on frame rate or rendering.
func _sim_state() -> Dictionary:
	var owners_hash: int = _owners_hash()
	var bullets: Array = []
	var health_total: int = 0
	var destroyed_count: int = 0
	var turret_sig: Array = []
	var turret_rules: Array = []
	var is_multi: bool = bool(_main.runtime.multi_turret_lab)
	var turret_source: Dictionary = _main.runtime.combat_turrets if is_multi else _main.runtime.turrets
	var turret_ids: Array = turret_source.keys()
	turret_ids.sort()

	for raw_id in turret_ids:
		var entity_id: int = int(raw_id)
		var turret = turret_source[raw_id]
		if turret == null or not is_instance_valid(turret):
			turret_sig.append("%d:gone" % entity_id)
			continue
		var health: int = int(turret.health)
		var destroyed: bool = bool(turret.is_destroyed)
		health_total += health
		if destroyed:
			destroyed_count += 1
		# burst_timer / burst_index are simulation state: they decide WHEN the next
		# shot leaves, so leaving them out of the digest delays divergence reports
		# by a tick and hides the real cause.
		if is_multi:
			# Entity IDs are authoritative in the multi/fortress world; include the
			# faction and stable entity ID so a swap cannot hide behind four reps.
			var local_position: Vector2 = _main.runtime.battlefield.to_local(turret.global_position) if _main.runtime.battlefield != null else turret.global_position
			turret_sig.append("e%d:f%d:%d:%d:%d:%.4f:%d:%.4f:%.4f" % [
				entity_id, int(turret.faction_id), health, 1 if destroyed else 0,
				int(turret.burst_remaining), float(turret.burst_timer), int(turret.burst_index),
				float(local_position.x), float(local_position.y)
			])
			turret_rules.append([entity_id, int(turret.faction_id), turret.sweep_phase, turret.rotation,
				turret.burst_total, turret.burst_origin_angle, turret.burst_timer, turret.burst_locked])
		else:
			turret_sig.append("%d:%d:%d:%d:%.4f:%d" % [
				entity_id, health, 1 if destroyed else 0,
				int(turret.burst_remaining),
				float(turret.burst_timer),
				int(turret.burst_index)
			])
			turret_rules.append([entity_id, turret.sweep_phase, turret.rotation, turret.burst_total,
				turret.burst_origin_angle, turret.burst_timer, turret.burst_locked])

	var chamber_sig: Array = []
	var chamber_rules: Array = []
	var chamber_ids: Array = _main.runtime.chambers.keys()
	chamber_ids.sort()
	for fid in chamber_ids:
		var chamber = _main.runtime.chambers[fid]
		if chamber == null or not is_instance_valid(chamber):
			chamber_sig.append("%d:gone" % int(fid))
			continue
		chamber_sig.append("%d:%d:%d:%d:%d:%d:%.2f" % [
			int(fid),
			int(chamber.pending_count),
			int(chamber.locked_remaining),
			1 if bool(chamber.is_locked) else 0,
			1 if bool(chamber.is_damaged) else 0,
			chamber.balls.size(),
			float(chamber.jammed_time_left)
		])
		chamber_rules.append([fid, chamber.jammed_time_left, chamber.chamber_state.queued_round_modifiers])
		for index in range(chamber.balls.size()):
			var ball = chamber.balls[index]
			if not is_instance_valid(ball):
				chamber_sig.append("%d:ball:%d:gone" % [fid, index])
				continue
			var stuck: Dictionary = chamber.stuck_states.get(ball.get_instance_id(), {})
			chamber_sig.append("%d:ball:%d:%s" % [fid, index, var_to_str([
				ball.position, ball.velocity, ball.radius, chamber.get_ball_stay_time(ball), stuck
			]).replace("\n", "")])

	var bullet_rules: Array[int] = []
	if _main.runtime.bullet_pool != null and is_instance_valid(_main.runtime.bullet_pool):
		# 按权威推进顺序取炮弹，不跟 swap-remove 的内部容器顺序。
		var ordered_bullets: Array = []
		var pool_obj = _main.runtime.bullet_pool
		if "step_order" in pool_obj:
			for candidate in pool_obj.step_order:
				if candidate != null and is_instance_valid(candidate) and candidate.is_active:
					ordered_bullets.append(candidate)
		else:
			ordered_bullets = pool_obj.get_active_bullets()
		for bullet in ordered_bullets:
			bullet_rules.append(hash([bullet.faction_id, int(bullet.spawn_serial), bullet.global_position, bullet.direction,
				bullet.age, bullet.speed, bullet.last_cell, bullet.turret_hit_check_timer]))
			bullets.append("%d:%d:%.2f:%.2f" % [
				int(bullet.faction_id),
				int(bullet.spawn_serial),
				float(bullet.global_position.x),
				float(bullet.global_position.y)
			])
		_assert_bullet_sets_match(pool_obj, ordered_bullets)
	bullets.sort()

	var event_sig: String = "none"
	var event_rules: Array = []
	var controller = _main.runtime.event_controller
	if controller != null and is_instance_valid(controller):
		event_sig = "%d:%.3f:%d:%s:%d:%d" % [
			1 if bool(controller.event_roulette_enabled) else 0,
			float(controller.next_event_time_left),
			int(controller.last_event_faction),
			str(controller.last_event_effect),
			int(controller.reroll_count),
			1 if bool(controller.is_presenting_event) else 0
		]

		var pending: Dictionary = controller._pending_payload
		event_rules = [
			controller.next_event_time_left, controller._presentation_time_left,
			pending.get("faction_id", -1), pending.get("final_effect", ""), pending.get("effect_sequence", [])
		]

	var turret_h: int = hash([turret_sig, turret_rules])
	var chamber_h: int = hash([chamber_sig, chamber_rules])
	var bullet_h: int = hash(bullet_rules)
	var event_h: int = hash([event_sig, event_rules])
	var wall_h: int = 0
	var wall_sig: Array = []
	if _main.runtime.battlefield != null and _main.runtime.battlefield.fortress != null:
		wall_sig = [
			_main.runtime.battlefield.fortress.export_specs(),
			_main.runtime.battlefield.fortress.export_wall_health(),
		]
		wall_h = hash(wall_sig)
	var payload: Array = [
		owners_hash, turret_h, chamber_h, bullet_h, event_h,
		_main.game_elapsed_time, _main.win_check_timer, _main.is_game_over,
		_main.runtime.match_random.simulation_states(),
		int(_main.runtime.bullet_pool.next_spawn_serial) if _main.runtime.bullet_pool != null and is_instance_valid(_main.runtime.bullet_pool) else -1
	]
	if _main.runtime.battlefield != null and _main.runtime.battlefield.fortress != null:
		payload.append(wall_h)
	if is_multi:
		var rep_ids: Dictionary = {}
		for faction_id in range(4):
			rep_ids[faction_id] = int(_main.runtime.turret_roster.id_of(_main.runtime.turrets.get(faction_id)))
		var linked_ids: Dictionary = {}
		for faction_id in _main.runtime.chambers.keys():
			var chamber = _main.runtime.chambers[faction_id]
			var linked_id: int = 0
			if chamber != null and is_instance_valid(chamber) and chamber.linked_turret != null and is_instance_valid(chamber.linked_turret):
				linked_id = int(_main.runtime.turret_roster.id_of(chamber.linked_turret))
			linked_ids[int(faction_id)] = linked_id
		payload.append([
			int(_main.runtime.turret_roster.next_id()),
			_canonical_id_map(rep_ids),
			_canonical_id_map(_main.runtime.selected_next_turret),
			_canonical_id_map(_main.runtime.last_dispatched_turret),
			_canonical_id_map(linked_ids),
		])
	if _main.runtime.reserve_lab and _main.runtime.reserve_economy != null:
		payload.append([
			_main.runtime.reserve_economy.export_state(),
			_main.runtime.reserve_gates.duplicate(),
		])
	if _main.runtime.development_lab and _main.runtime.development != null:
		# G4-D: modes, both balances, auxiliary ids and the blast RNG state are
		# part of the simulated state; the resume trace must match all of them.
		payload.append(_main.runtime.development.export_state())
	var normal_time_limit: float = float(GameConfig.get_time_limit_minutes() * 60)
	if not is_equal_approx(GameConfig.get_time_limit_seconds(), normal_time_limit):
		payload.append(float(GameConfig.get_time_limit_seconds()))
	return {
		"sim_hash": hash(payload),
		"owners_h": owners_hash,
		"turret_h": turret_h,
		"chamber_h": chamber_h,
		"bullet_h": bullet_h,
		"event_h": event_h,
		"wall_h": wall_h,
		"owners_hash": owners_hash,
		"bullets": bullets.size(),
		"health_total": health_total,
		"destroyed": destroyed_count,
		"leader": _leader_of(),
		"turret_sig": turret_sig,
		"chamber_sig": chamber_sig,
		"bullet_sig": bullets,
		"wall_sig": wall_sig,
	}


func _owners_hash() -> int:
	var battlefield = _main.runtime.battlefield
	if battlefield == null:
		return 0
	return int(hash(battlefield.owners))


func _canonical_id_map(raw: Dictionary) -> Dictionary:
	# JSON does not promise key order, and Dictionary hashing is order-sensitive.
	# The digest must depend on faction->entity content only, not insertion order.
	var keys: Array = raw.keys()
	keys.sort()
	var out: Dictionary = {}
	for key in keys:
		out[int(key)] = int(raw[key])
	return out


func _health_total_now() -> int:
	var total: int = 0
	var source: Dictionary = _main.runtime.combat_turrets if _main.runtime.multi_turret_lab else _main.runtime.turrets
	for key in source.keys():
		var turret = source[key]
		if turret != null and is_instance_valid(turret):
			total += int(turret.health)
	return total


func _leader_of() -> int:
	var battlefield = _main.runtime.battlefield
	if battlefield == null:
		return -1
	var counts = battlefield.owner_counts
	if not (counts is Dictionary):
		return -1
	var best_fid: int = -1
	var best_value: int = -1
	var tied: bool = false
	for fid in counts.keys():
		var value: int = int(counts[fid])
		if value > best_value:
			best_value = value
			best_fid = int(fid)
			tied = false
		elif value == best_value:
			tied = true
	return -1 if tied else best_fid


func _track_milestones(state: Dictionary) -> void:
	if _first_bullet_tick < 0 and int(state["bullets"]) > 0:
		_first_bullet_tick = _tick
	if _first_cell_change_tick < 0 and int(state["owners_hash"]) != _initial_owners_hash:
		_first_cell_change_tick = _tick
	if _first_destroy_tick < 0 and int(state["destroyed"]) > 0:
		_first_destroy_tick = _tick
	if _first_health_drop_tick < 0 and _initial_health_total >= 0:
		if int(state["health_total"]) < _initial_health_total:
			_first_health_drop_tick = _tick

	var leader: int = int(state["leader"])
	if leader >= 0 and _last_leader >= 0 and leader != _last_leader:
		_lead_changes += 1
	if leader >= 0:
		_last_leader = leader

	var controller = _main.runtime.event_controller
	if controller != null and is_instance_valid(controller):
		if _first_event_start_tick < 0 and bool(controller.is_presenting_event):
			_first_event_start_tick = _tick
		var effect: String = str(controller.last_event_effect)
		if effect != "" and effect != _last_event_effect:
			if _first_event_apply_tick < 0:
				_first_event_apply_tick = _tick
			_last_event_effect = effect


func _assert_config() -> bool:
	var failures: Array[String] = []

	if GameConfig.get_quality_name() != GameConfig.QUALITY_MEDIUM:
		failures.append("quality=%s want=%s" % [GameConfig.get_quality_name(), GameConfig.QUALITY_MEDIUM])
	if GameConfig.get_game_mode_name() != GameConfig.GAME_MODE_BASIC:
		failures.append("mode=%s want=%s" % [GameConfig.get_game_mode_name(), GameConfig.GAME_MODE_BASIC])
	if int(_main.runtime.battlefield.grid_size) != GRID_SIZE:
		failures.append("grid=%d want=%d" % [int(_main.runtime.battlefield.grid_size), GRID_SIZE])
	if _main.runtime.turrets.size() != 4:
		failures.append("turrets=%d want=4" % _main.runtime.turrets.size())
	if _main.runtime.chambers.size() != 4:
		failures.append("chambers=%d want=4" % _main.runtime.chambers.size())
	if _env_int("BALLWAR_RESERVE_LAB", 0) == 1:
		if not bool(_main.runtime.reserve_lab) or _main.runtime.reserve_economy == null:
			failures.append("reserve economy missing")
	var construction_lab: bool = _env_int("BALLWAR_CONSTRUCTION_LAB", 0) == 1
	var development_lab: bool = _env_int("BALLWAR_DEVELOPMENT_LAB", 0) == 1 or _env_int("BALLWAR_AI_LAB", 0) == 1
	if development_lab:
		if not bool(_main.runtime.development_lab) or _main.runtime.development == null:
			failures.append("development account missing")
		if _main.runtime.combat_turrets.size() < 4 or _main.runtime.combat_turrets.size() > 8:
			failures.append("development combat_turrets=%d want 4..8" % _main.runtime.combat_turrets.size())
	elif construction_lab:
		if not bool(_main.runtime.construction_lab) or _main.runtime.construction == null:
			failures.append("construction account missing")
		if _main.runtime.combat_turrets.size() < 4 or _main.runtime.combat_turrets.size() > 8:
			failures.append("construction combat_turrets=%d want 4..8" % _main.runtime.combat_turrets.size())
	elif _entity_mode in ["multi", "fortress_multi"]:
		if _main.runtime.combat_turrets.size() != 8:
			failures.append("combat_turrets=%d want=8" % _main.runtime.combat_turrets.size())
	elif _entity_mode == "facility":
		if _main.runtime.combat_turrets.size() != 6:
			failures.append("facility combat_turrets=%d want=6" % _main.runtime.combat_turrets.size())
	elif not _main.runtime.combat_turrets.is_empty():
		failures.append("classic/fortress has combat_turrets=%d" % _main.runtime.combat_turrets.size())
	if _entity_mode in ["fortress", "fortress_multi"]:
		if _main.runtime.battlefield == null or _main.runtime.battlefield.fortress == null:
			failures.append("fortress terrain missing")
	else:
		if _main.runtime.battlefield != null and _main.runtime.battlefield.fortress != null:
			failures.append("unexpected fortress terrain")
	if int(_main.selected_grid_size) != GRID_SIZE:
		failures.append("selected_grid_size=%d (menu prefs leaked?)" % int(_main.selected_grid_size))

	if failures.is_empty():
		print("[Probe] CONFIG_OK quality=%s mode=%s grid=%d palette=%s" % [
			GameConfig.get_quality_name(), GameConfig.get_game_mode_name(),
			int(_main.runtime.battlefield.grid_size), GameConfig.get_palette_name()
		])
		return true

	for item in failures:
		print("[Probe] CONFIG_MISMATCH %s" % item)
	return false


func _write_trace_header() -> void:
	if _trace_file == null:
		return
	_trace_file.store_line("# tick\tsim_hash\towners_h\tturret_h\tchamber_h\tbullet_h\tevent_h\tbullets\tleader\thealth_total\tproc\tphys\tfps\n# NOTE: proc/phys/fps are perf columns. sim_hash is computed WITHOUT them.")


func _open_detail_window() -> void:
	_detail_from = _env_int("BALLWAR_DETAIL_FROM", -1)
	_detail_to = _env_int("BALLWAR_DETAIL_TO", _detail_from)
	if _detail_from < 0:
		return
	var path: String = "user://detail_%s.tsv" % _label
	_detail_file = FileAccess.open(path, FileAccess.WRITE)
	if _detail_file == null:
		print("[Probe] WARN: cannot open detail file %s" % path)
		_detail_from = -1
		return
	_detail_file.store_line("# tick\tkind\tsignature")
	print("[Probe] detail window = %d..%d -> %s" % [
		_detail_from, _detail_to, ProjectSettings.globalize_path(path)
	])


func _write_detail(state: Dictionary) -> void:
	if _detail_file == null:
		return
	if _tick < _detail_from or _tick > _detail_to:
		return
	for sig in state["turret_sig"]:
		_detail_file.store_line("%d\tturret\t%s" % [_tick, str(sig)])
	for fid in _main.runtime.turrets.keys():
		var turret = _main.runtime.turrets[fid]
		if turret == null or not is_instance_valid(turret):
			continue
		_detail_file.store_line("%d\tturret_extra\tfid:%d rem:%d total:%d idx:%d timer:%.17f prog:%.17f last:%d locked:%d" % [
			_tick, int(fid), int(turret.burst_remaining), int(turret.burst_total),
			int(turret.burst_index), float(turret.burst_timer),
			float(turret.burst_progress_emit_timer), int(turret.burst_last_reported_remaining),
			1 if bool(turret.burst_locked) else 0,
		])
	if OS.get_environment("BALLWAR_T21_TRACE") == "1":
		for fid in _main.runtime.turrets.keys():
			var turret = _main.runtime.turrets[fid]
			if turret == null or not is_instance_valid(turret):
				continue
			print("[T21T] tick=%d fid=%d timer=%s sweep=%s rot=%s origin=%s" % [
				_tick, int(fid),
				var_to_bytes(float(turret.burst_timer)).hex_encode(),
				var_to_bytes(float(turret.sweep_phase)).hex_encode(),
				var_to_bytes(float(turret.rotation)).hex_encode(),
				var_to_bytes(float(turret.burst_origin_angle)).hex_encode(),
			])
	for sig in state["chamber_sig"]:
		_detail_file.store_line("%d\tchamber\t%s" % [_tick, str(sig)])
	for fid in _main.runtime.chambers.keys():
		var chamber = _main.runtime.chambers[fid]
		if chamber == null or not is_instance_valid(chamber):
			continue
		var release_index: int = chamber.balls.find(chamber.release_ball) if chamber.release_ball != null else -1
		_detail_file.store_line("%d\tchamber_extra\tfid:%d pending:%d lockrem:%d locked:%d damaged:%d jam:%.17f balls:%d release:%d queued:%d state_pending:%d state_lockrem:%d state_locked:%d state_jam:%.17f" % [
			_tick, int(fid), int(chamber.pending_count), int(chamber.locked_remaining),
			1 if bool(chamber.is_locked) else 0, 1 if bool(chamber.is_damaged) else 0,
			float(chamber.jammed_time_left), chamber.balls.size(), release_index,
			chamber.chamber_state.queued_round_modifiers.size(),
			int(chamber.chamber_state.pending_count), int(chamber.chamber_state.locked_remaining),
			1 if bool(chamber.chamber_state.is_locked) else 0, float(chamber.chamber_state.jammed_time_left),
		])
	if OS.get_environment("BALLWAR_T21_TRACE") == "1":
		for fid in _main.runtime.chambers.keys():
			var chamber = _main.runtime.chambers[fid]
			if chamber == null or not is_instance_valid(chamber):
				continue
			for index in range(chamber.balls.size()):
				var ball = chamber.balls[index]
				if not is_instance_valid(ball):
					continue
				print("[T21C] tick=%d fid=%d ball=%d bits=%s" % [
					_tick, int(fid), index,
					var_to_bytes(float(chamber.get_ball_stay_time(ball))).hex_encode(),
				])
	for sig in state["bullet_sig"]:
		_detail_file.store_line("%d\tbullet\t%s" % [_tick, str(sig)])
	if OS.get_environment("BALLWAR_T21_TRACE") == "1":
		for bullet in _main.runtime.bullet_pool.get_active_bullets():
			if bullet == null or not is_instance_valid(bullet):
				continue
			print("[T21B] tick=%d fid=%d age=%s speed=%s pos=%s dir=%s last=%s hit=%s" % [
				_tick, int(bullet.faction_id),
				var_to_bytes(float(bullet.age)).hex_encode(),
				var_to_bytes(float(bullet.speed)).hex_encode(),
				var_to_bytes(bullet.global_position).hex_encode(),
				var_to_bytes(bullet.direction).hex_encode(),
				str(bullet.last_cell),
				var_to_bytes(float(bullet.turret_hit_check_timer)).hex_encode(),
			])
	_detail_file.store_line("%d\tevent\t%s" % [_tick, _event_sig_now()])
	_detail_file.store_line("%d\tqueue\t%d" % [_tick, _total_burst_queue()])
	if OS.get_environment("BALLWAR_T21_TRACE") == "1":
		print("[T21S] tick=%d elapsed=%s win=%s rng=%s" % [
			_tick,
			var_to_bytes(float(_main.game_elapsed_time)).hex_encode(),
			var_to_bytes(float(_main.win_check_timer)).hex_encode(),
			str(_main.runtime.match_random.simulation_states()),
		])


# Sum of burst_remaining across all turrets. This is the value Turret reads via
# _current_total_queue() to pick both the shot budget and the interval multiplier.
func _total_burst_queue() -> int:
	var total: int = 0
	for fid in _main.runtime.turrets.keys():
		var turret = _main.runtime.turrets[fid]
		if turret != null and is_instance_valid(turret):
			total += int(turret.burst_remaining)
	return total


func _event_sig_now() -> String:
	var controller = _main.runtime.event_controller
	if controller == null or not is_instance_valid(controller):
		return "none"
	return "%d:%.3f:%d:%s:%d:%d" % [
		1 if bool(controller.event_roulette_enabled) else 0,
		float(controller.next_event_time_left),
		int(controller.last_event_faction),
		str(controller.last_event_effect),
		int(controller.reroll_count),
		1 if bool(controller.is_presenting_event) else 0
	]


func _flush_trace() -> void:
	if _trace_file == null or _trace_lines.is_empty():
		return
	for line in _trace_lines:
		_trace_file.store_line(line)
	_trace_lines.clear()
	_trace_file.flush()


func _close_detail() -> void:
	if _detail_file == null:
		return
	_detail_file.flush()
	_detail_file.close()
	_detail_file = null


func _print_summary() -> void:
	print("[Probe] ---- summary ----")
	print("  label            = %s" % _label)
	print("  seed             = %d" % _seed_used)
	print("  ticks            = %d (%.2fs sim)" % [_tick, float(_tick) / float(_ticks_per_second)])
	print("  end_reason       = %s" % _end_reason)
	print("  trace_file       = %s" % ProjectSettings.globalize_path(_trace_path))
	print("  first_bullet     = %s" % _tick_text(_first_bullet_tick))
	print("  first_cell_change= %s" % _tick_text(_first_cell_change_tick))
	print("  first_health_drop= %s" % _tick_text(_first_health_drop_tick))
	print("  first_destroy    = %s" % _tick_text(_first_destroy_tick))
	print("  first_event_start= %s" % _tick_text(_first_event_start_tick))
	print("  first_event_apply= %s" % _tick_text(_first_event_apply_tick))
	print("  lead_changes     = %d" % _lead_changes)
	if _main.runtime.reserve_lab and _main.runtime.reserve_economy != null:
		print("  reserve          = %s" % str(_main.runtime.reserve_economy.export_state()))
		print("  reserve_gates    = %s" % str(_main.runtime.reserve_gates))
	if _entity_mode == "facility" and _main != null and is_instance_valid(_main) and _main.runtime != null:
		var facility_state: Array = []
		for entity_id in _main.runtime.combat_turrets:
			var facility_turret = _main.runtime.combat_turrets[entity_id]
			if facility_turret != null and is_instance_valid(facility_turret) and facility_turret.facility:
				facility_state.append("%d:faction=%d:hp=%d" % [
					int(entity_id), int(facility_turret.faction_id), int(facility_turret.health)
				])
		print("  facilities       = %s" % str(facility_state))
	# Perf is reported separately and never feeds the simulation digest.
	print("[Probe] ---- clocks (perf, not state) ----")
	print("  process_calls    = %d" % _probe.process_calls)
	print("  physics_calls    = %d" % _probe.physics_calls)
	print("  ratio p/physics  = %.3f" % (float(_probe.process_calls) / maxf(1.0, float(_probe.physics_calls))))
	print("  process delta    = sum %.3f min %.5f max %.5f" % [
		_probe.process_delta_sum, _probe.process_delta_min, _probe.process_delta_max
	])
	print("  physics delta    = sum %.3f min %.5f max %.5f" % [
		_probe.physics_delta_sum, _probe.physics_delta_min, _probe.physics_delta_max
	])
	print("[Probe] ---- end ----")


func _tick_text(tick: int) -> String:
	if tick < 0:
		return "none"
	return "tick %d (%.2fs)" % [tick, float(tick) / float(_ticks_per_second)]


func _env_string(key: String, fallback: String) -> String:
	var raw: String = OS.get_environment(key)
	return fallback if raw == "" else raw


func _env_int(key: String, fallback: int) -> int:
	var raw: String = OS.get_environment(key)
	return int(raw) if raw.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var raw: String = OS.get_environment(key)
	return float(raw) if raw.is_valid_float() else fallback
