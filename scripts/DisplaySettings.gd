extends RefCounted
class_name DisplaySettings

# 渲染帧率与垂直同步的唯一应用点。
#
# 物理固定 60Hz（project.godot 的 physics_ticks_per_second），这里只动
# Engine.max_fps 和 vsync，不碰 physics_ticks_per_second / max_physics_steps。
#
# 无头运行（CI、determinism probe）没有真实呈现，默认不改全局节奏；
# 探针需要按指定帧率跑时，用 BALLWAR_FPS_LIMIT 显式覆盖（0 = 不限帧）。

const FPS_DEFAULT: int = 60
const FPS_UNLIMITED: int = 0
const ALLOWED_FPS: Array[int] = [60, 120, 0]

# V07-0: desktop window display modes. The first desktop launch defaults to
# maximized; an explicit user choice is stored in player_settings.json.
const WINDOW_MODE_WINDOWED := "windowed"
const WINDOW_MODE_MAXIMIZED := "maximized"
const WINDOW_MODE_BORDERLESS := "borderless_fullscreen"
const WINDOW_MODES: Array[String] = [
	WINDOW_MODE_WINDOWED,
	WINDOW_MODE_MAXIMIZED,
	WINDOW_MODE_BORDERLESS,
]
const WINDOW_MODE_LABELS: Array[String] = ["窗口化", "最大化", "无边框全屏"]
const WINDOWED_DEFAULT_SIZE := Vector2i(1440, 810)
const WINDOWED_MIN_SIZE := Vector2i(960, 600)
# Opt-out for automated real-window probes that need an exact --resolution.
const WINDOW_AUTOCONFIG_ENV := "BALLWAR_DISABLE_WINDOW_AUTOCONFIG"


static func normalize_window_mode(value) -> String:
	if value is String:
		var normalized: String = value.strip_edges().to_lower()
		if WINDOW_MODES.has(normalized):
			return normalized
	return WINDOW_MODE_MAXIMIZED


static func window_mode_from_settings(settings: Dictionary) -> String:
	return normalize_window_mode(settings.get("window_mode", WINDOW_MODE_MAXIMIZED))


static func window_mode_label(mode_value: String) -> String:
	var index: int = WINDOW_MODES.find(normalize_window_mode(mode_value))
	return WINDOW_MODE_LABELS[index] if index >= 0 else WINDOW_MODE_LABELS[1]


# Automated tests, captures and headless runs must never be moved/resized.
# Real launches use the scene (no --script / --resolution); those flags mark a
# probe or an explicit developer window size and are left alone.
static func should_auto_apply_window_mode() -> bool:
	if DisplayServer.get_name().to_lower() == "headless":
		return false
	if GameConfig.is_test_mode():
		return false
	if OS.get_environment(WINDOW_AUTOCONFIG_ENV) == "1":
		return false
	var args: PackedStringArray = OS.get_cmdline_args()
	for arg in args:
		if arg == "--script" or arg == "--resolution" or arg == "--headless":
			return false
	var user_args: PackedStringArray = OS.get_cmdline_user_args()
	for arg in user_args:
		if arg == "--script" or arg == "--resolution":
			return false
	# Godot consumes some launcher flags (e.g. --resolution) before exposing
	# OS.get_cmdline_args(). An explicit non-default startup window size is also
	# treated as a developer/probe override and left untouched.
	if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_WINDOWED:
		var default_size := Vector2i(
			int(ProjectSettings.get_setting("display/window/size/viewport_width", 1120)),
			int(ProjectSettings.get_setting("display/window/size/viewport_height", 720))
		)
		if DisplayServer.window_get_size() != default_size:
			return false
	return true


# Pure geometry helper so multi-monitor / DPI / taskbar work-area rules can be
# tested without touching a real window. `usable` uses the same desktop pixel
# coordinate space as DisplayServer.window_set_position/size (negative origins
# are legal on multi-monitor setups).
# Windowed default follows the monitor DPI scale: a 1440x810 client area on a
# 100% display becomes 2160x1215 on a 150% display instead of looking tiny.
static func default_windowed_size(dpi_scale: float) -> Vector2i:
	var s: float = 1.0
	if is_finite(dpi_scale):
		s = clampf(dpi_scale, 0.75, 3.0)
	if s <= 0.0:
		s = 1.0
	return Vector2i(
		maxi(320, roundi(float(WINDOWED_DEFAULT_SIZE.x) * s)),
		maxi(240, roundi(float(WINDOWED_DEFAULT_SIZE.y) * s))
	)


static func sanitize_window_rect(raw_rect, usable: Rect2i, min_size: Vector2i = WINDOWED_MIN_SIZE, default_size: Vector2i = WINDOWED_DEFAULT_SIZE) -> Rect2i:
	if usable.size.x <= 0 or usable.size.y <= 0:
		usable = Rect2i(Vector2i.ZERO, default_size)
	var min_w: int = mini(maxi(1, min_size.x), usable.size.x)
	var min_h: int = mini(maxi(1, min_size.y), usable.size.y)
	var want_w: int = clampi(default_size.x, min_w, usable.size.x)
	var want_h: int = clampi(default_size.y, min_h, usable.size.y)
	var has_rect: bool = raw_rect is Array and (raw_rect as Array).size() >= 4
	var x: int = usable.position.x + (usable.size.x - want_w) / 2
	var y: int = usable.position.y + (usable.size.y - want_h) / 2
	var w: int = want_w
	var h: int = want_h
	if has_rect:
		var arr: Array = raw_rect
		var ok: bool = true
		for i in range(4):
			if not (arr[i] is int or arr[i] is float):
				ok = false
				break
		if ok:
			w = clampi(int(round(float(arr[2]))), min_w, usable.size.x)
			h = clampi(int(round(float(arr[3]))), min_h, usable.size.y)
			x = clampi(int(round(float(arr[0]))), usable.position.x, usable.position.x + usable.size.x - w)
			y = clampi(int(round(float(arr[1]))), usable.position.y, usable.position.y + usable.size.y - h)
	return Rect2i(x, y, w, h)


