extends SceneTree
## External Royal Court experiment. One packaged simulation, host-approved
## orders, no networking or writes to production scenes or player saves.
# Plug into the AI planner before the HUD or guns bind. Everything except
# auto-selecting these seats' next target stays with the packaged game.
class TableCourt extends "res://scripts/RoyalCourt.gd":
	var seats: Array[int] = []
	var network_orders := false
	var contract_locks := {}
	var contract_starts := {}

	func aim(main) -> void:
		var orders: Dictionary = main.runtime.diplomacy.orders
		var existing := orders.keys()
		super.aim(main)
		if not network_orders:
			return
		# Only equalize newly issued focus orders. Leave native AI, rushes
		# and any earlier diplomatic overrides untouched.
		for f in orders:
			if f not in seats and contract_starts.get(f,-1)!=times[f]:
				continue
			if f not in existing and orders[f].get("focus", false):
				orders[f].weight = 1.0

	func _choose(rt, f: int, tick: int) -> int:
		return -1 if f in seats or contract_locks.has(f) else super._choose(rt, f, tick)


class TableGame extends "res://scripts/Main.gd":
	var seats: Array[int] = []
	var final_verdict := {}
	var gates_changed := []
	var last_owners := []

	func _settle_contest() -> void:
		super._settle_contest()
		if runtime.contest is TableCourt and last_owners != runtime.contest.owners:
			last_owners = runtime.contest.owners.duplicate()
			gates_changed.append([match_tick, last_owners])

	func _end_match(result: Dictionary) -> void:
		final_verdict = result.duplicate(true)
		super._end_match(result)

	func _create_formal_panel() -> void:
		if runtime.contest is Royal and not runtime.contest.is_inside_tree():
			runtime.contest.free()
			runtime.contest = TableCourt.new(runtime.formal_config)
			runtime.contest.seats = seats
		super._create_formal_panel()


var folder := OS.get_environment("BALLWAR_COUNCIL")
var game
var court
var players: Array[int] = []
var strikes := []
var step := 0
var config: Dictionary
var stop_requested := false


func _initialize() -> void:
	call_deferred("_run")


func _put(name: String, value) -> void:
	var path := folder.path_join(name)
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	file.store_string(JSON.stringify(value, "  "))
	file.close()
	if DirAccess.rename_absolute(path + ".tmp", path) != OK:
		push_error("Cannot publish " + name)
		stop_requested = true


func _read(name: String):
	return JSON.parse_string(FileAccess.get_file_as_string(folder.path_join(name)))


func _hit(attacker, victim, loss) -> void:
	strikes.append([game.match_tick, attacker, victim, loss])


func _options(f: int) -> Dictionary:
	var shots := [-1]
	var words := [-1]
	var rt = game.runtime
	if not game.is_game_over and not rt.turrets[f].is_destroyed:
		var human: bool = f == rt.human_faction
		if court.ready(game, f) and (not human or court.pending == court.NONE):
			for target in 10:
				if court._possible(rt, f, target):
					shots.append(target)
		if not court.diplomacy.speaking(f, game.match_tick):
			for target in 7:
				if court._possible(rt, f, target):
					words.append(target)
			words.append(court.Envoys.PROTECT)
	return {"focus": shots, "say": words}


func _public() -> Dictionary:
	# Match the notebook's distinction between last focus and active aim.
	# Never export the deck, RNG state, offers, correspondence or hidden goals.
	var rows := []
	var tick: int = game.match_tick
	var rt = game.runtime
	var env = court.diplomacy
	for f in 7:
		var alive: bool = not rt.turret_roster.live_ids(f).is_empty()
		rows.append({"id": f, "health": rt.turrets[f].health, "alive": alive,
			"role": court.visible_role(f, -1, alive), "last": court.targets[f],
			"statement": env.words[f].target, "proof": env.proof_label(f, tick)})
	return {"tick": tick, "seats": rows, "gates": court.owners.duplicate(), "cells": court.progress.duplicate(true)}


func _snap(prefix: String) -> void:
	await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png(folder.path_join(prefix + ".png")) != OK:
		stop_requested = true


func _legal(value, ids: Array) -> bool:
	# Godot decodes JSON numbers as floats. Check integrality before casting.
	return (value is float or value is int) and value >= -1 and value <= 9 and value == int(value) and int(value) in ids


