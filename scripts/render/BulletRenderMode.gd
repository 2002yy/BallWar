extends RefCounted

# P4.2 prototype switch. Production default is the node path; the batch paths
# exist only for measurement runs and are selected through the environment so
# no user setting, save file or scene resource depends on them.

const LAYOUT_NODES: String = "nodes"
const LAYOUT_BATCH: String = "batch"
const LAYOUT_BATCH_TRAIL: String = "batch_trail"

static var _override: String = ""


static func current() -> String:
	if _override in [LAYOUT_NODES, LAYOUT_BATCH, LAYOUT_BATCH_TRAIL]:
		return _override
	var raw: String = OS.get_environment("BALLWAR_BULLET_LAYOUT").strip_edges().to_lower()
	if raw == LAYOUT_BATCH or raw == LAYOUT_BATCH_TRAIL:
		return raw
	return LAYOUT_NODES


static func set_override(layout: String) -> void:
	_override = layout if layout in [LAYOUT_NODES, LAYOUT_BATCH, LAYOUT_BATCH_TRAIL] else ""


static func is_batch() -> bool:
	return current() != LAYOUT_NODES
