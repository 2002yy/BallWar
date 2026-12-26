"""Collect reviewer annotations and local screenshot links across isolated sessions."""
import argparse
import json
from pathlib import Path
from urllib.parse import quote


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def cell(text):
    return text.replace("|", "\\|").replace("\n", " ")


def collect(root):
    groups = {}
    for path in sorted(root.glob("*/session.json")):
        folder = path.parent
        if not (folder / "review.md").is_file():
            continue
        config = read(path)
        sha = config["pack_sha256"]
        frames = sorted(folder.glob("[0-9][0-9][0-9][0-9].done"))
        if not frames:
            continue
        name = quote(folder.name)
        label = f"[{cell(folder.name)}]({name}/review.md)"
        notes = folder / "observations.json"
        marks = read(notes) if notes.exists() else []
        bullets = []
        for step, topic, note in marks:
            if not (folder / f"{step:04}.done").exists() or not (folder / f"{step:04}.png").exists():
                raise ValueError(f"Missing evidence: {folder.name}/{step:04}")
            bullets.append(f"[{cell(topic)} · {step:04}]({name}/{step:04}.png) {cell(note)}")
        if not any(topic == "结果" for _, topic, _ in marks):
            bullets.append("未记录结算或淘汰")
        profile = f"{config['resolution']} / {config['fps']} fps"
        if config["court"]:
            profile += " / 王城试验"
        if config["trials"]:
            profile += " / 新牌"
        groups.setdefault(sha, []).append(
            f"|{label}|{profile}|{len(frames)}|{'<br>'.join(bullets)}|")
    lines = ["# 试玩对照", "", "按游戏包分组。点场次看操作记录，点观察项看原图。只统计已落盘的截图。"]
    for sha, rows in groups.items():
        lines += ["", f"## PCK `{sha}`", "", "|场次|环境|截图|观察与结果|", "|---|---|---:|---|", *rows]
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    print(collect(args.root.resolve(strict=True)), end="")


if __name__ == "__main__":
    main()
