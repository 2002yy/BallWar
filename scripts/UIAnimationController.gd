extends RefCounted
class_name UIAnimationController

static func animate_menu_and_title(ui_time: float, menu_title_label, menu_start_button, menu_continue_button, game_title_label, winner_label) -> void:
    if menu_title_label != null and is_instance_valid(menu_title_label):
        menu_title_label.rotation = sin(ui_time * 1.2) * 0.01

    if menu_start_button != null and is_instance_valid(menu_start_button):
        var pulse: float = 1.0 + 0.03 * sin(ui_time * 2.8)
        menu_start_button.scale = Vector2(pulse, pulse)

    if menu_continue_button != null and is_instance_valid(menu_continue_button):
        var cpulse: float = 1.0 + 0.02 * sin(ui_time * 2.2 + 0.8)
        menu_continue_button.scale = Vector2(cpulse, cpulse)

    if game_title_label != null and is_instance_valid(game_title_label):
        var t: float = 1.0 + 0.018 * sin(ui_time * 2.0)
        game_title_label.scale = Vector2(t, t)

    if winner_label != null and is_instance_valid(winner_label) and winner_label.text != "":
        var w: float = 1.0 + 0.04 * sin(ui_time * 3.0)
        winner_label.scale = Vector2(w, w)

static func animate_add_ball_buttons(paused: bool, add_ball_buttons: Dictionary, add_ball_button_base_positions: Dictionary, ui_time: float) -> void:
    # 暂停时不动游戏内 UI，避免暂停后按钮还像在运行。
    if paused:
        return

    # V03.2：这里原来是每帧 ±2.2px 上下浮动 + ±2.8% 缩放呼吸，注释写着"呼吸"。
    # 代价是 4 块按钮每帧改 position/scale，必然触发一次整份绘制命令重建：
    # 实测按钮层 p50 +0.14ms、p95 +0.9ms、canvas 绘制项 +178。
    # 收益是在 88x46 的按钮上几乎看不出来的抖动，而且和"静止的机器"这个
    # 视觉方向相反 —— 悬停/按下的反馈现在由玻璃材质自己给（发光 + 面板变亮）。
    # 所以改成"只在需要时归位"：布局变了才写一次，空闲时零重绘。
    # ui_time 保留在签名里，调用方不用改；要恢复抖动把下面的 else 分支改回去即可。
    for faction_id in add_ball_buttons.keys():
        var button: Button = add_ball_buttons[faction_id] as Button
        if button == null or not is_instance_valid(button):
            continue
        if not add_ball_button_base_positions.has(faction_id):
            continue

        var base_pos: Vector2 = add_ball_button_base_positions[faction_id]
        if button.position != base_pos:
            button.position = base_pos
        if button.scale != Vector2.ONE:
            button.scale = Vector2.ONE

