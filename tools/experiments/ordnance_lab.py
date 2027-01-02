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
    if suite == "cap":
        for config, _ in matrix("stack"):
            yield config, "fork15+save10 fork15+airSmall fork15+airQuick"
    elif suite == "rematch":
        for config, _ in matrix("contest"):
            yield config, "box2 fork15+airSmall fork15+airQuick"
    elif suite == "contest":
        for seed in (102, 371, 714):
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                yield (seed, seat, gate, 1, 4, 2880, 0), (
                    "line fork15 late airQuick box4 fork15+airQuick+box4")
    elif suite == "stack":
        for seed in (83, 204, 397, 558, 692, 873):
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                yield (seed, seat, gate, 1, 4, 2400, 0), (
                    "line fork15 airQuick box4 fork15+airQuick fork15+box4 "
                    "airQuick+box4 fork15+airQuick+box4")
    elif suite == "long":
        for seed in (63, 506, 817):
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                yield (seed, seat, gate, 1, 4, 2400, 0), "line fan2 fork15 airQuick"
    elif suite == "price":
        for seed in (47, 215, 908):
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                yield (seed, seat, gate, 1, 4, 2400, 0), "line save10 airSmall airQuick airLarge"
    elif suite == "repeat":
        for seed in (107, 412, 951):
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                yield (seed, seat, gate, 1, 4, 2400, 0), "line box4 fast30 airQuick"
    elif suite == "blind":
        for seed in (107, 412, 951):
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                for style in (1, 0):
                    yield (seed, seat, gate, style, 4, 1200, 0), "line fan2 fork15 blast2 blast4"
    elif suite in ("economy", "supply"):
        for seed in (731, 130, 31):
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                if suite == "economy":
                    yield (seed, seat, gate, 1, 4, 3600, 0), "line fast15 fast30 bank air8 air12"
                else:
                    yield (seed, seat, gate, 1, 4, 2400, 0), "emptybox box4 box8 boxwait"
    elif suite in ("tune", "validate"):
        arms = "line fan1 fan2 fan3 fork15 fork30 fork65"
        seeds = (731, 130, 31) if suite == "tune" else (47, 215, 908)
        for seed in seeds:
            for seat, gate in ((2, 0), (3, 1), (6, 2)):
                for style in (1, 0):
                    yield (seed, seat, gate, style, 4, 1200, 0), arms
    elif suite in ("ammo", "follow", "confirm"):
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


def fights(suite):
    if suite == "fine":
        for seed in (269, 473, 911):
            for me, rival in ((2, 3), (3, 0), (6, 5)):
                yield (seed, me, rival, 0, "attack"), "line rushSoft rush40 rush45"
        return
    if suite == "recovery":
        for seed in (154, 426, 759):
            for me, rival in ((2, 3), (3, 0), (6, 5)):
                for lead in ("attack", "even"):
                    yield (seed, me, rival, 0, lead), "line rush15 rushShort rushSoft pierce2 pierce4"
        return
    for seed in (83, 397, 692):
        for me, rival in ((2, 3), (3, 0), (6, 5)):
            if suite == "defend":
                for delay in (6, 15, 24):
                    yield (seed, me, rival, delay, suite), "line shield6 shield8"
            else:
                yield (seed, me, rival, 0, suite), "line pierce3 pierce4 rush15 rush2"


def run(exe, pack, out, case, duel=False, contested=False):
    config, variants = case
    script = SCRIPT.with_name("ordnance_duel.gd") if duel else SCRIPT
    results = []
    with TemporaryDirectory(dir=out) as profile:
        env = dict(os.environ, APPDATA=profile, LOCALAPPDATA=profile,
                   BALLWAR_COURT_STUDY="1", BALLWAR_TRIAL_CARDS="1")
        cmd = [exe, "--headless", "--fixed-fps", "60", "--main-pack", pack,
               "--script", str(script), "--", *map(str, config), variants.replace(" ", ",")]
        if contested:
            cmd.append("contest")
        p = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), timeout=360)
        raw = p.stdout.decode("utf8", "replace")
        for line in raw.splitlines():
            if line.startswith("RESULT "):
                results.append(json.loads(line[7:]))
        if p.returncode or "ERROR:" in raw or [r["kind"] for r in results] != variants.split():
            raise RuntimeError((config, raw[-1500:]))
    if duel:
        if any(r["last"] != 900 or len(r["timeline"]) != 5 for r in results):
            raise ValueError(("incomplete fight", config))
        if config[-1] == "defend":
            # Shield is tested strictly as an HP intervention.
            if len({(r["raw"], r["target"], r["incoming"]) for r in results}) != 1:
                raise ValueError(("shield changed raw impacts", config))
        return results
    if contested and any(r["rival_calls"] != 3 or r["rival"] != results[0]["rival"] for r in results):
        raise ValueError(("invalid gate contest", config))
    if any(r["skipped"] for r in results):
        raise ValueError(("split skipped", config))
    if config[-1] < 0 and len({(r["order"], r.get("prior"), r.get("initial")) for r in results}) != 1:
        raise ValueError(("unpaired load", config))
    if variants.endswith(" line") and results[0] != results[-1]:
        raise ValueError(("baseline drift", config))
    print(config, [(r["kind"], r["first"], r["end"]) for r in results], flush=True)
    return results


