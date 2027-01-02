extends SceneTree
## External observer for the packaged game. The only game output is the window image.

var folder := OS.get_environment("BALLWAR_SCREEN_SESSION")
var closing := false
var frame_count := 0


func _initialize() -> void:
	call_deferred("_play")


func _play() -> void:
	if folder.is_empty() or not FileAccess.file_exists(folder.path_join("session.json")):
		quit(2)
		return
	root.close_requested.connect(func(): closing = true)
	var scene: PackedScene = load(ProjectSettings.get_setting("application/run/main_scene"))
	var game := scene.instantiate()
	root.add_child(game)
	current_scene = game
	var index := 0
	while not closing:
		var name := folder.path_join("%04d" % index)
		var command := _receive(name + ".json")
		if command.is_empty() or command.action == "stop":
			break
		if command.action in ["move", "click", "right", "up", "down"]:
			var point := Vector2(command.x, command.y)
			var motion := InputEventMouseMotion.new()
			motion.position = point
			motion.global_position = point
			root.push_input(motion, false)
			await _advance(1)
			if command.action != "move":
				for down in [true, false]:
					var button := InputEventMouseButton.new()
					match command.action:
						"right": button.button_index = MOUSE_BUTTON_RIGHT
						"up": button.button_index = MOUSE_BUTTON_WHEEL_UP
						"down": button.button_index = MOUSE_BUTTON_WHEEL_DOWN
						_: button.button_index = MOUSE_BUTTON_LEFT
					button.position = point
					button.global_position = point
					button.pressed = down
					root.push_input(button, false)
					await _advance(1)
		elif command.action == "key":
			for down in [true, false]:
				var key := InputEventKey.new()
				key.keycode = OS.find_keycode_from_string(command.key)
				key.pressed = down
				root.push_input(key)
				await _advance(1)
		await _advance(int(command.frames))
		await RenderingServer.frame_post_draw
		var picture := root.get_texture().get_image()
		if picture.save_png(name + ".png") != OK:
			push_error("Could not save screenshot")
			break
		var result := {"frame": frame_count, "width": picture.get_width(), "height": picture.get_height()}
		var reply := FileAccess.open(name + ".tmp", FileAccess.WRITE)
		reply.store_string(JSON.stringify(result))
		reply.close()
		if DirAccess.rename_absolute(name + ".tmp", name + ".done") != OK:
			break
		index += 1
	var closed := FileAccess.open(folder.path_join("closed"), FileAccess.WRITE)
	closed.store_string(str(index))
	closed.close()
	quit()


func _advance(count: int) -> void:
	for i in count:
		await process_frame
		frame_count += 1


func _receive(path: String) -> Dictionary:
	# Keep the native window responsive, but don't simulate during the reviewer's
	# thinking time. --fixed-fps prevents a catch-up burst after a long pause.
	var deadline := Time.get_ticks_msec() + 1800000
	while not closing and Time.get_ticks_msec() < deadline:
		if FileAccess.file_exists(path):
			var data = JSON.parse_string(FileAccess.get_file_as_string(path))
			return data if data is Dictionary else {}
		DisplayServer.process_events()
		OS.delay_msec(30)
	return {}
