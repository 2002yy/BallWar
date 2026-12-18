extends SceneTree

# Real viewport recording. Run with --fixed-fps 30 --write-movie ...avi
# and -- <scene>. Only "plain" and "long" are unfunded spectate games.
const AI = FactionAIState.Controller.AI
const HUMAN = FactionAIState.Controller.HUMAN
const SEED = 20505
const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
var _main
var scenario: String
var frame_folder := OS.get_environment("BALLWAR_FRAMES")
var written := 0


# Godot Movie Maker can crop a wide window to the project base width. This
# alternative captures the entire root texture, once per rendered frame.
func _record() -> void:
	var frame := root.get_texture().get_image()
	if frame.save_jpg(frame_folder.path_join("%05d.jpg" % written), 0.96) != OK:
		push_error("Could not write frame")
		quit(2)
	written += 1


func _initialize() -> void:
	call_deferred("_run")

func _config(map_id: String, play_mode: String = "command", human: int = 0) -> Dictionary:
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for f in range(fc):
		var kind: int = int(FactionAIState.Controller.AI)
		if play_mode == "command" and f == human:
			kind = int(FactionAIState.Controller.HUMAN)
		controllers.append(kind)
		personalities.append(f % 4)
	return FormalMatchConfigScript.make(
		play_mode, human if play_mode == "command" else -1, controllers, personalities, SEED,
		MapRules.default_grid_size(map_id), "elimination", 15, 0,
		int(FactionAIState.PROFILE_VERSION), 5, true, map_id, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_CLASSIC, FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, 1
	)


func _run() -> void:
	if OS.get_cmdline_user_args().is_empty():
		quit(1)
		return
	scenario = OS.get_cmdline_user_args()[0]
	_main = MAIN_SCENE.instantiate()
	root.add_child(_main)
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	var maps = {"octagon": MapRules.OCTAGON_8, "cross": MapRules.STRATEGIC_CROSSROADS,
		"facility": MapRules.BORDER_FACILITY, "citadel": MapRules.CENTRAL_CITADEL, "four": MapRules.FOUR_NATIONS}
	var mode := "command" if scenario in ["four", "panel"] else "spectate"
	var config := _config(maps.get(scenario, MapRules.CLASSIC_PLAINS), mode)
	if scenario in ["w2", "w4"]:
		config["fire_aggregation_weight"] = 2 if scenario == "w2" else 4
	if not frame_folder.is_empty():
		if not DirAccess.dir_exists_absolute(frame_folder) or not DirAccess.get_files_at(frame_folder).is_empty():
			push_error("Provide an empty frame directory")
			quit(1)
			return
		RenderingServer.frame_post_draw.connect(_record)
	if FileAccess.file_exists(_main._get_save_path(5)) or not _main.start_formal_match(config):
		push_error("Cannot start or slot 5 in use. Run with isolated user data.")
		quit(1)
		return
	var rt = _main.runtime
	var field = rt.battlefield
	print("MOVIE ", scenario, " field=", field.global_position, " size=", field.grid_size * field.cell_size, " chamber=", rt.chambers[0].global_position)
	var peak := 0
	var peak_particles := 0
	var end_count := 0
	for frame in range(3660 if scenario == "long" else 540):
		if "battle_fx" in _main and is_instance_valid(_main.battle_fx):
			var fx = _main.battle_fx
			peak = maxi(peak, fx.high_water)
			peak_particles = maxi(peak_particles, fx.particles)
			end_count = fx.effects.size()
		if frame % 30 == 0:
			print("FRAME ", frame, " tick=", _main.match_tick, " bullets=", rt.bullet_pool.get_active_count(), " over=", _main.is_game_over)
		if not _main.is_game_over:
			_cue(frame, rt, field)
		if OS.get_environment("BALLWAR_HIDE_DISPATCH") == "1" and not _main.is_game_over:
			var holder = _main._hud_ref("opening_banner")
			if is_instance_valid(holder):
				holder.hide()
		await process_frame
	if not frame_folder.is_empty():
		RenderingServer.frame_post_draw.disconnect(_record)
		print("full frames ", written)
	print("FX peak=", peak, " particles=", peak_particles, " remaining=", end_count)
	_main._cleanup_game_layer()
	_main.queue_free()
	await process_frame
	quit(0)


