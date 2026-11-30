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
