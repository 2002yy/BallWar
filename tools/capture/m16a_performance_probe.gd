extends SceneTree

# M1-6A T5 real-window performance probe (windowed, normal real-time pacing).
# Reuses headless scenario JSON for match config and scheduled add_inventory /
# flood actions. Records per-rendered-frame wall interval, engine physics/process
# monitor time, active bullets, match clock progress and memory; writes raw
# samples + summary to PERF_OUT and prints one [M16APerf] line.
# Run:
#   PERF_SCENARIO=<json> PERF_W=<1|2|4> PERF_SECONDS=<s> PERF_OUT=<json> \
#     <godot_console> --path . --resolution 1280x720 \
#     --script res://tools/capture/m16a_performance_probe.gd

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _load_scenario() -> Dictionary:
	var path: String = OS.get_environment("PERF_SCENARIO")
	if path == "" or not FileAccess.file_exists(path):
		return {"_error": "scenario missing: %s" % path}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		return {"_error": "scenario invalid"}
	return parsed


func _config(scenario: Dictionary, aggregation_weight: int) -> Dictionary:
	var map_id: String = str(scenario.get("map_id", MapRules.CLASSIC_PLAINS))
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	var play_mode: String = str(scenario.get("play_mode", "spectate"))
	var human_faction: int = int(scenario.get("human_faction", -1))
	for faction in range(fc):
		controllers.append(2)
		personalities.append(faction % 4)
	if play_mode == "command" and human_faction >= 0 and human_faction < fc:
		controllers[human_faction] = 1
	var config: Dictionary = FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, personalities,
		int(scenario.get("seed", 1798343750367)), int(scenario.get("grid", MapRules.default_grid_size(map_id))),
		"elimination", 15, 0, 2, 5, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)
	config["fire_aggregation_weight"] = aggregation_weight
	return config


func _config_unused() -> void:
	pass


func _dispose() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	var audio = _main.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.05).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	await process_frame


