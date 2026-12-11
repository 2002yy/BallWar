extends SceneTree

# G5-E1 cross-process locked-delivery fixture.
#
# Phase "save" queues the industrialization reward in a locked chamber and
# writes a save. Phase "resume" cold-loads that save in a new process, unlocks
# the chamber at a later live tick, and verifies that the reward is settled
# synchronously with the actual simulation tick before saving again.
#
# Usage (same APPDATA for both phases):
#   E1_PHASE=save   godot --headless --path . --script res://scripts/tests/e1_cross_process.gd
#   E1_PHASE=resume godot --headless --path . --script res://scripts/tests/e1_cross_process.gd

const GRID: int = 20
const SLOT: int = 5
const PREVIEW_TICK: int = 10
const APPLY_TICK: int = 60
const SAVE_TICK: int = 60
const RESUME_TICK: int = 90

const MainScene = preload("res://scripts/Main.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var phase: String = OS.get_environment("E1_PHASE").strip_edges().to_lower()
	if not phase in ["save", "resume"]:
		printerr("[E1Cross] set E1_PHASE=save|resume")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_main = MainScene.new()
	_main.name = "E1CrossProcess"
	_main.match_seed = 20001
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	get_root().add_child(_main)
	await process_frame
	await process_frame

	if phase == "save":
		await _run_save()
	else:
		await _run_resume()


func _state() -> Dictionary:
	return _main.runtime.phase_event.export_state()


func _queued_count(faction: int) -> int:
	var chamber = _main.runtime.chambers.get(faction)
	return int(chamber.get_queued_modifier_count()) if chamber != null else -1


func _run_save() -> void:
	if not _main.start_development_lab(GRID):
		printerr("[E1Cross] development lab failed")
		quit(4)
		return
	_main.selected_save_slot = SLOT
	var turret = _main.runtime.turrets.get(0)
	if turret == null or not is_instance_valid(turret):
		printerr("[E1Cross] turret 0 missing")
		quit(4)
		return
	if not turret.fire_burst(40):
		printerr("[E1Cross] burst fixture failed")
		quit(4)
		return
	var chamber = _main.runtime.chambers.get(0)
	if chamber == null:
		printerr("[E1Cross] chamber 0 missing")
		quit(4)
		return
	if not chamber.is_locked:
		printerr("[E1Cross] burst fixture did not lock the chamber")
		quit(4)
		return
	if not _main.enable_industrialization_event(PREVIEW_TICK, APPLY_TICK):
		printerr("[E1Cross] event enable failed")
		quit(4)
		return
	_main.match_tick = SAVE_TICK
	_state()  # no-op read keeps the event node alive across the fixture
	_main.runtime.phase_event.tick(PREVIEW_TICK)
	_main.runtime.phase_event.tick(APPLY_TICK)
	var state: Dictionary = _state()
	if str(state["factions"]["0"]["status"]) != "queued":
		printerr("[E1Cross] save phase did not queue: %s" % str(state["factions"]["0"]["status"]))
		quit(5)
		return
	if _queued_count(0) != 1:
		printerr("[E1Cross] save phase queue count %d" % _queued_count(0))
		quit(5)
		return
	_main.game_elapsed_time = float(SAVE_TICK) / 60.0
	_main.runtime.telemetry.tick = SAVE_TICK
	var saved: Dictionary = _main._save_game_progress()
	if not bool(saved.get("ok", false)):
		printerr("[E1Cross] save failed: %s" % str(saved.get("error_message", "")))
		quit(4)
		return
	var payload: Dictionary = _read_payload()
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	if clean.has("_invalid_reason"):
		printerr("[E1Cross] queued save invalid: %s" % str(clean.get("_invalid_reason", "")))
		quit(5)
		return
	print("[E1Cross] SAVED tick=%d status=queued queue=%d" % [SAVE_TICK, _queued_count(0)])
	quit(0)


func _run_resume() -> void:
	_main._continue_saved_game()
	# Continue restoration builds the scene synchronously and freezes gameplay
	# behind the restore barrier, so the queued reward is still untouched here.
	var state: Dictionary = _state()
	if not bool(state.get("triggered", false)) or int(state.get("triggered_tick", -1)) != APPLY_TICK:
		printerr("[E1Cross] restore lost the trigger: %s" % JSON.stringify(state))
		quit(5)
		return
	if str(state["factions"]["0"]["status"]) != "queued" or _queued_count(0) != 1:
		printerr("[E1Cross] restore lost the queued reward: %s queue=%d" % [
			str(state["factions"]["0"]["status"]), _queued_count(0),
		])
		quit(5)
		return

	var chamber = _main.runtime.chambers.get(0)
	if chamber == null:
		printerr("[E1Cross] restored chamber 0 missing")
		quit(5)
		return
	_main.match_tick = RESUME_TICK
	_main.runtime.phase_event.tick(RESUME_TICK)
	chamber.set_locked(false)
	state = _state()
	if str(state["factions"]["0"]["status"]) != "added":
		printerr("[E1Cross] delivery did not settle: %s" % str(state["factions"]["0"]["status"]))
		quit(5)
		return
	if int(state["factions"]["0"]["delivered_tick"]) != RESUME_TICK:
		printerr("[E1Cross] delivered tick %d != %d" % [
			int(state["factions"]["0"]["delivered_tick"]), RESUME_TICK,
		])
		quit(5)
		return
	if _queued_count(0) != 0:
		printerr("[E1Cross] delivery left a queue item")
		quit(5)
		return

	var guard: int = 0
	while guard < 600 and (_main._restore_barrier_active or _main.bullet_restore_queue.pending_count() > 0):
		guard += 1
		await physics_frame
	await process_frame

	_main.game_elapsed_time = float(_main.match_tick) / 60.0
	_main.runtime.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	if not bool(saved.get("ok", false)):
		printerr("[E1Cross] second save failed: %s" % str(saved.get("error_message", "")))
		quit(4)
		return
	var payload: Dictionary = _read_payload()
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	if clean.has("_invalid_reason"):
		printerr("[E1Cross] settled save invalid: %s" % str(clean.get("_invalid_reason", "")))
		quit(5)
		return
	var block: Dictionary = payload.get("global_event", {})
	if str(block.get("factions", {}).get("0", {}).get("status", "")) != "added":
		printerr("[E1Cross] settled save status mismatch")
		quit(5)
		return
	print("[E1Cross] RESUME delivered_tick=%d status=added queue=%d" % [RESUME_TICK, _queued_count(0)])
	print("[E1Cross] PASS")
	quit(0)


func _read_payload() -> Dictionary:
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(SLOT))
	return read_result.get("data", {}) if read_result is Dictionary else {}
