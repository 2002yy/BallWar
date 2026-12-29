"""Run paired, fixed-clock LAN focus trials or independently check recorded pairs.

py -3.12 -B focus_trials.py NEW_FOLDER --godot ENGINE --pack PACK
py -3.12 -B focus_trials.py EXISTING_FOLDER --check
"""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess

from play import publish, read

SEED = 1797259265237
PAIRS = ((720, (1, 4)), (6600, (1, 4)), (12600, (1, 6)))


def run(folder, config, engine, pack):
    profile = (folder / "profile").resolve()
    profile.mkdir(parents=True)
    publish(folder / "session.json", config)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("BW_", "BALLWAR_"))}
    env.update(APPDATA=profile.as_posix(), LOCALAPPDATA=profile.as_posix(),
               XDG_DATA_HOME=profile.as_posix(), BALLWAR_COUNCIL=profile.parent.as_posix(),
               BALLWAR_COURT_STUDY="1", BALLWAR_TRIAL_CARDS="1")
    script = Path(__file__).resolve().with_name("lan_focus_trial.gd")
    with (folder / "engine.log").open("wb") as log:
        subprocess.run([engine, "--main-pack", pack, "--headless", "--audio-driver", "Dummy",
                        "--fixed-fps", "60", "--quit-after", str(config["release"] + 1600),
                        "--script", script], env=env, cwd=folder, check=True,
                       stdout=log, stderr=subprocess.STDOUT, timeout=300)


def check(data, start, target):
    # Reconstruct from individual shots and raw board ownership. A proposal
    # rejected by the host must never be counted as a zero-damage salvo.
    salvo, = data["salvos"]
    end = start + 600
    assert salvo["target"] == target and salvo["start"] == start
    assert salvo["until"] == salvo["sample"] == end and len(data["land"]) == 72**2
    shots = [e for e in data["trace"] if e[1] in ("shot", "follow")]
    impacts = [e for e in data["trace"] if e[1] == "impact"]
    assert len({e[5] for e in shots}) == len(shots)
    assert sorted((e[2], e[5]) for e in shots) == sorted((e[2], e[3]) for e in impacts)
    assert all(start <= e[0] < end and e[3] == target for e in shots)
    snap, = [e for e in data["trace"] if e[1] == "snapshot"]
    for side in (0, 2):
        row = salvo["totals"][str(side)]
        first = {e[5] for e in shots if e[1] == "shot" and e[2] == side}
        assert first == {s["serial"] for s in salvo["shots"] if s["side"] == side}
        owned = {(x, y) for t, f, x, y in data["captures"] if f == side and t <= end}
        held = sum(ord(data["land"][x*72+y]) - 65 == side for x, y in owned)
        hits = [e for e in impacts if e[2] == side]
        damage = [e for e in hits if e[4] == "turret" and e[5] == target]
        wall = sum(e[6] for e in hits if e[4] == "wall")
        direct = sum(e[6] for e in damage if e[3] in first)
        total = sum(e[6] for e in damage)
        late = sum(e[6] for e in damage if e[0] > end)
        assert snap[3][str(side)]["hp"] == total - late
        assert (row["hp"], row["wall"], row["rounds"], row["air"]) == (total, wall, len(hits), 0)
        assert (row["taken"], row["held"]) == (len(owned), held)
        print(start, target, side, len(hits), direct, total-direct, late, wall, len(owned), held)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--godot", type=Path)
    parser.add_argument("--pack", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    digest = None
    if not args.check:
        if not args.godot or not args.pack:
            parser.error("provide --godot and --pack to run new trials")
        engine, pack = args.godot.resolve(strict=True), args.pack.resolve(strict=True)
        with pack.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        args.folder.mkdir(parents=True)
    print("start target seat shots first_hp follow_hp late_hp wall taken held")
    for start, targets in PAIRS:
        before = None
        for target in targets:
            folder = args.folder / f"{start}-{target}"
            config = dict(seed=SEED, seats=[0, 1, 2, 5], target=target, release=start)
            if not args.check:
                run(folder, dict(config, pack_sha256=digest), engine, pack)
            saved = read(folder / "session.json")
            digest = digest or saved["pack_sha256"]
            assert saved == dict(config, pack_sha256=digest)
            assert "ERROR" not in (folder / "engine.log").read_text(encoding="utf-8")
            data = read(folder / "trial.json")
            assert data["before"] and (before is None or data["before"] == before)
            before = data["before"]
            check(data, start, target)
    print("PASS", digest)


if __name__ == "__main__":
    main()
