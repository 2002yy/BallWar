extends SceneTree

const Music = preload("res://scripts/presentation/MatchMusic.gd")
const Main = preload("res://scenes/Main.tscn")
const Checks = preload("res://scripts/tests/TestAssert.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t := Checks.new()
	var m = Main.instantiate()
	root.add_child(m)
	var manager = m.audio_manager
	manager.apply_volumes(0.7, 0.55, 0.6)
	var score = manager.music
	var menu = score._players[Music.Cue.COUNCIL]
	var battle = score._players[Music.Cue.BATTLE]
	var coda = score._players[Music.Cue.CODA]
	t.that(menu.playing and menu.stream.loop, "menu loops")
	t.eq(score._players.size(), 3, "fixed voices for crossfades and ending")
	t.eq(battle.bus, "Music", "music goes to its own bus")
	t.eq(battle.stream.stream_count, 2, "paired arrangement")
	var base = battle.stream.get_sync_stream(0)
	var drums = battle.stream.get_sync_stream(1)
	t.that(base.loop and drums.loop and is_equal_approx(base.get_length(), drums.get_length()), "stems loop in phase")
	t.that(not coda.stream.loop, "ending resolves to silence")
	m._start_game(40, true, false)
	await process_frame
	t.that(battle.playing, "real match starts music")
	score._process(1.5)
	t.that(not menu.playing, "fade releases menu")
	m.presentation_events.shot.emit(m.runtime.turrets[0], m.runtime.turrets[0].global_position, Vector2.RIGHT, 1, -1)
	t.eq(score.pressure, 0.0, "ordinary shot does not raise drums")
	m.presentation_events.shot.emit(m.runtime.turrets[0], m.runtime.turrets[0].global_position, Vector2.RIGHT, 1, 0)
	score._process(1.0)
	t.that(is_equal_approx(battle.stream.get_sync_stream_volume(1), Music.ACTIVE_DB), "first flood wave lifts drums")
	manager.on_pause_changed(true)
	t.that(battle.stream_paused, "pause holds battle music")
	var remaining: float = score.pressure
	score._process(5.0)
	t.eq(score.pressure, remaining, "pause freezes the envelope")
	manager.on_pause_changed(false)
	t.that(battle.playing and not battle.stream_paused, "resume restores paused playback")
	score._process(12.0)
	t.that(is_equal_approx(battle.stream.get_sync_stream_volume(1), Music.QUIET_DB), "drums recede")
	manager.apply_volumes(0.7, 0.0, 0.6)
	t.that(battle.playing, "SFX slider independent")
	manager.apply_volumes(0.7, 0.55, 0.0)
	t.that(not battle.playing, "music zero stops decoding")
	manager.apply_volumes(0.0, 0.55, 0.6)
	t.that(not battle.playing, "master zero blocks restart")
	manager.apply_volumes(0.7, 0.55, 0.6)
	t.that(battle.playing, "restore volume")
	manager.set_enabled(false)
	t.that(not battle.playing, "disable stops playback")
	manager.set_enabled(true)
	m._finish_as_draw("")
	score._process(1.5)
	t.that(coda.playing and not battle.playing, "ending replaces the loop")
	manager.set_enabled(false)
	manager.set_enabled(true)
	t.that(not coda.playing, "no repeated result")
	m._cleanup_game_layer()
	m._create_start_menu()
	t.that(menu.playing and not battle.playing, "return to menu")
	await create_timer(0.15).timeout
	await manager.drain_for_exit()
	t.that(not score.has_live_voices(), "exit drains every decoded voice including interrupted fades")
	m.queue_free()
	await create_timer(0.15).timeout
	t.report("MatchMusic")
	quit(0 if t.failures.is_empty() else 1)
