#!/usr/bin/env python3
"""G5-E1-B: Profile 2 dynamic AI, industrialization off/on report."""

from __future__ import annotations

import json
import re
import statistics
import sys
from pathlib import Path

LABEL_RE = re.compile(r"e1b_(off|on)_pair(\d+)_s(\d+)_r(\d+)$")
PERSONA = {"ASSAULT": "强攻", "ECONOMY": "经济", "BLAST": "爆破", "DEFENSE": "防御"}


def load(root: Path) -> dict[int, dict[str, dict]]:
    pairs: dict[int, dict[str, dict]] = {}
    for path in sorted(root.glob("e1b_*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        label = str(data.get("config", {}).get("label", path.stem))
        match = LABEL_RE.match(label)
        if not match:
            continue
        idx = int(match.group(2))
        mode = match.group(1)
        if mode in pairs.setdefault(idx, {}):
            raise SystemExit(f"duplicate {idx} {mode}")
        pairs[idx][mode] = data
    return pairs


def samples(run: dict, faction: int, upto: int = 10**9) -> dict[int, dict]:
    return {
        int(s["second"]): s for s in run.get("samples", [])
        if int(s.get("faction", -1)) == faction and int(s.get("second", 0)) <= upto
    }


def pre_event_equal(off: dict, on: dict) -> bool:
    for faction in range(4):
        a = samples(off, faction, 269)
        b = samples(on, faction, 269)
        if sorted(a.keys()) != sorted(b.keys()):
            return False
        for second in a:
            for key in ("territory", "shots", "health", "live", "balls"):
                if int(a[second].get(key, -1)) != int(b[second].get(key, -1)):
                    return False
    return True


def gate_split(rec: dict) -> str:
    gates = rec.get("gates", {})
    left = sum(int(gates.get(k, 0)) for k in ("multiplier", "multiplier_fallback", "reserve", "reserve_legacy", "materials"))
    return f"{left}/{int(gates.get('launch', 0))}"


def main() -> int:
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("_G0_acceptance/e1b_runs")
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else root.parent / "E1B_DYNAMIC_REPORT.md"
    pairs = load(root)
    if sorted(pairs) != [1, 2, 3, 4] or any(set(v) != {"off", "on"} for v in pairs.values()):
        raise SystemExit(f"need four off/on pairs, got {sorted(pairs)}")
    lines: list[str] = []
    add = lines.append
    add("# G5-E1-B Profile 2 动态 AI 工业化报告\n")
    add(f"数据目录：`{root}`\n")
    add("Profile 2 四性格；40×40；80/70/50；900 秒；260 秒预告、270 秒生效。\n")

    add("## 1. 事件前一致性\n")
    add("| 配对 | 1–269 秒逐秒关键指标一致 |")
    add("|---|---|")
    for idx in sorted(pairs):
        add(f"| {idx} | {'是' if pre_event_equal(pairs[idx]['off'], pairs[idx]['on']) else '否'} |")

    add("\n## 2. 对局结果\n")
    add("| 配对 | 关闭 | 开启 |")
    add("|---|---|---|")
    for idx in sorted(pairs):
        cells = []
        for mode in ("off", "on"):
            end = pairs[idx][mode]["end"]
            cells.append(f"{end.get('reason')} {end.get('second')}s")
        add(f"| {idx} | {cells[0]} | {cells[1]} |")

    add("\n## 3. 事件到账\n")
    add("| 配对 | 阵营 | 性格 | 状态 | 生效前球 | 生效后球 | 到账tick | 实际变化 |")
    add("|---|---:|---|---|---:|---:|---:|---:|")
    for idx in sorted(pairs):
        event = pairs[idx]["on"].get("phase_event", {})
        for faction in range(4):
            rec = event.get("factions", {}).get(str(faction), {})
            role = pairs[idx]["on"]["factions"][str(faction)]["role"]
            add(f"| {idx} | {faction} | {PERSONA.get(role, role)} | {rec.get('status', '-')} | {rec.get('ball_before', '-')} | {rec.get('balls_after', '-')} | {rec.get('delivered_tick', '-')} | {rec.get('actual_amount', '-')} |")

    add("\n## 4. 四性格汇总（跨四对）\n")
    add("| 组 | 性格 | 终土均值 | 最大球均值 | 球购 | 爆购 | 建设 | 平均切换 | 平均存活s | 目标%(产/投/爆/建) | 左/右门 | 锁仓% |")
    add("|---|---|---:|---:|---:|---:|---:|---:|---:|---|---|---:|")
    for mode in ("off", "on"):
        for role, name in PERSONA.items():
            rows = []
            for idx in sorted(pairs):
                run = pairs[idx][mode]
                for rec in run["factions"].values():
                    if rec.get("role") == role:
                        rows.append(rec)
            if not rows:
                continue
            goals = [0, 0, 0, 0]
            for rec in rows:
                for i, v in enumerate(rec.get("goal_seconds", [0, 0, 0, 0])):
                    goals[i] += int(v)
            whole = sum(goals) or 1
            left = 0
            right = 0
            for rec in rows:
                gates = rec.get("gates", {})
                left += sum(int(gates.get(k, 0)) for k in ("multiplier", "multiplier_fallback", "reserve", "reserve_legacy", "materials"))
                right += int(gates.get("launch", 0))
            alive = sum(int(r.get("alive_seconds", 0)) for r in rows) or 1
            locked = sum(int(r.get("locked_seconds", 0)) for r in rows)
            add(
                f"| {'无事件' if mode == 'off' else '270s 工业化'} | {name} | "
                f"{statistics.mean(int(r.get('final_territory', 0)) for r in rows):.0f} | "
                f"{statistics.mean(int(r.get('max_balls', 0)) for r in rows):.2f} | "
                f"{sum(int(r.get('ball_buys', 0)) for r in rows)} | {sum(int(r.get('blast_buys', 0)) for r in rows)} | "
                f"{sum(int(r.get('builds', 0)) for r in rows)} | {statistics.mean(int(r.get('switches', 0)) for r in rows):.1f} | "
                f"{statistics.mean(int(r.get('alive_seconds', 0)) for r in rows):.0f} | "
                f"{'/'.join(str(round(100.0 * v / whole)) for v in goals)} | {left}/{right} | {100.0 * locked / alive:.0f} |"
            )

    add("\n## 5. 逐配对性格终土\n")
    add("| 配对 | 性格 | 关闭终土 | 开启终土 | 关闭目标%(产/投/爆/建) | 开启目标%(产/投/爆/建) |")
    add("|---|---|---:|---:|---|---|")
    for idx in sorted(pairs):
        off = pairs[idx]["off"]
        on = pairs[idx]["on"]
        for role, name in PERSONA.items():
            ro = next((r for r in off["factions"].values() if r.get("role") == role), None)
            rn = next((r for r in on["factions"].values() if r.get("role") == role), None)
            if ro is None or rn is None:
                continue
            def gp(rec):
                g = rec.get("goal_seconds", [0, 0, 0, 0]); w = sum(g) or 1
                return "/".join(str(round(100.0 * int(v) / w)) for v in g)
            add(f"| {idx} | {name} | {ro.get('final_territory', 0)} | {rn.get('final_territory', 0)} | {gp(ro)} | {gp(rn)} |")

    add("\n## 6. 说明\n")
    add("- 事件前关键指标一致不等于完整逐 tick 哈希一致；完整哈希对照见单独记录。")
    add("- 不把终土变化全部归因于事件对单一性格的直接作用。")
    add("- 不因四局结果调整工业化时间、赠球数量或经济参数。")
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
