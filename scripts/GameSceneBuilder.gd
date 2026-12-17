extends RefCounted
class_name GameSceneBuilder

# Owner callback contract for the current builder wiring.
# Required methods:
# - _on_scores_changed(counts: Dictionary)
# - _on_turret_destroyed(faction_id: int)
# - _on_turret_burst_lock_changed(faction_id: int, locked: bool)
# - _on_turret_burst_progress(faction_id: int, remaining: int)
# - _on_chamber_release_requested(faction_id, bullet_count, chamber)
# - _on_ball_count_changed(faction_id: int, count: int)
# Keep this list aligned with Main.gd or any alternate runtime owner.

static func create_battlefield(owner, game_layer: Node, grid_size: int, current_layout: Dictionary, view_size: Vector2, map_id: String = MapRules.DEFAULT_MAP, faction_count: int = 4) -> Dictionary:
    var battlefield = Battlefield.new()
    battlefield.configure(grid_size, MapRules.shape_id(map_id), faction_count, map_id)
    var battlefield_rect: Rect2 = current_layout.get("battlefield_rect", Rect2())
    var map_pixel_size: float = battlefield.grid_size * battlefield.cell_size
    var origin: Vector2 = battlefield_rect.position
    if battlefield_rect.size == Vector2.ZERO:
        origin = Vector2((view_size.x - map_pixel_size) * 0.5, current_layout.get("map_y", 96.0))
    battlefield.position = origin
    battlefield.scores_changed.connect(Callable(owner, "_on_scores_changed"))
    game_layer.add_child(battlefield)

    var bullet_trail_layer = BulletTrailLayer.new()
    bullet_trail_layer.name = "BulletTrailLayer"
    bullet_trail_layer.z_index = 29
    game_layer.add_child(bullet_trail_layer)

    var bullet_container = BulletPool.new()
    bullet_container.name = "BulletPool"
    game_layer.add_child(bullet_container)
    bullet_container.set_trail_layer(bullet_trail_layer)

    return {
        "battlefield": battlefield,
        "bullet_container": bullet_container,
        "bullet_trail_layer": bullet_trail_layer,
        "chamber_scale": current_layout.get("chamber_scale", 0.80),
    }

static func create_turrets(owner, game_layer: Node, battlefield, bullet_container, current_layout: Dictionary = {}, random_streams: MatchRandom = null) -> Dictionary:
    var turrets: Dictionary = {}
    var positions: Dictionary = current_layout.get("turret_positions", {})
    var aim_at_center: Dictionary = {}
    var ring_scan: Dictionary = {}
    var scan_speed: Dictionary = {}
    var size: float = battlefield.grid_size * battlefield.cell_size
    var origin: Vector2 = battlefield.position
    var count: int = int(battlefield.get("faction_count"))
    var shape_id: String = str(battlefield.get("shape_id"))
    # M1-4 T0: map definition may supply continuous turret spawn coordinates and
    # an explicit aim mode. They are authoritative over the classic layout
    # snapshot; maps without them keep the historical layout path unchanged.
    var spawn_map_id: String = str(battlefield.get("map_id")) if battlefield.get("map_id") != null else ""
    var map_spawns: Array = MapRules.turret_spawns(spawn_map_id)
    if not map_spawns.is_empty():
        positions = {}
        for entry in map_spawns:
            var spawn_faction: int = int(entry.get("faction", -1))
            if spawn_faction < 0 or spawn_faction >= count or positions.has(spawn_faction):
                continue
            var spawn_cell: Vector2 = entry.get("cell", Vector2.ZERO)
            positions[spawn_faction] = origin + spawn_cell * float(battlefield.cell_size)
            var spawn_aim: String = str(entry.get("aim", "center"))
            aim_at_center[spawn_faction] = spawn_aim == "center"
            ring_scan[spawn_faction] = spawn_aim == "ring360"
            scan_speed[spawn_faction] = float(entry.get("scan_speed", 0.95))
    if positions.is_empty():
        if shape_id != "":
            var points: Array = MapDefinition.edge_midpoints_local(shape_id, size, 0.08)
            for faction in range(count):
                if faction < points.size():
                    positions[faction] = origin + (points[faction] as Vector2)
        else:
            var margin: float = 16.0
            for faction in range(count):
                var in_left: bool = faction % 2 == 0
                var in_top: bool = faction < maxi(2, count / 2) or faction < 2
                var px: float = origin.x + (margin if in_left else size - margin)
                var py: float = origin.y + (margin if in_top else size - margin)
                positions[faction] = Vector2(px, py)

    for faction_id in positions.keys():
        var turret = Turret.new()
        if random_streams != null:
            turret.sweep_random = random_streams.get_stream(MatchRandom.Stream.TURRET, faction_id)
            turret.projectile_random = random_streams.get_stream(MatchRandom.Stream.PROJECTILE, faction_id)
        turret.setup(faction_id, positions[faction_id], battlefield, bullet_container)
        if bool(ring_scan.get(faction_id, false)):
            turret.ring_scan = true
            turret.ring_scan_speed = float(scan_speed.get(faction_id, 0.95))
        elif bool(aim_at_center.get(faction_id, false)):
            turret.aim_at_center = true
        turret.name = "Turret_%s" % GameConfig.faction_name(faction_id)
        turret.destroyed.connect(Callable(owner, "_on_turret_destroyed"))
        turret.burst_lock_changed.connect(Callable(owner, "_on_turret_burst_lock_changed"))
        turret.burst_progress.connect(Callable(owner, "_on_turret_burst_progress"))
        game_layer.add_child(turret)
        turrets[faction_id] = turret

    for turret in turrets.values():
        turret.set_all_turrets(turrets)

    return turrets

