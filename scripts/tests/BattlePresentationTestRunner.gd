extends SceneTree

const Main = preload("res://scripts/Main.gd")
const Config = preload("res://scripts/FormalMatchConfig.gd")
const Saves = preload("res://scripts/SaveFlowController.gd")
const Art = preload("res://scripts/render/ArtStyle.gd")
const HUMAN = FactionAIState.Controller.HUMAN
var t := TestAssert.new()
var shots := 0
var invalid_shots := 0
var pegs := 0
var seen_waves := {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.max_physics_steps_per_frame = 1
	var on := await _play(true)
	var off := await _play(false)
	t.that(not on.is_empty() and on.size() == off.size(), "both runs completed")
	# Existing SaveGameCodec also stores sampled visual history. Its length
	# and sampling interval depend on FPS. Compare actual trajectories for
	# every physics tick instead. Only this legacy drawing cache is excluded.
	var differences := 0
	for i in mini(on.get("bullets", []).size(), off.get("bullets", []).size()):
		var a: Array = on.bullets[i].trail_points
		var b: Array = off.bullets[i].trail_points
		if a != b:
			differences += 1
		on.bullets[i].erase("trail_points")
		off.bullets[i].erase("trail_points")
	print("Visual sample differences: ", differences)
	for key in on:
		t.that(on[key] == off.get(key), "same authoritative state: %s" % key)
	t.gt(pegs, 0, "actual pin contacts reported")
	t.gt(shots, 0, "successful spawns reported")
	t.eq(invalid_shots, 0, "shot origins and weights match pool")
	t.eq(seen_waves.size(), 4, "all four flood sweeps")
	t.report("BattlePresentationTest")
	quit(0 if t.failures.is_empty() else 1)


func _check_origin(gun, p: Vector2, dir: Vector2, weight: int, wave: int) -> void:
	shots += 1
	var active: Array = gun.bullet_container.active_bullets
	var shell = active.back()
	# Check independently that only the overhanging part of a square-board
	# muzzle was clipped. The presentation event must still match the pool.
	var field: Battlefield = gun.battlefield
	var expected: Vector2 = gun.global_position + dir * (GameConfig.TURRET_RADIUS + 17.0)
	if field.shape_id == "":
		var local := field.to_local(expected)
		var side := field.map_pixel_size()
		expected = field.to_global(Vector2(clampf(local.x, 0, side), clampf(local.y, 0, side)))
	if not shell.global_position.is_equal_approx(p) or weight != shell.fire_weight \
			or not expected.is_equal_approx(p) or not shell.direction.is_equal_approx(dir):
		invalid_shots += 1
	if wave >= 0:
		seen_waves[wave] = true


func _play(enabled: bool) -> Dictionary:
	var m = Main.new()
	m.battle_fx_enabled = enabled
	m.selected_save_slot = 5
	m.match_seed = 20505
	root.add_child(m)
	await process_frame
	var path: String = m._get_save_path(5)
	if FileAccess.file_exists(path):
		t.that(false, "requires an isolated user directory with empty slot 5")
		m.queue_free()
		return {}
	var config := Config.make("command", 0, [HUMAN, 2, 2, 2], [0, 1, 2, 3], 20505,
		40, "elimination", 15, 0, int(FactionAIState.PROFILE_VERSION), 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		Config.RULE_STANDARD, "", 0, 0, 0, 0)
	config["fire_aggregation_weight"] = 4
	t.that(m.start_formal_match(config), "formal match")
	await physics_frame
	await physics_frame
	t.eq(is_instance_valid(m.battle_fx), enabled, "effect binding follows switch")
	var bus = m.presentation_events
	if enabled:
		bus.shot.connect(_check_origin)
		bus.peg.connect(func(_f, _p): pegs += 1)
	var rt = m.runtime
	rt.development.apply_initial_resources(0, {"reserve": 240, "materials": 160, "fire_inventory": 0})
	rt.fire_system.grant_initial_inventory(0, 400)
	rt.fire_system.set_reserve_target(0, 256)
	t.that(m._request_fire_flood(0, HUMAN).ok, "actual flood")
	t.that(m.activate_local_gravity(0, Vector2.ONE * 250, HUMAN).ok, "actual gravity")
	rt.turrets[0].take_damage(int(rt.turrets[0].max_health * 0.8))
	var trace := []
	for i in 200:
		await physics_frame
		var frame := []
		for b in rt.bullet_pool.active_bullets:
			frame.append([b.spawn_serial, b.faction_id, b.global_position, b.direction, b.age,
				b.fire_weight, b.remaining_fire, b.last_cell, b.is_flood])
		trace.append([m.match_tick, frame])
	var audio = m.audio_manager
	t.gt(audio.play_counts().barrage,0,"successful flood is audible independently of graphics")
	t.eq(audio._pool.size(),audio.POOL_SIZE,"voice budget stays fixed")
	var result := {"trajectories": trace}
	t.that(m._save_game_progress().get("ok", false), "write real mid-match save")
	var payload: Dictionary = Saves._read_save_dictionary(path).get("data", {})
	t.that(not payload.is_empty(), "read save")
	for key in payload:
		result[str(key)] = payload[key]
	result["streams"] = rt.match_random.simulation_states()
	if enabled:
		var fx = m.battle_fx
		paused = true
		var before: float = fx.clock
		await process_frame
		await process_frame
		t.eq(fx.clock, before, "paused animation time")
		paused = false
		for i in 300:
			bus.captured.emit(Vector2i(i % 40, 1), 0)
		t.that(fx.effects.size() <= fx.MAX_TRANSIENTS, "bounded at saturation")
		fx._process(3.0)
		t.eq(fx.effects.size(), 0, "temporary ink reclaimed")
		t.eq(fx.get_child_count(), 0, "no particle nodes")
		var prefs: Dictionary = m.player_settings.duplicate()
		prefs.low_effect_mode = true
		m._on_player_settings_changed(prefs)
		t.that(Art.low_effect(), "player preference reaches battle renderer")
		bus.peg.emit(0, Vector2.ZERO)
		t.eq(fx.effects.size(), 0, "player preference suppresses contact dust")
		Art.set_low_effect(true)
		prefs.low_effect_mode = false
		m._on_player_settings_changed(prefs)
		t.that(Art.low_effect(), "player setting preserves capture override")
		bus.peg.emit(0, Vector2.ZERO)
		t.eq(fx.effects.size(), 0, "low effects skip contact dust")
		Art.set_low_effect(false)
		t.that(not Art.low_effect(), "restore normal effects")
		var previous: int = audio.play_counts().blast
		bus.blast.emit(Vector2i.ONE, 3, 0)
		t.eq(audio.play_counts().blast, previous+1, "territorial blast has its own sound")
		m._continue_saved_game()
		for i in 180:
			await physics_frame
			if not m.is_simulation_frozen() and is_instance_valid(m.battle_fx):
				break
		t.that(not is_instance_valid(fx), "restore drops old effects")
		t.that(is_instance_valid(m.battle_fx), "restore binds new canvas")
		if is_instance_valid(m.battle_fx):
			t.that(m.battle_fx.smoke.has(m.runtime.turrets[0]), "critical state restored")
			for e in m.battle_fx.effects:
				t.that(e.kind != &"blast" and e.kind != &"start", "no replay on load")
	else:
		m._continue_saved_game()
		for i in 180:
			await physics_frame
			if not m.is_simulation_frozen():
				break
	# Use the same restored tick boundary on both arms.
	for i in 180:
		if m.match_tick >= 235:
			break
		await physics_frame
	t.eq(m.match_tick, 235, "reached same restored tick")
	for f in [1, 2, 3]:
		for id in m.runtime.turret_roster.live_ids(f):
			m.runtime.turret_roster.entity(id).take_damage(99999)
	for i in 60:
		await physics_frame
		if m.is_game_over:
			break
	t.that(m.is_game_over, "elimination reaches result")
	result["final"] = [m.match_tick, m._hud_ref("winner_label").text, m.runtime.battlefield.owners.duplicate(true),
		m.runtime.match_random.simulation_states()]
	Saves._remove_if_exists(path)
	# The last physics tick starts both destruction and result audio. Keep
	# players active until the mixer releases their stopped playbacks.
	var voices: Array[WeakRef] = []
	for player in m.audio_manager._pool:
		if player.playing and player.has_stream_playback():
			voices.append(weakref(player.get_stream_playback()))
	await m.audio_manager.drain_for_exit()
	var deadline := Time.get_ticks_msec() + 600
	while voices.any(func(ref): return ref.get_ref() != null) and Time.get_ticks_msec() < deadline:
		await process_frame
	t.that(voices.all(func(ref): return ref.get_ref() == null), "last battle voices released")
	m._cleanup_game_layer()
	m.queue_free()
	await process_frame
	return result