func _cue(frame: int, rt, field) -> void:
	var fs = rt.fire_system
	var actor := HUMAN if scenario == "four" else AI
	var dev = rt.development
	if scenario == "panel":
		var panel = _main._player_command_panel
		if frame == 20 and panel.is_compact_layout():
			panel._on_expand_pressed()
		if frame in [130, 230, 440]:
			panel._on_tab_pressed({130: "military", 230: "diplomacy", 440: "develop"}[frame])
		return
	if scenario in ["plain", "long"]:
		return
	if scenario == "chamber":
		if frame == 4:
			for i in 6:
				rt.chambers[0].add_control_ball()
			fs.set_reserve_target(0, 0)
		if frame in [180, 330, 435]:
			var mode = {180: DevelopmentState.Mode.RESERVE, 330: DevelopmentState.Mode.CONSTRUCTION, 435: DevelopmentState.Mode.PRODUCTION}
			print("mode ", _main.set_development_mode(0, mode[frame], AI))
		return
	if frame == 8:
		dev.apply_initial_resources(0, {"materials": 220, "reserve": 260, "fire_inventory": 0})
		if scenario == "lens":
			print("lens ", _main.enable_gravity_lens_event(30, 150, 840))
			_main._install_gravity_hint()
	if scenario == "four":
		if frame == 45:
			_main.set_development_mode(0, DevelopmentState.Mode.CONSTRUCTION, actor)
			print("build ", _main._try_build_auxiliary(0, _main._find_default_construction_cell(0), actor))
		if frame in [112, 166]:
			_main.set_development_mode(0, DevelopmentState.Mode.CONSTRUCTION, actor)
			print("upgrade ", _main.upgrade_turret(rt.turret_roster.id_of(rt.turrets[0]), 0, actor))
		if frame == 200:
			for a in range(1, rt.faction_count):
				if _main.get_diplomacy_proposal_terms(a, 0).ok:
					print("proposal ", _main.propose_alliance(a, 0, AI))
					break
		if frame == 260:
			for a in range(1, rt.faction_count):
				if rt.diplomacy.pending_index(a, 0) >= 0:
					print("accept ", _main.respond_alliance(a, 0, true, actor))
		if frame == 315:
			_main.set_development_mode(0, DevelopmentState.Mode.RESERVE, actor)
			print("blast ", _main._buy_lucky_blast(0, actor))
	if scenario == "citadel" and frame == 61:
		print("gravity ", _main.activate_local_gravity(0, Vector2.ONE * field.grid_size * field.cell_size * 0.5, AI))
	if scenario == "facility" and frame == 64:
		for gun in rt.combat_turrets.values():
			if gun.is_neutral():
				gun.receive_projectile_hit(0, 1, _main.match_tick)
				print("facility captured ", gun.faction_id)
				break
	if frame == 26:
		for f in rt.faction_count:
			fs.set_reserve_target(f, 1024)
			fs.grant_initial_inventory(f, 900 if scenario == "octagon" else 420)
	if frame == 90 or (scenario == "four" and frame == 371):
		for f in rt.faction_count:
			if scenario == "four" and frame == 90:
				continue
			print("flood ", f, " ", _main._request_fire_flood(f, actor if f == 0 else AI))
	if frame == 255:
		for f in rt.faction_count:
			fs.set_reserve_target(f, 0)
	if scenario in ["end", "citadel"] and frame in [156, 270, 390]:
		var faction: int = {156: 1, 270: 2, 390: 3}[frame]
		if scenario == "end" or faction == 1:
			for id in rt.turret_roster.live_ids(faction):
				rt.turret_roster.entity(id).take_damage(99999)
	if scenario == "citadel" and frame == 112:
		rt.turrets[1].take_damage(int(rt.turrets[1].max_health * 0.78))
