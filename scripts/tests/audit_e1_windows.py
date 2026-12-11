#!/usr/bin/env python3
"""Common-window review of existing E1 / E1-B JSON. No new matches."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROLE = {"ASSAULT": "强攻", "ECONOMY": "经济", "BLAST": "爆破", "DEFENSE": "防御"}
LABEL = re.compile(r"e1b?_(off|on)_pair(\d+)_s(\d+)_r(\d+)$")


def load(root: Path) -> dict[int, dict[str, dict]]:
    pairs: dict[int, dict[str, dict]] = {}
    for path in sorted(root.glob("*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        match = LABEL.match(str(data.get("config", {}).get("label", "")))
        if not match:
            continue
        idx = int(match.group(2))
        mode = match.group(1)
        pairs.setdefault(idx, {})[mode] = data
    return pairs


def sample_map(run: dict, faction: int) -> dict[int, dict]:
    return {int(s["second"]): s for s in run.get("samples", []) if int(s.get("faction", -1)) == faction}


def val(samples: dict[int, dict], second: int, key: str):
    if second not in samples:
        return "-"
    return samples[second].get(key, "-")


def main() -> int:
    roots = {
        "E1 固定": Path(sys.argv[1]) if len(sys.argv) > 1 else Path("_G0_acceptance/e1_runs"),
        "E1-B 动态": Path(sys.argv[2]) if len(sys.argv) > 2 else Path("_G0_acceptance/e1b_runs"),
    }
    out = Path(sys.argv[3]) if len(sys.argv) > 3 else Path("_G0_acceptance/E1_COMMON_WINDOW_REVIEW.md")
    lines: list[str] = []
    add = lines.append
    add("# E1 / E1-B 共同观察窗口复核\n")
    add("只使用现有 JSON；不新增自然对局。缺失指标标为 `-`，不推测补齐。\n")
    for title, root in roots.items():
        pairs = load(root)
        if not pairs:
            add(f"## {title}\n\n无数据。\n")
            continue
        add(f"## {title}\n")
        add("| 配对 | 组 | 性格 | 269土 | 300土 | 330土 | 390土 | 600土 | 终土 | 淘汰s | 终局s | 269球 | 600球 | 600发射 | 600aux |")
        add("|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
        for idx in sorted(pairs):
            for mode in ("off", "on"):
                run = pairs[idx].get(mode)
                if run is None:
                    continue
                end = run.get("end", {})
                for faction in range(4):
                    rec = run["factions"][str(faction)]
                    samples = sample_map(run, faction)
                    add(
                        f"| {idx} | {'无事件' if mode == 'off' else '工业化'} | {ROLE.get(rec.get('role'), rec.get('role'))} | "
                        f"{val(samples,269,'territory')} | {val(samples,300,'territory')} | {val(samples,330,'territory')} | "
                        f"{val(samples,390,'territory')} | {val(samples,600,'territory')} | {rec.get('final_territory', 0)} | "
                        f"{rec.get('eliminated_second', -1)} | {end.get('second', -1)} | "
                        f"{val(samples,269,'balls')} | {val(samples,600,'balls')} | {val(samples,600,'shots')} | {val(samples,600,'aux')} |"
                    )
        add("")

    add("## 判读规则\n")
    add("- 终土为 0 且 `淘汰s >= 0`：是军事淘汰，不是“生产效率归零”。")
    add("- 终土为 0 且 `淘汰s = -1`：需要检查是否被领土清除但炮台仍存活。")
    add("- 600 秒缺失：该局在 600 秒前已结束，不能与 900 秒局直接比较同一时间截面。")
    add("- 防御型收益需同时看 600 秒领土、发射、辅助塔与存活，不能只看终局。")
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
