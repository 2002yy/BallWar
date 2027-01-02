"""A local referee. Review seat briefs and submit only manually approved choices."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import time

from play import publish, read


def launch(folder, args):
    engine = args.godot.resolve(strict=True)
    pack = args.pack.resolve(strict=True)
    seats = sorted(args.seats)
    if 0 not in seats or len(set(seats)) != len(seats) or len(seats) < 2:
        raise ValueError("include player seat 0 and at least one distinct AI seat")
    if not 0 < args.seed < 2**53 or not 1 <= args.rounds <= 60:
        raise ValueError("invalid seed or number of rounds")
    folder.mkdir(parents=True, exist_ok=False)
    profile = folder / "profile"
    profile.mkdir()
    env = {k: v for k, v in os.environ.items() if not k.startswith("BALLWAR_")}
    env.update(APPDATA=profile.as_posix(), LOCALAPPDATA=profile.as_posix(),
               XDG_DATA_HOME=profile.as_posix(), BALLWAR_COUNCIL=folder.as_posix(),
               BALLWAR_COURT_STUDY="1", BALLWAR_TRIAL_CARDS="1")
    with pack.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    publish(folder / "session.json", dict(seed=args.seed, seats=seats,
            rounds=args.rounds, pack_sha256=digest))
    driver = Path(__file__).with_suffix(".gd").resolve()
    with (folder / "engine.log").open("wb") as log:
        process = subprocess.Popen(
            [engine, "--main-pack", pack, "--windowed", "--resolution", "1440x810",
             "--fixed-fps", "12", "--audio-driver", "Dummy", "--script", driver],
            env=env, cwd=folder, stdin=subprocess.DEVNULL, stdout=log, stderr=log,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    print("Godot PID", process.pid, "See r00-host.json or engine.log")


def approve(folder, step, lines):
    if (folder / "end.json").exists() or (folder / "stop").exists():
        raise ValueError("session closed")
    prefix = f"r{step:02d}"
    host = read(folder / (prefix + "-host.json"))
    choices = host["options"]
    orders = {}
    for line in lines:
        seat, target, speech = map(int, line.split(":"))
        key = str(seat)
        if key not in choices or key in orders:
            raise ValueError("unknown or repeated seat")
        if target not in choices[key]["focus"] or speech not in choices[key]["say"]:
            raise ValueError(f"illegal order for seat {key}")
        orders[key] = [target, speech]
    if choices.keys() != orders.keys():
        raise ValueError("all seats must commit together")
    publish(folder / (prefix + "-orders.json"), dict(tick=host["public"]["tick"], orders=orders))


def plan(seats, lines):
    priorities = {}
    for line in lines:
        key, values = line.split(":")
        row = list(map(int, values.split(",")))
        if (key in priorities or str(int(key)) != key or int(key) not in seats
                or len(set(row)) != len(row) or int(key) in row
                or not all(0 <= v <= 9 for v in row)):
            raise ValueError("invalid priority list")
        priorities[key] = row
    if len(priorities) != len(seats):
        raise ValueError("one plan per controlled seat")
    return priorities


def standing(host, priorities):
    lines = []
    for key, choices in host["options"].items():
        target = next((v for v in priorities[key] if v in choices["focus"]
                       and (v < 7 or host["public"]["gates"][v-7] != int(key))), -1)
        lines.append(f"{key}:{target}:-1")
    return lines


def continue_match(folder, source, lines, through=None):
    # Replay only already accepted orders, never raw suggestions. Refuse to
    # transfer decisions across versions, role changes or any observed drift.
    config = read(folder / "session.json")
    previous = read(source / "session.json")
    for key in ("seed", "seats", "pack_sha256"):
        if config[key] != previous[key]:
            raise ValueError(f"different {key}")
    end = read(source / "end.json")
    if through is None:
        if end["status"] != "limit" or end["turns"] >= config["rounds"]:
            raise ValueError("expected a capped shorter run")
        priorities = plan(config["seats"], lines)
        publish(folder / "standing.json", priorities)
    elif not 1 <= through <= min(config["rounds"], end["turns"]):
        raise ValueError("invalid replay length")
    for i in range(through or config["rounds"]):
        prefix = f"r{i:02d}"
        path = folder / (prefix + "-host.json")
        deadline = time.monotonic() + 120
        while not path.exists():
            if (folder / "end.json").exists() or (folder / "stop").exists():
                return
            if time.monotonic() > deadline:
                raise TimeoutError(prefix)
            time.sleep(0.1)
        host = read(path)
        if i < end["turns"]:
            for part in ["host"] + [f"seat{f}" for f in config["seats"]]:
                name = f"{prefix}-{part}.json"
                if read(source / name) != read(folder / name):
                    raise ValueError(f"replay divergence at {name}")
            old = read(source / (prefix + "-accepted.json"))
            if old["tick"] != host["public"]["tick"]:
                raise ValueError("stale replay")
            moves = [f"{k}:{int(v[0])}:{int(v[1])}" for k, v in old["orders"].items()]
        else:
            if i == end["turns"] and any(host[k] != end[k] for k in ("public", "impacts")):
                raise ValueError("changed position at handover")
            moves = standing(host, priorities)
        approve(folder, i, moves)
        print(prefix, *moves, flush=True)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("folder", type=Path)
    sub = p.add_subparsers(dest="action", required=True)
    start = sub.add_parser("start")
    start.add_argument("--godot", type=Path, required=True)
    start.add_argument("--pack", type=Path, required=True)
    start.add_argument("--seed", type=int, default=1797259265237)
    start.add_argument("--seats", nargs="+", type=int, choices=range(7), default=[0, 1, 2, 5])
    start.add_argument("--rounds", type=int, default=4)
    submit = sub.add_parser("approve")
    submit.add_argument("step", type=int)
    submit.add_argument("lines", nargs="+", metavar="SEAT:FOCUS:SAY")
    extend = sub.add_parser("extend")
    extend.add_argument("source", type=Path)
    extend.add_argument("orders", nargs="+", metavar="SEAT:TARGET,TARGET")
    replay = sub.add_parser("replay")
    replay.add_argument("source", type=Path)
    replay.add_argument("--through", type=int, required=True, help="number of approved rounds to replay")
    sub.add_parser("stop")
    args = p.parse_args()
    folder = args.folder.resolve()
    if args.action == "start":
        launch(folder, args)
    elif args.action == "approve":
        approve(folder, args.step, args.lines)
    elif args.action == "replay":
        continue_match(folder, args.source.resolve(), [], args.through)
    elif args.action == "extend":
        continue_match(folder, args.source.resolve(), args.orders)
    else:
        read(folder / "session.json")
        publish(folder / "stop", {})


if __name__ == "__main__":
    main()