def summarize_fights(rows):
    def average(group, key):
        return round(sum(row[key] for row in group) / len(group), 2)

    print("lead arm delay n target_damage hp_loss land blocked any_block fire_at30 fire_at90")
    for lead, variant, delay in dict.fromkeys((r["lead"], r["kind"], r["delay"]) for r in rows):
        group = [r for r in rows if (r["lead"], r["kind"], r["delay"]) == (lead, variant, delay)]
        print(lead, variant, delay, len(group),
              *(average(group, k) for k in ("target", "loss", "land", "blocked")),
              sum(r["blocked"] > 0 for r in group),
              *(round(sum(r["timeline"][i][1] for r in group) / len(group), 2) for i in (1, 2)))


def interactions(rows):
    # Compare matched pairs of interventions with the third switched off.
    groups = {}
    for r in rows:
        key = r["seed"], r["me"], r["gate"], r["style"]
        groups.setdefault(key, {})[r["kind"]] = r
    print("pair extra_seconds gains_over_1 losses_over_1 seeds_positive")
    for a, b in (("fork15", "airQuick"), ("fork15", "box4"), ("airQuick", "box4")):
        pair = a + "+" + b
        delta = []
        by_seed = {}
        for (seed, *_), g in groups.items():
            value = (g[pair]["held"] - g[a]["held"] - g[b]["held"] + g["line"]["held"]) / 60
            delta.append(value)
            by_seed[seed] = by_seed.get(seed, 0) + value
        print(pair, round(sum(delta) / len(delta), 2), sum(d >= 1 for d in delta),
              sum(d <= -1 for d in delta), sum(v > 0 for v in by_seed.values()))


def summarize(rows):
    """Pair by spawn and training. An untriggered timing trial is not a loss."""
    def key(row):
        return tuple(row[k] for k in ("seed", "me", "gate", "style", "weight", "order"))

    if "lead" in rows[0]:
        summarize_fights(rows)
        return
    if {"fork15+airQuick", "fork15+box4", "airQuick+box4"} <= {r["kind"] for r in rows}:
        interactions(rows)
    base = {key(r): r for r in rows if r["kind"] in ("line","emptybox") and r["order"] >= 0}
    if not base:
        raise ValueError("no eligible baseline")
    print("variant pairs captured held_s cells fire shell_or_load_changed gain_1s loss_1s")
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


def run_range(exe, pack, out):
    script = SCRIPT.with_name("ordnance_range.gd")
    with TemporaryDirectory(dir=out) as profile:
        env = dict(os.environ, APPDATA=profile, LOCALAPPDATA=profile)
        cmd = [exe, "--headless", "--fixed-fps", "60", "--main-pack", pack, "--script", str(script)]
        p = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), timeout=180)
    raw = p.stdout.decode("utf8", "replace")
    rows = [json.loads(s[6:]) for s in raw.splitlines() if s.startswith("RANGE ")]
    if p.returncode or "ERROR:" in raw or len({(r["stage"], r["arm"]) for r in rows}) != 138:
        raise RuntimeError(raw[-1800:])
    (out / "range.json").write_text(json.dumps(rows, indent=1), encoding="utf8")
    print("range", len(rows), "unique scenarios, plus repeated baselines")


def paired_report(out, suite, rows):
    reference = {"cap": "stack", "rematch": "contest"}.get(suite)
    if reference:
        prior = json.loads((out / (reference + ".json")).read_text(encoding="utf8"))
        if suite == "cap":
            label = "fork15+airQuick"
            if [r for r in rows if r["kind"] == label] != [r for r in prior if r["kind"] == label]:
                raise ValueError("stack replay drift")
        rows = [r for r in prior if r["kind"] in ("line","fork15")] + rows
    summarize(rows)


def main(exe, pack, directory, suite):
    out = Path(directory).resolve()
    out.mkdir(parents=True, exist_ok=True)
    if suite == "range":
        run_range(exe, pack, out)
        return
    if exe == "report":
        rows = json.loads((out / (suite + ".json")).read_text(encoding="utf8"))
        paired_report(out, suite, rows)
        return
    duel = suite in ("clash", "attack", "defend", "recovery", "fine")
    cases = fights(suite) if duel else matrix(suite)
    with ThreadPoolExecutor(max_workers=6 if suite in ("stack", "cap", "rematch") else 3) as pool:
        jobs = pool.map(lambda job: run(exe, pack, out, job, duel, suite in ("contest", "rematch")), cases)
        rows = []
        partial = out / (suite + ".partial.jsonl")
        with partial.open("w", encoding="utf8") as stream:
            for batch in jobs:
                print(json.dumps(batch), file=stream, flush=True)
                rows.extend(batch)
    (out / (suite + ".json")).write_text(json.dumps(rows, indent=1), encoding="utf8")
    paired_report(out, suite, rows)
    partial.unlink()


if __name__ == "__main__":
    main(*sys.argv[1:])
