"""Paired V14-31 offline experiments. Pass Godot console, PCK, output dir, suite."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import os
import subprocess
import sys

SCRIPT = Path(__file__).with_suffix(".gd")
AMMO = "line sweep fan4 fan6 fan12 cluster"
LOAD = "line one two half late"


def matrix(suite):
    if suite in ("ammo", "follow", "confirm"):
        arms = {"ammo": AMMO, "follow": "line fork45 fork90 finish", "confirm": "line fork45"}[suite]
        seeds = (47, 215, 908) if suite == "confirm" else (731, 130, 31)
        for seed in seeds:
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                for style in (1, 0):
                    yield (seed, seat, gate, style, 4, 1200, 0), arms
    elif suite == "load":
        for seed in (731, 130, 31):
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                yield (seed, seat, gate, 1, 4, 3600, 0), LOAD
    elif suite == "timing":
        for seed in (47, 215, 908):
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                yield (seed, seat, gate, 1, 4, 5400, -1), "line take1 take2 take3"
    elif suite == "check":
        for weight in (1, 2, 4):
            yield (731, 2, 0, 1, weight, 1200, 0), AMMO + " line"
    else:
        raise ValueError(suite)


def run(exe, pack, out, case):
    config, variants = case
    results = []
    with TemporaryDirectory(dir=out) as profile:
        env = dict(os.environ, APPDATA=profile, LOCALAPPDATA=profile,
                   BALLWAR_COURT_STUDY="1", BALLWAR_TRIAL_CARDS="1")
        cmd = [exe, "--headless", "--fixed-fps", "60", "--main-pack", pack,
               "--script", str(SCRIPT), "--", *map(str, config), variants.replace(" ", ",")]
        p = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), timeout=360)
        raw = p.stdout.decode("utf8", "replace")
        for line in raw.splitlines():
            if line.startswith("RESULT "):
                results.append(json.loads(line[7:]))
        if p.returncode or "ERROR:" in raw or [r["kind"] for r in results] != variants.split():
            raise RuntimeError((config, raw[-1500:]))
    if any(r["skipped"] for r in results):
        raise ValueError(("split skipped", config))
    if config[-1] < 0 and len({(r["order"], r.get("prior"), r.get("initial")) for r in results}) != 1:
        raise ValueError(("unpaired load", config))
    if variants.endswith(" line") and results[0] != results[-1]:
        raise ValueError(("baseline drift", config))
    print(config, [(r["kind"], r["first"], r["end"]) for r in results], flush=True)
    return results


def summarize(rows):
    """Pair by spawn and training. An untriggered timing trial is not a loss."""
    def key(row):
        return tuple(row[k] for k in ("seed", "me", "gate", "style", "weight", "order"))

    base = {key(r): r for r in rows if r["kind"] == "line" and r["order"] >= 0}
    if not base:
        raise ValueError("no eligible baseline")
    print("variant pairs captured held_s cells fire changed gain_1s loss_1s")
    for kind in dict.fromkeys(r["kind"] for r in rows):
        group = {key(r): r for r in rows if r["kind"] == kind and r["order"] >= 0}
        if group.keys() != base.keys():
            raise ValueError(("missing pair", kind))
        delta = [r["held"] - base[k]["held"] for k, r in group.items()]
        n = len(group)
        avg = {k: sum(r[k] for r in group.values()) / n for k in ("held", "end", "fire")}
        print(kind, n, sum(r["first"] >= 0 for r in group.values()),
              round(avg["held"] / 60, 2), round(avg["end"], 2), round(avg["fire"], 2),
              sum(bool(r["changed"] or r["loaded"]) for r in group.values()),
              sum(t >= 60 for t in delta), sum(t <= -60 for t in delta))


def main(exe, pack, directory, suite):
    out = Path(directory).resolve()
    out.mkdir(parents=True, exist_ok=True)
    if exe == "report":
        rows = json.loads((out / (suite + ".json")).read_text(encoding="utf8"))
        summarize(rows)
        return
    with ThreadPoolExecutor(max_workers=3) as pool:
        jobs = pool.map(lambda job: run(exe, pack, out, job), matrix(suite))
        rows = [r for batch in jobs for r in batch]
    (out / (suite + ".json")).write_text(json.dumps(rows, indent=1), encoding="utf8")
    summarize(rows)


if __name__ == "__main__":
    main(*sys.argv[1:])
