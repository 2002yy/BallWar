extends Node

# ProjectSettings loads a custom font before the editor imports its TTFs
# on a clean checkout. Install it once at runtime, before any scene is built.
func _init() -> void:
	var body := preload("res://assets/ui/fonts/Body.tres")
	ThemeDB.fallback_font = body
	ThemeDB.get_default_theme().default_font = body