static func windowed_rect(settings: Dictionary, usable: Rect2i, default_size: Vector2i = WINDOWED_DEFAULT_SIZE) -> Rect2i:
	return sanitize_window_rect(settings.get("windowed_rect", []), usable, WINDOWED_MIN_SIZE, default_size)


static func _current_screen_or_primary() -> int:
	var count: int = DisplayServer.get_screen_count()
	if count <= 0:
		return 0
	var current: int = DisplayServer.window_get_current_screen()
	if current >= 0 and current < count:
		return current
	return clampi(DisplayServer.get_primary_screen(), 0, count - 1)


static func _screen_usable_rect(screen_index: int) -> Rect2i:
	var usable: Rect2i = DisplayServer.screen_get_usable_rect(screen_index)
	if usable.size.x <= 0 or usable.size.y <= 0:
		usable = Rect2i(DisplayServer.screen_get_position(screen_index), DisplayServer.screen_get_size(screen_index))
	if usable.size.x <= 0 or usable.size.y <= 0:
		usable = Rect2i(Vector2i.ZERO, WINDOWED_DEFAULT_SIZE)
	return usable


# Apply the stored display mode to the real desktop window. `force=true` is
# only for an explicit in-game setting change / dedicated real-window probe.
static func apply_window_mode(settings: Dictionary, force: bool = false) -> Dictionary:
	if OS.has_feature("mobile"):
		return {"applied": false, "reason": "mobile"}
	if DisplayServer.get_name().to_lower() == "headless":
		return {"applied": false, "reason": "headless"}
	if not force and not should_auto_apply_window_mode():
		return {"applied": false, "reason": "probe_or_test"}
	var mode: String = window_mode_from_settings(settings)
	var screen_index: int = _current_screen_or_primary()
	var usable: Rect2i = _screen_usable_rect(screen_index)
	if DisplayServer.get_screen_count() > 0:
		DisplayServer.window_set_current_screen(screen_index)
	match mode:
		WINDOW_MODE_WINDOWED:
			var dpi_scale: float = 1.0
			if DisplayServer.get_screen_count() > 0 and DisplayServer.has_method("screen_get_scale"):
				dpi_scale = DisplayServer.screen_get_scale(screen_index)
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			var rect: Rect2i = windowed_rect(settings, usable, default_windowed_size(dpi_scale))
			DisplayServer.window_set_size(rect.size)
			DisplayServer.window_set_position(rect.position)
		WINDOW_MODE_BORDERLESS:
			# Godot's WINDOW_MODE_FULLSCREEN is borderless fullscreen on the
			# target monitor; the window covers its screen and taskbar cleanly.
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		_:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
	var applied_rect: Rect2i = Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size())
	return {
		"applied": true,
		"mode": mode,
		"screen": screen_index,
		"usable_rect": usable,
		"window_rect": applied_rect,
	}


static func normalize_fps(value) -> int:
	# JSON may supply integral floats. Never truncate a fractional or
	# malformed value to 0, which would accidentally remove the frame cap.
	if value is int:
		return value if ALLOWED_FPS.has(value) else FPS_DEFAULT
	if value is float:
		if is_finite(value):
			for allowed in ALLOWED_FPS:
				if value == float(allowed):
					return allowed
	elif value is String:
		var normalized: String = value.strip_edges()
		for allowed in ALLOWED_FPS:
			if normalized == str(allowed):
				return allowed
	return FPS_DEFAULT


static func fps_from_settings(settings: Dictionary) -> int:
	return normalize_fps(settings.get("fps_limit", FPS_DEFAULT))


static func vsync_from_settings(settings: Dictionary) -> bool:
	return bool(settings.get("vsync_enabled", true))


# force=true 时即使无头也执行（仅供测试断言使用；vsync 仍跳过）。
static func apply(settings: Dictionary, force: bool = false) -> bool:
	var fps: int = fps_from_settings(settings)
	var vsync_enabled: bool = vsync_from_settings(settings)
	var env_fps: String = OS.get_environment("BALLWAR_FPS_LIMIT").strip_edges()
	if not env_fps.is_empty():
		fps = normalize_fps(env_fps)
	var env_vsync: String = OS.get_environment("BALLWAR_VSYNC").strip_edges()
	if not env_vsync.is_empty():
		vsync_enabled = env_vsync != "0"

	var headless: bool = DisplayServer.get_name() == "headless"
	if headless and not force and env_fps.is_empty():
		return false

	if Engine.max_fps != fps:
		Engine.max_fps = fps
	if not headless:
		var mode := DisplayServer.VSYNC_ENABLED if vsync_enabled else DisplayServer.VSYNC_DISABLED
		# Audio slider and other settings signals also reach this method;
		# avoid requesting a new swapchain mode when nothing has changed.
		if DisplayServer.window_get_vsync_mode() != mode:
			DisplayServer.window_set_vsync_mode(mode)
	return true