static func create_control_chambers(owner, game_layer: Node, battlefield, turrets: Dictionary, current_layout: Dictionary, chamber_scale: float, view_size: Vector2, random_streams: MatchRandom = null) -> Dictionary:
    var chambers: Dictionary = {}
    var probe_chamber = ControlChamber.new()
    var scaled_size: Vector2 = probe_chamber.chamber_size * chamber_scale
    probe_chamber.free()
    var chamber_positions: Dictionary = current_layout.get("chamber_positions", {})
    if chamber_positions.is_empty():
        var map_left: float = battlefield.position.x
        var map_size: float = battlefield.grid_size * battlefield.cell_size
        var gap_x: float = current_layout.get("chamber_gap", 10.0)
        var top_gap_y: float = current_layout.get("chamber_top_turret_gap", 18.0)
        var bottom_gap_y: float = current_layout.get("chamber_bottom_turret_gap", 8.0)

        var blue_turret = turrets.get(GameConfig.Faction.BLUE, null)
        var red_turret = turrets.get(GameConfig.Faction.RED, null)
        var green_turret = turrets.get(GameConfig.Faction.GREEN, null)
        var yellow_turret = turrets.get(GameConfig.Faction.YELLOW, null)

        var left_x: float = map_left - scaled_size.x - gap_x
        var right_x: float = map_left + map_size + gap_x
        var top_y: float = current_layout.get("left_chamber_y_top", 110.0)
        var bottom_y: float = current_layout.get("left_chamber_y_bottom", 360.0)

        if blue_turret != null:
            left_x = blue_turret.global_position.x - scaled_size.x - gap_x
            top_y = blue_turret.global_position.y - top_gap_y
        elif red_turret != null:
            top_y = red_turret.global_position.y - top_gap_y

        if red_turret != null:
            right_x = red_turret.global_position.x + gap_x

        if green_turret != null:
            bottom_y = green_turret.global_position.y - scaled_size.y - bottom_gap_y
        elif yellow_turret != null:
            bottom_y = yellow_turret.global_position.y - scaled_size.y - bottom_gap_y

        left_x = clampf(left_x, 10.0, map_left - scaled_size.x - 2.0)
        right_x = clampf(right_x, map_left + map_size + 2.0, view_size.x - scaled_size.x - 10.0)
        top_y = clampf(top_y, 58.0, view_size.y - scaled_size.y - 70.0)
        bottom_y = clampf(bottom_y, top_y + scaled_size.y + 6.0, view_size.y - scaled_size.y - 10.0)

        var layout_count: int = int(battlefield.get("faction_count"))
        var layout_shape: String = str(battlefield.get("shape_id"))
        if layout_count == 4 and layout_shape == "":
            chamber_positions = {
                GameConfig.Faction.BLUE: Vector2(left_x, top_y),
                GameConfig.Faction.RED: Vector2(right_x, top_y),
                GameConfig.Faction.GREEN: Vector2(left_x, bottom_y),
                GameConfig.Faction.YELLOW: Vector2(right_x, bottom_y),
            }
        else:
            var map_world_left: float = battlefield.global_position.x if battlefield.is_inside_tree() else battlefield.position.x
            var dyn_left_x: float = clampf(map_world_left - scaled_size.x - gap_x, 8.0, view_size.x - scaled_size.x - 8.0)
            var dyn_right_x: float = clampf(map_world_left + map_size + gap_x, 8.0, view_size.x - scaled_size.x - 8.0)
            # Mirrors LayoutCoordinator._calculate_dynamic_chamber_positions:
            # start below the top bar and keep board content <= 562 px tall.
            var dyn_top: float = 108.0
            var row_spacing: float = 4.0 if layout_count > 6 else 22.0
            for faction in range(layout_count):
                var is_left: bool = faction % 2 == 0
                var row: int = faction / 2
                var max_y: float = maxf(dyn_top, view_size.y - 8.0 - scaled_size.y)
                var y: float = clampf(dyn_top + float(row) * (scaled_size.y + row_spacing), dyn_top, max_y)
                chamber_positions[faction] = Vector2(dyn_left_x if is_left else dyn_right_x, y)

    for faction_id in chamber_positions.keys():
        var chamber = ControlChamber.new()
        if random_streams != null:
            chamber.random_source = random_streams.get_stream(MatchRandom.Stream.CHAMBER, faction_id)
        chamber.setup(faction_id, chamber_positions[faction_id])
        chamber.set_linked_turret(turrets.get(faction_id, null))
        chamber.scale = Vector2.ONE * chamber_scale
        chamber.name = "Chamber_%s" % GameConfig.faction_name(faction_id)
        chamber.release_requested.connect(Callable(owner, "_on_chamber_release_requested"))
        chamber.ball_count_changed.connect(Callable(owner, "_on_ball_count_changed"))
        game_layer.add_child(chamber)
        chambers[faction_id] = chamber

    return chambers
