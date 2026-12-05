extends SceneTree

# P4.4 micro-benchmark: compare cell-query paths on identical positions, in one
# process, interleaved round by round so CPU state affects every variant alike.
#
# Variants:
#   base      bf.world_to_cell(global) + is_inside + compare (production)
#   reuse     bf.local_to_cell(local) + is_inside + compare (A1)
#   fastcell  local margin check, fallback to base (B)
#   fastboth  local margin check, fallback to reuse (A2+B)

const POSITIONS: int = 6000
const ROUNDS: int = 40
const BATTLEFIELD_GRID: int = 40

var _bf = null
var _locals: Array[Vector2] = []
var _globals: Array[Vector2] = []
var _cells: Array[Vector2i] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var root_node := Node2D.new()
	root.add_child(root_node)
	_bf = Battlefield.new()
	_bf.configure(BATTLEFIELD_GRID)
	root_node.add_child(_bf)
	await process_frame

	var span: float = float(_bf.grid_size * _bf.cell_size)
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	for i in POSITIONS:
		var local := Vector2(rng.randf_range(0.0, span), rng.randf_range(0.0, span))
		_locals.append(local)
		_globals.append(_bf.to_global(local))
		_cells.append(_bf.world_to_cell(_globals[i]))

	var sums: Dictionary = {}
	for name in ["base", "reuse", "fastcell", "fastboth", "roundtrip", "noop"]:
		sums[name] = []
	for round in ROUNDS:
		for name in ["base", "reuse", "fastcell", "fastboth", "roundtrip", "noop"]:
			var started: int = Time.get_ticks_usec()
			var hits: int = _run_variant(name)
			sums[name].append(Time.get_ticks_usec() - started)
			if round == 0:
				print("[MICRO] %s hits=%d" % [name, hits])

	for name in ["base", "reuse", "fastcell", "fastboth", "roundtrip", "noop"]:
		var values: Array = sums[name]
		values.sort()
		var median: int = values[values.size() / 2]
		var per_op: float = float(median) / float(POSITIONS)
		print("[MICRO] %-8s median %.1f us / %d pos = %.3f us per bullet" % [name, median, POSITIONS, per_op])
	quit(0)


func _run_variant(name: String) -> int:
	var hits: int = 0
	var size: float = float(_bf.cell_size)
	for i in POSITIONS:
		var cell: Vector2i
		match name:
			"base":
				cell = _bf.world_to_cell(_globals[i])
				if not _bf.is_inside(cell):
					continue
				if cell == _cells[i]:
					hits += 1
					continue
			"reuse":
				cell = _bf.local_to_cell(_locals[i])
				if not _bf.is_inside(cell):
					continue
				if cell == _cells[i]:
					hits += 1
					continue
			"fastcell":
				if _bf.local_in_cell_margin(_cells[i], _locals[i], 0.05):
					hits += 1
					continue
				cell = _bf.world_to_cell(_globals[i])
				if not _bf.is_inside(cell):
					continue
			"fastboth":
				if _bf.local_in_cell_margin(_cells[i], _locals[i], 0.05):
					hits += 1
					continue
				cell = _bf.local_to_cell(_locals[i])
				if not _bf.is_inside(cell):
					continue
			"roundtrip":
				# Ceiling probe: cost of the two transforms the move stage pays
				# when global_position stays the authoritative state.
				var local: Vector2 = _bf.to_local(_globals[i])
				var back: Vector2 = _bf.to_global(local)
				if back == _globals[i]:
					hits += 1
			"noop":
				hits += 1
	return hits