func _round() -> bool:
	var prefix := "r%02d" % step
	var view := _public()
	var choices := {}
	for f in players:
		var key := str(f)
		choices[key] = _options(f)
		_put(prefix + "-seat" + key + ".json", {"public": view, "seat": f,
			"role": court.roles[f], "mission": court.mission(f), "options": choices[key]})
	paused = true
	await _snap(prefix)
	_put(prefix + "-host.json", {"public": view, "options": choices, "impacts": strikes})
	strikes.clear()
	var name := prefix + "-orders.json"
	var expires := Time.get_ticks_msec() + 900000
	while not FileAccess.file_exists(folder.path_join(name)):
		if stop_requested or Time.get_ticks_msec() > expires or FileAccess.file_exists(folder.path_join("stop")):
			return false
		OS.delay_msec(50)
		await process_frame
	var packet = _read(name)
	if not packet is Dictionary or packet.get("tick") != view.tick or game.match_tick != view.tick:
		push_error("Stale decision")
		return false
	var orders = packet.get("orders")
	if not orders is Dictionary or orders.size() != choices.size():
		return false
	# Check the entire batch against the same frozen information before acting.
	for key in choices:
		var pair = orders.get(key)
		if not pair is Array or pair.size() != 2 or not _legal(pair[0], choices[key].focus) or not _legal(pair[1], choices[key].say):
			push_error("Illegal order")
			return false
	paused = false
	for f in players:
		var pair: Array = orders[str(f)]
		var target := int(pair[0])
		var speech := int(pair[1])
		var human: bool = f == game.runtime.human_faction
		if speech != -1:
			var accepted: bool = court.declare(game, speech) if human else court.diplomacy.announce(f, speech, game.match_tick)
			if not accepted:
				push_error("Declaration rejected")
				return false
		if target != -1:
			if human:
				if not court.command(game, target):
					push_error("Player focus rejected")
					return false
			else:
				# Same AI command boundary as RoyalCourt.aim. No inventory,
				# cooldown, damage, diplomacy proof or hit is synthesized here.
				court._commit(f, target, game.match_tick)
	_put(prefix + "-accepted.json", packet)
	return true


func _setup_table() -> bool:
	if folder.is_empty() or OS.get_environment("APPDATA") != folder.path_join("profile") or not FileAccess.file_exists(folder.path_join("session.json")):
		quit(2)
		return false
	config = _read("session.json")
	for f in config.seats:
		players.append(int(f))
	game = TableGame.new()
	game.name = "Main"
	game.seats = players
	root.add_child(game)
	game.bind_desktop_close()
	root.close_requested.connect(func(): stop_requested = true)
	for i in 16:
		await process_frame
	var entry = game.menu_layer.battle_entry
	entry.match_seed = int(config.seed)
	entry.select_seat(0)
	entry.quick.pressed.emit()
	await process_frame
	court = game.runtime.contest
	if court == null or game.runtime.human_faction != 0 or game.runtime.formal_config.seed != config.seed:
		push_error("Expected a fresh Royal Court game")
		quit(3)
		return false
	return true


func _run() -> void:
	if not await _setup_table():
		return
	for gun in game.runtime.turrets.values():
		gun.projectile_landed.connect(_hit)
	var next := 600
	var reason := "limit"
	while not game.is_game_over:
		await physics_frame
		if stop_requested or FileAccess.file_exists(folder.path_join("stop")):
			reason = "stopped"
			break
		if game.match_tick < next or game.is_game_over:
			continue
		if step >= int(config.rounds):
			break
		if not await _round():
			reason = "interrupted"
			break
		next += court.RESET
		step += 1
	if game.is_game_over:
		for i in 20:
			await process_frame
	paused = true
	await _snap("end")
	var result := {"status": "ended" if game.is_game_over else reason, "turns": step, "public": _public(), "impacts": strikes}
	if game.is_game_over:
		result["outcome"] = game.final_verdict
		result["last_shooter"] = game.runtime.turret_roster.entity(1).final_shooter
	result["gate_changes"] = game.gates_changed
	_put("end.json", result)
	root.close_requested.emit()
