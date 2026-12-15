#!/usr/bin/env python3
"""Headless seed-matrix launcher for BallWar verification.

Runs tools/headless/headless_runner.gd across several seeds in parallel
processes (each with its own isolated APPDATA), collects the [HeadlessRunner]
JSON line from each run and prints a compact summary table.

Usage:
  python tools/headless/run_matrix.py --godot "D:/Godot/4.7.1/Godot_v4.7.1-stable_win64_console.exe" \
      --seeds 1798343750367,20001,20002 --seconds 600 --jobs 2 \
      --invariants --out results.jsonl

  python tools/headless/run_matrix.py --godot ... --seeds 1 --scenario tools/headless/scenarios/flood_smoke.json --jobs 1

Jobs default to 2 (16 GB machines: prefer 2; try 4 only when idle).
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RUNNER = "res://tools/headless/headless_runner.gd"


def run_one(godot, seed, seconds, scenario, invariants, timeout):
    profile = tempfile.mkdtemp(prefix="ballwar-headless-")
    try:
        env = os.environ.copy()
        env["APPDATA"] = profile
        env["XDG_DATA_HOME"] = profile
        env["BALLWAR_HEADLESS_FAST"] = "1"
        env["BALLWAR_HEADLESS_SEED"] = str(seed)
        if seconds is not None:
            env["BALLWAR_HEADLESS_SECONDS"] = str(seconds)
        if scenario:
            env["BALLWAR_HEADLESS_SCENARIO"] = str(Path(scenario).resolve())
        if invariants:
            env["BALLWAR_HEADLESS_INVARIANTS"] = "1"
        args = [godot, "--headless", "--fixed-fps", "60", "--audio-driver", "Dummy", "--path", str(ROOT), "-s", RUNNER]
        start = time.time()
        timed_out = False
        try:
            proc = subprocess.run(args, env=env, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)
            stdout = proc.stdout + "\n" + proc.stderr
            code = proc.returncode
        except subprocess.TimeoutExpired as exc:
            timed_out = True
            out = exc.stdout if isinstance(exc.stdout, str) else (exc.stdout or b"").decode("utf-8", "replace")
            err = exc.stderr if isinstance(exc.stderr, str) else (exc.stderr or b"").decode("utf-8", "replace")
            stdout = out + "\n" + err
            code = -9
        wall = time.time() - start
        data = None
        for line in stdout.splitlines():
            if line.startswith("[HeadlessRunner] "):
                try:
                    data = json.loads(line[len("[HeadlessRunner] "):])
                except json.JSONDecodeError:
                    data = None
        if data is None:
            data = {"ok": False, "seed": seed, "error": "no runner output (exit %s)" % code}
        data["exit_code"] = code
        data["wall_seconds"] = wall
        if timed_out:
            data["ok"] = False
            data["error"] = "timeout after %ss" % timeout
        elif code != 0:
            data["ok"] = False
            if not data.get("error"):
                data["error"] = "non-zero exit code %s" % code
        return data
    finally:
        shutil.rmtree(profile, ignore_errors=True)


def summary_row(data):
    factions = data.get("factions", [])
    produced = sum(int(f.get("produced", 0)) for f in factions)
    flood = sum(int(f.get("flood_fired", 0)) for f in factions)
    casts = sum(int(f.get("flood_casts", 0)) for f in factions)
    inv = data.get("invariants", {})
    inv_ok = "off" if not inv.get("enabled") else ("ok" if not inv.get("failures") else "FAIL")
    territory = data.get("territory", {})
    leader = max(territory.items(), key=lambda kv: kv[1])[0] if territory else "-"
    return "%-16s sim=%-7.1fs wall=%-6.1fs x%-5.1f over=%-5s produced=%-6d flood=%-4d casts=%-2d inv=%-4s leader=%s%s" % (
        data.get("seed", "?"),
        float(data.get("sim_seconds", 0.0)),
        float(data.get("wall_seconds", 0.0)),
        float(data.get("sim_speed_x", 0.0)),
        str(data.get("game_over", "?")),
        produced, flood, casts, inv_ok, leader,
        "" if data.get("ok", False) else "  ERROR=" + str(data.get("error") or data.get("errors") or inv.get("failures"))[:160],
    )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", required=True, help="Godot console executable")
    parser.add_argument("--seeds", required=True, help="comma separated seeds")
    parser.add_argument("--seconds", type=float, default=None, help="override scenario duration")
    parser.add_argument("--scenario", default=None, help="scenario JSON path")
    parser.add_argument("--jobs", type=int, default=2, help="parallel processes (default 2)")
    parser.add_argument("--invariants", action="store_true", help="enable per-tick invariant checks")
    parser.add_argument("--timeout", type=int, default=900, help="seconds per run")
    parser.add_argument("--out", default=None, help="write JSONL results here")
    args = parser.parse_args()

    seeds = [s.strip() for s in args.seeds.split(",") if s.strip()]
    results = []
    with ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        futures = [pool.submit(run_one, args.godot, s, args.seconds, args.scenario, args.invariants, args.timeout) for s in seeds]
        for fut in futures:
            results.append(fut.result())
    for data in results:
        print(summary_row(data))
    if args.out:
        with open(args.out, "w", encoding="utf-8") as handle:
            for data in results:
                handle.write(json.dumps(data, ensure_ascii=False) + "\n")
        print("wrote %s" % args.out)
    failed = [d for d in results if not d.get("ok", False)]
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