func _run() -> void:
	var scenario: Dictionary = _load_scenario()
	if scenario.has("_error"):
		print("[M16APerf] " + JSON.stringify({"ok": false, "error": str(scenario["_error"])}))
		quit(2)
		return
	var w_val: int = int(OS.get_environment("PERF_W")) if OS.get_environment("PERF_W") != "" else int(scenario.get("aggregation", 1))
	var max_seconds: float = float(OS.get_environment("PERF_SECONDS")) if OS.get_environment("PERF_SECONDS") != "" else float(scenario.get("seconds", 30.0))
	var map_id: String = str(scenario.get("map_id", MapRules.CLASSIC_PLAINS))
	paused = false
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "M16APerfMain"
	_main.selected_grid_size = int(scenario.get("grid", MapRules.default_grid_size(map_id)))
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = int(scenario.get("seed", 1798343750367))
	get_root().add_child(_main)
	await process_frame
	var load_save: bool = OS.get_environment("PERF_LOAD_SAVE") == "1"
	if load_save:
		# Supplementary mid-game natural load: a headless run first saves slot 5
		# under the same isolated APPDATA; this probe continues that real match
		# (including restored bullets/AI modes) and times a natural window.
		_main._continue_saved_game()
		var guard: int = 0
		while guard < 1200:
			guard += 1
			await process_frame
			if _main.runtime != null and _main.runtime.battlefield != null \
				and not _main._restore_barrier_active and _main.bullet_restore_queue.pending_count() == 0 \
				and int(_main.match_tick) >= 0 and not _main.is_simulation_frozen():
				if guard > 8:
					break
		if guard >= 1200 or _main.runtime == null:
			print("[M16APerf] " + JSON.stringify({"ok": false, "error": "save continue failed"}))
			await _dispose()
			quit(4)
			return
		for _i in range(6):
			await process_frame
	else:
		SaveFlowController._remove_if_exists(_main._get_save_path(5))
		if not _main.start_formal_match(_config(scenario, w_val), false):
			print("[M16APerf] " + JSON.stringify({"ok": false, "error": "match start failed"}))
			await _dispose()
			quit(3)
			return
	var raw_actions = scenario.get("actions", [])
	var actions: Array = []
	if raw_actions is Array:
		for entry in raw_actions:
			if entry is Dictionary and str(entry.get("type", "")) in ["add_inventory", "flood", "snapshot"]:
				actions.append(entry)
	actions.sort_custom(func(a, b): return int(a.get("tick", 0)) < int(b.get("tick", 0)))
	var start_tick: int = int(_main.match_tick)
	var max_ticks: int = (start_tick + int(round(max_seconds * MatchClock.TICKS_PER_SECOND))) if load_save else int(round(max_seconds * MatchClock.TICKS_PER_SECOND))
	var action_index: int = 0
	var action_log: Array = []
	# Allow one rendered frame for the new scene to settle before the timed window.
	await process_frame
	var start_usec: int = Time.get_ticks_usec()
	var last_frame_usec: int = start_usec
	var last_tick: int = int(_main.match_tick)
	var samples: Array = []
	var peak_active: int = 0
	var peak_ticks_per_frame: int = 0
	var max_physics_ms: float = 0.0
	var errors: Array = []
	while int(_main.match_tick) < max_ticks and not _main.is_game_over:
		await process_frame
		var now: int = Time.get_ticks_usec()
		var frame_us: int = now - last_frame_usec
		last_frame_usec = now
		var rt = _main.runtime
		var tick_now: int = int(_main.match_tick)
		# Scheduled actions are applied once when the match clock reaches them.
		while action_index < actions.size() and int(actions[action_index].get("tick", 0)) <= tick_now:
			var action: Dictionary = actions[action_index]
			action_index += 1
			var kind: String = str(action.get("type", ""))
			var faction: int = int(action.get("faction", 0))
			var res: Dictionary = {"tick": tick_now, "type": kind, "faction": faction, "ok": true}
			if kind == "add_inventory":
				var fs = rt.fire_system
				res["accepted"] = int(fs.add(faction, int(action.get("amount", 0)))) if fs != null else 0
			elif kind == "flood":
				var actor: int = int(rt.ai_state.controller_kind[faction])
				var fr: Dictionary = _main._request_fire_flood(faction, actor)
				res["ok"] = bool(fr.get("ok", false))
				res["amount"] = int(fr.get("amount", 0))
				res["reason"] = str(fr.get("reason", ""))
			elif kind == "snapshot":
				res["territory"] = rt.battlefield.count_cells_by_team()
			action_log.append(res)
			if not bool(res.get("ok", false)):
				errors.append("action failed tick %d %s" % [tick_now, kind])
		var active: int = int(rt.bullet_pool.get_active_count()) if rt.bullet_pool != null else 0
		peak_active = maxi(peak_active, active)
		var ticks_this_frame: int = tick_now - last_tick
		last_tick = tick_now
		peak_ticks_per_frame = maxi(peak_ticks_per_frame, ticks_this_frame)
		var physics_ms: float = float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
		var process_ms: float = float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0
		max_physics_ms = maxf(max_physics_ms, physics_ms)
		var mem_mb: float = float(Performance.get_monitor(Performance.MEMORY_STATIC)) / 1048576.0
		samples.append([
			float(now - start_usec) / 1000.0,
			float(frame_us) / 1000.0,
			physics_ms,
			process_ms,
			active,
			tick_now,
			round(mem_mb * 100.0) / 100.0,
		])
		if now - start_usec > int((max_seconds + 8.0) * 1000000.0):
			errors.append("wall timeout")
			break
	var wall_seconds: float = float(Time.get_ticks_usec() - start_usec) / 1000000.0
	var tick_end: int = int(_main.match_tick)
	var out: Dictionary = {
		"ok": errors.is_empty(),
		"scenario": str(scenario.get("name", "")),
		"map_id": map_id,
		"seed": int(scenario.get("seed", 0)),
		"aggregation_weight": int(_main.runtime.fire_system.aggregation_weight) if _main.runtime.fire_system != null else w_val,
		"play_mode": str(scenario.get("play_mode", "spectate")),
		"resolution": "1280x720",
		"quality": "medium",
		"target_seconds": max_seconds,
		"load_save": load_save,
		"start_tick": start_tick,
		"wall_seconds": snappedf(wall_seconds, 0.001),
		"ticks": tick_end,
		"measured_ticks": tick_end - start_tick,
		"sim_seconds": snappedf(float(tick_end) / 60.0, 0.001),
		"sim_clock_ratio": snappedf((float(tick_end - start_tick) / 60.0) / maxf(0.001, wall_seconds), 0.0001),
		"game_over": bool(_main.is_game_over),
		"peak_active_bullets": peak_active,
		"peak_ticks_per_rendered_frame": peak_ticks_per_frame,
		"max_physics_monitor_ms": snappedf(max_physics_ms, 0.001),
		"frame_count": samples.size(),
		"actions": action_log,
		"errors": errors,
		# columns: t_ms, frame_ms, physics_ms, process_ms, active_bullets, match_tick, static_mem_mb
		"samples": samples,
		"territory_end": _main.runtime.battlefield.count_cells_by_team() if _main.runtime.battlefield != null else {},
	}
	if _main.runtime.fire_system != null:
		var fs2 = _main.runtime.fire_system
		var fire_totals: Dictionary = {
			"accepted_total": 0, "drawn_total": 0, "regular_emitted": 0, "flood_emitted": 0,
			"regular_entities": 0, "flood_entities": 0, "conservation_gap_abs": 0,
		}
		for f in range(int(fs2.faction_count)):
			fire_totals["accepted_total"] = int(fire_totals["accepted_total"]) + int(fs2.accepted_total[f])
			fire_totals["drawn_total"] = int(fire_totals["drawn_total"]) + int(fs2.drawn_total[f])
			fire_totals["regular_emitted"] = int(fire_totals["regular_emitted"]) + int(fs2.regular_emitted_total[f])
			fire_totals["flood_emitted"] = int(fire_totals["flood_emitted"]) + int(fs2.flood_emitted_total[f])
			fire_totals["regular_entities"] = int(fire_totals["regular_entities"]) + int(fs2.regular_entities_total[f])
			fire_totals["flood_entities"] = int(fire_totals["flood_entities"]) + int(fs2.flood_entities_total[f])
			fire_totals["conservation_gap_abs"] = int(fire_totals["conservation_gap_abs"]) + absi(int(fs2.conservation_gap(f)))
		out["fire_totals"] = fire_totals
		out["aggregation_check"] = int(fs2.aggregation_weight)
	await _dispose()
	var text: String = JSON.stringify(out)
	var out_path: String = OS.get_environment("PERF_OUT")
	if out_path != "":
		var f: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(text)
			f.close()
	var brief: Dictionary = {
		"ok": bool(out["ok"]), "map": map_id, "scenario": str(out["scenario"]), "w": int(out["aggregation_weight"]),
		"wall": float(out["wall_seconds"]), "ticks": tick_end, "sim_clock_ratio": float(out["sim_clock_ratio"]),
		"frames": samples.size(), "peak_active": peak_active,
		"peak_ticks_per_frame": peak_ticks_per_frame, "max_physics_ms": float(out["max_physics_monitor_ms"]),
	}
	print("[M16APerf] " + JSON.stringify(brief))
	quit(0 if bool(out["ok"]) else 1)
