extends RefCounted
class_name PlayerSettingsStore

const SETTINGS_PATH := "user://player_settings.json"
const SURFACES := ["frost", "liquid", "matte", "crystal", "titanium", "paired"]

static func default_settings() -> Dictionary:
	return {
		# V07-1: developer FPS/telemetry is opt-in via the debug/settings entry.
		"show_performance_info": false,
		"low_effect_mode": OS.has_feature("android"),
		"show_event_log": true,
		"court_surface": "paired",
		"fps_limit": DisplaySettings.FPS_DEFAULT,
		"vsync_enabled": true,
		# V07-0: first desktop launch defaults to maximized; explicit user
		# choices persist. Older settings files without the key get the default.
		"window_mode": DisplaySettings.WINDOW_MODE_MAXIMIZED,
		"windowed_rect": [],
		"master_volume": 0.7,
		"sfx_volume": 0.55,
		"music_volume": 0.6,
	}

static func load_settings() -> Dictionary:
	var defaults := default_settings()
	if not FileAccess.file_exists(SETTINGS_PATH):
		return defaults
	var file := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return defaults
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if not (parsed is Dictionary):
		return defaults
	return sanitize_settings(parsed)

static func save_settings(settings: Dictionary) -> void:
	_write_settings_atomically(SETTINGS_PATH, sanitize_settings(settings))


static func _write_settings_atomically(path: String, clean: Dictionary) -> bool:
	# Stage a complete JSON file next to the current settings file; never
	# truncate the authoritative file before the replacement succeeds.
	var temp_path: String = "%s.tmp" % path
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(clean, "\t"))
	file.flush()
	var write_error: Error = file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
		return false

	var temp_absolute: String = ProjectSettings.globalize_path(temp_path)
	var final_absolute: String = ProjectSettings.globalize_path(path)
	if DirAccess.rename_absolute(temp_absolute, final_absolute) != OK:
		DirAccess.remove_absolute(temp_absolute)
		return false
	return true

static func sanitize_settings(settings: Dictionary) -> Dictionary:
	var defaults := default_settings()
	var surface = settings.get("court_surface")
	return {
		"court_surface": surface if surface is String and surface in SURFACES else defaults.court_surface,
		"show_performance_info": _coerce_bool(settings.get("show_performance_info", defaults["show_performance_info"]), bool(defaults["show_performance_info"])),
		"low_effect_mode": _coerce_bool(settings.get("low_effect_mode", defaults["low_effect_mode"]), bool(defaults["low_effect_mode"])),
		"show_event_log": _coerce_bool(settings.get("show_event_log", defaults["show_event_log"]), bool(defaults["show_event_log"])),
		"fps_limit": DisplaySettings.fps_from_settings(settings),
		"vsync_enabled": _coerce_bool(settings.get("vsync_enabled", defaults["vsync_enabled"]), bool(defaults["vsync_enabled"])),
		"window_mode": DisplaySettings.normalize_window_mode(settings.get("window_mode", defaults["window_mode"])),
		"windowed_rect": _sanitize_rect(settings.get("windowed_rect", [])),
		"master_volume": _coerce_unit(settings.get("master_volume", defaults["master_volume"]), float(defaults["master_volume"])),
		"sfx_volume": _coerce_unit(settings.get("sfx_volume", defaults["sfx_volume"]), float(defaults["sfx_volume"])),
		"music_volume": _coerce_unit(settings.get("music_volume", defaults["music_volume"]), float(defaults["music_volume"])),
	}


static func _sanitize_rect(value) -> Array:
	if not (value is Array) or (value as Array).size() < 4:
		return []
	var out: Array = []
	for i in range(4):
		var item = (value as Array)[i]
		if not (item is int or item is float):
			return []
		var n: float = float(item)
		if not is_finite(n):
			return []
		out.append(int(round(n)))
	return out


static func _coerce_unit(value, default_value: float) -> float:
	var n: float = float(value) if (value is float or value is int) else default_value
	if not is_finite(n):
		return clampf(default_value, 0.0, 1.0)
	return clampf(n, 0.0, 1.0)

static func _coerce_bool(value, default_value: bool) -> bool:
	if value is bool:
		return value
	if value is int or value is float:
		return value != 0
	if value is String:
		var normalized: String = value.strip_edges().to_lower()
		match normalized:
			"1", "true", "yes", "on":
				return true
			"0", "false", "no", "off", "":
				return false
			_:
				return default_value
	return default_value
