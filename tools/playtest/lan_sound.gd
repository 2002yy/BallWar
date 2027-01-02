extends Node
## Only the rendered client plays existing game effects. No audio crosses the wire.
const Library = preload("res://scripts/AudioManager.gd")
const COOLDOWNS := {"cannon":130,"volley":350,"hit":180,"breach":240,"destroy":340,"command":200}
const LEVELS := {"cannon":-17,"volley":-12,"hit":-15,"breach":-11,"destroy":-9,"command":-12}
var samples := {}
var voices: Array[AudioStreamPlayer] = []
var last := {}
var muted := false
var previous := {}
var capture: AudioEffectCapture
var probe_path := ""


func start(path: String) -> void:
	for key in LEVELS:
		samples[key] = load(Library.SFX_PATHS[key])
	for i in 8:
		var player := AudioStreamPlayer.new()
		add_child(player)
		voices.append(player)
	if not path.is_empty():
		probe_path = path
		capture = AudioEffectCapture.new()
		capture.buffer_length = 1.5
		AudioServer.add_bus_effect(0,capture)
		set_process(true)
	else:
		set_process(false)


func _process(_delta: float) -> void:
	if capture == null or capture.get_frames_available()<AudioServer.get_mix_rate()/2:
		return
	var frames := capture.get_buffer(capture.get_frames_available())
	var peak := 0.
	for pair in frames:
		peak = maxf(peak,pair.abs().x)
	if peak<.001:
		return
	var file := FileAccess.open(probe_path.path_join("mix.json"),FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify({"peak":peak,"frames":frames.size(),"played":last.keys()}))
	AudioServer.remove_bus_effect(0,AudioServer.get_bus_effect_count(0)-1)
	capture = null
	set_process(false)


func toggle(button: Button) -> void:
	muted = not muted
	if muted:
		for voice in voices:
			voice.stop()
	button.text = "静音" if muted else "音效"
	button.tooltip_text = "开启战斗音效" if muted else "关闭战斗音效"
	play("command")


func play(key: String) -> void:
	var now := Time.get_ticks_msec()
	if muted or now-last.get(key,-1000)<COOLDOWNS[key] or not samples.has(key):
		return
	for voice in voices:
		if not voice.playing:
			voice.stream = samples[key]
			voice.volume_db = LEVELS[key]
			voice.play()
			last[key] = now
			return


func observe(state: Dictionary, me: int, continuous: bool) -> void:
	if continuous and not previous.is_empty():
		for i in state.walls.size():
			if state.walls[i]<previous.walls[i]:
				play("breach" if state.walls[i]==0 else "hit")
		for i in state.seats.size():
			var gun: Dictionary = state.seats[i]
			var old: Dictionary = previous.seats[i]
			if old.alive and not gun.alive:
				play("destroy")
			elif gun.health<old.health:
				play("hit")
			if gun.gun[3]>old.gun[3]:
				play("volley" if i==me else "cannon")
	previous = state
