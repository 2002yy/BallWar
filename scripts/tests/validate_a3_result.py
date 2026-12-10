#!/usr/bin/env python3
"""Strict identity and integrity check for one A3 result JSON.

Usage:
  py -3.12 validate_a3_result.py <result.json> --mode ai --seed 20001 \
      --rotation 0 --profile 2 --label pair1_ai_s20001_r0

Exit 0 only when every field that identifies the run and every sampled second
are present and consistent. This is deliberately stricter than the report
generator: a wrong seed, a reused JSON or a truncated sample stream fails.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROTATION_INDEX = {
    0: [0, 1, 2, 3],
    90: [1, 3, 0, 2],
    180: [3, 2, 1, 0],
    270: [2, 0, 3, 1],
}
AI_ROLES = ["ASSAULT", "ECONOMY", "BLAST", "DEFENSE"]
FIXED_ROLES = ["P", "R1", "R2", "D"]


def fail(message: str) -> None:
    print(f"[validate] FAIL: {message}", file=sys.stderr)
    raise SystemExit(1)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("path")
    parser.add_argument("--mode", required=True, choices=["fixed", "ai"])
    parser.add_argument("--seed", required=True, type=int)
    parser.add_argument("--rotation", required=True, type=int)
    parser.add_argument("--profile", required=True, type=int)
    parser.add_argument("--label", required=True)
    parser.add_argument("--seconds", type=int, default=900)
    args = parser.parse_args()

    path = Path(args.path)
    if not path.is_file():
        fail(f"missing JSON {path}")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:  # noqa: BLE001
        fail(f"unreadable JSON: {exc}")

    config = data.get("config", {})
    if config.get("label") != args.label:
        fail(f"label {config.get('label')!r} != {args.label!r}")
    if config.get("mode") != args.mode:
        fail(f"mode {config.get('mode')!r} != {args.mode!r}")
    if int(config.get("seed", -1)) != args.seed:
        fail(f"seed {config.get('seed')!r} != {args.seed}")
    if int(config.get("rotation", -1)) != args.rotation:
        fail(f"rotation {config.get('rotation')!r} != {args.rotation}")
    if args.mode == "ai" and int(config.get("profile", -1)) != args.profile:
        fail(f"profile {config.get('profile')!r} != {args.profile}")
    if int(config.get("grid", -1)) != 40:
        fail("grid is not 40")
    if int(config.get("seconds", -1)) != args.seconds:
        fail(f"duration is not {args.seconds}")

    expected_order = ROTATION_INDEX.get(args.rotation)
    if expected_order is None:
        fail(f"unsupported rotation {args.rotation}")
    mapping = config.get("faction_for_slot", [])
    if len(mapping) != 4:
        fail("faction_for_slot is not four entries")
    # corner_faction_order() is the identity order; a rotation permutes it.
    if [int(v) for v in mapping] != expected_order:
        fail(f"faction_for_slot {mapping} != {expected_order}")

    factions = data.get("factions", {})
    if sorted(int(k) for k in factions.keys()) != [0, 1, 2, 3]:
        fail("factions block does not cover four factions")
    for slot, faction in enumerate(mapping):
        record = factions.get(str(faction), {})
        expected = AI_ROLES[slot] if args.mode == "ai" else FIXED_ROLES[slot]
        if record.get("role") != expected:
            fail(f"faction {faction} role {record.get('role')!r} != {expected!r}")
        if int(record.get("slot", -1)) != slot:
            fail(f"faction {faction} slot {record.get('slot')!r} != {slot}")
        for key in ("ball_buys", "blast_buys", "builds", "failures", "decisions"):
            if int(record.get(key, -1)) < 0:
                fail(f"faction {faction} has invalid {key}")
        if int(record.get("alive_seconds", 0)) <= 0 and args.mode == "ai":
            fail(f"faction {faction} has no alive seconds")

    end = data.get("end", {})
    if end.get("reason") not in ("elimination", "timeout"):
        fail(f"unexpected end reason {end.get('reason')!r}")
    if int(end.get("second", -1)) < 0 or int(end.get("second", -1)) > 900:
        fail("end second is outside 0..900")

    samples = data.get("samples", [])
    if not isinstance(samples, list) or not samples:
        fail("no samples")
    by_second: dict[int, set[int]] = {}
    last_second = -1
    for sample in samples:
        if not isinstance(sample, dict):
            fail("sample is not an object")
        second = int(sample.get("second", -1))
        faction = int(sample.get("faction", -1))
        if faction < 0 or faction > 3:
            fail(f"sample has invalid faction {faction}")
        if second < last_second:
            fail("samples are not ordered by second")
        last_second = second
        by_second.setdefault(second, set()).add(faction)
    expected_end = int(end.get("tick", 0)) // 60
    missing = [s for s in range(1, expected_end + 1) if len(by_second.get(s, set())) != 4]
    if missing:
        fail(f"{len(missing)} sampled seconds are incomplete; first={missing[0]}")
    if last_second < expected_end:
        fail(f"sample stream ends at {last_second}, end is {expected_end}")

    print(
        f"[validate] OK {args.label} mode={args.mode} profile={args.profile} "
        f"seed={args.seed} rotation={args.rotation} samples={len(samples)}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
