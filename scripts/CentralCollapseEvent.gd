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
var _failed: bool = false
var _applied_tick: int = -1
var _changed_cells: int = 0
var _loss: Array[int] = [0, 0, 0, 0]
var _excluded_cells: int = 0
var _region_cells: int = 0


# About 15% of the side, rounded to the nearest legal even width. Ties round
# away from zero, so 20 -> 4, 30 -> 4, 40 -> 6, 50 -> 8, 60 -> 10.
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
	_failed = false
	_applied_tick = -1
	_changed_cells = 0
	_loss = [0, 0, 0, 0]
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


func loss() -> Array[int]:
	return _loss.duplicate()


func has_failed() -> bool:
	return _failed


func applied_tick() -> int:
	return _applied_tick


func region_cells() -> int:
	return _region_cells


func excluded_cells() -> int:
	return _excluded_cells


# Returns {preview, applied, changed, width, region_cells} or
# {failed, error}. It is safe to call every tick: preview is announced once and
# the region is neutralized once. A legal "all target cells already neutral"
# result is a success with changed=0; an invalid owner or a transaction mismatch
# is a failure and stops future attempts instead of being reported as success.
func tick(match_tick: int, battlefield) -> Dictionary:
	var result: Dictionary = {}
	if not _enabled or _failed or battlefield == null:
		return result
	if not _announced and match_tick >= _preview_tick:
		_announced = true
		result["preview"] = true
	if not _triggered and match_tick >= _apply_tick:
		var cells: Array = cross_cells(int(battlefield.grid_size), _width)
		if cells.is_empty():
			_failed = true
			result["failed"] = true
			result["error"] = "empty cross region"
			return result
		var pending: int = 0
		var loss: Array[int] = [0, 0, 0, 0]
		for cell in cells:
			var owner: int = int(battlefield.owner_at(cell))
			if owner < 0 or owner > 4:
				_failed = true
				result["failed"] = true
				result["error"] = "invalid owner in cross region"
				return result
			if owner != 4:
				pending += 1
				loss[owner] += 1
		var changed: int = 0
		if pending > 0:
			# One atomic transaction: neutralize_region validates every cell
			# before it commits, so a failure leaves the owner grid unchanged.
			changed = int(battlefield.neutralize_region(cells))
			if changed != pending:
				_failed = true
				result["failed"] = true
				result["error"] = "neutralize transaction mismatch"
				return result
		_triggered = true
		_applied_tick = match_tick
		_changed_cells = changed
		_loss = loss
		result["applied"] = true
		result["changed"] = changed
		result["loss"] = loss.duplicate()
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
		"failed": _failed,
		"applied_tick": _applied_tick,
		"changed_cells": _changed_cells,
		"loss": _loss.duplicate(),
		"excluded_cells": _excluded_cells,
		"region_cells": _region_cells,
	}


# One validation path shared by Codec and import_state. `match_tick` is the
# authoritative save tick; -1 skips only the time cross-checks.
static func validate_state(data, grid_size: int, match_tick: int = -1) -> Dictionary:
	if not data is Dictionary:
		return {"ok": false, "error": "central collapse shape"}
	if int(data.get("version", -1)) != VERSION or typeof(data.get("version")) != TYPE_INT:
		return {"ok": false, "error": "central collapse version"}
	if str(data.get("event_id", "")) != EVENT_ID:
		return {"ok": false, "error": "central collapse event id"}
	var width = data.get("width")
	if not width is int or int(width) < MIN_WIDTH or int(width) >= grid_size or int(width) % 2 != 0:
		return {"ok": false, "error": "central collapse width"}
	var preview = data.get("preview_tick")
	var apply = data.get("apply_tick")
	if not preview is int or not apply is int or int(preview) < 0 or int(apply) <= int(preview):
		return {"ok": false, "error": "central collapse ticks"}
	if not data.get("announced") is bool or not data.get("triggered") is bool or not data.get("failed") is bool:
		return {"ok": false, "error": "central collapse flags"}
	if bool(data.get("failed")):
		return {"ok": false, "error": "central collapse failed state"}
	var triggered: bool = bool(data.get("triggered"))
	var announced: bool = bool(data.get("announced"))
	var applied_tick = data.get("applied_tick")
	var changed = data.get("changed_cells")
	var excluded = data.get("excluded_cells")
	var region = data.get("region_cells")
	if not applied_tick is int or not changed is int or not excluded is int or not region is int:
		return {"ok": false, "error": "central collapse counters"}
	var area: int = cross_area(grid_size, int(width))
	if int(region) != area or int(excluded) != 0:
		return {"ok": false, "error": "central collapse region"}
	var loss = data.get("loss")
	if not loss is Array or (loss as Array).size() != 4:
		return {"ok": false, "error": "central collapse loss shape"}
	var loss_total: int = 0
	for value in loss:
		if not value is int or int(value) < 0:
			return {"ok": false, "error": "central collapse loss value"}
		loss_total += int(value)
	if triggered:
		if not announced:
			return {"ok": false, "error": "central collapse triggered before preview"}
		if int(applied_tick) < int(apply) or int(changed) < 0 or int(changed) > area:
			return {"ok": false, "error": "central collapse applied state"}
		if int(applied_tick) > match_tick and match_tick >= 0:
			return {"ok": false, "error": "central collapse applied after the save"}
		if loss_total != int(changed):
			return {"ok": false, "error": "central collapse loss total"}
	else:
		if int(applied_tick) != -1 or int(changed) != 0 or loss_total != 0:
			return {"ok": false, "error": "central collapse unapplied state"}
		if match_tick >= 0 and match_tick > int(apply):
			return {"ok": false, "error": "central collapse missed trigger"}
	if match_tick >= 0:
		if match_tick > int(preview) and not announced:
			return {"ok": false, "error": "central collapse missed preview"}
		if match_tick < int(preview) and announced:
			return {"ok": false, "error": "central collapse preview before its tick"}
	return {"ok": true}


func import_state(data: Dictionary, grid_size: int, match_tick: int = -1) -> bool:
	var check: Dictionary = validate_state(data, grid_size, match_tick)
	if not bool(check.get("ok", false)):
		return false
	_enabled = true
	_width = int(data.get("width"))
	_preview_tick = int(data.get("preview_tick"))
	_apply_tick = int(data.get("apply_tick"))
	_announced = bool(data.get("announced"))
	_triggered = bool(data.get("triggered"))
	_failed = false
	_applied_tick = int(data.get("applied_tick"))
	_changed_cells = int(data.get("changed_cells"))
	_loss.clear()
	for value in data.get("loss"):
		_loss.append(int(value))
	_excluded_cells = int(data.get("excluded_cells"))
	_region_cells = int(data.get("region_cells"))
	return true
