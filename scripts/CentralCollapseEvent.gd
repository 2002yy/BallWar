extends RefCounted
class_name CentralCollapseEvent

# G5-E2-A: a single, fixed central-cross collapse. It is an experiment on top of
# the merged neutral-territory contract: it only rewrites owners through the
# existing atomic neutralize_region transaction. It never damages turrets,
# changes turret ownership, touches walls, industry or gravity.

const EVENT_ID: String = "central_cross_collapse"
const VERSION: int = 1
const PREVIEW_TICK: int = 21000
const APPLY_TICK: int = 21600
const WIDTH_RATIO: float = 0.15
const MIN_WIDTH: int = 2

var _enabled: bool = false
var _preview_tick: int = PREVIEW_TICK
var _apply_tick: int = APPLY_TICK
var _width: int = 6
var _announced: bool = false
var _triggered: bool = false
var _applied_tick: int = -1
var _changed_cells: int = 0
var _excluded_cells: int = 0
var _region_cells: int = 0


# About 15% of the side, rounded to the nearest legal even width. Ties round
# away from zero, so 20 -> 4, 30 -> 4, 40 -> 6, 50 -> 8, 60 -> 8.
static func width_for_grid(grid_size: int) -> int:
	if grid_size < 4 or grid_size % 2 != 0:
		return 0
	var half_width: int = int(round(float(grid_size) * WIDTH_RATIO * 0.5))
	var width: int = half_width * 2
	return clampi(width, MIN_WIDTH, grid_size - 2)


static func cross_area(grid_size: int, width: int) -> int:
	return 2 * width * grid_size - width * width


# Two centered bands. The geometry uses the map centre, never a faction rank or
# a random cell, so it satisfies horizontal, vertical and 90-degree symmetry.
static func cross_cells(grid_size: int, width: int) -> Array:
	var cells: Array = []
	if grid_size < 4 or width < MIN_WIDTH or width >= grid_size or width % 2 != 0:
		return cells
	var start: int = (grid_size - width) / 2
	var seen: Dictionary = {}
	for x in range(start, start + width):
		for y in range(grid_size):
			var cell := Vector2i(x, y)
			if not seen.has(cell):
				seen[cell] = true
				cells.append(cell)
	for y in range(start, start + width):
		for x in range(grid_size):
			var cell := Vector2i(x, y)
			if not seen.has(cell):
				seen[cell] = true
				cells.append(cell)
	return cells


func enable(grid_size: int, preview_tick: int, apply_tick: int, width: int) -> bool:
	if grid_size < 4 or grid_size % 2 != 0:
		return false
	if width < MIN_WIDTH or width >= grid_size or width % 2 != 0:
		return false
	if preview_tick < 0 or apply_tick <= preview_tick:
		return false
	_enabled = true
	_preview_tick = preview_tick
	_apply_tick = apply_tick
	_width = width
	_announced = false
	_triggered = false
	_applied_tick = -1
	_changed_cells = 0
	_excluded_cells = 0
	_region_cells = cross_area(grid_size, width)
	return true


func is_enabled() -> bool:
	return _enabled


func is_triggered() -> bool:
	return _triggered


func width() -> int:
	return _width


func preview_tick() -> int:
	return _preview_tick


func apply_tick() -> int:
	return _apply_tick


func changed_cells() -> int:
	return _changed_cells


func applied_tick() -> int:
	return _applied_tick


func region_cells() -> int:
	return _region_cells


func excluded_cells() -> int:
	return _excluded_cells


# Returns {preview, applied, changed, width, region_cells}. It is safe to call
# every tick: preview is announced once and the region is neutralized once.
func tick(match_tick: int, battlefield) -> Dictionary:
	var result: Dictionary = {}
	if not _enabled or battlefield == null:
		return result
	if not _announced and match_tick >= _preview_tick:
		_announced = true
		result["preview"] = true
	if not _triggered and match_tick >= _apply_tick:
		var cells: Array = cross_cells(int(battlefield.grid_size), _width)
		if cells.is_empty():
			return result
		# One atomic transaction: neutralize_region validates every cell before
		# it commits, so a failure leaves the owner grid unchanged.
		var changed: int = int(battlefield.neutralize_region(cells))
		_triggered = true
		_applied_tick = match_tick
		_changed_cells = changed
		result["applied"] = true
		result["changed"] = changed
		result["width"] = _width
		result["region_cells"] = _region_cells
	return result


func export_state() -> Dictionary:
	return {
		"version": VERSION,
		"event_id": EVENT_ID,
		"width": _width,
		"preview_tick": _preview_tick,
		"apply_tick": _apply_tick,
		"announced": _announced,
		"triggered": _triggered,
		"applied_tick": _applied_tick,
		"changed_cells": _changed_cells,
		"excluded_cells": _excluded_cells,
		"region_cells": _region_cells,
	}


func import_state(data: Dictionary, grid_size: int) -> bool:
	if not data is Dictionary:
		return false
	if int(data.get("version", -1)) != VERSION:
		return false
	if str(data.get("event_id", "")) != EVENT_ID:
		return false
	var width: int = int(data.get("width", 0))
	if width < MIN_WIDTH or width >= grid_size or width % 2 != 0:
		return false
	var preview: int = int(data.get("preview_tick", -1))
	var apply: int = int(data.get("apply_tick", -1))
	if preview < 0 or apply <= preview:
		return false
	if not data.get("announced") is bool or not data.get("triggered") is bool:
		return false
	var triggered: bool = bool(data.get("triggered"))
	var applied_tick: int = int(data.get("applied_tick", -1))
	var changed: int = int(data.get("changed_cells", 0))
	var excluded: int = int(data.get("excluded_cells", 0))
	var region: int = int(data.get("region_cells", 0))
	if excluded != 0:
		return false
	if region != cross_area(grid_size, width):
		return false
	if triggered:
		if applied_tick < apply or changed <= 0 or changed > region:
			return false
	else:
		if applied_tick != -1 or changed != 0:
			return false
	_enabled = true
	_width = width
	_preview_tick = preview
	_apply_tick = apply
	_announced = bool(data.get("announced"))
	_triggered = triggered
	_applied_tick = applied_tick
	_changed_cells = changed
	_excluded_cells = excluded
	_region_cells = region
	return true
