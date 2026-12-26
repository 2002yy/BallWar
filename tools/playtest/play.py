"""Drive an isolated BallWar window by pixels. No game state or debugger access."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time
import uuid


def publish(path, data):
    temp = path.with_suffix("." + uuid.uuid4().hex)
    temp.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
    # Hard-link publishes a complete file without replacing an existing step.
    try:
        os.link(temp, path)
    finally:
        temp.unlink()


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def launch(folder, args):
    if not args.pack or not args.godot:
        raise SystemExit("start requires --pack and --godot")
    pack = args.pack.resolve(strict=True)
    engine = args.godot.resolve(strict=True)
    with pack.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    folder.mkdir(parents=True, exist_ok=False)
    profile = folder / "profile"
    profile.mkdir()
    env = {k: v for k, v in os.environ.items() if not k.startswith("BALLWAR_")}
    env.update(APPDATA=str(profile), LOCALAPPDATA=str(profile),
               XDG_DATA_HOME=str(profile), BALLWAR_SCREEN_SESSION=str(folder))
    if args.court:
        env["BALLWAR_COURT_STUDY"] = "1"
    if args.trials:
        env["BALLWAR_TRIAL_CARDS"] = "1"
    publish(folder / "session.json", dict(pack_sha256=digest, fps=args.fps,
            resolution=args.size, court=args.court, trials=args.trials))
    driver = Path(__file__).with_name("screen.gd").resolve()
    with (folder / "engine.log").open("wb") as log:
        return subprocess.Popen(
            [engine, "--main-pack", pack, "--windowed", "--resolution", args.size,
             "--fixed-fps", str(args.fps), "--audio-driver", "Dummy", "--script", driver],
            env=env, cwd=folder, stdin=subprocess.DEVNULL, stdout=log, stderr=log,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))


def journal(folder):
    config = read(folder / "session.json")
    lines = ["# 看图试玩", "", f"PCK `{config['pack_sha256']}`  ",
             f"固定 {config['fps']} 帧/秒。表中为累计推进时间，包含菜单，不计看图时间。",
             "", "|画面|操作|预期|看完画面后的判断|", "|---|---|---|---|"]
    for file in sorted(folder.glob("[0-9][0-9][0-9][0-9].done")):
        entry = read(file.with_suffix(".json"))
        follow = folder / f"{int(file.stem) + 1:04}.json"
        note = read(follow)["saw"] if follow.exists() else ""
        elapsed = read(file)["frame"] / config["fps"]
        action = entry["action"]
        if "x" in entry:
            action += f" ({entry['x']}, {entry['y']})"
        if "key" in entry:
            action += " " + entry["key"]
        cells = [f"[{file.stem} · {elapsed:.1f}s]({file.stem}.png)", action, entry["expect"], note]
        lines.append("|" + "|".join(c.replace("|", "\\|").replace("\n", " ") for c in cells) + "|")
    (folder / "review.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("action", choices=["start", "move", "click", "right", "up", "down", "key", "wait", "stop"])
    parser.add_argument("params", nargs="*")
    parser.add_argument("--pack", type=Path)
    parser.add_argument("--godot", type=Path)
    parser.add_argument("--size", default="1280x720")
    parser.add_argument("--fps", type=int, choices=[12, 30, 60], default=60)
    parser.add_argument("--court", action="store_true")
    parser.add_argument("--trials", action="store_true")
    parser.add_argument("--seconds", type=float, default=0.5)
    parser.add_argument("--expect", default="")
    parser.add_argument("--saw", default="", help="What you saw in the preceding screenshot")
    args = parser.parse_args()
    if not 0 <= args.seconds <= 120:
        parser.error("Use 0..120 seconds")
    folder = args.folder.resolve()
    action = args.action
    if (folder / "closed").exists():
        parser.error("Window closed. Use a fresh session folder.")
    if action == "start" and args.params:
        parser.error("Unexpected start arguments")
    payload = dict(action=action, expect=args.expect, saw=args.saw)
    process = launch(folder, args) if action == "start" else None
    config = read(folder / "session.json")
    fps = config["fps"]
    payload["frames"] = max(1, round(args.seconds * fps))
    step = 0
    while (folder / f"{step:04}.done").exists():
        step += 1
    prefix = folder / f"{step:04}"
    if prefix.with_suffix(".json").exists():
        parser.error("Session stopped or command still pending. Check engine.log")
    if action in ("click", "move", "right", "up", "down"):
        if len(args.params) != 2 or not step:
            parser.error("Provide x y after the initial screenshot")
        x, y = map(int, args.params)
        prev = read(folder / f"{step-1:04}.done")
        if not (0 <= x < prev["width"] and 0 <= y < prev["height"]):
            parser.error("Position outside last screenshot")
        payload.update(x=x, y=y)
    elif action == "key":
        if len(args.params) != 1:
            parser.error("Pass one Godot key name")
        payload.update(key=args.params[0])
    elif args.params:
        parser.error("Unexpected arguments")
    publish(prefix.with_suffix(".json"), payload)
    if action == "stop":
        journal(folder)
        return
    deadline = time.monotonic() + 180
    while not prefix.with_suffix(".done").exists():
        if (folder / "closed").exists() or time.monotonic() >= deadline or (process and process.poll() is not None):
            raise SystemExit(f"No screenshot. See {folder / 'engine.log'}")
        time.sleep(0.05)
    result = read(prefix.with_suffix(".done"))
    journal(folder)
    print(f"{step:04} {result['frame']/fps:.2f}s {result['width']}x{result['height']}")


if __name__ == "__main__":
    main()
