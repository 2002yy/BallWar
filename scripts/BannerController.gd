extends RefCounted
class_name BannerController

const Royal = preload("res://scripts/RoyalCourt.gd")
const Art = preload("res://scripts/render/ArtStyle.gd")

static func show(owner, ui_canvas, old_banner, view_size: Vector2, current_layout: Dictionary, title_text: String, sub_text: String, accent: Color, auto_hide: bool):
    if ui_canvas == null:
        return old_banner
    if old_banner != null and is_instance_valid(old_banner):
        old_banner.queue_free()

    var holder = Control.new()
    holder.position = Vector2.ZERO
    holder.size = view_size
    holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
    ui_canvas.add_child(holder)

    var title = Label.new()
    title.position = Vector2((view_size.x - 460.0) * 0.5, current_layout.get("banner_title_y", 284.0))
    title.size = Vector2(460, 58)
    title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER as HorizontalAlignment
    title.text = title_text
    title.add_theme_font_size_override("font_size", 50)
    title.add_theme_color_override("font_color", accent)
    title.add_theme_color_override("font_outline_color", Color.BLACK)
    title.add_theme_constant_override("outline_size", 8)
    title.name = "Headline"
    holder.add_child(title)

    var sub = Label.new()
    sub.position = Vector2((view_size.x - 340.0) * 0.5, current_layout.get("banner_sub_y", 338.0))
    sub.size = Vector2(340, 24)
    sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER as HorizontalAlignment
    sub.text = sub_text
    sub.add_theme_font_size_override("font_size", 20)
    sub.add_theme_color_override("font_color", Color.WHITE)
    sub.add_theme_color_override("font_outline_color", Color.BLACK)
    sub.add_theme_constant_override("outline_size", 4)
    sub.name = "Verdict"
    holder.add_child(sub)

    # Keep routine dispatches away from the central fight. The final result
    # retains the centre and scales around its own pivot.
    holder.pivot_offset = view_size * 0.5
    # A docked command panel shifts the actual battlefield to the left.
    var board: Rect2 = owner._board_screen_rect() if owner.has_method("_board_screen_rect") else Rect2()
    if board.has_area():
        var shift := board.get_center().x - view_size.x * 0.5
        title.position.x += shift
        sub.position.x += shift
        holder.pivot_offset.x += shift
    var royal_result: bool = not auto_hide and owner.get("runtime") != null and owner.runtime.contest is Royal and owner.is_game_over
    if not auto_hide:
        if royal_result:
            sub.size.x = 560
            sub.position.x = holder.pivot_offset.x - 280
            sub.add_theme_font_size_override("font_size", 18)
        # The centre banner presents the saved result. Keep the backing
        # label's text for serialization without painting over the controls.
        if ui_canvas.get("winner_label") != null and ui_canvas.winner_label.text == title_text:
            ui_canvas.winner_label.hide()
        sub.position.y = title.position.y + 75.0
    if auto_hide:
        var y := maxf(84.0, float(current_layout.get("banner_title_y", 284.0)) * 0.34)
        if owner.runtime.faction_count > 4:
            # Polygon deployments have a gun on the top centreline.
            var offset := minf(145.0, view_size.x * 0.125)
            # Move to the larger clear shoulder of the deployment.
            var side := 1.0 if board.has_area() and board.get_center().x < view_size.x * 0.5 - 50 else -1.0
            title.position.x += side * offset
            sub.position.x += side * offset
        title.position.y = y
        title.size.y = 23
        title.add_theme_font_size_override("font_size", 21)
        title.add_theme_constant_override("outline_size", 5)
        sub.position.y = y + 30
        sub.add_theme_font_size_override("font_size", 15)
        sub.size.y = 19
        holder.pivot_offset.y = y
    holder.scale = Vector2(0.96, 0.96)
    holder.modulate = Color(1, 1, 1, 0)
    var tween = holder.create_tween().set_pause_mode(Tween.TWEEN_PAUSE_STOP)
    if royal_result and owner.battle_fx_enabled and not Art.low_effect():
        tween.tween_interval(0.76)
    tween.tween_property(holder, "scale", Vector2.ONE, 0.28).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
    tween.parallel().tween_property(holder, "modulate", Color(1, 1, 1, 1), 0.24)
    if auto_hide:
        tween.tween_interval(1.2)
        tween.tween_property(holder, "modulate", Color(1, 1, 1, 0), 0.42)
        tween.tween_callback(holder.queue_free)
    else:
        title.add_theme_color_override("font_color", accent)

    return holder


# Called only on the actual terminal event. Use the team verdict even when
# a fallen player wins with the rest of the team.
static func court_letter(holder, rt, winners: Array) -> void:
    if not is_instance_valid(holder) or not holder.has_node("Verdict"):
        return
    const Courier = preload("res://scripts/ui/CourtCourier.gd")
    var me: int = rt.human_faction
    var won := me in winners
    var gun = rt.turrets[me]
    var words := "这一仗我记下啦。下回，咱俩再来！"
    if won:
        words = "赢啦！队长，第一封捷报让我送！"
        if winners.size() == 1:
            words = "嘘……现在可以喊啦！两座门，咱们独赢！"
        elif not gun.is_destroyed and gun.health * 10 <= gun.max_health:
            words = "只剩一丝血，咱们撑到赢啦！"
        elif gun.is_destroyed:
            words = "队友替咱守住了胜利！这封捷报也有你的份！"
    elif winners.size() == 1:
        words = "哎呀，野心家把两座门都攥住了！"
    var heading: Label = holder.get_node("Headline")
    var verdict: Label = holder.get_node("Verdict")
    var x: float = holder.pivot_offset.x
    var y := heading.position.y
    var paper := Panel.new()
    paper.name = "CourtLetter"
    paper.position = Vector2(x - 295, y - 22)
    paper.size = Vector2(590, 308)
    paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var face := StyleBoxFlat.new()
    face.set_corner_radius_all(16)
    face.set_border_width_all(1)
    face.bg_color = Color("#102030f6")
    face.border_color = Color("#6fa09f" if won else "#67798b")
    face.shadow_size = 12
    face.shadow_color = Color("#00000066")
    paper.add_theme_stylebox_override("panel", face)
    holder.add_child(paper)
    holder.move_child(paper, 0)
    for label in [heading, verdict]:
        label.add_theme_constant_override("outline_size", 0)
    heading.add_theme_font_override("font", preload("res://assets/ui/fonts/Headline.tres"))
    var rule := ColorRect.new()
    rule.position = Vector2(47, 216)
    rule.size = Vector2(496, 1)
    rule.color = Color("#446377")
    rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
    paper.add_child(rule)
    verdict.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    verdict.position = Vector2(x - 278, y + 71)
    verdict.size = Vector2(556, 104)
    var row := HBoxContainer.new()
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.position = Vector2(10, 225)
    row.size = Vector2(570, 66)
    row.alignment = BoxContainer.ALIGNMENT_CENTER
    row.add_theme_constant_override("separation", 10)
    paper.add_child(row)
    var bird := Courier.new()
    bird.custom_minimum_size = Vector2(64, 64)
    bird.pose(Courier.Mood.CHEER if won else Courier.Mood.SWEAT)
    row.add_child(bird)
    var caption := Label.new()
    caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
    caption.text = words
    caption.add_theme_font_size_override("font_size", 18)
    caption.add_theme_color_override("font_color", Color("#a2f1d7" if won else "#ffcd9c"))
    row.add_child(caption)
