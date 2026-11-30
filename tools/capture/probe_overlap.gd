extends SceneTree

# 重叠探针：给定窗口坐标，列出所有覆盖该点的 CanvasItem。
#
# 用途：截图里出现一个说不清来源的像素块时，不再靠肉眼反推是哪个图层画的。
# 只读：实例化真实 Main、走真实 _start_game、等几秒，然后遍历场景树取矩形，
# 不写存档、不改任何游戏状态。
#
# 用法（窗口态）：
#   PROBE_POINT="966,120" PROBE_GRID=40 PROBE_RESIZE_TO=1280x720 \
#     godot_console --path . --script res://tools/capture/probe_overlap.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var raw: String = OS.get_environment("PROBE_POINT").strip_edges()
	if raw.is_empty():
		print("[Probe] ERROR: PROBE_POINT missing (e.g. \"966,120\")")
		quit(2)
		return
	var parts: PackedStringArray = raw.split(",")
	var point: Vector2 = Vector2(float(parts[0]), float(parts[1]))
	var grid: int = int(_env("PROBE_GRID", "40"))
	var rs: String = _env("PROBE_RESIZE_TO", "")
	if rs.contains("x"):
		var wh: PackedStringArray = rs.split("x")
		DisplayServer.window_set_size(Vector2i(int(wh[0]), int(wh[1])))
		await process_frame
		await process_frame

	get_root().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED

	var main = MAIN_SCENE.instantiate()
	main.name = "ProbeMain"
	get_root().add_child(main)
	for i in range(8):
		await process_frame
	main.selected_grid_size = grid
	main.selected_palette_name = "经典"
	main.selected_quality_name = GameConfig.QUALITY_HIGH
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 1
	main.selected_save_slot = 5
	main.match_seed = 7
	main._start_game(grid, false, true)
	var waited: float = 0.0
	while waited < 3.0:
		await process_frame
		waited += get_root().get_process_delta_time()

	print("[Probe] point=%s grid=%d window=%s" % [str(point), grid, str(get_root().size)])
	_walk(main, point)
	main.queue_free()
	await process_frame
	quit(0)


func _walk(node: Node, point: Vector2) -> void:
	if node is CanvasItem and (node as CanvasItem).visible:
		var item: CanvasItem = node
		var rect: Rect2
		if node is Control:
			var c: Control = node
			rect = Rect2(c.get_global_transform_with_canvas().origin, c.size)
			var scale_ok: bool = true
			if scale_ok and rect.has_point(point):
				var depth: int = 0
				var p: Node = c
				while p != null:
					depth += 1
					p = p.get_parent()
				print("[Probe] HIT  %-34s %-14s rect=%s z=%d depth=%d" % [
					str(c.name), c.get_class(), str(rect), c.z_index, depth])
		elif node is Node2D:
			var n2: Node2D = node
			# Node2D 没有通用包围盒：只报出它和所有覆盖矩形的子项。
			for child in n2.get_children():
				if child is Control:
					var cc: Control = child
					var r2: Rect2 = Rect2(cc.get_global_transform_with_canvas().origin, cc.size)
					if r2.has_point(point):
						print("[Probe] HIT2D %-32s %-14s rect=%s" % [
							str(cc.name), cc.get_class(), str(r2)])
	for child in node.get_children():
		_walk(child, point)


func _env(key: String, fallback: String) -> String:
	var v: String = OS.get_environment(key).strip_edges()
	return fallback if v.is_empty() else v
