extends SceneTree

const Sound = preload("lan_sound.gd")
var failures := 0
var checks := 0


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var sound := Sound.new()
	var button := Button.new()
	root.add_child(sound)
	root.add_child(button)
	sound.start("")
	for stream in sound.samples.values():
		_check(stream is AudioStream and stream.get_length()>0,"empty stream")
	var frame := {"seats":[{"health":5,"alive":true,"gun":[0,0,0,0]}],"walls":[3]}
	sound.observe(frame,0,false)
	var live := frame.duplicate(true)
	live.seats[0].gun[3] = 1
	live.walls[0] = 0
	sound.observe(live,0,true)
	_check(sound.last.has("volley") and sound.last.has("breach"),"volley and breach")
	sound.play("volley")
	_check(sound.voices.filter(func(v): return v.playing).size()==2,"repeated trigger")
	sound.toggle(button)
	_check(sound.voices.all(func(v): return not v.playing),"stop active streams")
	sound.play("hit")
	_check(not sound.last.has("hit"),"muted hit")
	sound.toggle(button)
	_check(sound.last.has("command"),"unmute confirmation")
	var loss := live.duplicate(true)
	loss.seats[0].alive = false
	sound.observe(loss,0,false)
	_check(not sound.last.has("destroy"),"reconnect replayed old damage")
	sound.observe(live,0,false)
	sound.observe(loss,0,true)
	_check(sound.last.has("destroy"),"missing destruction")
	for voice in sound.voices:
		voice.stop()
		voice.stream = null
	sound.queue_free()
	button.queue_free()
	for frame_no in 12:
		await process_frame
		OS.delay_msec(12)
	print("SOUND checks ",checks," failures ",failures)
	quit(1 if failures else 0)
