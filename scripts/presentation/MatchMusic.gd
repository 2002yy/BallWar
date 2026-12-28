extends Node

# The two 96 BPM battle stems share one playback clock. All changes here
# are gains on the Music bus. Nothing schedules or inspects simulation ticks.
enum Cue { SILENCE, COUNCIL, BATTLE, CODA }
const COUNCIL := preload("res://assets/sfx/music/council.ogg")
const FRONT := preload("res://assets/sfx/music/front.ogg")
const MARCH := preload("res://assets/sfx/music/march.ogg")
const CODA := preload("res://assets/sfx/music/coda.ogg")
const TRIM := {Cue.COUNCIL: -7.0, Cue.BATTLE: -10.0, Cue.CODA: -8.0}
const QUIET_DB := -26.0
const ACTIVE_DB := 3.0

var cue := Cue.SILENCE
var pressure := 0.0
var _enabled := true
var _held := false
var _players := {}
var _battle := AudioStreamSynchronized.new()
var _voices: Array[WeakRef] = []


func _ready() -> void:
	_battle.stream_count = 2
	_battle.set_sync_stream(0, _loop(FRONT))
	_battle.set_sync_stream(1, _loop(MARCH))
	_battle.set_sync_stream_volume(1, QUIET_DB)
	_voice(Cue.COUNCIL, _loop(COUNCIL))
	_voice(Cue.BATTLE, _battle)
	_voice(Cue.CODA, CODA)
	set_process(false)


func _loop(source: AudioStreamOggVorbis) -> AudioStreamOggVorbis:
	var stream := source.duplicate() as AudioStreamOggVorbis
	stream.loop = true
	return stream


func _voice(id: Cue, stream: AudioStream) -> void:
	var player := AudioStreamPlayer.new()
	player.stream = stream
	player.bus = "Music"
	add_child(player)
	_players[id] = player


func has_live_voices() -> bool:
	for i in range(_voices.size() - 1, -1, -1):
		if _voices[i].get_ref() == null:
			_voices.remove_at(i)
	return not _voices.is_empty()


func _play_voice(player: AudioStreamPlayer) -> void:
	has_live_voices()
	player.play()
	if player.has_stream_playback():
		_voices.append(weakref(player.get_stream_playback()))


func select(next: Cue) -> void:
	if cue == next:
		return
	cue = next
	pressure = 0.0
	hold(false)
	if cue == Cue.BATTLE:
		_battle.set_sync_stream_volume(1, QUIET_DB)
	if not _enabled or cue == Cue.SILENCE:
		stop()
		return
	var player: AudioStreamPlayer = _players[cue]
	player.volume_db = -60.0
	_play_voice(player)
	set_process(true)


func stop() -> void:
	for player in _players.values():
		player.stop()
	set_process(false)


func set_enabled(value: bool) -> void:
	if _enabled == value:
		return
	_enabled = value
	if not value:
		stop()
	elif cue == Cue.COUNCIL or cue == Cue.BATTLE:
		# Never replay a result after unmuting.
		var player: AudioStreamPlayer = _players[cue]
		player.volume_db = -60.0
		_play_voice(player)
		player.stream_paused = _held
		set_process(true)


func hold(value: bool) -> void:
	_held = value
	for player in _players.values():
		# A paused voice no longer reports playing, but still owns its stream.
		if player.playing or player.stream_paused:
			player.stream_paused = value


func accent(seconds: float) -> void:
	if cue == Cue.BATTLE and _enabled and not _held:
		pressure = maxf(pressure, seconds)


func _process(delta: float) -> void:
	if _held:
		return
	if cue == Cue.BATTLE:
		pressure = maxf(0.0, pressure - delta)
		var level := _battle.get_sync_stream_volume(1)
		var target := ACTIVE_DB if pressure > 0.0 else QUIET_DB
		if level != target:
			_battle.set_sync_stream_volume(1, move_toward(level, target, delta * (34.0 if pressure > 0.0 else 6.0)))
	var running := false
	for id in _players:
		var player: AudioStreamPlayer = _players[id]
		if not player.playing:
			continue
		var trim: float = TRIM[id]
		var gain := db_to_linear(player.volume_db - trim)
		var goal := 1.0 if id == cue else 0.0
		if not is_equal_approx(gain, goal):
			gain = move_toward(gain, goal, delta * (2.5 if id == Cue.CODA else 1.25))
			if gain <= 0.0:
				player.stop()
				continue
			player.volume_db = trim + linear_to_db(gain)
		running = true
	if not running:
		set_process(false)
